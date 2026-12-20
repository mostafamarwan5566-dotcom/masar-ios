import UIKit
import WebKit

@MainActor
extension BrowserTab: WKWebExtensionTab {
    func window(for context: WKWebExtensionContext) -> (any WKWebExtensionWindow)? {
        controller?.extensionWindow
    }

    func indexInWindow(for context: WKWebExtensionContext) -> Int {
        controller?.tabs.firstIndex(where: { $0.id == id }) ?? NSNotFound
    }

    func webView(for context: WKWebExtensionContext) -> WKWebView? {
        webView
    }

    func url(for context: WKWebExtensionContext) -> URL? {
        self.url
    }

    func title(for context: WKWebExtensionContext) -> String? {
        if !title.isEmpty { return title }
        return webView.title
    }

    func size(for context: WKWebExtensionContext) -> CGSize {
        webView.bounds.size
    }

    func isLoadingComplete(for context: WKWebExtensionContext) -> Bool {
        hasPage && !isLoading
    }

    func isSelected(for context: WKWebExtensionContext) -> Bool {
        controller?.selectedTabID == id
    }

    func activate(for context: WKWebExtensionContext, completionHandler: @escaping (Error?) -> Void) {
        controller?.selectTab(self)
        completionHandler(nil)
    }

    func setSelected(_ selected: Bool, for context: WKWebExtensionContext, completionHandler: @escaping (Error?) -> Void) {
        if selected {
            controller?.selectTab(self)
        }
        completionHandler(nil)
    }

    func loadURL(_ url: URL, for context: WKWebExtensionContext, completionHandler: @escaping (Error?) -> Void) {
        if url.scheme?.lowercased() == "webkit-extension" {
            // Regular tab configurations cannot load extension pages; show
            // them in a dedicated extension-page web view instead.
            controller?.presentExtensionPage(context: context, url: url, title: context.webExtension.displayName ?? "الإضافة")
            completionHandler(nil)
            return
        }
        controller?.navigate(tab: self, to: url)
        completionHandler(nil)
    }

    func reload(fromOrigin: Bool, for context: WKWebExtensionContext, completionHandler: @escaping (Error?) -> Void) {
        if fromOrigin {
            if let url = self.url {
                webView.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData))
            } else {
                webView.reloadFromOrigin()
            }
        } else {
            webView.reload()
        }
        completionHandler(nil)
    }

    func goBack(for context: WKWebExtensionContext, completionHandler: @escaping (Error?) -> Void) {
        if webView.canGoBack { webView.goBack() }
        completionHandler(nil)
    }

    func goForward(for context: WKWebExtensionContext, completionHandler: @escaping (Error?) -> Void) {
        if webView.canGoForward { webView.goForward() }
        completionHandler(nil)
    }

    func duplicate(using configuration: WKWebExtension.TabConfiguration, for context: WKWebExtensionContext, completionHandler: @escaping ((any WKWebExtensionTab)?, Error?) -> Void) {
        guard let controller = controller else {
            completionHandler(nil, nil)
            return
        }
        let targetURL = configuration.url ?? self.url
        let copy = controller.newTab(url: targetURL, select: configuration.shouldBeActive)
        completionHandler(copy, nil)
    }

    func close(for context: WKWebExtensionContext, completionHandler: @escaping (Error?) -> Void) {
        controller?.closeTab(self)
        completionHandler(nil)
    }

    func shouldGrantPermissionsOnUserGesture(for context: WKWebExtensionContext) -> Bool {
        true
    }

    func shouldBypassPermissions(for context: WKWebExtensionContext) -> Bool {
        false
    }
}
