import SwiftUI

struct TabSwitcherView: View {
    @EnvironmentObject private var controller: BrowserController
    @Environment(\.colorScheme) private var colorScheme

    private let columns = [
        GridItem(.flexible(), spacing: 14),
        GridItem(.flexible(), spacing: 14),
    ]

    var body: some View {
        ZStack {
            SafariBackground().ignoresSafeArea()
            VStack(spacing: 0) {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 14) {
                        ForEach(controller.tabs) { tab in
                            tabCard(tab)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 20)
                    .padding(.bottom, 24)
                }

                bottomBar
            }
        }
    }

    private func tabCard(_ tab: BrowserTab) -> some View {
        let isSelected = tab.id == controller.selectedTabID
        return Button {
            controller.selectTab(tab)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 6) {
                    Text(tab.displayTitle)
                        .font(.footnote.weight(.bold))
                        .foregroundColor(.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    Button {
                        controller.closeTab(tab)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(.primary.opacity(0.7))
                            .frame(width: 24, height: 24)
                            .background(Color.primary.opacity(0.08), in: Circle())
                    }
                    .buttonStyle(.plain)
                }

                Spacer(minLength: 0)

                HStack(spacing: 5) {
                    Image(systemName: tab.hasPage ? "globe" : "sparkles")
                        .font(.system(size: 10, weight: .semibold))
                    Text(tab.hasPage ? (tab.displayHost.isEmpty ? tab.displayTitle : tab.displayHost) : "صفحة جديدة")
                        .font(.caption2)
                        .lineLimit(1)
                }
                .foregroundColor(.secondary)
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 148, maxHeight: 148, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(colorScheme == .dark ? Color.white.opacity(0.09) : Color.white.opacity(0.78))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(isSelected ? SafariStyle.accent : Color.primary.opacity(0.07), lineWidth: isSelected ? 2 : 1)
            )
            .shadow(color: Color.black.opacity(0.10), radius: 8, x: 0, y: 3)
        }
        .buttonStyle(.plain)
    }

    private var bottomBar: some View {
        HStack(spacing: 10) {
            Button {
                controller.newTab(select: true)
                controller.showTabSwitcher = false
            } label: {
                Label("تبويب جديد", systemImage: "plus")
                    .font(.footnote.weight(.bold))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 11)
                    .background(SafariStyle.accent.opacity(0.15), in: Capsule())
                    .foregroundColor(SafariStyle.accent)
            }
            .buttonStyle(.plain)

            Spacer()

            Button {
                controller.closeAllTabs()
                controller.showTabSwitcher = false
            } label: {
                Label("إغلاق الكل", systemImage: "trash")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(.red.opacity(0.85))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 11)
            }
            .buttonStyle(.plain)

            Button {
                controller.showTabSwitcher = false
            } label: {
                Text("تم")
                    .font(.footnote.weight(.bold))
                    .padding(.horizontal, 18)
                    .padding(.vertical, 11)
                    .background(Color.primary.opacity(0.09), in: Capsule())
                    .foregroundColor(.primary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
        .overlay(alignment: .top) {
            Divider().opacity(0.4)
        }
    }
}
