import Foundation
import Combine
import CoreText
import CryptoKit
import AppBundle
import ZipArchive
import RGSimpleSettings

private struct RGCloudFont: Decodable {
    let file: String
    let source: URL
    let sha256: String
    let bytes: Int
    let archive_member: String?
    let archive_sha256: String?
}
public struct RGDownloadableFontFamily: Decodable, Identifiable {
    public let id: String
    public let title: String
    public let group: String
    public let regular: String
    public let italic: String?
    public let selectionId: String
}
private struct RGCloudCatalog: Decodable {
    let files: [RGCloudFont]
    let families: [RGDownloadableFontFamily]?
}

public struct RGImportedFont: Codable, Identifiable {
    public let id: String
    public var title: String
    public let latin: Bool
    public let chinese: Bool
}

public enum RGFontStoreError: Error {
    case unavailable, invalidFont, tooLarge, integrity
}

/// All font downloads are explicit. Complete families are published atomically; partial downloads
/// are never registered. Imported files are copied out of the document provider's security scope.
@MainActor public final class RGFontStore: ObservableObject {
    public static let shared = RGFontStore()
    nonisolated public static let didRemoveFontsNotification = Notification.Name("Reza.RGFontStore.didRemoveFonts")
    @Published public private(set) var imported: [RGImportedFont] = []
    @Published public private(set) var downloading: String?
    @Published public private(set) var progress: Double = 0
    @Published public private(set) var revision = 0
    @Published public private(set) var downloadedPrefixes: Set<String> = []
    @Published public private(set) var downloadedStorageBytes: Int64 = 0
    @Published public private(set) var importedStorageBytes: Int64 = 0
    private var operation: Task<Void, Never>?
    private var progressObservation: NSKeyValueObservation?
    private var activeTask: URLSessionDownloadTask?
    private var operationId = UUID()

    nonisolated private static var root: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("RegramFonts", isDirectory: true)
    }
    nonisolated private static let catalog: [RGCloudFont] = loadedCatalog?.files ?? []
    nonisolated public static let additionalFamilies: [RGDownloadableFontFamily] = loadedCatalog?.families ?? []
    nonisolated private static let loadedCatalog: RGCloudCatalog? = {
        guard let url = getAppBundle().url(forResource: "RGFontCatalog", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(RGCloudCatalog.self, from: data)
    }()
    nonisolated private static let catalogByPrefix: [String: [RGCloudFont]] = {
        Dictionary(grouping: catalog) { String($0.file.prefix { $0 != "-" }) }
    }()
    nonisolated private static let catalogByFilename: [String: RGCloudFont] = {
        Dictionary(catalog.map { ($0.file, $0) }, uniquingKeysWith: { first, _ in first })
    }()
    nonisolated private static func entries(prefix: String) -> [RGCloudFont] {
        return self.catalogByPrefix[prefix] ?? []
    }
    nonisolated public static func cachedURL(filename: String) -> URL? {
        guard let entry = self.catalogByFilename[filename] else { return nil }
        let prefix = String(filename.prefix { $0 != "-" })
        let url = self.root.appendingPathComponent("Cloud/\(prefix)/\(entry.file)")
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size == entry.bytes else { return nil }
        return url
    }
    nonisolated public static func importedURL(id: String, italic: Bool = false) -> URL? {
        guard let selection = RGFontSelection(id: id) else { return nil }
        if let family = self.additionalFamilies.first(where: { $0.selectionId == id }),
           let url = self.cachedURL(filename: italic ? (family.italic ?? family.regular) : family.regular) { return url }
        let url = self.root.appendingPathComponent("Imported/\(selection.fileId).font")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }
    public func isDownloaded(prefix: String?) -> Bool {
        guard let prefix else { return true }
        return self.downloadedPrefixes.contains(prefix)
    }
    private func refreshCachedStorage() {
        var prefixes: Set<String> = []
        for (prefix, entries) in Self.catalogByPrefix where !entries.isEmpty {
            if entries.allSatisfy({ Self.cachedURL(filename: $0.file) != nil }) {
                prefixes.insert(prefix)
            }
        }
        self.downloadedPrefixes = prefixes
        self.downloadedStorageBytes = Self.computeStorageBytes(downloads: true)
        self.importedStorageBytes = Self.computeStorageBytes(downloads: false)
    }
    private init() {
        if let data = try? Data(contentsOf: Self.root.appendingPathComponent("imported.json")),
           let values = try? JSONDecoder().decode([RGImportedFont].self, from: data) {
            self.imported = values.filter { Self.importedURL(id: $0.id) != nil }
        }
        self.refreshCachedStorage()
    }
    public func cancel() {
        self.operationId = UUID()
        self.operation?.cancel()
        self.activeTask?.cancel()
        self.activeTask = nil
        self.progressObservation = nil
        self.downloading = nil
    }
    private func publishRevision() {
        self.refreshCachedStorage()
        self.revision += 1
        RGSimpleSettings.shared.fontAssetsRevision += 1
    }
    private func fetch(url: URL, base: Double, portion: Double) async throws -> URL {
        let id = self.operationId
        return try await withCheckedThrowingContinuation { continuation in
                let task = URLSession.shared.downloadTask(with: url) { temporary, response, error in
                    do {
                        if let error { throw error }
                        guard let response = response as? HTTPURLResponse, response.statusCode == 200, let temporary else { throw RGFontStoreError.unavailable }
                        let destination = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                        try FileManager.default.moveItem(at: temporary, to: destination)
                        continuation.resume(returning: destination)
                    } catch { continuation.resume(throwing: error) }
                }
                self.activeTask = task
                self.progressObservation = task.progress.observe(\.fractionCompleted, options: [.new]) { [weak self] value, _ in
                    let progress = value.fractionCompleted
                    Task { @MainActor [weak self] in
                        guard let self, self.operationId == id else { return }
                        self.progress = base + portion * progress
                    }
                }
                task.resume()
        }
    }
    public func download(prefix: String, completion: @escaping (Result<Void, Error>) -> Void) {
        guard self.downloading == nil else { return }
        let files = Self.entries(prefix: prefix)
        guard !files.isEmpty else { completion(.failure(RGFontStoreError.unavailable)); return }
        let id = UUID()
        self.operationId = id
        self.downloading = prefix
        self.progress = 0
        self.operation = Task { [weak self] in
            guard let self else { return }
            let stage = FileManager.default.temporaryDirectory.appendingPathComponent("RezaFonts-\(id.uuidString)")
            var archives: [URL: URL] = [:]
            defer {
                try? FileManager.default.removeItem(at: stage)
                for url in archives.values { try? FileManager.default.removeItem(at: url) }
                if self.operationId == id {
                    self.downloading = nil
                    self.activeTask = nil
                    self.progressObservation = nil
                    self.operation = nil
                }
            }
            do {
                try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: true)
                for (index, file) in files.enumerated() {
                    try Task.checkCancellation()
                    let base = Double(index) / Double(files.count)
                    let portion = 1.0 / Double(files.count)
                    let temporary: URL
                    if let cached = archives[file.source] { temporary = cached }
                    else {
                        temporary = try await self.fetch(url: file.source, base: base, portion: portion)
                        archives[file.source] = temporary
                    }
                    try Task.checkCancellation()
                    try await Task.detached {
                        let values = try temporary.resourceValues(forKeys: [.fileSizeKey])
                        guard (values.fileSize ?? Int.max) <= 100 * 1024 * 1024 else { throw RGFontStoreError.tooLarge }
                        let destination = stage.appendingPathComponent(file.file)
                        if let member = file.archive_member, let hash = file.archive_sha256 {
                            let archive = try Data(contentsOf: temporary, options: .mappedIfSafe)
                            guard Self.hash(archive) == hash else { throw RGFontStoreError.integrity }
                            guard SSZipArchive.extractFileFromArchive(atPath: temporary.path, filePath: member, toPath: destination.path) else { throw RGFontStoreError.integrity }
                        } else { try FileManager.default.copyItem(at: temporary, to: destination) }
                        let data = try Data(contentsOf: destination, options: .mappedIfSafe)
                        guard data.count == file.bytes, Self.hash(data) == file.sha256,
                              let descriptors = CTFontManagerCreateFontDescriptorsFromURL(destination as CFURL) as? [CTFontDescriptor], !descriptors.isEmpty else { throw RGFontStoreError.integrity }
                    }.value
                    self.progress = Double(index + 1) / Double(files.count)
                }
                try Task.checkCancellation()
                let cloud = Self.root.appendingPathComponent("Cloud", isDirectory: true)
                try FileManager.default.createDirectory(at: cloud, withIntermediateDirectories: true)
                var excluded = cloud
                var values = URLResourceValues(); values.isExcludedFromBackup = true
                try excluded.setResourceValues(values)
                let destination = cloud.appendingPathComponent(prefix, isDirectory: true)
                if !self.isDownloaded(prefix: prefix) {
                    if FileManager.default.fileExists(atPath: destination.path) { try FileManager.default.removeItem(at: destination) }
                    try FileManager.default.moveItem(at: stage, to: destination)
                }
                self.publishRevision()
                completion(.success(()))
            } catch {
                if self.operationId == id { completion(.failure(error)) }
            }
        }
    }
    nonisolated private static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
    public func importFont(url: URL, completion: @escaping (Result<RGImportedFont, Error>) -> Void) {
        self.importFonts(url: url) { result in completion(result.map { $0[0] }) }
    }

    public func importFonts(url: URL, completion: @escaping (Result<[RGImportedFont], Error>) -> Void) {
        Task {
            do {
                let imported = try await Task.detached { () -> [RGImportedFont] in
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    let values = try url.resourceValues(forKeys: [.fileSizeKey])
                    if let size = values.fileSize, size > 64 * 1024 * 1024 { throw RGFontStoreError.tooLarge }
                    let data = try Data(contentsOf: url, options: .mappedIfSafe)
                    guard !data.isEmpty, data.count <= 64 * 1024 * 1024 else { throw RGFontStoreError.tooLarge }
                    guard let descriptors = CTFontManagerCreateFontDescriptorsFromData(data as CFData) as? [CTFontDescriptor], !descriptors.isEmpty else { throw RGFontStoreError.invalidFont }
                    let id = Self.hash(data)
                    let fonts: [RGImportedFont] = descriptors.enumerated().compactMap { index, descriptor in
                        let font = CTFontCreateWithFontDescriptor(descriptor, 17, nil)
                        let charset = CTFontCopyCharacterSet(font) as CharacterSet
                        let latin = charset.contains("A".unicodeScalars.first!) && charset.contains("a".unicodeScalars.first!)
                        let chinese = charset.contains("中".unicodeScalars.first!)
                        guard latin || chinese else { return nil }
                        let title = (CTFontDescriptorCopyAttribute(descriptor, kCTFontDisplayNameAttribute) as? String) ?? url.deletingPathExtension().lastPathComponent
                        return RGImportedFont(id: RGFontSelection.id(fileId: id, faceIndex: index), title: title, latin: latin, chinese: chinese)
                    }
                    guard !fonts.isEmpty else { throw RGFontStoreError.invalidFont }
                    let directory = Self.root.appendingPathComponent("Imported", isDirectory: true)
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    let destination = directory.appendingPathComponent("\(id).font")
                    if !FileManager.default.fileExists(atPath: destination.path) { try data.write(to: destination, options: .atomic) }
                    return fonts
                }.value
                let additions = imported.filter { font in !self.imported.contains(where: { $0.id == font.id }) }
                if !additions.isEmpty {
                    let updated = self.imported + additions
                    try JSONEncoder().encode(updated).write(to: Self.root.appendingPathComponent("imported.json"), options: .atomic)
                    self.imported = updated
                }
                self.publishRevision()
                completion(.success(imported))
            } catch { completion(.failure(error)) }
        }
    }

    public func rename(id: String, title: String) throws {
        let title = String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
        guard !title.isEmpty, let index = self.imported.firstIndex(where: { $0.id == id }) else { return }
        var updated = self.imported
        updated[index].title = title
        try JSONEncoder().encode(updated).write(to: Self.root.appendingPathComponent("imported.json"), options: .atomic)
        self.imported = updated
    }

    public func remove(id: String) throws {
        guard let selection = RGFontSelection(id: id), self.imported.contains(where: { $0.id == id }) else { return }
        let updated = self.imported.filter { $0.id != id }
        let indexURL = Self.root.appendingPathComponent("imported.json")
        try JSONEncoder().encode(updated).write(to: indexURL, options: .atomic)
        var removedURLs: [URL] = []
        do {
            if !updated.contains(where: { RGFontSelection(id: $0.id)?.fileId == selection.fileId }), let url = Self.importedURL(id: id) {
                try FileManager.default.removeItem(at: url)
                removedURLs.append(url)
            }
        } catch {
            try? JSONEncoder().encode(self.imported).write(to: indexURL, options: .atomic)
            throw error
        }
        self.imported = updated
        if RGSimpleSettings.shared.fontImportedLatin == id {
            RGSimpleSettings.shared.fontImportedLatin = ""
            RGSimpleSettings.shared.fontFamily = RGFontFamily.system.rawValue
        }
        if RGSimpleSettings.shared.fontImportedChinese == id {
            RGSimpleSettings.shared.fontImportedChinese = ""
            RGSimpleSettings.shared.fontChineseFamily = RGChineseFontFamily.system.rawValue
        }
        NotificationCenter.default.post(name: Self.didRemoveFontsNotification, object: nil, userInfo: ["urls": removedURLs])
        self.publishRevision()
    }

    public func storageBytes(downloads: Bool) -> Int64 {
        return downloads ? self.downloadedStorageBytes : self.importedStorageBytes
    }

    nonisolated private static func computeStorageBytes(downloads: Bool) -> Int64 {
        let directory = Self.root.appendingPathComponent(downloads ? "Cloud" : "Imported")
        guard let files = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey]) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in files {
            if let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]), values.isRegularFile == true { total += Int64(values.fileSize ?? 0) }
        }
        return total
    }

    public func clearDownloads() throws {
        self.cancel()
        let directory = Self.root.appendingPathComponent("Cloud")
        var removedURLs: [URL] = []
        if let files = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.isRegularFileKey]) {
            for case let url as URL in files {
                if (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                    removedURLs.append(url)
                }
            }
        }
        if FileManager.default.fileExists(atPath: directory.path) { try FileManager.default.removeItem(at: directory) }
        RGSimpleSettings.shared.fontFamily = RGFontFamily.system.rawValue
        RGSimpleSettings.shared.fontChineseFamily = RGChineseFontFamily.system.rawValue
        if Self.additionalFamilies.contains(where: { $0.selectionId == RGSimpleSettings.shared.fontImportedLatin }) { RGSimpleSettings.shared.fontImportedLatin = "" }
        if Self.additionalFamilies.contains(where: { $0.selectionId == RGSimpleSettings.shared.fontImportedChinese }) { RGSimpleSettings.shared.fontImportedChinese = "" }
        NotificationCenter.default.post(name: Self.didRemoveFontsNotification, object: nil, userInfo: ["urls": removedURLs])
        self.publishRevision()
    }
}
