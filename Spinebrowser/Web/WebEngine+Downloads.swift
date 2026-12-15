import WebKit

// Downloads start here, on every platform: a response the page can't show, a response the server
// marks as an attachment, or a link with the download attribute (see decidePolicyFor
// navigationAction). The download itself belongs to the app's DownloadStore from then on.
extension WebEngine {
    /// A file the page can't show is a download, not an error page. So is anything the server
    /// says to save.
    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        if Self.isAttachment(navigationResponse.response) { return .download }
        return navigationResponse.canShowMIMEType ? .allow : .download
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        library?.downloads.track(download, from: webView, keepsRecord: recordsDownloads(from: webView))
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        library?.downloads.track(download, from: webView, keepsRecord: recordsDownloads(from: webView))
    }

    /// Whether a page's downloads go in the saved list. The one place to say "don't record this
    /// one": a download that isn't recorded still runs and shows while the app is open, and is
    /// never written to disk.
    func recordsDownloads(from webView: WKWebView) -> Bool {
        true
    }

    /// `Content-Disposition: attachment` asks for the response to be saved, whatever its type.
    static func isAttachment(_ response: URLResponse) -> Bool {
        guard let disposition = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition") else {
            return false
        }
        return disposition.trimmingCharacters(in: .whitespaces).lowercased().hasPrefix("attachment")
    }

    /// A web view with no page, for a download that runs again after its own page has gone.
    /// It uses the profile's sign-ins, so a file behind a login still comes down.
    func downloadHost(profileID: UUID?) -> WKWebView {
        WKWebView(frame: .zero, configuration: pageConfiguration(for: profileID))
    }
}
