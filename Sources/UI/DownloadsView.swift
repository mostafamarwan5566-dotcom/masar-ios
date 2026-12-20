import QuickLook
import SwiftUI
import UIKit

struct DownloadsView: View {
    @EnvironmentObject private var controller: BrowserController
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var manager: DownloadManager

    @State private var renameRequest: RenameRequest?
    @State private var renameText = ""
    @State private var shareItem: ShareItem?
    @State private var previewFile: CompletedDownload?
    @State private var deleteTarget: CompletedDownload?

    init(manager: DownloadManager) {
        _manager = ObservedObject(wrappedValue: manager)
    }

    private struct RenameRequest: Identifiable {
        enum Kind {
            case completed(URL)
            case task(UUID)
        }
        let id = UUID()
        let kind: Kind
        let originalName: String
    }

    var body: some View {
        NavigationStack {
            List {
                if manager.tasks.isEmpty && manager.completedFiles().isEmpty {
                    Section {
                        VStack(spacing: 12) {
                            Image(systemName: "arrow.down.circle")
                                .font(.system(size: 42, weight: .medium))
                                .foregroundColor(SafariStyle.accent)
                            Text("مفيش تنزيلات لسه")
                                .font(.headline.weight(.bold))
                            Text("أي ملف تنزّله من المتصفح هيظهر هنا. تقدر توقف التحميل وتستكمله، تغيّر اسم الملف، تشاركه، أو تحذفه.")
                                .font(.footnote)
                                .foregroundColor(.secondary)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 26)
                    }
                }

                if !manager.tasks.isEmpty {
                    Section("قيد التنزيل والمتوقف") {
                        ForEach(manager.tasks) { task in
                            taskRow(task)
                        }
                    }
                }

                let files = manager.completedFiles()
                Section {
                    if files.isEmpty {
                        Text("مفيش ملفات منزّلة.")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(files) { file in
                            fileRow(file)
                        }
                    }
                } header: {
                    Text("الملفات المنزّلة (\(files.count))")
                } footer: {
                    Text("الملفات محفوظة في «الملفات» ← مسار ← Downloads، وكمان تقدر تشاركها أو تفتحها من هنا.")
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("التنزيلات")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("تم") { dismiss() }
                }
            }
            .alert("إعادة تسمية", isPresented: Binding(
                get: { renameRequest != nil },
                set: { if !$0 { renameRequest = nil } }
            )) {
                TextField("الاسم الجديد", text: $renameText)
                Button("حفظ") { commitRename() }
                Button("إلغاء", role: .cancel) { renameRequest = nil }
            }
            .alert("حذف الملف؟", isPresented: Binding(
                get: { deleteTarget != nil },
                set: { if !$0 { deleteTarget = nil } }
            )) {
                Button("حذف", role: .destructive) {
                    if let target = deleteTarget {
                        manager.deleteCompleted(target.url)
                    }
                    deleteTarget = nil
                }
                Button("إلغاء", role: .cancel) { deleteTarget = nil }
            } message: {
                Text("«\(deleteTarget?.name ?? "")» هيتحذف من التنزيلات.")
            }
            .sheet(item: $shareItem) { item in
                ActivityShareView(items: item.items)
            }
            .sheet(item: $previewFile) { file in
                QuickLookSheet(url: file.url)
            }
        }
    }

    @ViewBuilder
    private func taskRow(_ task: MasarDownload) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: iconName(for: task.state))
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(iconColor(for: task.state))
                    .frame(width: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(task.filename)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    statusLine(for: task)
                }
                Spacer(minLength: 0)
                if task.state == .downloading {
                    Button {
                        manager.pause(task.id)
                    } label: {
                        Image(systemName: "pause.circle.fill")
                            .font(.system(size: 26))
                            .foregroundColor(SafariStyle.accent)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("إيقاف مؤقت")
                } else if task.canResume {
                    Button {
                        manager.resume(task.id)
                    } label: {
                        Label("استكمال", systemImage: "arrow.clockwise.circle.fill")
                            .font(.caption.weight(.bold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(SafariStyle.accent, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                Menu {
                    if task.state != .downloading {
                        Button {
                            renameText = task.filename
                            renameRequest = RenameRequest(kind: .task(task.id), originalName: task.filename)
                        } label: {
                            Label("إعادة تسمية", systemImage: "pencil")
                        }
                    }
                    Button(role: .destructive) {
                        manager.cancel(task.id)
                    } label: {
                        Label(task.state == .downloading ? "إلغاء التحميل" : "حذف من القائمة", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.footnote.weight(.bold))
                        .foregroundColor(.secondary)
                        .frame(width: 28, height: 32)
                }
            }
            if task.state == .downloading || task.progress > 0 {
                ProgressView(value: min(max(task.progress, 0), 1))
                    .progressViewStyle(.linear)
                    .tint(SafariStyle.accent)
            }
        }
        .padding(.vertical, 4)
    }

    private func iconName(for state: MasarDownload.State) -> String {
        switch state {
        case .downloading: return "arrow.down.circle.fill"
        case .paused: return "pause.circle.fill"
        case .failed: return "exclamationmark.triangle.fill"
        }
    }

    private func iconColor(for state: MasarDownload.State) -> Color {
        switch state {
        case .downloading: return SafariStyle.accent
        case .paused: return .orange
        case .failed: return .red
        }
    }

    @ViewBuilder
    private func statusLine(for task: MasarDownload) -> some View {
        switch task.state {
        case .downloading:
            Text("\(Int(min(max(task.progress, 0), 1) * 100))٪" + (task.bytesText.map { " • \($0)" } ?? ""))
                .font(.caption2)
                .foregroundColor(.secondary)
                .lineLimit(1)
        case .paused:
            Text("متوقف — اضغط «استكمال» عشان يكمّل من نفس المكان")
                .font(.caption2)
                .foregroundColor(.orange)
                .lineLimit(2)
        case .failed(let message):
            Text(task.canResume ? "فشل: \(message) — تقدر تحاول تستكمل" : "فشل: \(message)")
                .font(.caption2)
                .foregroundColor(.red)
                .lineLimit(2)
        }
    }

    private func fileRow(_ file: CompletedDownload) -> some View {
        HStack(spacing: 10) {
            Button {
                previewFile = file
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "doc.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundColor(SafariStyle.accent)
                        .frame(width: 30)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(file.name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(.primary)
                            .lineLimit(1)
                        Text(file.sizeText + (file.modified.map { " • " + Self.dateFormatter.string(from: $0) } ?? ""))
                            .font(.caption2)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Menu {
                Button {
                    shareItem = ShareItem(items: [file.url])
                } label: {
                    Label("مشاركة", systemImage: "square.and.arrow.up")
                }
                Button {
                    renameText = file.name
                    renameRequest = RenameRequest(kind: .completed(file.url), originalName: file.name)
                } label: {
                    Label("إعادة تسمية", systemImage: "pencil")
                }
                Button(role: .destructive) {
                    deleteTarget = file
                } label: {
                    Label("حذف", systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.footnote.weight(.bold))
                    .foregroundColor(.secondary)
                    .frame(width: 28, height: 32)
            }
        }
        .padding(.vertical, 3)
        .contextMenu {
            Button {
                shareItem = ShareItem(items: [file.url])
            } label: {
                Label("مشاركة", systemImage: "square.and.arrow.up")
            }
            Button {
                renameText = file.name
                renameRequest = RenameRequest(kind: .completed(file.url), originalName: file.name)
            } label: {
                Label("إعادة تسمية", systemImage: "pencil")
            }
            Button(role: .destructive) {
                deleteTarget = file
            } label: {
                Label("حذف", systemImage: "trash")
            }
        }
    }

    private func commitRename() {
        guard let request = renameRequest else { return }
        let newName = renameText
        renameRequest = nil
        let failedMessage = "تعذّرت إعادة التسمية — جرّب اسم تاني (الاسم مستخدم بالفعل؟)."
        switch request.kind {
        case .completed(let url):
            if manager.renameCompleted(url, to: newName) == nil {
                controller.showToast(failedMessage)
            }
        case .task(let id):
            if !manager.renameTask(id, to: newName) {
                controller.showToast(failedMessage)
            }
        }
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ar_EG")
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        return formatter
    }()
}

struct QuickLookSheet: UIViewControllerRepresentable {
    let url: URL

    func makeCoordinator() -> Coordinator {
        Coordinator(url: url)
    }

    func makeUIViewController(context: Context) -> QLPreviewController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: QLPreviewController, context: Context) {
        context.coordinator.url = url
        controller.reloadData()
    }

    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        var url: URL

        init(url: URL) {
            self.url = url
        }

        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }

        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
            url as NSURL
        }
    }
}
