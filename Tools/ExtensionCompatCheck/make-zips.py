# Makes the archives the check reads: a classic service-worker extension, a module one, an
# event-page one, and a hostile one. Each has its source folder beside it for comparison.
import json, os, sys, zipfile

out = sys.argv[1]
os.makedirs(out, exist_ok=True)

def build(name, manifest, files, hostile=()):
    source = os.path.join(out, name + "-source")
    for path, data in files.items():
        full = os.path.join(source, path)
        os.makedirs(os.path.dirname(full), exist_ok=True)
        with open(full, "wb") as handle:
            handle.write(data if isinstance(data, bytes) else data.encode("utf-8"))
    with open(os.path.join(source, "manifest.json"), "w") as handle:
        json.dump(manifest, handle)
    with zipfile.ZipFile(os.path.join(out, name + ".zip"), "w") as archive:
        archive.writestr(zipfile.ZipInfo("manifest.json"), json.dumps(manifest), zipfile.ZIP_DEFLATED)
        archive.writestr(zipfile.ZipInfo("assets/"), b"")
        for index, (path, data) in enumerate(files.items()):
            method = zipfile.ZIP_STORED if index % 3 == 0 else zipfile.ZIP_DEFLATED
            archive.writestr(zipfile.ZipInfo(path), data, method)
        for name_in_zip, data in hostile:
            archive.writestr(zipfile.ZipInfo(name_in_zip), data, zipfile.ZIP_DEFLATED)

page = "<!doctype html><html><head><meta charset=utf-8><title>t</title></head><body><header>h</header><script src=\"popup.js\"></script></body></html>"
build("classic", {
    "manifest_version": 3, "name": "Classic", "version": "1.0",
    "background": {"service_worker": "background/worker.js"},
    "permissions": ["storage"], "optional_permissions": ["nativeMessaging", "tabs"],
    "action": {"default_popup": "popup.html"},
    "options_ui": {"page": "options.html"},
    "sandbox": {"pages": ["sandboxed.html"]},
    "content_scripts": [
        {"matches": ["https://*/*"], "js": ["content.js"], "run_at": "document_end"},
        {"matches": ["https://*/*"], "js": ["page-world.js"], "world": "MAIN"},
        {"matches": ["https://*/*"], "css": ["only.css"]},
    ],
}, {
    "background/worker.js": "self.started = true;\n" + "x" * 5000,
    "content.js": "document.title;",
    "page-world.js": "window.p = 1;",
    "only.css": "body{}",
    "popup.html": page,
    "options.html": "<p>no head here</p><script src=options.js></script>",
    "sandboxed.html": "<html><head></head><body>sandbox</body></html>",
    "popup.js": "// popup\n" + "y" * 20000,
    "idle-strict.js": "/*! licence */\n\"use strict\";requestIdleCallback(function () {});",
    "idle-plain.js": "requestIdleCallback(function () {});\n",
    "empty.txt": "",
    "assets/ünïcode ✓.txt": "unicode name",
    "deep/er/file.json": "{\"a\": 1}",
})
build("module", {
    "manifest_version": 3, "name": "Module", "version": "2.0",
    "background": {"service_worker": "sw.js", "type": "module"},
}, {"sw.js": "export const a = 1;"})
build("eventpage", {
    "manifest_version": 2, "name": "Event page", "version": "3.0",
    "background": {"scripts": ["a.js", "b.js"], "persistent": False},
}, {"a.js": "1", "b.js": "2"})
build("hostile", {"manifest_version": 3, "name": "Hostile", "version": "1.0"}, {"ok.txt": "fine"},
      hostile=[("../escape.txt", b"nope"), ("/abs.txt", b"nope"), ("a/../../up.txt", b"nope"), ("a\\b.txt", b"nope")])
