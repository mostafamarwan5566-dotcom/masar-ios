import Combine
import Foundation
import WebKit

struct MasarDownload: Identifiable {
    enum State: Equatable {
        case downloading
        case paused
        case failed(String)
    }

    let id: UUID
    var filename: String
    var destination: URL?
    var sourceURL: URL?
    var state: State
    var progress: Double
    var bytesText: String?
    let createdAt: Date
    var canResume: Bool
}

struct CompletedDownload: Identifiable, Hashable {
    let url: URL
    var id: URL { url }
    var name: String { url.lastPathComponent }
    var sizeText: String {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
    }
    var modified: Date? {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
    }
}

@MainActor
final class DownloadManager: NSObject, ObservableObject {
    @Published private(set) var tasks: [MasarDownload] = []
    @Published private(set) var completedRevision = 0
    @Published private(set) var downloadsDirectory: URL

    var resumeWebViewProvider: (() -> WKWebView?)?
    var onEvent: (@MainActor (String) -> Void)?

    private struct PersistedTask: Codable {
        var id: UUID
        var filename: String
        var sourceURL: String?
        var createdAt: Date
        var hasResumeData: Bool
    }

    private let fm = FileManager.default
    private let supportDirectory: URL
    private let resumeDirectory: URL
    private var pausedFileURL: URL { supportDirectory.appendingPathComponent("paused-downloads.json") }
    private var activeDownloads: [UUID: WKDownload] = [:]
    private var taskIDs: [ObjectIdentifier: UUID] = [:]
    private var freshTaskIDs = Set<UUID>()
    private var progressTimer: Timer?
    private var didLoadPaused = false

    override init() {
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        downloadsDirectory = docs.appendingPathComponent("Downloads", isDirectory: true)
        supportDirectory = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Masar", isDirectory: true)
        resumeDirectory = supportDirectory.appendingPathComponent("Resume", isDirectory: true)
        super.init()
        try? fm.createDirectory(at: downloadsDirectory, withIntermediateDirectories: true)
        try? fm.createDirectory(at: resumeDirectory, withIntermediateDirectories: true)
        loadPausedTasksIfNeeded()
    }

    // MARK: - Files

    func completedFiles() -> [CompletedDownload] {
        let urls = (try? fm.contentsOfDirectory(
            at: downloadsDirectory,
            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        let busy = Set(tasks.compactMap { $0.destination?.standardizedFileURL })
        let files = urls.filter { url in
            let values = try? url.resourceValues(forKeys: [.isRegularFileKey])
            guard values?.isRegularFile == true else { return false }
            return !busy.contains(url.standardizedFileURL)
        }
        return files.map { CompletedDownload(url: $0) }.sorted { a, b in
            let da = a.modified ?? .distantPast
            let db = b.modified ?? .distantPast
            if da != db { return da > db }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }

    func fileSizeText(for url: URL) -> String {
        CompletedDownload(url: url).sizeText
    }

    func deleteCompleted(_ url: URL) {
        try? fm.removeItem(at: url)
        completedRevision += 1
    }

    func renameCompleted(_ url: URL, to rawName: String) -> URL? {
        var cleaned = Self.cleanedName(rawName)
        guard !cleaned.isEmpty else { return nil }
        let oldExt = url.pathExtension
        if !oldExt.isEmpty, (cleaned as NSString).pathExtension.isEmpty {
            cleaned += "." + oldExt
        }
        let destination = url.deletingLastPathComponent().appendingPathComponent(cleaned)
        if destination == url { return url }
        if fm.fileExists(atPath: destination.path) { return nil }
        do {
            try fm.moveItem(at: url, to: destination)
            completedRevision += 1
            return destination
        } catch {
            return nil
        }
    }

    // MARK: - Registering WebKit downloads

    func register(download: WKDownload, sourceURL: URL?) {
        download.delegate = self
        let id = UUID()
        let rawName = sourceURL?.lastPathComponent.removingPercentEncoding ?? ""
        let title = rawName.isEmpty ? "جاري تجهيز التنزيل…" : Self.sanitizedFilename(rawName)
        let task = MasarDownload(
            id: id,
            filename: title,
            destination: nil,
            sourceURL: sourceURL,
            state: .downloading,
            progress: 0,
            bytesText: nil,
            createdAt: Date(),
            canResume: false
        )
        tasks.insert(task, at: 0)
        activeDownloads[id] = download
        taskIDs[ObjectIdentifier(download)] = id
        freshTaskIDs.insert(id)
        startProgressTimerIfNeeded()
    }

    // MARK: - User actions

    func pause(_ id: UUID) {
        guard let download = activeDownloads[id],
              let index = tasks.firstIndex(where: { $0.id == id }) else { return }
        activeDownloads[id] = nil
        taskIDs = taskIDs.filter { $0.value != id }
        tasks[index].state = .paused
        download.cancel { [weak self] resumeData in
            guard let self = self else { return }
            if let data = resumeData {
                self.saveResumeData(data, id: id)
                if let i = self.tasks.firstIndex(where: { $0.id == id }) {
                    self.tasks[i].state = .paused
                    self.tasks[i].canResume = true
                }
            } else if let i = self.tasks.firstIndex(where: { $0.id == id }) {
                if self.tasks[i].sourceURL != nil {
                    self.tasks[i].state = .failed("السيرفر مش بيدعم استكمال التحميل — اضغط إعادة المحاولة")
                    self.tasks[i].canResume = true
                } else {
                    self.tasks[i].state = .failed("مش ممكن استكمال التحميل ده")
                    self.tasks[i].canResume = false
                }
            }
            self.savePausedTasks()
            self.stopProgressTimerIfIdle()
        }
        stopProgressTimerIfIdle()
    }

    func resume(_ id: UUID) {
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return }
        guard tasks[index].state != .downloading else { return }
        guard let webView = resumeWebViewProvider?() else {
            tasks[index].state = .failed("مفيش صفحة متاحة لاستكمال التحميل.")
            tasks[index].canResume = tasks[index].sourceURL != nil || hasResumeData(id: id)
            return
        }
        if let data = loadResumeData(id: id) {
            tasks[index].state = .downloading
            tasks[index].progress = 0
            tasks[index].bytesText = nil
            tasks[index].canResume = false
            freshTaskIDs.remove(id)
            webView.resumeDownload(fromResumeData: data) { [weak self] download in
                guard let self = self else { return }
                download.delegate = self
                self.activeDownloads[id] = download
                self.taskIDs[ObjectIdentifier(download)] = id
                self.startProgressTimerIfNeeded()
            }
            return
        }
        guard let sourceURL = tasks[index].sourceURL else {
            tasks[index].state = .failed("مفيش بيانات كفاية لاستكمال التحميل ده.")
            tasks[index].canResume = false
            return
        }
        tasks[index].state = .downloading
        tasks[index].progress = 0
        tasks[index].bytesText = nil
        tasks[index].canResume = false
        tasks[index].destination = nil
        freshTaskIDs.insert(id)
        webView.startDownload(using: URLRequest(url: sourceURL)) { [weak self] download in
            guard let self = self else { return }
            download.delegate = self
            self.activeDownloads[id] = download
            self.taskIDs[ObjectIdentifier(download)] = id
            self.startProgressTimerIfNeeded()
        }
    }

    func cancel(_ id: UUID) {
        if let download = activeDownloads[id] {
            activeDownloads[id] = nil
            taskIDs = taskIDs.filter { $0.value != id }
            download.cancel { _ in }
        }
        if let index = tasks.firstIndex(where: { $0.id == id }) {
            if let destination = tasks[index].destination, fm.fileExists(atPath: destination.path) {
                try? fm.removeItem(at: destination)
            }
            tasks.remove(at: index)
        }
        freshTaskIDs.remove(id)
        removeResumeData(id: id)
        savePausedTasks()
        stopProgressTimerIfIdle()
    }

    func renameTask(_ id: UUID, to rawName: String) -> Bool {
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return false }
        if tasks[index].state == .downloading { return false }
        let cleaned = Self.cleanedName(rawName)
        guard !cleaned.isEmpty else { return false }
        var finalName = cleaned
        let oldExt = (tasks[index].filename as NSString).pathExtension
        if !oldExt.isEmpty, (cleaned as NSString).pathExtension.isEmpty {
            finalName += "." + oldExt
        }
        if let destination = tasks[index].destination {
            let newDestination = downloadsDirectory.appendingPathComponent(finalName)
            if newDestination == destination {
                tasks[index].filename = finalName
                savePausedTasks()
                return true
            }
            if fm.fileExists(atPath: newDestination.path) { return false }
            if fm.fileExists(atPath: destination.path) {
                do {
                    try fm.moveItem(at: destination, to: newDestination)
                } catch {
                    return false
                }
            }
            tasks[index].destination = newDestination
        }
        tasks[index].filename = finalName
        savePausedTasks()
        return true
    }

    // MARK: - Progress

    private func startProgressTimerIfNeeded() {
        guard progressTimer == nil else { return }
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.tickProgress()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        progressTimer = timer
    }

    private func tickProgress() {
        var anyActive = false
        for (id, download) in activeDownloads {
            anyActive = true
            guard let index = tasks.firstIndex(where: { $0.id == id }) else { continue }
            let progress = download.progress
            let fraction = progress.fractionCompleted
            if fraction.isFinite, fraction >= 0 {
                tasks[index].progress = min(max(fraction, 0), 1)
            }
            let completed = progress.completedUnitCount
            let total = progress.totalUnitCount
            if completed > 0, total > 0 {
                let done = ByteCountFormatter.string(fromByteCount: completed, countStyle: .file)
                let all = ByteCountFormatter.string(fromByteCount: total, countStyle: .file)
                tasks[index].bytesText = "\(done) من \(all)"
            } else if completed > 0 {
                tasks[index].bytesText = ByteCountFormatter.string(fromByteCount: completed, countStyle: .file)
            }
        }
        if !anyActive {
            stopProgressTimerIfIdle()
        }
    }

    private func stopProgressTimerIfIdle() {
        if activeDownloads.isEmpty {
            progressTimer?.invalidate()
            progressTimer = nil
        }
    }

    // MARK: - Persistence of paused/failed tasks

    private func resumeFileURL(id: UUID) -> URL {
        resumeDirectory.appendingPathComponent("\(id.uuidString).resume")
    }

    private func hasResumeData(id: UUID) -> Bool {
        fm.fileExists(atPath: resumeFileURL(id: id).path)
    }

    private func saveResumeData(_ data: Data, id: UUID) {
        try? fm.createDirectory(at: resumeDirectory, withIntermediateDirectories: true)
        try? data.write(to: resumeFileURL(id: id), options: .atomic)
    }

    private func loadResumeData(id: UUID) -> Data? {
        try? Data(contentsOf: resumeFileURL(id: id))
    }

    private func removeResumeData(id: UUID) {
        try? fm.removeItem(at: resumeFileURL(id: id))
    }

    private func savePausedTasks() {
        let persisted: [PersistedTask] = tasks.compactMap { task in
            guard task.state != .downloading else { return nil }
            return PersistedTask(
                id: task.id,
                filename: task.destination?.lastPathComponent ?? task.filename,
                sourceURL: task.sourceURL?.absoluteString,
                createdAt: task.createdAt,
                hasResumeData: hasResumeData(id: task.id)
            )
        }
        if let data = try? JSONEncoder().encode(persisted) {
            try? data.write(to: pausedFileURL, options: .atomic)
        }
    }

    private func loadPausedTasksIfNeeded() {
        guard !didLoadPaused else { return }
        didLoadPaused = true
        guard let data = try? Data(contentsOf: pausedFileURL),
              let persisted = try? JSONDecoder().decode([PersistedTask].self, from: data) else {
            return
        }
        var loaded: [MasarDownload] = []
        for item in persisted {
            let destination = downloadsDirectory.appendingPathComponent(item.filename)
            let resumeExists = hasResumeData(id: item.id)
            let sourceURL = item.sourceURL.flatMap { URL(string: $0) }
            guard resumeExists || sourceURL != nil else {
                removeResumeData(id: item.id)
                continue
            }
            let state: MasarDownload.State = resumeExists ? .paused : .failed("توقف التحميل")
            loaded.append(MasarDownload(
                id: item.id,
                filename: item.filename,
                destination: destination,
                sourceURL: sourceURL,
                state: state,
                progress: 0,
                bytesText: nil,
                createdAt: item.createdAt,
                canResume: true
            ))
        }
        tasks = loaded.sorted { $0.createdAt > $1.createdAt }
    }

    // MARK: - Naming helpers

    nonisolated static func sanitizedFilename(_ raw: String) -> String {
        var name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for bad in ["/", "\\", ":", "\0"] {
            name = name.replacingOccurrences(of: bad, with: "_")
        }
        while name.hasPrefix(".") { name.removeFirst() }
        if name.isEmpty { name = "download-\(Int(Date().timeIntervalSince1970)).bin" }
        return String(name.prefix(150))
    }

    nonisolated static func cleanedName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if trimmed.contains("/") || trimmed.contains("\\") || trimmed.contains(":") || trimmed == "." || trimmed == ".." {
            return ""
        }
        return String(trimmed.prefix(150))
    }

    nonisolated static func uniqueURL(in directory: URL, name: String) -> URL {
        let fm = FileManager.default
        let ns = name as NSString
        let base = ns.deletingPathExtension
        let ext = ns.pathExtension
        var candidate = directory.appendingPathComponent(name)
        var index = 1
        while fm.fileExists(atPath: candidate.path) {
            let next = ext.isEmpty ? "\(base) (\(index))" : "\(base) (\(index)).\(ext)"
            candidate = directory.appendingPathComponent(next)
            index += 1
        }
        return candidate
    }
}

// MARK: - WKDownloadDelegate

extension DownloadManager: WKDownloadDelegate {
    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String, completionHandler: @escaping (URL?) -> Void) {
        guard let id = taskIDs[ObjectIdentifier(download)],
              let index = tasks.firstIndex(where: { $0.id == id }) else {
            completionHandler(nil)
            return
        }
        if let existing = tasks[index].destination, !freshTaskIDs.contains(id) {
            completionHandler(existing)
            return
        }
        let fallback = response.suggestedFilename ?? "download-\(Int(Date().timeIntervalSince1970)).bin"
        let raw = suggestedFilename.isEmpty ? fallback : suggestedFilename
        let safe = Self.sanitizedFilename(raw)
        let destination = Self.uniqueURL(in: downloadsDirectory, name: safe)
        tasks[index].destination = destination
        tasks[index].filename = destination.lastPathComponent
        tasks[index].bytesText = nil
        freshTaskIDs.remove(id)
        completionHandler(destination)
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let id = taskIDs.removeValue(forKey: ObjectIdentifier(download)) else { return }
        activeDownloads[id] = nil
        freshTaskIDs.remove(id)
        let filename = tasks.first(where: { $0.id == id })?.filename
            ?? download.originalRequest?.url?.lastPathComponent
            ?? "الملف"
        tasks.removeAll { $0.id == id }
        removeResumeData(id: id)
        savePausedTasks()
        completedRevision += 1
        onEvent?("تم تنزيل \(filename) — موجود في «التنزيلات»")
        stopProgressTimerIfIdle()
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        guard let id = taskIDs.removeValue(forKey: ObjectIdentifier(download)) else { return }
        activeDownloads[id] = nil
        freshTaskIDs.remove(id)
        guard let index = tasks.firstIndex(where: { $0.id == id }) else {
            stopProgressTimerIfIdle()
            return
        }
        let message = error.localizedDescription
        var canResume = false
        if let data = resumeData {
            saveResumeData(data, id: id)
            canResume = true
        } else if tasks[index].sourceURL != nil {
            canResume = true
        }
        tasks[index].state = .failed(message)
        tasks[index].canResume = canResume
        tasks[index].bytesText = nil
        savePausedTasks()
        onEvent?("فشل تنزيل \(tasks[index].filename): \(message)")
        stopProgressTimerIfIdle()
    }
}
