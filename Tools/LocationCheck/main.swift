import AppKit
import CoreLocation
import Network
import WebKit

var failures = 0
func check(_ label: String, _ ok: Bool, _ detail: String = "") {
    if ok { print("ok   \(label)") } else { failures += 1; print("FAIL \(label) \(detail)") }
}

/// Serves an empty page, or one with a frame on the other loopback host (another origin).
final class Server {
    let listener = try! NWListener(using: .tcp, on: .any)
    func start() {
        listener.stateUpdateHandler = { [listener] state in
            switch state {
            case .ready:
                guard let port = listener.port else { fatalError("Missing location test port") }
                Task { @MainActor in await checkAll(base: "http://127.0.0.1:\(port)") }
            case .failed(let error):
                fatalError("Location test server failed: \(error)")
            default: break
            }
        }
        listener.newConnectionHandler = { [listener] connection in
            guard let port = listener.port else { return }
            connection.start(queue: .main)
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, _, _ in
                let path = String(data: data ?? Data(), encoding: .utf8)?.split(separator: " ").dropFirst().first ?? "/"
                var html = "<!doctype html><title>t</title>"
                let child = "http://localhost:\(port)/child"
                if path == "/framed" { html += "<iframe src='\(child)'></iframe>" }
                if path == "/framed-allowed" { html += "<iframe allow='geolocation' src='\(child)'></iframe>" }
                if path == "/child" {
                    html += """
                    <script>
                    webkit.messageHandlers.spineLocation.postMessage({kind:'next',after:0}).then(r =>
                      parent.postMessage('raw ' + (r && r.latitude ? 'leak' : 'refused'), '*'));
                    navigator.geolocation.getCurrentPosition(p => parent.postMessage('ok ' + p.coords.latitude, '*'),
                      e => parent.postMessage('error ' + e.code, '*'));
                    </script>
                    """
                }
                let head = "HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nContent-Length: \(html.utf8.count)\r\nConnection: close\r\n\r\n"
                connection.send(content: Data((head + html).utf8), completion: .contentProcessed { _ in connection.cancel() })
            }
        }
        listener.start(queue: .main)
    }
}

@MainActor
final class Page: NSObject, WKUIDelegate, WKNavigationDelegate {
    let view: WKWebView
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
    var asked: [String] = []
    private var loaded: CheckedContinuation<Void, Never>?

    override init() {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        WebGeolocation.shared.install(in: configuration.userContentController)
        // Collects what frames report, from before they load.
        configuration.userContentController.addUserScript(WKUserScript(
            source: "window.heard = []; addEventListener('message', e => heard.push(e.data));",
            injectionTime: .atDocumentStart, forMainFrameOnly: true
        ))
        view = WKWebView(frame: NSRect(x: 0, y: 0, width: 300, height: 200), configuration: configuration)
        super.init()
        view.uiDelegate = self
        view.navigationDelegate = self
        window.contentView = view
        window.orderBack(nil)
    }

    func load(_ address: String) async {
        await withCheckedContinuation { loaded = $0; view.load(URLRequest(url: URL(string: address)!)) }
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { loaded?.resume(); loaded = nil }
    func webView(_ webView: WKWebView, requestGeolocationPermissionFor origin: WKSecurityOrigin, initiatedBy frame: WKFrameInfo) async -> WKPermissionDecision {
        asked.append(frame.securityOrigin.host)
        return await WebGeolocation.shared.decide(frame, in: webView)
    }

    func run(_ body: String) async -> String {
        do { return try await view.callAsyncJavaScript(body, contentWorld: .page) as? String ?? "nil" } catch { return "threw \(error)" }
    }
    /// One getCurrentPosition, or "silent" after a while with no answer.
    func locate(_ options: String = "{}", wait: Int = 4000) async -> String {
        await run("""
        return await new Promise(done => {
          setTimeout(() => done('silent'), \(wait));
          navigator.geolocation.getCurrentPosition(
            p => done('ok ' + p.coords.latitude + ' ' + (p instanceof GeolocationPosition) + ' ' + JSON.parse(JSON.stringify(p)).coords.longitude),
            e => done('error ' + e.code + ' ' + (e.code === e.PERMISSION_DENIED)), \(options));
        });
        """)
    }
}

@MainActor
func checkAll(base: String) async {
    let location = WebGeolocation.shared
    location.usesTestLocation = true
    let feed = Task { @MainActor in
        var step = 0.0
        while !Task.isCancelled {
            location.received(CLLocation(latitude: 10 + step, longitude: 20))
            step += 1
            try? await Task.sleep(for: .milliseconds(300))
        }
    }

    location.answerForTesting = { _ in true }
    var page = Page()
    await page.load("\(base)/")
    let first = await page.locate()
    check("allowed page gets a position", first.hasPrefix("ok 1") && first.hasSuffix("true 20"), first)
    check("the person is asked once", page.asked == ["127.0.0.1"], "\(page.asked)")
    let raced = await page.run("""
    return (await Promise.all([1,2,3].map(() => new Promise(d => navigator.geolocation.getCurrentPosition(() => d('ok'), e => d('error ' + e.code)))))).join();
    """)
    check("three requests at once all answer", raced == "ok,ok,ok", raced)
    let watch = await page.run("""
    return await new Promise(done => {
      let seen = [];
      const id = navigator.geolocation.watchPosition(p => {
        seen.push(p.coords.latitude);
        if (seen.length === 3) { navigator.geolocation.clearWatch(id); setTimeout(() => done(String(seen.length) + (seen[2] > seen[0])), 1200); }
      });
      setTimeout(() => done('silent ' + seen), 6000);
    });
    """)
    check("a watch follows, and clearWatch ends it", watch == "3true", watch)
    let recent = await page.locate("{timeout: 0, maximumAge: 600000}")
    check("no timeout to spare still gets a recent position", recent.hasPrefix("ok"), recent)
    let malformed = await page.run("try { navigator.geolocation.getCurrentPosition(); return 'nothing'; } catch (e) { return e.name; }")
    check("a missing callback still throws", malformed == "TypeError", malformed)

    location.answerForTesting = { _ in false }
    let again = await { await page.load("\(base)/"); return await page.locate() }()
    check("a reload in the same tab doesn't ask twice", again.hasPrefix("ok"), again)
    page = Page()
    await page.load("\(base)/")
    let refused = await page.locate()
    check("a refusal reaches the page as permission denied", refused == "error 1 true", refused)
    let raw = await page.run("const r = await webkit.messageHandlers.spineLocation.postMessage({kind:'next', after:0}); return JSON.stringify(r);")
    check("a refused page can't ask the app directly", raw == "{\"error\":1}", raw)

    location.answerForTesting = { _ in true }
    page = Page()
    await page.load("\(base)/framed")
    try? await Task.sleep(for: .seconds(2))
    var heard = await page.run("return heard.sort().join();")
    check("a frame without permission is refused, unasked", heard == "error 1,raw refused" && page.asked.isEmpty, "\(heard) \(page.asked)")
    page = Page()
    await page.load("\(base)/framed-allowed")
    try? await Task.sleep(for: .seconds(2))
    heard = await page.run("return heard.sort().join();")
    check("a frame given permission asks as itself", heard.hasPrefix("ok 1") || heard.hasPrefix("ok 2"), heard)
    check("and is named to the person", page.asked == ["localhost"], "\(page.asked)")
    let outer = await page.run("const r = await webkit.messageHandlers.spineLocation.postMessage({kind:'next', after:0}); return JSON.stringify(r);")
    check("a yes to a frame isn't a yes to its page", outer == "{\"error\":1}", outer)

    feed.cancel()
    try? await Task.sleep(for: .seconds(4))
    page = Page()
    await page.load("\(base)/")
    let late = await page.locate("{timeout: 500}")
    check("a timeout with no position is code 3", late == "error 3 false", late)

    print(failures == 0 ? "All passed" : "\(failures) failed")
    exit(failures == 0 ? 0 : 1)
}

NSApplication.shared.setActivationPolicy(.accessory)
let server = Server()
server.start()
NSApplication.shared.run()
