import Foundation

/// WebKit runs Chrome extensions, but not every part of Chrome. So Spine runs each extension from
/// a prepared copy: the same files, plus a small script (`spine-compat.js`) that runs first in the
/// background worker, in every page of the extension and in its content scripts.
///
/// The script does two things. It keeps the extension's `chrome` and `browser` where WebKit looks
/// for them: Proton Pass, for one, swaps both for a `Proxy` a moment after it starts, which Chrome
/// shrugs off and WebKit can't (it finds the API by reading those two globals, so after the swap it
/// delivers no message, no port and no event to that script). And it smooths over where WebKit
/// differs from Chrome: the few APIs extensions call at start-up and WebKit doesn't have, so a
/// missing one doesn't stop the rest; `tabs.getCurrent()` in a popup; `onInstalled` after a reload.
/// In a service worker it also opens a port to Spine and answers its pings, so Spine can tell a
/// worker that's running from one WebKit lost (see ExtensionStore). That port needs the
/// `nativeMessaging` permission, which the prepared manifest asks for.
///
/// Every script that calls `requestIdleCallback`, which WebKit doesn't have, also gets a short
/// stand-in at its top. That reaches the scripts an extension runs in the page's own world too,
/// where the compat script doesn't go.
///
/// The original package stays as it was downloaded; the prepared copy is rebuilt whenever
/// `version` changes.
enum ExtensionCompat {
    /// Bump this when the script, or the way it's added, changes.
    static let version = 5

    static let scriptName = "spine-compat.js"
    /// The name a worker's heartbeat port connects to.
    static let heartbeatName = "spine.worker"
    private static let backgroundName = "spine-background.js"
    private static let marker = ".spine-compat"

    /// Whether a prepared copy is there and was made by this version.
    static func isCurrent(_ folder: URL) -> Bool {
        let text = try? String(contentsOf: folder.appendingPathComponent(marker), encoding: .utf8)
        return text?.trimmingCharacters(in: .whitespacesAndNewlines) == String(version)
    }

    /// Unpacks `archive` and prepares it in `folder`, replacing what was there.
    static func prepare(archive: URL, into folder: URL) throws {
        let fileManager = FileManager.default
        let staging = folder.deletingLastPathComponent()
            .appendingPathComponent(".\(folder.lastPathComponent)-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: staging, withIntermediateDirectories: true)
        do {
            let zip = try ZipArchive(Data(contentsOf: archive, options: .mappedIfSafe))
            try zip.extract(to: staging)
            try patch(staging)
            try String(version).write(to: staging.appendingPathComponent(marker), atomically: true, encoding: .utf8)
            try? fileManager.removeItem(at: folder)
            try fileManager.moveItem(at: staging, to: folder)
        } catch {
            try? fileManager.removeItem(at: staging)
            throw error
        }
    }

    // MARK: Preparing

    private enum Failure: Error { case noManifest }

    private static func patch(_ root: URL) throws {
        let manifestURL = root.appendingPathComponent("manifest.json")
        guard let data = try? Data(contentsOf: manifestURL),
              var manifest = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw Failure.noManifest }

        try script.write(to: root.appendingPathComponent(scriptName), atomically: true, encoding: .utf8)

        // The background: a service worker starts through a wrapper that loads the script first.
        // The wrapper sits beside the original so relative paths and `self.location` stay as they were.
        if var background = manifest["background"] as? [String: Any] {
            if let worker = background["service_worker"] as? String {
                let directory = (worker as NSString).deletingLastPathComponent
                let file = (worker as NSString).lastPathComponent
                let wrapper = directory.isEmpty ? backgroundName : "\(directory)/\(backgroundName)"
                let source = (background["type"] as? String) == "module"
                    ? "import \(quoted("/" + scriptName));\nimport \(quoted("./" + file));\n"
                    : "importScripts(\(quoted("/" + scriptName)), \(quoted(file)));\n"
                try source.write(to: root.appendingPathComponent(wrapper), atomically: true, encoding: .utf8)
                background["service_worker"] = wrapper
                // The heartbeat port to Spine. An extension that only asks for it as optional
                // gets it outright, so it's listed once.
                var permissions = manifest["permissions"] as? [String] ?? []
                if !permissions.contains("nativeMessaging") { permissions.append("nativeMessaging") }
                manifest["permissions"] = permissions
                if let optional = manifest["optional_permissions"] as? [String] {
                    manifest["optional_permissions"] = optional.filter { $0 != "nativeMessaging" }
                }
            } else if let scripts = background["scripts"] as? [String] {
                background["scripts"] = [scriptName] + scripts
            }
            manifest["background"] = background
        }

        // Content scripts: ahead of the extension's own, except in the page's world, which has no
        // extension API to protect or complete.
        if var contentScripts = manifest["content_scripts"] as? [[String: Any]] {
            for index in contentScripts.indices where (contentScripts[index]["world"] as? String)?.uppercased() != "MAIN" {
                if let files = contentScripts[index]["js"] as? [String] {
                    contentScripts[index]["js"] = [scriptName] + files
                }
            }
            manifest["content_scripts"] = contentScripts
        }

        // Pages: the extension's popup, its options, a page it injects into sites as a frame.
        let sandboxed = Set(((manifest["sandbox"] as? [String: Any])?["pages"] as? [String]) ?? [])
        if let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) {
            for case let file as URL in files where ["html", "htm"].contains(file.pathExtension.lowercased()) {
                let relative = String(file.standardizedFileURL.path.dropFirst(root.standardizedFileURL.path.count + 1))
                if sandboxed.contains(relative) { continue }
                try inject(into: file)
            }
        }

        // requestIdleCallback, which WebKit doesn't have, goes into every script that calls it.
        // That covers the ones an extension runs in the page's own world, where the compat script
        // doesn't go (Proton Pass's elements.js), and the ones it injects later by file.
        if let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) {
            for case let file as URL in files where ["js", "mjs"].contains(file.pathExtension.lowercased()) {
                guard file.lastPathComponent != scriptName,
                      var source = try? String(contentsOf: file, encoding: .utf8),
                      source.contains("requestIdleCallback") else { continue }
                source.insert(contentsOf: idleShim, at: afterDirectives(source))
                try source.write(to: file, atomically: true, encoding: .utf8)
            }
        }

        let out = try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try out.write(to: manifestURL, options: .atomic)
    }

    /// Adds the script as the first thing in a page.
    private static func inject(into file: URL) throws {
        guard var html = try? String(contentsOf: file, encoding: .utf8), !html.contains(scriptName) else { return }
        let tag = "<script src=\"/\(scriptName)\"></script>"
        if let head = html.range(of: #"<head(?:\s[^>]*)?>"#, options: [.regularExpression, .caseInsensitive]) {
            html.insert(contentsOf: tag, at: head.upperBound)
        } else if let root = html.range(of: #"<html(?:\s[^>]*)?>"#, options: [.regularExpression, .caseInsensitive]) {
            html.insert(contentsOf: tag, at: root.upperBound)
        } else {
            html = tag + html
        }
        try html.write(to: file, atomically: true, encoding: .utf8)
    }

    /// Where code can go in a script without undoing its "use strict": past leading comments and
    /// that directive, when the script starts with one.
    static func afterDirectives(_ source: String) -> String.Index {
        var index = source.startIndex
        while index < source.endIndex {
            let rest = source[index...]
            if let first = rest.first, first.isWhitespace || first == "\u{FEFF}" {
                index = source.index(after: index)
            } else if rest.hasPrefix("//") {
                index = rest.firstIndex(of: "\n") ?? source.endIndex
            } else if rest.hasPrefix("/*"), let close = rest.range(of: "*/") {
                index = close.upperBound
            } else {
                break
            }
        }
        for directive in ["\"use strict\"", "'use strict'"] where source[index...].hasPrefix(directive) {
            var end = source.index(index, offsetBy: directive.count)
            if end < source.endIndex, source[end] == ";" { end = source.index(after: end) }
            return end
        }
        return source.startIndex
    }

    /// requestIdleCallback as a short timer, for scripts that call it. Kept on one line so the
    /// script's own line numbers stay as they were.
    private static let idleShim = #"(function(g){if(typeof g.requestIdleCallback!=="function"&&typeof g.setTimeout==="function"){var t=new Map(),n=0;g.requestIdleCallback=function(c){var i=++n;t.set(i,g.setTimeout(function(){t.delete(i);var s=Date.now();c({didTimeout:false,timeRemaining:function(){return Math.max(0,50-(Date.now()-s))}})},1));return i};g.cancelIdleCallback=function(i){g.clearTimeout(t.get(i));t.delete(i)}}})(typeof self!=="undefined"?self:globalThis);"#

    /// A string as a JavaScript literal.
    private static func quoted(_ text: String) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        guard let data = try? encoder.encode(text), let literal = String(data: data, encoding: .utf8) else { return "\"\"" }
        return literal
    }

    // MARK: The script

    private static let script = #"""
    // Added by Spine to every script and page of this extension. See ExtensionCompat.swift.
    (function () {
      "use strict";
      var scope = typeof self !== "undefined" ? self : globalThis;
      if (scope.__spineCompat) return;
      scope.__spineCompat = true;

      var apis = [];
      ["chrome", "browser"].forEach(function (name) {
        var api = scope[name];
        if (api && typeof api === "object" && apis.indexOf(api) < 0) apis.push(api);
      });
      if (!apis.length || !apis.some(function (api) { return api.runtime; })) return;

      // 1. Keep the extension's API where WebKit looks for it. WebKit hands a worker, a page or a
      // content script its events through the global `browser`, then `chrome`, and only when it is
      // WebKit's own object. An extension that replaces them (Proton Pass wraps both in a Proxy to
      // keep other scripts away from its API) would hear nothing, ever. The replacement is ignored:
      // the extension keeps the real objects it saved, so it still works.
      ["chrome", "browser"].forEach(function (name) {
        var native = scope[name];
        if (!native || typeof native !== "object") return;
        try {
          Object.defineProperty(scope, name, {
            configurable: true,
            enumerable: true,
            get: function () { return native; },
            set: function () {}
          });
        } catch (error) {}
      });

      // 2. APIs Chrome has and WebKit doesn't, as far as extensions need them to get going.
      function event() {
        var listeners = [];
        return {
          addListener: function (listener) { listeners.push(listener); },
          removeListener: function (listener) { listeners = listeners.filter(function (item) { return item !== listener; }); },
          hasListener: function (listener) { return listeners.indexOf(listener) >= 0; },
          hasListeners: function () { return listeners.length > 0; }
        };
      }
      function define(target, name, value) {
        if (!target || name in target) return;
        try {
          Object.defineProperty(target, name, { value: value, configurable: true, writable: true, enumerable: true });
        } catch (error) {
          try { target[name] = value; } catch (ignored) {}
        }
      }
      function answer(value, callback) {
        if (typeof callback === "function") { callback(value); return undefined; }
        return Promise.resolve(value);
      }

      var inExtension = typeof document === "undefined" || /-extension:$/.test(String(scope.location && scope.location.protocol));

      apis.forEach(function (api) {
        var runtime = api.runtime;
        if (runtime) {
          // Updates arrive when Spine says so, not on Chrome's schedule.
          ["onUpdateAvailable", "onSuspend", "onSuspendCanceled", "onBrowserUpdateAvailable"].forEach(function (name) {
            define(runtime, name, event());
          });
          define(runtime, "requestUpdateCheck", function (callback) { return answer({ status: "no_update" }, callback); });
          // There are no offscreen documents here, so none to list.
          define(runtime, "getContexts", function (filter, callback) { return answer([], callback); });
          define(runtime, "ContextType", {
            TAB: "TAB", POPUP: "POPUP", BACKGROUND: "BACKGROUND", OFFSCREEN_DOCUMENT: "OFFSCREEN_DOCUMENT",
            SIDE_PANEL: "SIDE_PANEL", DEVELOPER_TOOLS: "DEVELOPER_TOOLS"
          });
        }
        if (api.action) {
          define(api.action, "getUserSettings", function (callback) {
            return answer({ isOnToolbar: true, isOnToolbarAndFixed: true }, callback);
          });
        }
        // WebKit sometimes fires cookies.onChanged with nothing in it, and an extension that reads
        // `({ cookie }) => ...` then throws on every cookie change. An empty event is dropped.
        var changed = api.cookies && api.cookies.onChanged;
        if (changed && typeof changed.addListener === "function" && !changed.__spineGuarded) {
          try {
            var add = changed.addListener, remove = changed.removeListener, has = changed.hasListener;
            var guards = new Map();
            changed.addListener = function (listener) {
              var guard = function (info) { if (info) return listener.apply(this, arguments); };
              guards.set(listener, guard);
              return add.call(changed, guard);
            };
            changed.removeListener = function (listener) {
              var guard = guards.get(listener) || listener;
              guards.delete(listener);
              return remove.call(changed, guard);
            };
            changed.hasListener = function (listener) { return has.call(changed, guards.get(listener) || listener); };
            changed.__spineGuarded = true;
          } catch (error) {}
        }
        // runtime.onInstalled: Spine reloads an extension whose worker WebKit lost (see
        // ExtensionStore), and WebKit reports each reload as a fresh install. To Chrome that's a
        // worker restarting, which fires no onInstalled at all, so a reload of the version that
        // ran last time is kept from the extension. Otherwise it would greet the person again, and
        // extensions that add their content scripts to open tabs on install (Proton Pass does)
        // would add a second copy beside the one WebKit adds as it loads. A different version
        // than last time is an update. The worker remembers the version in its own storage.
        var installed = runtime && runtime.onInstalled;
        var local = api.storage && api.storage.local;
        var isBackground = typeof document === "undefined" || String(scope.location && scope.location.pathname) === "/_generated_background_page.html";
        if (isBackground && installed && local && typeof installed.addListener === "function" && !installed.__spineGuarded) {
          try {
            var key = "__spineInstalledVersion";
            var version = (runtime.getManifest && runtime.getManifest() || {}).version || "";
            // Read once as the worker starts, before any event, so every listener hears the same
            // thing; then noted, so the next start knows this one happened.
            var before = Promise.resolve(local.get(key)).then(function (saved) { return saved && saved[key]; }, function () { return undefined; });
            before.then(function () {
              var mark = {};
              mark[key] = version;
              return local.set(mark);
            }).catch(function () {});
            var told = function (details) {
              return before.then(function (previous) {
                if (details && details.reason === "install" && previous) {
                  if (previous === version) return null;
                  var update = {};
                  for (var name in details) update[name] = details[name];
                  update.reason = "update";
                  update.previousVersion = previous;
                  return update;
                }
                return details;
              });
            };
            var addInstalled = installed.addListener, removeInstalled = installed.removeListener, hasInstalled = installed.hasListener;
            var wrapped = new Map();
            installed.addListener = function (listener) {
              var wrapper = function (details) {
                var self = this;
                told(details).then(function (heard) { if (heard) listener.call(self, heard); });
              };
              wrapped.set(listener, wrapper);
              return addInstalled.call(installed, wrapper);
            };
            installed.removeListener = function (listener) {
              var wrapper = wrapped.get(listener) || listener;
              wrapped.delete(listener);
              return removeInstalled.call(installed, wrapper);
            };
            installed.hasListener = function (listener) { return hasInstalled.call(installed, wrapped.get(listener) || listener); };
            installed.__spineGuarded = true;
          } catch (error) {}
        }
        // tabs.getCurrent: Chrome answers undefined in a popup, which isn't a tab. WebKit answers
        // with the tab the popup belongs to, so Proton Pass takes its popup for a full tab, sizes
        // it to 100% and the popover shrinks to its header. Only the tab showing this very page
        // counts as current.
        if (inExtension && typeof document !== "undefined" && api.tabs && typeof api.tabs.getCurrent === "function" && !api.tabs.__spineCurrent) {
          try {
            var getCurrent = api.tabs.getCurrent;
            var page = function (url) {
              try { var parsed = new URL(String(url)); return parsed.origin + parsed.pathname; } catch (error) { return String(url).split(/[?#]/)[0]; }
            };
            var here = page(scope.location.href);
            var current = function (callback) {
              var found = Promise.resolve(getCurrent.call(api.tabs)).then(function (tab) {
                return tab && tab.url && page(tab.url) === here ? tab : undefined;
              });
              if (typeof callback === "function") {
                found.then(callback, function () { callback(undefined); });
                return undefined;
              }
              return found;
            };
            Object.defineProperty(api.tabs, "getCurrent", { value: current, configurable: true, writable: true, enumerable: true });
            Object.defineProperty(api.tabs, "__spineCurrent", { value: true, configurable: true });
          } catch (error) {}
        }
        // Offscreen documents (Chrome's hidden page for clipboard and audio work) don't exist here.
        // Creating one succeeds and does nothing, so the code that asked carries on.
        if (inExtension && !api.offscreen) {
          var open = false;
          define(api, "offscreen", {
            Reason: { CLIPBOARD: "CLIPBOARD", AUDIO_PLAYBACK: "AUDIO_PLAYBACK", DOM_PARSER: "DOM_PARSER", DOM_SCRAPING: "DOM_SCRAPING", WORKERS: "WORKERS" },
            createDocument: function (parameters, callback) { open = true; return answer(undefined, callback); },
            closeDocument: function (callback) { open = false; return answer(undefined, callback); },
            hasDocument: function (callback) { return answer(open, callback); }
          });
        }
      });

      // 3. A heartbeat for Spine. A service worker opens a port to Spine as it starts and answers
      // its pings, so Spine can tell a worker that's running from one WebKit lost while thinking
      // it still runs (see ExtensionStore). An idle port doesn't keep the worker from sleeping.
      if (typeof document === "undefined" && !scope.__spineHeartbeat) {
        var native = apis.filter(function (api) { return api.runtime && typeof api.runtime.connectNative === "function"; })[0];
        if (native) {
          try {
            var heartbeat = native.runtime.connectNative("\#(heartbeatName)");
            heartbeat.onMessage.addListener(function (message) { if (message === "ping") heartbeat.postMessage("pong"); });
            scope.__spineHeartbeat = heartbeat;
          } catch (error) {}
        }
      }
    })();
    """#
}
