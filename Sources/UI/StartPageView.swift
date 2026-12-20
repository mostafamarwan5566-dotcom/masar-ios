import SwiftUI

struct StartPageView: View {
    @EnvironmentObject private var controller: BrowserController
    @Environment(\.colorScheme) private var colorScheme

    private struct Favorite: Identifiable {
        var id: String { title }
        let title: String
        let url: String
        let glyph: String
        let colors: [Color]
    }

    private let favorites: [Favorite] = [
        Favorite(title: "Google", url: "https://www.google.com", glyph: "G", colors: [Color(red: 0.26, green: 0.52, blue: 0.96), Color(red: 0.18, green: 0.42, blue: 0.86)]),
        Favorite(title: "YouTube", url: "https://www.youtube.com", glyph: "▶", colors: [Color(red: 0.96, green: 0.25, blue: 0.25), Color(red: 0.80, green: 0.10, blue: 0.10)]),
        Favorite(title: "ويكيبيديا", url: "https://ar.wikipedia.org", glyph: "W", colors: [Color(red: 0.33, green: 0.35, blue: 0.38), Color(red: 0.16, green: 0.18, blue: 0.20)]),
        Favorite(title: "GitHub", url: "https://github.com", glyph: "⌘", colors: [Color(red: 0.24, green: 0.26, blue: 0.32), Color(red: 0.10, green: 0.11, blue: 0.14)]),
        Favorite(title: "X", url: "https://x.com", glyph: "𝕏", colors: [Color(red: 0.16, green: 0.18, blue: 0.22), Color.black]),
        Favorite(title: "Reddit", url: "https://www.reddit.com", glyph: "r", colors: [Color(red: 1.0, green: 0.45, blue: 0.0), Color(red: 0.90, green: 0.25, blue: 0.05)]),
        Favorite(title: "أمازون", url: "https://www.amazon.com", glyph: "a", colors: [Color(red: 0.16, green: 0.40, blue: 0.68), Color(red: 1.0, green: 0.60, blue: 0.12)]),
        Favorite(title: "Apple", url: "https://www.apple.com", glyph: "", colors: [Color(red: 0.22, green: 0.24, blue: 0.28), Color(red: 0.08, green: 0.09, blue: 0.11)]),
    ]

    private let columns = [
        GridItem(.flexible(), spacing: 18),
        GridItem(.flexible(), spacing: 18),
        GridItem(.flexible(), spacing: 18),
        GridItem(.flexible(), spacing: 18),
    ]

    private var textPrimary: Color { colorScheme == .dark ? .white : Color(red: 0.07, green: 0.08, blue: 0.12) }
    private var textSecondary: Color { colorScheme == .dark ? .white.opacity(0.62) : Color(red: 0.35, green: 0.38, blue: 0.45) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                titleSection
                favoritesSection
                downloadsSection
                extensionsSection
                tipsSection
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 30)
        }
        .background(SafariBackground().ignoresSafeArea())
    }

    private var titleSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("الصفحة الرئيسية")
                .font(.system(size: 30, weight: .heavy, design: .rounded))
                .foregroundColor(textPrimary)
            Text("اكتب عنوان الموقع أو كلمة بحث في الشريط بالأسفل")
                .font(.footnote)
                .foregroundColor(textSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var favoritesSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("المفضلة")
                .font(.headline.weight(.bold))
                .foregroundColor(textPrimary)

            LazyVGrid(columns: columns, spacing: 18) {
                ForEach(favorites) { favorite in
                    Button {
                        if let url = URL(string: favorite.url) {
                            controller.navigate(to: url)
                        }
                    } label: {
                        VStack(spacing: 7) {
                            ZStack {
                                LinearGradient(colors: favorite.colors, startPoint: .topLeading, endPoint: .bottomTrailing)
                                if favorite.title == "Apple" {
                                    Image(systemName: "applelogo")
                                        .font(.system(size: 24, weight: .medium))
                                        .foregroundColor(.white)
                                } else {
                                    Text(favorite.glyph)
                                        .font(.system(size: 24, weight: .heavy, design: .rounded))
                                        .foregroundColor(.white)
                                }
                            }
                            .frame(width: 58, height: 58)
                            .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.35 : 0.14), radius: 6, x: 0, y: 3)

                            Text(favorite.title)
                                .font(.caption2.weight(.medium))
                                .foregroundColor(textPrimary.opacity(0.9))
                                .lineLimit(1)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground)
    }

    @ViewBuilder
    private var downloadsSection: some View {
        let files = controller.downloadFiles()
        if !files.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("التنزيلات")
                        .font(.headline.weight(.bold))
                        .foregroundColor(textPrimary)
                    Spacer()
                    Button("إدارة") {
                        controller.showDownloads = true
                    }
                    .font(.caption.weight(.bold))
                    .foregroundColor(SafariStyle.accent)
                    Text("\(files.count) ملف")
                        .font(.caption2)
                        .foregroundColor(textSecondary)
                }
                ForEach(Array(files.prefix(5)), id: \.self) { url in
                    ShareLink(item: url) {
                        HStack(spacing: 10) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(SafariStyle.accent.opacity(0.13))
                                Image(systemName: "arrow.down.doc.fill")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundColor(SafariStyle.accent)
                            }
                            .frame(width: 34, height: 34)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(url.lastPathComponent)
                                    .font(.caption.weight(.semibold))
                                    .foregroundColor(textPrimary)
                                    .lineLimit(1)
                                Text(controller.fileSizeText(for: url))
                                    .font(.caption2)
                                    .foregroundColor(textSecondary)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "square.and.arrow.up")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(.secondary)
                        }
                        .padding(9)
                        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
                Text("اضغط «إدارة» لإيقاف/استكمال التحميل أو إعادة تسمية الملفات. الملفات كمان موجودة في تطبيق «الملفات» ← مسار ← Downloads.")
                    .font(.caption2)
                    .foregroundColor(textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(cardBackground)
        }
    }

    private var extensionsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("الإضافات")
                    .font(.headline.weight(.bold))
                    .foregroundColor(textPrimary)
                Spacer()
                Button("إدارة") {
                    controller.showExtensionsManager = true
                }
                .font(.footnote.weight(.bold))
                .foregroundColor(SafariStyle.accent)
            }

            let enabled = controller.manager.extensions.filter { $0.enabled }
            if enabled.isEmpty {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(SafariStyle.accent.opacity(0.15))
                        Image(systemName: "puzzlepiece.extension.fill")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundColor(SafariStyle.accent)
                    }
                    .frame(width: 44, height: 44)

                    VStack(alignment: .leading, spacing: 3) {
                        Text("ضيف إضافات Chrome/Edge")
                            .font(.subheadline.weight(.bold))
                            .foregroundColor(textPrimary)
                        Text("استورد ملف .zip أو مجلد فيه manifest.json وشغّله على الصفحات.")
                            .font(.caption2)
                            .foregroundColor(textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                Button {
                    controller.showExtensionsManager = true
                } label: {
                    Label("إضافة إضافة من الملفات", systemImage: "folder.badge.plus")
                        .font(.footnote.weight(.bold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(SafariStyle.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .foregroundColor(SafariStyle.accent)
                }
                .buttonStyle(.plain)
            } else {
                VStack(spacing: 10) {
                    ForEach(enabled) { ext in
                        Button {
                            controller.openExtension(ext)
                        } label: {
                            HStack(spacing: 10) {
                                ExtensionIconView(extId: ext.id, name: ext.manifest.name, imageURL: ext.iconURL, uiImage: controller.extensionIcons[ext.id], size: 38)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(ext.manifest.name)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundColor(textPrimary)
                                        .lineLimit(1)
                                    Text(ext.manifest.description.isEmpty ? "الإصدار \(ext.manifest.version)" : ext.manifest.description)
                                        .font(.caption2)
                                        .foregroundColor(textSecondary)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 0)
                                Image(systemName: "puzzlepiece.extension")
                                    .font(.footnote.weight(.semibold))
                                    .foregroundColor(SafariStyle.accent)
                            }
                            .padding(10)
                            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground)
    }

    private var tipsSection: some View {
        HStack(spacing: 12) {
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 20, weight: .semibold))
                .foregroundColor(Color(red: 0.20, green: 0.72, blue: 0.45))
            VStack(alignment: .leading, spacing: 2) {
                Text("متصفح بشكل سفاري")
                    .font(.footnote.weight(.bold))
                    .foregroundColor(textPrimary)
                Text("تبويبات متعددة، بحث سريع، ومحرك إضافات يدعم سكربتات المحتوى والنوافذ المنبثقة والتخزين والرسائل.")
                    .font(.caption2)
                    .foregroundColor(textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(cardBackground)
    }

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 20, style: .continuous)
            .fill(colorScheme == .dark ? Color.white.opacity(0.06) : Color.white.opacity(0.62))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(Color.primary.opacity(0.06), lineWidth: 1)
            )
    }
}
