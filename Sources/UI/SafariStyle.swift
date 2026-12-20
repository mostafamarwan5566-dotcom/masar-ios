import SwiftUI
import UIKit
import WebKit

enum SafariStyle {
    static let accent = Color(red: 0.0, green: 0.478, blue: 1.0)
    static let barCorner: CGFloat = 28
}

struct SafariBackground: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        if colorScheme == .dark {
            LinearGradient(
                colors: [
                    Color(red: 0.05, green: 0.07, blue: 0.11),
                    Color(red: 0.02, green: 0.03, blue: 0.05),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        } else {
            LinearGradient(
                colors: [
                    Color(red: 0.85, green: 0.91, blue: 0.98),
                    Color(red: 0.95, green: 0.96, blue: 0.99),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
    }
}

/// Hosts a long-lived WKWebView (owned by a tab or popup session) inside
/// SwiftUI. The container swaps its subview when the active tab changes.
struct WebViewHost: UIViewRepresentable {
    let webView: WKWebView

    final class ContainerView: UIView {}

    func makeUIView(context: Context) -> ContainerView {
        let container = ContainerView()
        container.backgroundColor = .clear
        return container
    }

    func updateUIView(_ container: ContainerView, context: Context) {
        if webView.superview !== container {
            for subview in container.subviews where subview !== webView {
                subview.removeFromSuperview()
            }
            webView.removeFromSuperview()
            container.addSubview(webView)
            webView.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                webView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                webView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                webView.topAnchor.constraint(equalTo: container.topAnchor),
                webView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            ])
        }
    }
}

struct ExtensionIconView: View {
    let extId: String
    let name: String
    let imageURL: URL?
    var uiImage: UIImage? = nil
    var size: CGFloat = 44

    private static let palettes: [[Color]] = [
        [Color(red: 0.20, green: 0.51, blue: 0.98), Color(red: 0.10, green: 0.32, blue: 0.84)],
        [Color(red: 0.56, green: 0.32, blue: 0.94), Color(red: 0.38, green: 0.18, blue: 0.73)],
        [Color(red: 0.16, green: 0.74, blue: 0.56), Color(red: 0.05, green: 0.54, blue: 0.44)],
        [Color(red: 0.95, green: 0.48, blue: 0.22), Color(red: 0.84, green: 0.28, blue: 0.12)],
        [Color(red: 0.93, green: 0.32, blue: 0.56), Color(red: 0.72, green: 0.16, blue: 0.42)],
        [Color(red: 0.24, green: 0.62, blue: 0.88), Color(red: 0.10, green: 0.42, blue: 0.70)],
    ]

    private var palette: [Color] {
        var hash = 0
        for scalar in extId.unicodeScalars {
            hash = (hash &* 31 &+ Int(scalar.value)) & 0x7FFFFFFF
        }
        return Self.palettes[hash % Self.palettes.count]
    }

    private var initial: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return String(trimmed.prefix(1)).uppercased()
    }

    var body: some View {
        Group {
            if let uiImage = uiImage {
                Image(uiImage: uiImage)
                    .resizable()
                    .scaledToFill()
            } else if let imageURL = imageURL, let image = UIImage(contentsOfFile: imageURL.path) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                ZStack {
                    LinearGradient(colors: palette, startPoint: .topLeading, endPoint: .bottomTrailing)
                    Text(initial.isEmpty ? "E" : initial)
                        .font(.system(size: size * 0.44, weight: .heavy, design: .rounded))
                        .foregroundColor(.white)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.26, style: .continuous))
    }
}

struct SafariIconButton: View {
    let systemName: String
    let action: () -> Void
    var disabled: Bool = false
    var accessibilityLabel: String = ""

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 18, weight: .medium))
                .foregroundColor(disabled ? Color.primary.opacity(0.28) : Color.primary.opacity(0.85))
                .frame(width: 34, height: 38)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .accessibilityLabel(accessibilityLabel)
    }
}

struct ErrorPageView: View {
    let message: String
    let onRetry: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 44, weight: .medium))
                .foregroundColor(.secondary)
            Text("تعذّر فتح الصفحة")
                .font(.title3.weight(.bold))
            Text(message)
                .font(.footnote)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 32)
            Button(action: onRetry) {
                Text("إعادة المحاولة")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 22)
                    .padding(.vertical, 10)
                    .background(SafariStyle.accent.opacity(0.14), in: Capsule())
                    .foregroundColor(SafariStyle.accent)
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .systemBackground))
    }
}
