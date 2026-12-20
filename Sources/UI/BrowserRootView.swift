import SwiftUI
import UIKit

struct BrowserRootView: View {
    @EnvironmentObject private var controller: BrowserController

    var body: some View {
        ZStack {
            SafariBackground().ignoresSafeArea()
            pageContent
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            SafariBottomBar()
        }
        .overlay(alignment: .bottom) {
            toastView
        }
        .sheet(isPresented: $controller.showExtensionsManager) {
            ExtensionsView().environmentObject(controller)
        }
        .sheet(isPresented: $controller.showExtensionMenu) {
            ExtensionMenuView().environmentObject(controller)
        }
        .sheet(isPresented: $controller.showDownloads) {
            DownloadsView(manager: controller.downloadManager).environmentObject(controller)
        }
        .sheet(isPresented: $controller.showHistory) {
            HistoryView().environmentObject(controller)
        }
        .fullScreenCover(isPresented: $controller.showTabSwitcher) {
            TabSwitcherView().environmentObject(controller)
        }
    }

    @ViewBuilder
    private var pageContent: some View {
        if let tab = controller.currentTab {
            if tab.hasPage {
                ZStack(alignment: .top) {
                    WebViewHost(webView: tab.webView)
                    if let error = tab.lastError {
                        ErrorPageView(message: error) {
                            controller.retryCurrentPage()
                        }
                    }
                    progressOverlay(for: tab)
                }
            } else {
                StartPageView()
            }
        } else {
            StartPageView()
        }
    }

    @ViewBuilder
    private func progressOverlay(for tab: BrowserTab) -> some View {
        if tab.isLoading {
            GeometryReader { geo in
                let fraction = max(0.04, min(1.0, tab.progress))
                Rectangle()
                    .fill(SafariStyle.accent)
                    .frame(width: geo.size.width * CGFloat(fraction), height: 3)
                    .animation(.easeOut(duration: 0.2), value: tab.progress)
            }
            .frame(height: 3)
            .environment(\.layoutDirection, .leftToRight)
            .allowsHitTesting(false)
        }
    }

    @ViewBuilder
    private var toastView: some View {
        if let message = controller.toastMessage {
            Text(message)
                .font(.footnote.weight(.semibold))
                .foregroundColor(.white)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)
                .padding(.vertical, 11)
                .background(Color.black.opacity(0.84), in: Capsule())
                .padding(.horizontal, 24)
                .padding(.bottom, 88)
                .transition(.opacity.combined(with: .move(edge: .bottom)))
                .animation(.easeInOut(duration: 0.2), value: controller.toastMessage)
        }
    }
}

struct SafariBottomBar: View {
    @EnvironmentObject private var controller: BrowserController
    @FocusState private var addressFocused: Bool

    var body: some View {
        Group {
            if controller.isEditingAddress {
                editingBar
            } else {
                idleBar
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 4)
        .padding(.top, 4)
        .onChange(of: controller.isEditingAddress) { editing in
            if editing {
                DispatchQueue.main.async {
                    addressFocused = true
                }
            } else {
                addressFocused = false
            }
        }
    }

    private var editingBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(.secondary)
                TextField("ابحث أو أدخل عنوانًا", text: $controller.addressText)
                    .font(.subheadline)
                    .focused($addressFocused)
                    .keyboardType(.webSearch)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.go)
                    .onSubmit {
                        controller.navigateCurrent(controller.addressText)
                    }
                if !controller.addressText.isEmpty {
                    Button {
                        controller.addressText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 46)
            .background(Color(uiColor: .secondarySystemBackground), in: Capsule())
            .overlay(Capsule().stroke(SafariStyle.accent.opacity(0.55), lineWidth: 1.5))

            Button("إلغاء") {
                controller.cancelEditingAddress()
            }
            .font(.subheadline.weight(.semibold))
            .foregroundColor(SafariStyle.accent)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    private var idleBar: some View {
        HStack(spacing: 1) {
            SafariIconButton(
                systemName: "chevron.backward",
                action: { controller.goBack() },
                disabled: !(controller.currentTab?.canGoBack ?? false),
                accessibilityLabel: "رجوع"
            )
            SafariIconButton(
                systemName: "chevron.forward",
                action: { controller.goForward() },
                disabled: !(controller.currentTab?.canGoForward ?? false),
                accessibilityLabel: "تقدم"
            )

            addressPill

            ZStack(alignment: .topTrailing) {
                SafariIconButton(
                    systemName: "puzzlepiece.extension",
                    action: { controller.extensionMenuTapped() },
                    accessibilityLabel: "الإضافات"
                )
                if let badge = controller.currentToolbarBadge {
                    Text(badge)
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(Color.red, in: Capsule())
                        .offset(x: 4, y: -3)
                        .allowsHitTesting(false)
                }
            }

            ZStack(alignment: .topTrailing) {
                Menu {
                    Button {
                        controller.setNightMode(!controller.nightModeEnabled)
                    } label: {
                        Label(
                            controller.nightModeEnabled ? "إيقاف الوضع الليلي" : "الوضع الليلي",
                            systemImage: controller.nightModeEnabled ? "moon.fill" : "moon"
                        )
                    }
                    Button {
                        controller.setAdBlockEnabled(!controller.adBlockEnabled)
                    } label: {
                        Label(
                            controller.adBlockEnabled ? "إيقاف مانع الإعلانات" : "تشغيل مانع الإعلانات",
                            systemImage: controller.adBlockEnabled ? "shield.lefthalf.filled" : "shield.slash"
                        )
                    }
                    Divider()
                    Button {
                        controller.showDownloads = true
                    } label: {
                        Label("التنزيلات", systemImage: "arrow.down.circle")
                    }
                    Button {
                        controller.showHistory = true
                    } label: {
                        Label("سجل التصفح", systemImage: "clock.arrow.circlepath")
                    }
                    Divider()
                    Button {
                        controller.savePageAsPDF()
                    } label: {
                        Label("حفظ الصفحة PDF", systemImage: "doc.richtext")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundColor(Color.primary.opacity(0.85))
                        .frame(width: 34, height: 38)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("الأدوات")
                if controller.nightModeEnabled {
                    Circle()
                        .fill(Color.orange)
                        .frame(width: 6, height: 6)
                        .offset(x: -2, y: 2)
                        .allowsHitTesting(false)
                }
            }

            SafariIconButton(
                systemName: "square.on.square",
                action: { controller.showTabSwitcher = true },
                accessibilityLabel: "التبويبات"
            )
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 6)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.16), radius: 14, x: 0, y: 5)
    }

    private var addressPill: some View {
        let tab = controller.currentTab
        let hasPage = tab?.hasPage ?? false
        let host = tab?.displayHost ?? ""
        let scheme = tab?.url?.scheme?.lowercased() ?? ""
        let isSecure = scheme == "https" || scheme == "webkit-extension"
        return HStack(spacing: 6) {
            Button {
                controller.beginEditingAddress()
            } label: {
                HStack(spacing: 6) {
                    if hasPage {
                        Image(systemName: isSecure ? "lock.fill" : "exclamationmark.triangle.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(isSecure ? Color.primary.opacity(0.55) : .orange)
                    } else {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.secondary)
                    }
                    Text(hasPage && !host.isEmpty ? host : "ابحث أو أدخل عنوانًا")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundColor(hasPage ? Color.primary.opacity(0.9) : .secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 0)
                }
                .padding(.leading, 12)
                .frame(height: 38)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if hasPage {
                Button {
                    controller.reloadOrStop()
                } label: {
                    Image(systemName: tab?.isLoading == true ? "xmark" : "arrow.clockwise")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(Color.primary.opacity(0.6))
                        .frame(width: 30, height: 38)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("إعادة التحميل")
            } else {
                Spacer().frame(width: 6)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 40)
        .background(Color(uiColor: .secondarySystemFill), in: Capsule())
    }
}
