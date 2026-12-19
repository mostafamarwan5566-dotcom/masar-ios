import SwiftUI
import UniformTypeIdentifiers

struct ExtensionsView: View {
    @EnvironmentObject private var controller: BrowserController
    @Environment(\.dismiss) private var dismiss
    @State private var showImporter = false

    private var extensions: [InstalledExtension] {
        controller.manager.extensions
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if extensions.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("مفيش إضافات مثبتة لسه")
                                .font(.subheadline.weight(.bold))
                            Text("اضغط + أو زرار الاستيراد تحت واختار ملف .zip أو مجلد إضافة من الملفات.")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        .padding(.vertical, 4)
                    } else {
                        ForEach(extensions) { ext in
                            extensionRow(ext)
                        }
                        .onDelete { offsets in
                            for index in offsets {
                                controller.deleteExtension(extensions[index])
                            }
                        }
                    }
                } header: {
                    Text("الإضافات المثبتة")
                } footer: {
                    Text("استخدم المفتاح لتفعيل أو تعطيل الإضافة. التغيير يعيد تحميل الصفحة الحالية فورًا.")
                }

                Section {
                    Button {
                        showImporter = true
                    } label: {
                        Label("استيراد إضافة (.zip أو مجلد)", systemImage: "folder.badge.plus")
                    }
                    if !extensions.contains(where: { $0.isBundled }) {
                        Button {
                            controller.restoreBundledValeria()
                        } label: {
                            Label("تثبيت إضافة Valeria التجريبية", systemImage: "sparkles")
                        }
                    }
                } header: {
                    Text("إضافة إضافة")
                } footer: {
                    Text("اختار ملف .zip فيه manifest.json في الجذر (أو داخل فولدر واحد)، أو اختار فولدر الإضافة نفسه. المحرك يدعم سكربتات المحتوى، النوافذ المنبثقة، chrome.storage، الرسائل (tabs/runtime messaging)، وسكربتات الخلفية.")
                }

                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("دليل سريع")
                            .font(.footnote.weight(.bold))
                        Text("• بعد التفعيل افتح الموقع المطلوب من شريط العنوان.\n• زرار الإضافات (القطعة) في الشريط السفلي بيفتح النوافذ المنبثقة.\n• لو الإضافة محتاجة reload بعد التفعيل، الصفحة بتترجع تلقائيًا.")
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 2)
                } header: {
                    Text("مساعدة")
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("الإضافات")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("تم") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showImporter = true
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
            .fileImporter(
                isPresented: $showImporter,
                allowedContentTypes: [UTType.zip, UTType.folder],
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    if let url = urls.first {
                        controller.importExtension(from: url)
                    }
                case .failure(let error):
                    controller.showToast("مقدرتش أفتح الملف: \(error.localizedDescription)")
                }
            }
        }
        .environment(\.layoutDirection, .rightToLeft)
        .onDisappear {
            controller.extensionsManagerDismissed()
        }
    }

    private func extensionRow(_ ext: InstalledExtension) -> some View {
        HStack(spacing: 10) {
            NavigationLink {
                ExtensionDetailView(extId: ext.id)
            } label: {
                HStack(spacing: 12) {
                    ExtensionIconView(extId: ext.id, name: ext.manifest.name, imageURL: ext.iconURL, size: 42)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(ext.manifest.name)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                            Text(ext.manifest.version)
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                        if !ext.manifest.description.isEmpty {
                            Text(ext.manifest.description)
                                .font(.caption2)
                                .foregroundColor(.secondary)
                                .lineLimit(2)
                        }
                    }
                }
            }
            Toggle("", isOn: Binding(
                get: { controller.manager.installedExtension(withId: ext.id)?.enabled ?? false },
                set: { controller.setExtensionEnabled(ext, enabled: $0) }
            ))
            .labelsHidden()
        }
    }
}

struct ExtensionDetailView: View {
    let extId: String
    @EnvironmentObject private var controller: BrowserController
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDelete = false

    private var ext: InstalledExtension? {
        controller.manager.installedExtension(withId: extId)
    }

    var body: some View {
        Group {
            if let ext = ext {
                detailContent(ext)
            } else {
                Text("تم حذف الإضافة.")
                    .foregroundColor(.secondary)
            }
        }
        .navigationTitle("تفاصيل الإضافة")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func detailContent(_ ext: InstalledExtension) -> some View {
        List {
            Section {
                HStack(spacing: 12) {
                    ExtensionIconView(extId: ext.id, name: ext.manifest.name, imageURL: ext.iconURL, size: 54)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(ext.manifest.name)
                            .font(.headline.weight(.bold))
                        Text("الإصدار \(ext.manifest.version)")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        if !ext.manifest.description.isEmpty {
                            Text(ext.manifest.description)
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(.vertical, 4)
                Toggle("مفعّلة", isOn: Binding(
                    get: { controller.manager.installedExtension(withId: ext.id)?.enabled ?? false },
                    set: { controller.setExtensionEnabled(ext, enabled: $0) }
                ))
            }

            Section("معلومات") {
                infoRow("المعرّف", ext.id, mono: true)
                infoRow("إصدار المانيفست", "MV\(ext.manifest.manifestVersion)")
                infoRow("الصلاحيات", ext.manifest.permissions.isEmpty ? "—" : ext.manifest.permissions.joined(separator: ", "), mono: true)
                infoRow("النافذة المنبثقة", ext.manifest.popupPath ?? "—", mono: true)
                infoRow("الخلفية", backgroundSummary(ext), mono: true)
            }

            Section("سكربتات المحتوى") {
                if ext.manifest.contentScripts.isEmpty {
                    Text("لا توجد سكربتات محتوى.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                } else {
                    ForEach(Array(ext.manifest.contentScripts.enumerated()), id: \.offset) { _, spec in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(spec.matches.joined(separator: "، "))
                                .font(.caption.weight(.semibold))
                                .environment(\.layoutDirection, .leftToRight)
                            Text("التوقيت: \(spec.runAt) • كل الإطارات: \(spec.allFrames ? "نعم" : "لا")")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                            if !spec.js.isEmpty {
                                Text("JS: \(spec.js.joined(separator: ", "))")
                                    .font(.caption2.monospaced())
                                    .foregroundColor(.secondary)
                            }
                            if !spec.css.isEmpty {
                                Text("CSS: \(spec.css.joined(separator: ", "))")
                                    .font(.caption2.monospaced())
                                    .foregroundColor(.secondary)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            }

            Section {
                if ext.popupPath != nil || ext.manifest.optionsPath != nil {
                    Button {
                        controller.openExtensionFromManager(ext)
                    } label: {
                        Label("فتح النافذة المنبثقة", systemImage: "rectangle.topthird.inset.filled")
                    }
                }
                Button(role: .destructive) {
                    confirmDelete = true
                } label: {
                    Label("حذف الإضافة", systemImage: "trash")
                }
            }
        }
        .listStyle(.insetGrouped)
        .confirmationDialog("حذف \(ext.manifest.name)؟", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("حذف", role: .destructive) {
                controller.deleteExtension(ext)
                dismiss()
            }
            Button("إلغاء", role: .cancel) {}
        } message: {
            Text("هيتم حذف ملفات الإضافة وبياناتها.")
        }
    }

    private func backgroundSummary(_ ext: InstalledExtension) -> String {
        if let page = ext.manifest.backgroundPage, !page.isEmpty { return page }
        if !ext.manifest.backgroundScripts.isEmpty { return ext.manifest.backgroundScripts.joined(separator: ", ") }
        return "—"
    }

    private func infoRow(_ label: String, _ value: String, mono: Bool = false) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(label)
                .font(.caption)
                .foregroundColor(.secondary)
            Spacer(minLength: 8)
            Text(value)
                .font(mono ? .caption2.monospaced() : .caption)
                .multilineTextAlignment(.trailing)
                .foregroundColor(.primary)
        }
    }
}
