import Foundation
import Observation

/// Manages offline podcast audio downloads stored in `Application Support/PodLocal/Downloads/`.
/// Performs network streaming & disk writes off the main actor (`Task.detached`) and marks
/// downloads `isExcludedFromBackup = true` per App Store Guideline 2.23.
@Observable
@MainActor
final class EpisodeDownloadManager {
    static let shared = EpisodeDownloadManager()

    var downloadedEpisodeIDs: Set<String> = []
    var fileSizesBySafeID: [String: Int64] = [:]
    var activeProgress: [String: Double] = [:] // 0.0 ... 1.0
    var downloadErrors: [String: String] = [:]
    var totalDownloadedBytes: Int64 = 0

    private let fm = FileManager.default
    private var activeTasks: [String: Task<Void, Never>] = [:]

    private var downloadsDir: URL {
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fm.temporaryDirectory
        var dir = base
            .appendingPathComponent("PodLocal", isDirectory: true)
            .appendingPathComponent("Downloads", isDirectory: true)
        if !fm.fileExists(atPath: dir.path) {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? dir.setResourceValues(values)
        return dir
    }

    init() {
        refreshIndex()
    }

    func state(for episodeID: String) -> DownloadState {
        let safeID = Self.sanitizeFilename(episodeID)
        if let progress = activeProgress[safeID] {
            return .downloading(progress: progress)
        }
        if downloadedEpisodeIDs.contains(safeID) {
            return .downloaded(fileSizeBytes: fileSizesBySafeID[safeID] ?? 0)
        }
        if let err = downloadErrors[safeID] {
            return .failed(err)
        }
        return .notDownloaded
    }

    func isDownloaded(_ episodeID: String) -> Bool {
        downloadedEpisodeIDs.contains(Self.sanitizeFilename(episodeID))
    }

    func isDownloading(_ episodeID: String) -> Bool {
        activeProgress[Self.sanitizeFilename(episodeID)] != nil
    }

    func progress(for episodeID: String) -> Double? {
        activeProgress[Self.sanitizeFilename(episodeID)]
    }

    func localFileURL(for episodeID: String) -> URL? {
        let prefix = Self.sanitizeFilename(episodeID)
        guard let urls = try? fm.contentsOfDirectory(at: downloadsDir, includingPropertiesForKeys: nil) else {
            return nil
        }
        return urls.first { !$0.lastPathComponent.hasPrefix(".") && $0.deletingPathExtension().lastPathComponent == prefix }
    }

    var downloadedCount: Int {
        downloadedEpisodeIDs.count
    }

    var formattedStorageSize: String {
        ByteCountFormatter.string(fromByteCount: totalDownloadedBytes, countStyle: .file)
    }

    func refreshIndex() {
        guard let urls = try? fm.contentsOfDirectory(at: downloadsDir, includingPropertiesForKeys: [.fileSizeKey]) else {
            downloadedEpisodeIDs = []
            fileSizesBySafeID = [:]
            totalDownloadedBytes = 0
            return
        }
        var ids = Set<String>()
        var sizes: [String: Int64] = [:]
        var bytes: Int64 = 0
        for url in urls where !url.lastPathComponent.hasPrefix(".") {
            let key = url.deletingPathExtension().lastPathComponent
            ids.insert(key)
            let size = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            sizes[key] = size
            bytes += size
        }
        downloadedEpisodeIDs = ids
        fileSizesBySafeID = sizes
        totalDownloadedBytes = bytes
    }

    func download(episodeID: String, from remoteURL: URL, authHeaders: [String: String] = [:]) {
        let safeID = Self.sanitizeFilename(episodeID)
        if localFileURL(for: episodeID) != nil {
            refreshIndex()
            return
        }
        guard activeTasks[safeID] == nil else { return }

        downloadErrors.removeValue(forKey: safeID)
        activeProgress[safeID] = 0.02

        let dir = downloadsDir
        let destExt = Self.inferredExtension(from: remoteURL)
        let destURL = dir.appendingPathComponent("\(safeID).\(destExt)")
        let tempURL = dir.appendingPathComponent(".\(safeID).part")

        let task = Task.detached(priority: .utility) { [weak self] in
            let fileManager = FileManager.default
            do {
                var request = URLRequest(url: remoteURL, timeoutInterval: 240)
                request.setValue("PodLocal-iOS/1.2", forHTTPHeaderField: "User-Agent")
                for (k, v) in authHeaders {
                    request.setValue(v, forHTTPHeaderField: k)
                }

                let (asyncBytes, response) = try await URLSession.shared.bytes(for: request)
                if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                    await MainActor.run { [weak self] in
                        self?.downloadErrors[safeID] = "Download failed (HTTP \(http.statusCode))"
                        self?.activeProgress.removeValue(forKey: safeID)
                        self?.activeTasks.removeValue(forKey: safeID)
                    }
                    return
                }

                let expectedBytes = response.expectedContentLength
                if fileManager.fileExists(atPath: tempURL.path) {
                    try? fileManager.removeItem(at: tempURL)
                }
                fileManager.createFile(atPath: tempURL.path, contents: nil)
                let handle = try FileHandle(forWritingTo: tempURL)

                var buffer = Data()
                buffer.reserveCapacity(65_536)
                var received: Int64 = 0
                var lastReportedProgress: Double = 0.02

                do {
                    for try await byte in asyncBytes {
                        try Task.checkCancellation()
                        buffer.append(byte)
                        if buffer.count >= 65_536 {
                            try handle.write(contentsOf: buffer)
                            received += Int64(buffer.count)
                            buffer.removeAll(keepingCapacity: true)
                            if expectedBytes > 0 {
                                let frac = min(0.99, Double(received) / Double(expectedBytes))
                                if frac - lastReportedProgress >= 0.03 {
                                    lastReportedProgress = frac
                                    await MainActor.run { [weak self] in
                                        self?.activeProgress[safeID] = frac
                                    }
                                }
                            }
                        }
                    }
                    if !buffer.isEmpty {
                        try handle.write(contentsOf: buffer)
                        received += Int64(buffer.count)
                    }
                    try handle.close()
                } catch {
                    try? handle.close()
                    try? fileManager.removeItem(at: tempURL)
                    throw error
                }

                if fileManager.fileExists(atPath: destURL.path) {
                    try? fileManager.removeItem(at: destURL)
                }
                try fileManager.moveItem(at: tempURL, to: destURL)
                var excluded = URLResourceValues()
                excluded.isExcludedFromBackup = true
                var mutableDest = destURL
                try? mutableDest.setResourceValues(excluded)

                await MainActor.run { [weak self] in
                    self?.activeProgress.removeValue(forKey: safeID)
                    self?.activeTasks.removeValue(forKey: safeID)
                    self?.refreshIndex()
                }
            } catch is CancellationError {
                try? fileManager.removeItem(at: tempURL)
                await MainActor.run { [weak self] in
                    self?.activeProgress.removeValue(forKey: safeID)
                    self?.activeTasks.removeValue(forKey: safeID)
                }
            } catch {
                try? fileManager.removeItem(at: tempURL)
                let message = error.localizedDescription
                await MainActor.run { [weak self] in
                    self?.downloadErrors[safeID] = message
                    self?.activeProgress.removeValue(forKey: safeID)
                    self?.activeTasks.removeValue(forKey: safeID)
                    self?.refreshIndex()
                }
            }
        }
        activeTasks[safeID] = task
    }

    func cancelDownload(for episodeID: String) {
        let safeID = Self.sanitizeFilename(episodeID)
        activeTasks[safeID]?.cancel()
        activeTasks.removeValue(forKey: safeID)
        activeProgress.removeValue(forKey: safeID)
    }

    func deleteDownload(for episodeID: String) {
        cancelDownload(for: episodeID)
        if let url = localFileURL(for: episodeID) {
            try? fm.removeItem(at: url)
        }
        downloadErrors.removeValue(forKey: Self.sanitizeFilename(episodeID))
        refreshIndex()
    }

    func clearAllDownloads() {
        for (_, task) in activeTasks {
            task.cancel()
        }
        activeTasks.removeAll()
        activeProgress.removeAll()
        downloadErrors.removeAll()
        if let urls = try? fm.contentsOfDirectory(at: downloadsDir, includingPropertiesForKeys: nil) {
            for url in urls {
                try? fm.removeItem(at: url)
            }
        }
        refreshIndex()
    }

    static func inferredExtension(from url: URL) -> String {
        let ext = url.pathExtension.lowercased()
        let allowed = Set(["mp3", "m4a", "aac", "wav", "ogg", "opus", "mp4"])
        return allowed.contains(ext) ? ext : "mp3"
    }

    static func sanitizeFilename(_ raw: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let cleaned = raw.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }
        let str = String(cleaned)
        return str.isEmpty ? "episode" : String(str.prefix(80))
    }
}
