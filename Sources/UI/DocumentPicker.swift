import UIKit
import UniformTypeIdentifiers

/// UIKit-backed document picker for extension import. File mode only accepts
/// regular files (UTType.data) so ZIP archives stay selectable in Files;
/// folder mode only accepts folders.
final class DocumentPicker: NSObject, UIDocumentPickerDelegate {
    enum Mode {
        case files
        case folder
    }

    private var completion: (([URL]) -> Void)?

    private static var activePicker: DocumentPicker?

    static func present(mode: Mode, allowsMultiple: Bool, completion: @escaping ([URL]) -> Void) {
        guard let top = topViewController() else { return }
        let picker: UIDocumentPickerViewController
        switch mode {
        case .files:
            picker = UIDocumentPickerViewController(forOpeningContentTypes: [UTType.data], asCopy: true)
        case .folder:
            picker = UIDocumentPickerViewController(forOpeningContentTypes: [UTType.folder], asCopy: false)
        }
        picker.allowsMultipleSelection = allowsMultiple
        picker.shouldShowFileExtensions = true
        let delegate = DocumentPicker()
        delegate.completion = completion
        picker.delegate = delegate
        activePicker = delegate
        top.present(picker, animated: true)
    }

    static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let windows = scenes.flatMap { $0.windows }
        let window = windows.first(where: { $0.isKeyWindow }) ?? windows.first
        var controller = window?.rootViewController
        while let presented = controller?.presentedViewController {
            controller = presented
        }
        return controller
    }

    private func cleanup() {
        completion = nil
        if DocumentPicker.activePicker === self {
            DocumentPicker.activePicker = nil
        }
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        let handler = completion
        cleanup()
        // Let the picker finish dismissing before presenting alerts/import UI.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            handler?(urls)
        }
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        cleanup()
    }
}
