import SwiftUI
import UniformTypeIdentifiers

struct ExtensionsView: View {
    @EnvironmentObject private var controller: BrowserController
    @Environment(\.dismiss) private var dismiss
    @State private var showFileImporter = false
    @State private var showFolderImporter = false
    @State private var importAlertTitle = "استيراد إضافة"
    @State private var importAlertMessage: String?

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
                    Text("المحرك الرسمي من Apple (WKWebExtension على iOS 18.4+): نفس محرك إضافات سفاري، ويقبل إضافات Chrome/Edge/Safari المتوافقة مع WebExtensions (MV2 و MV3).")
                }

                Section {
                    Button {
                        showFileImporter = true
                    } label: {
                        Label("استيراد ملف إضافة (.zip)", systemImage: "doc.zipper")
                    }
                    Button {
                        showFolderImporter = true
                    } label: {
                        Label("استيراد مجلد إضافة (unpacked)", systemImage: "folder.badge.plus")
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
                    Text("• «استيراد ملف إضافة»: اختار ملف .zip من الملفات (يقبل أي ملف، وبعد الاختيار بيتحقق إنه إضافة صالحة).\n• «استيراد مجلد إضافة»: اختار فولدر الإضافة بعد فك الضغط (لازم يكون فيه manifest.json).\nالمحرك الرسمي WKWebExtension من Apple بيدعم سكربتات المحتوى، النوافذ المنبثقة، صفحات الخيارات، service workers، chrome.storage، tabs/runtime messaging، scripting، declarativeNetRequest وغيرها.")
                }

                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("دليل سريع")
                            .font(.footnote.weight(.bold))
                        Text("• بعد التفعيل افتح الموقع المطلوب من شريط العنوان.\n• زرار الإضافات (القطعة) في الشريط السفلي بيفتح قائمة الإضافات، واضغط على الإضافة عشان تفتح نافذتها المنبثقة أو تنفّذ إجرائها.\n• الإضافات اللي ليها صفحة خيارات (options) هتتفتح من زرار الإعدادات بتاعها.")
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
                    Menu {
                        Button {
                            showFileImporter = true
                        } label: {
                            Label("استيراد ملف إضافة (.zip)", systemImage: "doc.zipper")
                        }
                        Button {
                            showFolderImporter = true
                        } label: {
                            Label("استيراد مجلد إضافة", systemImage: "folder.badge.plus")
                        }
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
            .fileImporter(
                isPresented: $showFileImporter,
                allowedContentTypes: [UTType.data],
                allowsMultipleSelection: false
            ) { result in
                handleImportResult(result)
            }
            .fileImporter(
                isPresented: $showFolderImporter,
                allowedContentTypes: [UTType.folder],
                allowsMultipleSelection: false
            ) { result in
                handleImportResult(result)
            }
            .alert(importAlertTitle, isPresented: Binding(
                get: { importAlertMessage != nil },
                set: { if !$0 { importAlertMessage = nil } }
            )) {
                Button("تمام", role: .cancel) { importAlertMessage = nil }
            } message: {
                Text(importAlertMessage ?? "")
            }
        }
        .environment(\.layoutDirection, .rightToLeft)
        .onDisappear {
            controller.extensionsManagerDismissed()
        }
    }

    private func handleImportResult(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            controller.importExtension(from: url) { result in
                switch result {
                case .success(let ext):
                    importAlertTitle = "تمت إضافة الإضافة"
                    importAlertMessage = "تم تثبيت «\(ext.manifest.name)» إصدار \(ext.manifest.version).\nفعّلها من القائمة واستخدمها من زرار الإضافات بعد ما تفتح الموقع المطلوب."
                case .failure(let error):
                    importAlertTitle = "تعذّر استيراد الإضافة"
                    importAlertMessage = error.localizedDescription
                }
            }
        case .failure(let error):
            importAlertTitle = "تعذّر فتح الملف"
            importAlertMessage = error.localizedDescription
        }
    }

    private func extensionRow(_ ext: InstalledExtension) -> some View {
        let isLoading = controller.loadingExtensionIds.contains(ext.id)
        let loadError = controller.extensionLoadErrors[ext.id]
        return HStack(spacing: 10) {
            NavigationLink {
                ExtensionDetailView(extId: ext.id)
            } label: {
                HStack(spacing: 12) {
                    ExtensionIconView(extId: ext.id, name: ext.manifest.name, imageURL: ext.iconURL, uiImage: controller.extensionIcons[ext.id], size: 42)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(ext.manifest.name)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                            Text(ext.manifest.version)
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                        if isLoading {
                            Text("بيتجهّز…")
                                .font(.caption2)
                                .foregroundColor(.orange)
                        } else if let loadError = loadError {
                            Text(loadError)
                                .font(.caption2)
                                .foregroundColor(.red)
                                .lineLimit(2)
                        } else if !ext.manifest.description.isEmpty {
                            Text(ext.manifest.description)
                                .font(.caption2)
                                .foregroundColor(.secondary)
                                .lineLimit(2)
                        }
                    }
                }
            }
            if isLoading {
                ProgressView()
                    .controlSize(.small)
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
        let isLoading = controller.loadingExtensionIds.contains(ext.id)
        let loadError = controller.extensionLoadErrors[ext.id]
        List {
            Section {
                HStack(spacing: 12) {
                    ExtensionIconView(extId: ext.id, name: ext.manifest.name, imageURL: ext.iconURL, uiImage: controller.extensionIcons[ext.id], size: 54)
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

            Section("الحالة") {
                if isLoading {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("جاري تجهيز الإضافة…")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                } else if let loadError = loadError {
                    VStack(alignment: .leading, spacing: 4) {
                        Label("تعذّر تحميل الإضافة", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption.weight(.bold))
                            .foregroundColor(.red)
                        Text(loadError)
                            .font(.caption2)
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else if let runtime = controller.runtimes[ext.id] {
                    infoRow("المحرك", "WKWebExtension (WebKit)")
                    infoRow("الصلاحيات الممنوحة", runtime.webExtension.requestedPermissions.isEmpty ? "—" : runtime.webExtension.requestedPermissions.map { $0.rawValue }.sorted().joined(separator: ", "), mono: true)
                    infoRow("سكربتات محتوى", runtime.webExtension.hasInjectedContent ? "نعم" : "لا")
                    infoRow("خلفية (Service Worker)", runtime.webExtension.hasBackgroundContent ? "نعم" : "لا")
                    infoRow("صفحة خيارات", runtime.webExtension.hasOptionsPage ? "متوفرة" : "—")
                } else if ext.enabled {
                    Text("لسه مش متحمّلة.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                } else {
                    Text("الإضافة متعطلة.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }

            Section("معلومات") {
                infoRow("المعرّف", ext.id, mono: true)
                infoRow("إصدار المانيفست", "MV\(ext.manifest.manifestVersion)")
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
                if ext.popupPath != nil || ext.manifest.hasBackground || ext.manifest.optionsPath != nil {
                    Button {
                        controller.openExtensionFromManager(ext)
                    } label: {
                        Label("تشغيل الإضافة", systemImage: "play.circle")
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
