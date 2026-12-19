import SwiftUI

struct ExtensionPopupSheet: View {
    @EnvironmentObject private var controller: BrowserController
    @ObservedObject var session: PopupSession

    var body: some View {
        let ext = controller.manager.installedExtension(withId: session.extensionId)
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                ExtensionIconView(extId: session.extensionId, name: session.title, imageURL: ext?.iconURL, size: 24)
                Text(session.title)
                    .font(.footnote.weight(.semibold))
                    .lineLimit(1)
                Spacer()
                Button {
                    controller.closePopup(session)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("إغلاق")
            }
            .padding(.horizontal, 14)
            .padding(.top, 16)
            .padding(.bottom, 8)

            WebViewHost(webView: session.webView)
        }
        .background(Color(uiColor: .systemBackground))
        .presentationDetents([.height(max(200, min(700, session.contentHeight + 56)))])
        .presentationDragIndicator(.visible)
    }
}
