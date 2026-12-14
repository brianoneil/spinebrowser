import WebKit
#if os(macOS)
import AppKit
#else
import UIKit
#endif

// A page's own alert, confirm and prompt. Without these WebKit swallows them, so a bookmarklet
// that reports with alert() would run and say nothing.
extension WebEngine {
    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async {
        _ = await Self.present(message: message, from: frame, in: webView, buttons: ["OK"], field: nil)
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async -> Bool {
        await Self.present(message: message, from: frame, in: webView, buttons: ["OK", "Cancel"], field: nil)?.confirmed ?? false
    }

    func webView(
        _ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo
    ) async -> String? {
        guard let answer = await Self.present(message: prompt, from: frame, in: webView, buttons: ["OK", "Cancel"], field: defaultText ?? ""),
              answer.confirmed else { return nil }
        return answer.text
    }

    private struct Answer {
        var confirmed: Bool
        var text: String
    }

    /// Shows a page's dialog over the window holding it. Nil when that page isn't on screen to show one.
    private static func present(
        message: String, from frame: WKFrameInfo, in webView: WKWebView, buttons: [String], field: String?
    ) async -> Answer? {
        let title = frame.request.url?.host().map { "\($0) says" } ?? "This page says"
        #if os(macOS)
        guard let window = webView.window else { return nil }
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        buttons.forEach { alert.addButton(withTitle: $0) }
        var input: NSTextField?
        if let field {
            let text = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
            text.stringValue = field
            alert.accessoryView = text
            alert.window.initialFirstResponder = text
            input = text
        }
        let response = await alert.beginSheetModal(for: window)
        return Answer(confirmed: response == .alertFirstButtonReturn, text: input?.stringValue ?? "")
        #else
        guard var presenter = webView.window?.rootViewController else { return nil }
        while let next = presenter.presentedViewController { presenter = next }
        return await withCheckedContinuation { continuation in
            let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
            if let field { alert.addTextField { $0.text = field } }
            if buttons.count > 1 {
                alert.addAction(UIAlertAction(title: buttons[1], style: .cancel) { _ in
                    continuation.resume(returning: Answer(confirmed: false, text: ""))
                })
            }
            alert.addAction(UIAlertAction(title: buttons[0], style: .default) { [weak alert] _ in
                continuation.resume(returning: Answer(confirmed: true, text: alert?.textFields?.first?.text ?? ""))
            })
            presenter.present(alert, animated: true)
        }
        #endif
    }
}
