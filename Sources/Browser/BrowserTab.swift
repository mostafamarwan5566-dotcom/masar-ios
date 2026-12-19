import Combine
import Foundation
import WebKit

final class BrowserTab: NSObject, ObservableObject, Identifiable {
    let id: Int
    let webView: WKWebView

    @Published var title: String = ""
    @Published var url: URL?
    @Published var isLoading: Bool = false
    @Published var progress: Double = 0
    @Published var canGoBack: Bool = false
    @Published var canGoForward: Bool = false
    @Published var hasPage: Bool = false
    @Published var lastError: String?

    /// Extensions whose content scripts were injected for the current page.
    var activeExtensionIds: Set<String> = []
    /// Extension worlds whose bridge handler is already registered on this
    /// web view's user content controller.
    var registeredWorlds: Set<String> = []

    private var observations: [NSKeyValueObservation] = []

    init(id: Int, webView: WKWebView) {
        self.id = id
        self.webView = webView
        super.init()

        observations = [
            webView.observe(\.title, options: [.new]) { [weak self] web, _ in
                let value = web.title ?? ""
                DispatchQueue.main.async {
                    if self?.title != value { self?.title = value }
                }
            },
            webView.observe(\.estimatedProgress, options: [.new]) { [weak self] web, _ in
                let value = web.estimatedProgress
                DispatchQueue.main.async {
                    self?.progress = value
                }
            },
            webView.observe(\.isLoading, options: [.new]) { [weak self] web, _ in
                let value = web.isLoading
                DispatchQueue.main.async {
                    if self?.isLoading != value { self?.isLoading = value }
                }
            },
            webView.observe(\.canGoBack, options: [.new]) { [weak self] web, _ in
                let value = web.canGoBack
                DispatchQueue.main.async {
                    if self?.canGoBack != value { self?.canGoBack = value }
                }
            },
            webView.observe(\.canGoForward, options: [.new]) { [weak self] web, _ in
                let value = web.canGoForward
                DispatchQueue.main.async {
                    if self?.canGoForward != value { self?.canGoForward = value }
                }
            },
        ]
    }

    var displayHost: String {
        guard let url = url else { return "" }
        if let host = url.host, !host.isEmpty {
            return host.replacingOccurrences(of: "www.", with: "")
        }
        return url.absoluteString
    }

    var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        if let host = url?.host, !host.isEmpty { return host }
        return "صفحة جديدة"
    }

    func resetToBlank() {
        webView.stopLoading()
        hasPage = false
        url = nil
        title = ""
        isLoading = false
        progress = 0
        lastError = nil
        activeExtensionIds = []
        webView.loadHTMLString("", baseURL: nil)
    }
}
