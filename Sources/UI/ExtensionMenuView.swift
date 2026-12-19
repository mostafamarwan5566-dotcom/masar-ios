import SwiftUI

struct ExtensionMenuView: View {
    @EnvironmentObject private var controller: BrowserController

    private var enabledExtensions: [InstalledExtension] {
        controller.manager.extensions.filter { $0.enabled }
    }

    var body: some View {
        let matched = controller.matchedExtensionIds(for: controller.currentTab?.url)
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("الإضافات")
                        .font(.title3.weight(.bold))
                    Spacer()
                    Button("تم") {
                        controller.showExtensionMenu = false
                    }
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(SafariStyle.accent)
                }
                .padding(.top, 20)

                if enabledExtensions.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "puzzlepiece.extension")
                            .font(.system(size: 40, weight: .medium))
                            .foregroundColor(.secondary)
                        Text("مفيش إضافات مفعّلة")
                            .font(.subheadline.weight(.bold))
                        Text("أضف إضافة Chrome/Edge من ملف .zip أو مجلد وشغّلها.")
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                        Button {
                            openManager()
                        } label: {
                            Label("إدارة الإضافات…", systemImage: "gearshape")
                                .font(.footnote.weight(.bold))
                                .padding(.horizontal, 16)
                                .padding(.vertical, 10)
                                .background(SafariStyle.accent.opacity(0.14), in: Capsule())
                                .foregroundColor(SafariStyle.accent)
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 4)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 22)
                } else {
                    VStack(spacing: 10) {
                        ForEach(enabledExtensions) { ext in
                            Button {
                                controller.activateExtensionFromMenu(ext)
                            } label: {
                                menuRow(ext, active: matched.contains(ext.id))
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    Button {
                        openManager()
                    } label: {
                        Label("إدارة الإضافات…", systemImage: "gearshape")
                            .font(.footnote.weight(.bold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .foregroundColor(.primary)
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 4)
                }
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 20)
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func menuRow(_ ext: InstalledExtension, active: Bool) -> some View {
        HStack(spacing: 12) {
            ExtensionIconView(extId: ext.id, name: ext.manifest.name, imageURL: ext.iconURL, size: 42)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(ext.manifest.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.primary)
                        .lineLimit(1)
                    Text(ext.manifest.version)
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
                Text(active ? "نشطة على هذه الصفحة" : (ext.manifest.description.isEmpty ? "غير نشطة على هذه الصفحة" : ext.manifest.description))
                    .font(.caption2)
                    .foregroundColor(active ? Color(red: 0.16, green: 0.68, blue: 0.42) : .secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            Spacer(minLength: 0)
            if let badge = controller.actionBadges[ext.id] {
                Text(badge)
                    .font(.caption2.weight(.bold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Color.red, in: Capsule())
            }
            if ext.popupPath != nil {
                Image(systemName: "chevron.left")
                    .font(.caption.weight(.bold))
                    .foregroundColor(.secondary)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func openManager() {
        controller.showExtensionMenu = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            controller.showExtensionsManager = true
        }
    }
}
