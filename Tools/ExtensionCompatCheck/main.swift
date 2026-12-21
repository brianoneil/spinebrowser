import Foundation
import JavaScriptCore

// Self-check for ZipArchive and ExtensionCompat. Run it with run.sh.

var failures = 0
func check(_ ok: Bool, _ what: String) {
    print(ok ? "ok   \(what)" : "FAIL \(what)")
    if !ok { failures += 1 }
}

let zips = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let fileManager = FileManager.default
let scratch = fileManager.temporaryDirectory.appendingPathComponent("compat-check-\(UUID().uuidString)", isDirectory: true)
try fileManager.createDirectory(at: scratch, withIntermediateDirectories: true)
defer { try? fileManager.removeItem(at: scratch) }

func read(_ url: URL) -> String { (try? String(contentsOf: url, encoding: .utf8)) ?? "<missing>" }
func manifest(_ folder: URL) -> [String: Any] {
    let data = (try? Data(contentsOf: folder.appendingPathComponent("manifest.json"))) ?? Data()
    return ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any]) ?? [:]
}

// MARK: The reader

do {
    let archive = try ZipArchive(Data(contentsOf: zips.appendingPathComponent("classic.zip")))
    let names = Set(archive.entries.map(\.name))
    check(names.contains("background/worker.js") && names.contains("assets/ünïcode ✓.txt"), "lists entries, with a name that isn't ASCII")
    check(archive.entries.contains { $0.method == 0 } && archive.entries.contains { $0.method == 8 }, "the archive holds stored and deflated entries")

    let out = scratch.appendingPathComponent("classic-plain")
    try archive.extract(to: out)
    let source = zips.appendingPathComponent("classic-source").resolvingSymlinksInPath()
    var same = true
    var compared = 0
    for case let file as URL in fileManager.enumerator(at: source, includingPropertiesForKeys: [.isRegularFileKey])! {
        guard (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
        let relative = String(file.resolvingSymlinksInPath().path.dropFirst(source.path.count + 1))
        compared += 1
        let extracted = try? Data(contentsOf: out.appendingPathComponent(relative))
        if extracted != (try? Data(contentsOf: file)) { same = false; print("     differs: \(relative)") }
    }
    check(same && compared >= 10, "every file comes out byte for byte (\(compared) compared)")
    check(fileManager.fileExists(atPath: out.appendingPathComponent("empty.txt").path), "an empty file is written")
    check(fileManager.fileExists(atPath: out.appendingPathComponent("assets").path), "a directory entry makes a directory")
} catch { check(false, "reads classic.zip: \(error)") }

do {
    let hostile = try ZipArchive(Data(contentsOf: zips.appendingPathComponent("hostile.zip")))
    let out = scratch.appendingPathComponent("hostile-out/inside")
    try fileManager.createDirectory(at: out, withIntermediateDirectories: true)
    try hostile.extract(to: out)
    let outside = scratch.appendingPathComponent("hostile-out")
    let leaked = ["escape.txt", "abs.txt", "up.txt"].contains { fileManager.fileExists(atPath: outside.appendingPathComponent($0).path) }
        || fileManager.fileExists(atPath: "/abs.txt")
    check(!leaked, "a name that climbs out of the folder is skipped")
    check(fileManager.fileExists(atPath: out.appendingPathComponent("ok.txt").path), "the ordinary file next to them is kept")
    check(!fileManager.fileExists(atPath: out.appendingPathComponent("a\\b.txt").path), "a name with a backslash is skipped")
} catch { check(false, "reads hostile.zip: \(error)") }

do {
    _ = try ZipArchive(Data("this is not a zip".utf8))
    check(false, "refuses what isn't a ZIP")
} catch { check(true, "refuses what isn't a ZIP") }

// MARK: Preparing

do {
    let folder = scratch.appendingPathComponent("classic.spine")
    try ExtensionCompat.prepare(archive: zips.appendingPathComponent("classic.zip"), into: folder)
    let m = manifest(folder)
    let background = m["background"] as? [String: Any]
    check(ExtensionCompat.isCurrent(folder), "a prepared copy says which version made it")
    check(fileManager.fileExists(atPath: folder.appendingPathComponent("spine-compat.js").path), "the script is added")
    check((background?["service_worker"] as? String) == "background/spine-background.js", "the worker starts through a wrapper beside it")
    let wrapper = read(folder.appendingPathComponent("background/spine-background.js"))
    check(wrapper.contains("importScripts(\"/spine-compat.js\", \"worker.js\")"), "the wrapper loads the script, then the worker, by relative path")
    check(read(folder.appendingPathComponent("background/worker.js")).hasPrefix("self.started = true;"), "the original worker is untouched")
    check((m["permissions"] as? [String]) == ["storage", "nativeMessaging"], "a worker gets the permission for its heartbeat")
    check((m["optional_permissions"] as? [String]) == ["tabs"], "listed once, when the extension had it as optional")

    let scripts = m["content_scripts"] as? [[String: Any]] ?? []
    check((scripts.first?["js"] as? [String]) == ["spine-compat.js", "content.js"], "a content script gets the script first")
    check((scripts[1]["js"] as? [String]) == ["page-world.js"], "a script in the page's own world is left alone")
    check(scripts[2]["js"] == nil, "a stylesheet-only entry gains nothing")

    let tag = "<script src=\"/spine-compat.js\"></script>"
    let popup = read(folder.appendingPathComponent("popup.html"))
    check(popup.contains("<head>" + tag), "a page gets it right after <head>, not after <header>")
    check(read(folder.appendingPathComponent("options.html")).hasPrefix(tag), "a page with no head gets it at the top")
    check(!read(folder.appendingPathComponent("sandboxed.html")).contains("spine-compat"), "a sandboxed page is left alone")

    let strict = read(folder.appendingPathComponent("idle-strict.js"))
    check(strict.hasPrefix("/*! licence */\n\"use strict\";(function(g){") && strict.hasSuffix("requestIdleCallback(function () {});"),
          "requestIdleCallback's stand-in goes after a script's comment and \"use strict\"")
    check(read(folder.appendingPathComponent("idle-plain.js")).hasPrefix("(function(g){"), "and at the top of one without")
    check(read(folder.appendingPathComponent("content.js")) == "document.title;", "a script that doesn't call it is untouched")

    // Preparing again changes nothing worse than the time it takes.
    try ExtensionCompat.prepare(archive: zips.appendingPathComponent("classic.zip"), into: folder)
    check(read(folder.appendingPathComponent("popup.html")).components(separatedBy: "spine-compat.js").count == 2, "preparing twice adds the script once")
} catch { check(false, "prepares classic.zip: \(error)") }

do {
    let folder = scratch.appendingPathComponent("module.spine")
    try ExtensionCompat.prepare(archive: zips.appendingPathComponent("module.zip"), into: folder)
    let wrapper = read(folder.appendingPathComponent("spine-background.js"))
    check(wrapper == "import \"/spine-compat.js\";\nimport \"./sw.js\";\n", "a module worker starts through a module wrapper")
    check(((manifest(folder)["background"] as? [String: Any])?["type"] as? String) == "module", "its type stays module")
    check((manifest(folder)["permissions"] as? [String]) == ["nativeMessaging"], "and the heartbeat permission")
} catch { check(false, "prepares module.zip: \(error)") }

do {
    let folder = scratch.appendingPathComponent("eventpage.spine")
    try ExtensionCompat.prepare(archive: zips.appendingPathComponent("eventpage.zip"), into: folder)
    check(((manifest(folder)["background"] as? [String: Any])?["scripts"] as? [String]) == ["spine-compat.js", "a.js", "b.js"], "an event page loads the script first")
    check(manifest(folder)["permissions"] == nil, "an event page gets no heartbeat permission")
} catch { check(false, "prepares eventpage.zip: \(error)") }

do {
    let folder = scratch.appendingPathComponent("broken.spine")
    let notZip = scratch.appendingPathComponent("broken.zip")
    try Data("nope".utf8).write(to: notZip)
    try ExtensionCompat.prepare(archive: notZip, into: folder)
    check(false, "an archive that can't be read throws")
} catch {
    check(true, "an archive that can't be read throws")
    check(!fileManager.fileExists(atPath: scratch.appendingPathComponent("broken.spine").path), "and leaves no half-made copy behind")
}

// MARK: The script, run

/// Runs the prepared script in a fresh JavaScriptCore context with a stand-in for the extension
/// API, then `test`, and answers what `test` left in `result` once its promises settle.
func run(_ setup: String, _ test: String) -> String {
    let folder = scratch.appendingPathComponent("classic.spine")
    let script = read(folder.appendingPathComponent("spine-compat.js"))
    let context = JSContext()!
    var problem: String?
    context.exceptionHandler = { _, value in problem = value?.toString() }
    context.evaluateScript("var self = this; var result = 'unset';\n" + setup)
    context.evaluateScript(script)
    context.evaluateScript(test)
    if let problem { return "threw: \(problem)" }
    return context.objectForKeyedSubscript("result")?.toString() ?? "nothing"
}

let api = """
var saved = {};
var heard = [];
var listeners = [];
var chrome = { runtime: {
    id: "x", getManifest: function () { return { version: "2.0" }; },
    onInstalled: { addListener: function (f) { listeners.push(f); }, removeListener: function () {}, hasListener: function () { return false; } }
  },
  storage: { local: {
    get: function (key) { var out = {}; out[key] = saved[key]; return Promise.resolve(out); },
    set: function (items) { for (var k in items) saved[k] = items[k]; return Promise.resolve(); }
  } },
  tabs: { getCurrent: function () { return Promise.resolve({ id: 1, url: currentURL }); } }
};
var browser = chrome;
"""
let fire = """
chrome.runtime.onInstalled.addListener(function (details) { result = details.reason + " " + (details.previousVersion || "-"); });
Promise.resolve().then(function () { listeners.forEach(function (f) { f({ reason: "install" }); }); });
"""
check(run(api + "var currentURL = '';", fire) == "install -", "a worker that never ran here hears install")
check(run(api + "var currentURL = ''; saved.__spineInstalledVersion = '1.0';", fire) == "update 1.0", "one that ran an earlier version here hears an update")
check(run(api + "var currentURL = ''; saved.__spineInstalledVersion = '2.0';", fire) == "unset", "a reload of the same version isn't an install at all")

let native = api + """
var currentURL = '';
var ports = [];
chrome.runtime.connectNative = function (name) {
  var port = { name: name, sent: [], onMessage: { addListener: function (f) { port.heard = f; } }, postMessage: function (m) { port.sent.push(m); } };
  ports.push(port);
  return port;
};
"""
check(run(native, "ports[0].heard('ping'); ports[0].heard('other'); result = ports.length + ' ' + ports[0].name + ' ' + ports[0].sent.join(',');") == "1 spine.worker pong",
      "a worker opens one heartbeat port and answers a ping")
check(run(native + "var document = {}; var location = { protocol: 'webkit-extension:', pathname: '/popup.html', href: 'webkit-extension://abc/popup.html' };", "result = String(ports.length);") == "0",
      "a page opens none")

let page = api + """
var document = {};
var location = { href: "webkit-extension://abc/popup.html#/items", protocol: "webkit-extension:", pathname: "/popup.html" };
"""
let current = "chrome.tabs.getCurrent().then(function (tab) { result = tab ? 'tab ' + tab.id : 'none'; });"
check(run(page + "var currentURL = 'https://example.com/login';", current) == "none", "tabs.getCurrent() in a popup answers nothing, as in Chrome")
check(run(page + "var currentURL = 'webkit-extension://abc/popup.html';", current) == "tab 1", "and in a tab showing the page, that tab")

print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
