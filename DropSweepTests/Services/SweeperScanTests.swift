import Foundation
import Testing

nonisolated struct SweeperScanTests {
    @Test func emptyDownloads() async throws {
        let fixture = try DownloadsFixture()
        let result = await fixture.makeSweeper().scanDownloadsFolder()
        #expect(result.items.isEmpty)
        #expect(result[.folder].count == 0)
        #expect(result.totalSizeBytes == 0)
        #expect(result.scanErrorMessage == nil)
    }

    @Test func missingDirectoryReportsScanFailure() async throws {
        let fixture = try DownloadsFixture()
        try FileManager.default.removeItem(at: fixture.downloads)
        let result = await fixture.makeSweeper().scanDownloadsFolder()
        #expect(result.scanErrorMessage == "Could not read Downloads folder.")
        #expect(result.items.isEmpty)
        #expect(result.totalSizeBytes == 0)
    }

    @Test(arguments: ["vanishing.pdf", "Visible/vanishing.pdf"], [false, true])
    func disappearingFileIsSkipped(path: String, whileReadingSize: Bool) async throws {
        let fixture = try DownloadsFixture()
        let vanishing = try fixture.file(path, bytes: 42)
        try fixture.file("readable.pdf", bytes: 10)
        let isNested = path.contains("/")
        if isNested {
            try fixture.file("Visible/remaining.txt", bytes: 7)
        }

        let sweeper = fixture.makeSweeper { url, keys in
            if url.lastPathComponent == vanishing.lastPathComponent,
               keys.contains(.totalFileSizeKey) == whileReadingSize {
                try FileManager.default.removeItem(at: url)
            }
            return try url.resourceValues(forKeys: keys)
        }
        let result = await sweeper.scanDownloadsFolder()

        #expect(!fixture.exists(vanishing))
        #expect(result.scanErrorMessage == nil)
        #expect(result[.pdf].count == 1)
        #expect(result.items.count == (isNested ? 2 : 1))
        #expect(result[.folder].sizeBytes == (isNested ? 7 : 0))
        #expect(result.totalSizeBytes == (isNested ? 17 : 10))
    }

    @Test(arguments: [false, true])
    func disappearingFolderIsSkippedUnlessItIsDownloads(removeDownloads: Bool) async throws {
        let fixture = try DownloadsFixture()
        let nested = try fixture.file("Visible/vanishing.pdf", bytes: 42)
        try fixture.file("readable.pdf", bytes: 10)
        let folder = removeDownloads ? fixture.downloads : nested.deletingLastPathComponent()

        let sweeper = fixture.makeSweeper { url, keys in
            if url.lastPathComponent == nested.lastPathComponent {
                try FileManager.default.removeItem(at: folder)
                return try URL(fileURLWithPath: url.path).resourceValues(forKeys: keys)
            }
            return try url.resourceValues(forKeys: keys)
        }
        let result = await sweeper.scanDownloadsFolder()

        #expect(!fixture.exists(folder))
        #expect((result.scanErrorMessage != nil) == removeDownloads)
        #expect(result[.folder].count == 0)
        #expect(result.items.count == (removeDownloads ? 0 : 1))
        #expect(result.totalSizeBytes == (removeDownloads ? 0 : 10))
    }

    @Test func replacingVisibleFolderDuringScanSkipsItAndRecovers() async throws {
        let fixture = try DownloadsFixture()
        let folder = try fixture.folder("Visible")
        try fixture.file("Visible/original.pdf", bytes: 42)
        try fixture.file("remaining.pdf", bytes: 10)
        let sweeper = fixture.makeSweeper { url, keys in
            if url.lastPathComponent == "original.pdf", keys.contains(.totalFileSizeKey) {
                try FileManager.default.moveItem(at: folder, to: fixture.root.appending(path: "OriginalVisible"))
                try fixture.file("Visible/replacement.pdf", bytes: 7)
            }
            return try url.resourceValues(forKeys: keys)
        }

        let interrupted = await sweeper.scanDownloadsFolder()
        #expect(interrupted.scanErrorMessage == nil)
        #expect(interrupted.items.map { $0.url.lastPathComponent } == ["remaining.pdf"])
        #expect(interrupted.totalSizeBytes == 10)

        let recovered = await sweeper.scanDownloadsFolder()
        #expect(recovered.scanErrorMessage == nil)
        #expect(recovered[.folder].count == 1)
        #expect(recovered[.folder].sizeBytes == 7)
        #expect(recovered.totalSizeBytes == 17)
    }

    @Test func enumeratorContinuesWhenYieldedDirectoryDisappearsBeforeDescent() async throws {
        let fixture = try DownloadsFixture()
        let vanishing = try fixture.folder("Visible/Vanishing")
        try fixture.file("Visible/Vanishing/original.pdf", bytes: 42)
        try fixture.file("Visible/Remaining/file.pdf", bytes: 7)
        let sweeper = fixture.makeSweeper { url, keys in
            let values = try url.resourceValues(forKeys: keys)
            if url.lastPathComponent == vanishing.lastPathComponent {
                // The enumerator has yielded the directory and will descend on its next step.
                try FileManager.default.removeItem(at: url)
            }
            return values
        }

        let result = await sweeper.scanDownloadsFolder()
        #expect(!fixture.exists(vanishing))
        #expect(result.scanErrorMessage == nil)
        #expect(result.items.map { $0.url.lastPathComponent } == ["Visible"])
        #expect(result[.folder].sizeBytes == 7)
    }

    @Test func replacingDownloadsDuringScanDiscardsSnapshotAndRecovers() async throws {
        let fixture = try DownloadsFixture()
        try fixture.file("original.pdf", bytes: 42)
        let sweeper = fixture.makeSweeper { url, keys in
            if url.lastPathComponent == "original.pdf", keys.contains(.totalFileSizeKey) {
                let fileManager = FileManager.default
                let originalDownloads = fixture.root.appending(path: "OriginalDownloads")
                try fileManager.moveItem(at: fixture.downloads, to: originalDownloads)
                try fixture.file("replacement.pdf", bytes: 7)
            }
            return try url.resourceValues(forKeys: keys)
        }

        let interrupted = await sweeper.scanDownloadsFolder()
        #expect(interrupted.scanErrorMessage == "The Downloads folder changed during the scan. Try again.")
        #expect(interrupted.items.isEmpty)
        #expect(interrupted.totalSizeBytes == 0)

        let recovered = await sweeper.scanDownloadsFolder()
        #expect(recovered.scanErrorMessage == nil)
        #expect(recovered.items.map { $0.url.lastPathComponent } == ["replacement.pdf"])
        #expect(recovered.totalSizeBytes == 7)
    }

    @Test(arguments: ["Unreadable", "Visible/Unreadable"])
    func unreadableFolderRejectsPartialScanAndRecovers(folderPath: String) async throws {
        let fixture = try DownloadsFixture()
        let folder = try fixture.folder(folderPath)
        try fixture.file("\(folderPath)/contents.txt", bytes: 42)
        try fixture.file("readable.pdf", bytes: 10)
        let sweeper = fixture.makeSweeper()
        let initial = await sweeper.scanDownloadsFolder()
        #expect(initial.totalSizeBytes == 52)
        #expect(initial.scanErrorMessage == nil)

        // Restore access before fixture cleanup, including when an assertion fails.
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: folder.path)
        let failed = await sweeper.scanDownloadsFolder()
        #expect(failed.scanErrorMessage != nil)
        #expect(failed.items.isEmpty)
        #expect(failed[.folder].count == 0)
        #expect(failed.totalSizeBytes == 0)

        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        let recovered = await sweeper.scanDownloadsFolder()
        #expect(recovered.scanErrorMessage == nil)
        #expect(recovered.items.count == 2)
        #expect(recovered.totalSizeBytes == 52)
    }

    @Test func mixedCategoriesHaveIndependentCountsAndSizes() async throws {
        let fixture = try DownloadsFixture()
        try fixture.file("Installer.dmg", bytes: 11)
        try fixture.file("Archive.zip", bytes: 12)
        try fixture.file("Document.pdf", bytes: 13)
        try fixture.file("Second.pdf", bytes: 19)
        try fixture.file("Empty.pdf", bytes: 0)
        try fixture.file("Screenshot.png", bytes: 14)
        try fixture.file("Photo.heic", bytes: 15)
        try fixture.file("Notes.txt", bytes: 16)
        try fixture.file("Folder/nested.txt", bytes: 17)
        let result = await fixture.makeSweeper().scanDownloadsFolder()
        #expect(result.items.filter { $0.category != .folder }.count == 8)
        #expect(result[.folder].count == 1)
        #expect(result.items.count == 9)
        #expect(result[.installer].count == 1 && result[.installer].sizeBytes == 11)
        #expect(result[.archive].count == 1 && result[.archive].sizeBytes == 12)
        #expect(result[.pdf].count == 3 && result[.pdf].sizeBytes == 32)
        #expect(result[.screenshot].count == 1 && result[.screenshot].sizeBytes == 14)
        #expect(result[.image].count == 1 && result[.image].sizeBytes == 15)
        #expect(result[.other].count == 1 && result[.other].sizeBytes == 16)
        #expect(result[.folder].sizeBytes == 17)
        #expect(result.totalSizeBytes == 117)
        #expect(result.items.allSatisfy { $0.fileResourceIdentifier != nil })
    }

    @Test func hiddenRootEntriesAreExcludedButFolderContentsCount() async throws {
        let fixture = try DownloadsFixture()
        try fixture.file(".hidden", bytes: 100)
        try fixture.file(".hiddenFolder/file.txt", bytes: 100)
        try fixture.file("Visible/.hidden", bytes: 7)
        try fixture.file("Visible/Nested/file.part", bytes: 9)
        try fixture.folder("Empty")
        let result = await fixture.makeSweeper().scanDownloadsFolder()
        #expect(Set(result.items.map { $0.url.lastPathComponent }) == ["Visible", "Empty"])
        #expect(result.items.filter { $0.category != .folder }.count == 0)
        #expect(result[.folder].count == 2)
        #expect(result[.folder].sizeBytes == 16)
        #expect(result.totalSizeBytes == 16)
    }

    @Test(arguments: ["crdownload", "download", "part", "partial", "opdownload", "filepart", "CRDOWNLOAD"])
    func incompleteFilesAndBundlesAreExcluded(extension ext: String) async throws {
        let fixture = try DownloadsFixture()
        try fixture.file("file.\(ext)", bytes: 20)
        try fixture.file("bundle.\(ext)/contents", bytes: 30)
        let result = await fixture.makeSweeper().scanDownloadsFolder()
        #expect(result.items.isEmpty)
        #expect(result[.folder].count == 0)
        #expect(result.totalSizeBytes == 0)
    }

    @Test(arguments: ["", "Visible/"])
    func symlinksAreSkippedWithoutFollowingExternalTargets(prefix: String) async throws {
        let fixture = try DownloadsFixture()
        // Targets are outside simulated Downloads, but remain inside the fixture.
        let externalFile = fixture.root.appendingPathComponent("external.txt")
        let externalFolder = fixture.root.appendingPathComponent("External", isDirectory: true)
        try Data(repeating: 0x62, count: 100).write(to: externalFile)
        try FileManager.default.createDirectory(at: externalFolder, withIntermediateDirectories: true)
        try Data(repeating: 0x63, count: 200).write(to: externalFolder.appendingPathComponent("nested.txt"))
        try fixture.symlink("\(prefix)file-link.txt", to: externalFile)
        try fixture.symlink("\(prefix)folder-link", to: externalFolder)
        let broken = try fixture.symlink("\(prefix)broken-link", to: fixture.root.appendingPathComponent("missing"))
        try fixture.file("\(prefix)local.txt", bytes: 7)

        let result = await fixture.makeSweeper().scanDownloadsFolder()

        #expect(result.scanErrorMessage == nil)
        #expect(result.items.map { $0.url.lastPathComponent } == [prefix.isEmpty ? "local.txt" : "Visible"])
        #expect(result.items.filter { $0.category != .folder }.count == (prefix.isEmpty ? 1 : 0))
        #expect(result[.folder].count == (prefix.isEmpty ? 0 : 1))
        #expect(result[.folder].sizeBytes == (prefix.isEmpty ? 0 : 7))
        #expect(result.totalSizeBytes == 7)
        // fileExists follows links, so inspect the link itself for a dangling target.
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: broken.path) == fixture.root.appendingPathComponent("missing").path)
    }

    @Test func completedDownloadAppearsOnNextScan() async throws {
        let fixture = try DownloadsFixture()
        let incomplete = try fixture.file("archive.zip.download", bytes: 21)
        let sweeper = fixture.makeSweeper()
        let first = await sweeper.scanDownloadsFolder()
        #expect(first.items.isEmpty)
        try FileManager.default.moveItem(at: incomplete, to: fixture.downloads.appendingPathComponent("archive.zip"))
        let second = await sweeper.scanDownloadsFolder()
        #expect(second[.archive].count == 1)
        #expect(second[.archive].sizeBytes == 21)
    }

    @Test func repeatedScansReflectChangedRemovedAndRecreatedFiles() async throws {
        let fixture = try DownloadsFixture()
        let url = try fixture.file("file.txt", bytes: 4)
        let sweeper = fixture.makeSweeper()
        let first = await sweeper.scanDownloadsFolder()
        #expect(first.totalSizeBytes == 4)
        try fixture.file("file.txt", bytes: 40)
        let changed = await sweeper.scanDownloadsFolder()
        #expect(changed.totalSizeBytes == 40)
        try FileManager.default.removeItem(at: url)
        let removed = await sweeper.scanDownloadsFolder()
        #expect(removed.items.isEmpty)
        #expect(removed.totalSizeBytes == 0)
        try fixture.file("file.txt", bytes: 8)
        let recreated = await sweeper.scanDownloadsFolder()
        #expect(recreated.totalSizeBytes == 8)
    }
}
