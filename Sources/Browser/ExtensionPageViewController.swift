import UIKit
import WebKit

/// Presents an extension page (options page, etc.) in a modal web view
/// configured for the extension's context.
final class ExtensionPageViewController: UIViewController {
    private let context: WKWebExtensionContext
    private let pageURL: URL
    private let pageTitle: String
    private var webView: WKWebView?

    init(context: WKWebExtensionContext, url: URL, title: String) {
        self.context = context
        self.pageURL = url
        self.pageTitle = title
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        title = pageTitle
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "تم", style: .done, target: self, action: #selector(dismissPage))

        let config: WKWebViewConfiguration
        if let provided = context.webViewConfiguration {
            config = provided
        } else {
            config = WKWebViewConfiguration()
            config.webExtensionController = context.webExtensionController
        }
        let web = WKWebView(frame: .zero, configuration: config)
        web.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(web)
        NSLayoutConstraint.activate([
            web.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            web.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            web.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            web.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
        ])
        webView = web
        web.load(URLRequest(url: pageURL))
    }

    @objc private func dismissPage() {
        dismiss(animated: true)
    }
}
