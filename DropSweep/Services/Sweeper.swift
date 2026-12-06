//
//  Sweeper.swift
//  DropSweep
//
//  Created by Timo Köthe on 30.05.26.
//

import Foundation

nonisolated protocol DownloadsSweeping: Sendable {
    func scanDownloadsFolder() async -> DownloadsScanResult
    func deleteItemsInDownloads(_ items: [DownloadsItem]) async -> (deleted: Int, failures: [(url: URL, error: Error)])
}

actor Sweeper: DownloadsSweeping {
    private let fileManager: FileManager
    private let downloadsURL: URL
    private let trashItem: @Sendable (URL) throws -> Void
    private let readResourceValues: @Sendable (URL, Set<URLResourceKey>) throws -> URLResourceValues
    private var sizeCache: [URL: CachedSize] = [:]

    init() {
        self.init(downloadsURL: FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first!) { url in
            try FileManager.default.trashItem(at: url, resultingItemURL: nil)
        }
    }

    // Require an explicit trash operation when supplying a directory so tests
    // cannot accidentally use the real macOS Trash.
    init(
        downloadsURL: URL,
        readResourceValues: @escaping @Sendable (URL, Set<URLResourceKey>) throws -> URLResourceValues = {
            try $0.resourceValues(forKeys: $1)
        },
        trashItem: @escaping @Sendable (URL) throws -> Void
    ) {
        self.fileManager = .default
        self.downloadsURL = downloadsURL
        self.readResourceValues = readResourceValues
        self.trashItem = trashItem
    }

    func scanDownloadsFolder() -> DownloadsScanResult {
        let identity: (device: UInt64, inode: UInt64)
        let items: [URL]
        do {
            identity = try directoryIdentity(at: downloadsURL)
            items = try fileManager.contentsOfDirectory(
                at: downloadsURL,
                includingPropertiesForKeys: Self.resourceKeys,
                // Only hidden items at the Downloads root are excluded. Hidden
                // contents of a visible folder move to the Trash with that folder.
                options: [.skipsHiddenFiles]
            )
        } catch {
            print("Failed to read Downloads folder:", error)
            return DownloadsScanResult(scanErrorMessage: "Could not read Downloads folder.")
        }

        do {
            let result = try scanItems(items)
            guard try directoryIdentity(at: downloadsURL) == identity else {
                sizeCache.removeAll()
                return DownloadsScanResult(scanErrorMessage: "The Downloads folder changed during the scan. Try again.")
            }
            return result
        } catch {
            // Never present partial counts or sizes as a complete cleanup snapshot.
            sizeCache.removeAll()
            return DownloadsScanResult(
                scanErrorMessage: "Could not read all Downloads items. Check access permissions and try again."
            )
        }
    }

    private func directoryIdentity(at url: URL) throws -> (device: UInt64, inode: UInt64) {
        let path = url.resolvingSymlinksInPath().path
        let attributes = try fileManager.attributesOfItem(atPath: path)
        guard attributes[.type] as? FileAttributeType == .typeDirectory,
              let device = attributes[.systemNumber] as? NSNumber,
              let inode = attributes[.systemFileNumber] as? NSNumber else {
            throw CocoaError(.fileReadUnknown)
        }
        return (device.uint64Value, inode.uint64Value)
    }

    private func scanItems(_ items: [URL]) throws -> DownloadsScanResult {
        var result = DownloadsScanResult()
        var visitedCacheURLs = Set<URL>()

        for item in items {
            guard !Task.isCancelled else {
                return result
            }

            // Check before classifying directories: Safari downloads can be bundles.
            guard !Self.incompleteDownloadExtensions.contains(item.pathExtension.lowercased()) else {
                continue
            }

            do {
                try scanItem(item, result: &result, visitedCacheURLs: &visitedCacheURLs)
            } catch where Self.isMissingItem(error) {
                // The entry may have moved since Downloads was listed.
            }
        }

        sizeCache = sizeCache.filter { visitedCacheURLs.contains($0.key) }
        return result
    }

    private func scanItem(
        _ url: URL,
        result: inout DownloadsScanResult,
        visitedCacheURLs: inout Set<URL>
    ) throws {
        let values = try readResourceValues(url, [.isDirectoryKey, .isRegularFileKey, .fileResourceIdentifierKey])
        let sizeBytes: Int64
        if values.isDirectory == true {
            guard let directorySize = try sizeOfDirectory(url, visitedCacheURLs: &visitedCacheURLs) else {
                return
            }
            sizeBytes = directorySize
        } else if values.isRegularFile == true {
            sizeBytes = try sizeOfFile(url, visitedCacheURLs: &visitedCacheURLs)
        } else {
            return
        }

        let item = DownloadsItem(
            url: url,
            fileResourceIdentifier: values.fileResourceIdentifier as? Data,
            category: values.isDirectory == true ? .folder : category(for: url)
        )
        result.append(item, sizeBytes: sizeBytes)
    }

    private static func isMissingItem(_ error: Error) -> Bool {
        switch error {
        case let error as CocoaError:
            error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile
        case let error as POSIXError:
            error.code == .ENOENT
        default:
            false
        }
    }

    private func sizeOfFile(_ url: URL, visitedCacheURLs: inout Set<URL>) throws -> Int64 {
        // Directory listing can prefetch sizes that outlive a removed file.
        let freshURL = URL(fileURLWithPath: url.path, isDirectory: false)
        let values = try readResourceValues(freshURL, Set(Self.cacheKeys))
        visitedCacheURLs.insert(url)

        if let cachedSize = sizeCache[url], cachedSize.matches(values: values) {
            return cachedSize.sizeBytes
        }

        guard let size = values.totalFileSize
                ?? values.fileSize
                ?? values.totalFileAllocatedSize
                ?? values.fileAllocatedSize else {
            throw CocoaError(.fileReadUnknown)
        }
        let sizeBytes = Int64(size)

        sizeCache[url] = CachedSize(values: values, sizeBytes: sizeBytes)
        return sizeBytes
    }

    private func sizeOfDirectory(_ url: URL, visitedCacheURLs: inout Set<URL>) throws -> Int64? {
        let identity = try directoryIdentity(at: url)
        var enumerationError: Error?
        guard let enumerator = fileManager.enumerator(
            at: url,
            includingPropertiesForKeys: Self.cacheKeys,
            options: [],
            errorHandler: { failedURL, error in
                if failedURL.standardizedFileURL.path != url.standardizedFileURL.path,
                   Self.isMissingItem(error) {
                    return true
                }
                enumerationError = error
                return false
            }
        ) else {
            // Surface a specific filesystem error if the directory vanished.
            _ = try directoryIdentity(at: url)
            throw CocoaError(.fileReadUnknown)
        }

        var sizeBytes: Int64 = 0

        for case let item as URL in enumerator {
            guard !Task.isCancelled else {
                return sizeBytes
            }

            do {
                let values = try readResourceValues(item, [.isRegularFileKey])
                if values.isRegularFile == true {
                    sizeBytes += try sizeOfFile(item, visitedCacheURLs: &visitedCacheURLs)
                }
            } catch where Self.isMissingItem(error) {
                // Continue sizing the remaining contents.
            }
        }

        if let enumerationError {
            throw enumerationError
        }

        guard try directoryIdentity(at: url) == identity else {
            return nil
        }
        return sizeBytes
    }

    private func category(for url: URL) -> DownloadsCategory {
        if isInstaller(url) { return .installer }
        if isArchive(url) { return .archive }
        if isPDF(url) { return .pdf }
        if isScreenshot(url) { return .screenshot }
        if isImage(url) { return .image }
        return .other
    }

    private func isInstaller(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        return ext == "dmg" || ext == "pkg"
    }

    private func isArchive(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        return ext == "zip" || ext == "xip" || ext == "rar" || ext == "7z" || ext == "tar" || ext == "gz"
    }

    private func isPDF(_ url: URL) -> Bool {
        url.pathExtension.lowercased() == "pdf"
    }

    private func isScreenshot(_ url: URL) -> Bool {
        let filename = url.lastPathComponent.lowercased()
        let ext = url.pathExtension.lowercased()

        guard ext == "png" || ext == "jpg" || ext == "jpeg" else {
            return false
        }

        return filename.contains("screenshot")
            || filename.contains("bildschirmfoto")
            || filename.contains("cleanshot")
    }

    private func isImage(_ url: URL) -> Bool {
        Self.imageExtensions.contains(url.pathExtension.lowercased())
    }

    private static let incompleteDownloadExtensions: Set<String> = [
        "crdownload", "download", "part", "partial", "opdownload", "filepart"
    ]

    private static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "svg", "gif", "webp", "heic", "heif",
        "tif", "tiff", "bmp", "avif", "ico"
    ]

    private static let resourceKeys: [URLResourceKey] = [
        .isDirectoryKey,
        .isRegularFileKey,
        .fileSizeKey,
        .fileAllocatedSizeKey,
        .totalFileSizeKey,
        .totalFileAllocatedSizeKey
    ]

    private static let cacheKeys: [URLResourceKey] = resourceKeys + [
        .contentModificationDateKey
    ]
    
    @discardableResult
    func deleteItemsInDownloads(_ items: [DownloadsItem]) -> (deleted: Int, failures: [(url: URL, error: Error)]) {
        let downloadsURL = downloadsURL.standardizedFileURL
        var deleted = 0
        var failures: [(url: URL, error: Error)] = []

        for item in items {
            let url = item.url.standardizedFileURL

            guard url.deletingLastPathComponent() == downloadsURL else {
                failures.append((url, CocoaError(.fileNoSuchFile)))
                continue
            }

            do {
                let currentIdentifier = try url.resourceValues(forKeys: [.fileResourceIdentifierKey])
                    .fileResourceIdentifier as? Data

                guard let scannedIdentifier = item.fileResourceIdentifier,
                      currentIdentifier == scannedIdentifier else {
                    throw CocoaError(.fileReadUnknown)
                }

                try trashItem(url)
                sizeCache[url] = nil
                deleted += 1
            } catch {
                failures.append((url, error))
            }
        }

        if failures.isEmpty {
            sizeCache.removeAll()
        }

        return (deleted, failures)
    }
}

nonisolated struct DownloadsScanResult {
    private(set) var items: [DownloadsItem] = []
    var scanErrorMessage: String?
    private var categoryStatistics: [DownloadsCategory: DownloadsCategoryStatistics] = [:]

    var totalSizeBytes: Int64 {
        categoryStatistics.values.reduce(0) { $0 + $1.sizeBytes }
    }

    subscript(category: DownloadsCategory) -> DownloadsCategoryStatistics {
        categoryStatistics[category, default: DownloadsCategoryStatistics()]
    }

    mutating func append(_ item: DownloadsItem, sizeBytes: Int64) {
        items.append(item)
        categoryStatistics[item.category, default: DownloadsCategoryStatistics()].count += 1
        categoryStatistics[item.category, default: DownloadsCategoryStatistics()].sizeBytes += sizeBytes
    }
}

nonisolated struct DownloadsCategoryStatistics {
    var count: Int = 0
    var sizeBytes: Int64 = 0
}

nonisolated struct DownloadsItem: Sendable {
    let url: URL
    let fileResourceIdentifier: Data?
    let category: DownloadsCategory
}

nonisolated private struct CachedSize {
    let modificationDate: Date?
    let fileSize: Int?
    let fileAllocatedSize: Int?
    let totalFileSize: Int?
    let totalFileAllocatedSize: Int?
    let sizeBytes: Int64

    init(values: URLResourceValues, sizeBytes: Int64) {
        self.modificationDate = values.contentModificationDate
        self.fileSize = values.fileSize
        self.fileAllocatedSize = values.fileAllocatedSize
        self.totalFileSize = values.totalFileSize
        self.totalFileAllocatedSize = values.totalFileAllocatedSize
        self.sizeBytes = sizeBytes
    }

    func matches(values: URLResourceValues) -> Bool {
        modificationDate == values.contentModificationDate
            && fileSize == values.fileSize
            && fileAllocatedSize == values.fileAllocatedSize
            && totalFileSize == values.totalFileSize
            && totalFileAllocatedSize == values.totalFileAllocatedSize
    }
}

nonisolated enum DownloadsCategory: String, CaseIterable, Sendable {
    case installer = "Installer"
    case archive = "Archive"
    case pdf = "PDF"
    case screenshot = "Screenshot"
    case image = "Image"
    case folder = "Folder"
    case other = "Other File"
}
