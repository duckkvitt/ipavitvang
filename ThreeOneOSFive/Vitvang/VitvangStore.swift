import CryptoKit
import Foundation
import SwiftUI

@MainActor
final class VitvangStore: ObservableObject {
    @Published private(set) var busy = false
    @Published private(set) var applied = false
    @Published var message = "Chọn thư mục chứa Resources/1.64.1 để patch."
    private var project: PatchProject?
    @Published private(set) var folderName = "Chưa chọn thư mục"
    private var selectedFolder: URL?

    init() {
        do {
            let loaded = try Self.loadProject()
            project = loaded
            applied = latestReceipt(projectID: loaded.id) != nil
            try loadFolder()
            if applied { message = "Đã có bản sao lưu. Chọn đúng thư mục đã patch để khôi phục." }
        } catch { message = Self.displayError(error) }
    }

    func apply() async {
        await run {
            guard let project = self.project, let folder = self.selectedFolder else {
                throw VitvangError.denied("Chọn thư mục chứa tài nguyên trước khi patch.")
            }
            let backup = try Self.backupRoot()
            try await Task.detached(priority: .userInitiated) {
                try Self.withFolder(folder) {
                    try Self.requireResources(project: project, folder: folder)
                    _ = try PatchTransaction.apply(project: project, backupRoot: backup,
                                                   containerResolver: { _ in folder })
                }
            }.value
            self.message = "Đã patch 7 tệp R8 trong thư mục đã chọn."
        }
    }

    func restore() async {
        await run {
            guard let project = self.project, let folder = self.selectedFolder,
                  let receipt = self.latestReceipt(projectID: project.id) else {
                throw VitvangError.denied("Chọn lại đúng thư mục đã patch để khôi phục bản sao lưu.")
            }
            try await Task.detached(priority: .userInitiated) {
                try Self.withFolder(folder) {
                    try PatchTransaction.restore(receipt: receipt,
                        resourcePaths: Set(project.rules.map(\.relativePath)),
                        containerResolver: { _ in folder })
                }
            }.value
            self.message = "Đã khôi phục 7 tệp gốc trong thư mục đã chọn."
        }
    }

    func selectFolder(_ url: URL) {
        do {
            try Self.withFolder(url) {
                let data = try url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
                UserDefaults.standard.set(data, forKey: "ipavitvang.selectedFolder")
            }
            selectedFolder = url
            folderName = url.lastPathComponent
            message = "Đã chọn thư mục. Cần thư mục chứa Resources/1.64.1 và đủ 7 tệp R8 gốc."
        } catch { message = Self.displayError(error) }
    }

    var canPatch: Bool { project != nil && selectedFolder != nil && !applied }
    var canRestore: Bool { selectedFolder != nil && applied }

    private func loadFolder() throws {
        guard let data = UserDefaults.standard.data(forKey: "ipavitvang.selectedFolder") else { return }
        var stale = false
        let url = try URL(resolvingBookmarkData: data, options: .withoutUI, relativeTo: nil, bookmarkDataIsStale: &stale)
        if stale { UserDefaults.standard.removeObject(forKey: "ipavitvang.selectedFolder"); return }
        selectedFolder = url
        folderName = url.lastPathComponent
    }

    private func latestReceipt(projectID: UUID) -> PatchTransactionReceipt? {
        guard let backup = try? Self.backupRoot() else { return nil }
        return PatchTransaction.latestReceipt(projectID: projectID, backupRoot: backup)
    }

    nonisolated private static func backupRoot() throws -> URL {
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        var url = support.appendingPathComponent("ipavitvang-backups", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true,
                                               attributes: [.protectionKey: FileProtectionType.complete])
        var values = URLResourceValues(); values.isExcludedFromBackup = true
        try url.setResourceValues(values)
        return url
    }

    nonisolated private static func withFolder<T>(_ folder: URL, _ work: () throws -> T) throws -> T {
        let granted = folder.startAccessingSecurityScopedResource()
        defer { if granted { folder.stopAccessingSecurityScopedResource() } }
        return try work()
    }

    private func run(_ operation: () async throws -> Void) async {
        guard !busy else { return }
        busy = true
        defer {
            busy = false
            if let project { applied = latestReceipt(projectID: project.id) != nil }
        }
        do { try await operation() }
        catch { message = Self.displayError(error) }
    }

    private static func displayError(_ error: Error) -> String {
        if let error = error as? VitvangError { return error.localizedDescription }
        if let patchError = error as? PatchPackageError {
            switch patchError {
            case .restoreTargetsChanged:
                return "Một số tệp đã thay đổi sau khi patch. Đã dừng khôi phục để tránh ghi đè."
            case .restoreFailed:
                return "Không thể khôi phục. Hãy chọn lại đúng thư mục đã patch."
            default: break
            }
        }
        return "Kiểm tra quyền truy cập và tải đủ 7 tệp gốc trong Resources/1.64.1 rồi thử lại."
    }

    nonisolated private static func loadProject() throws -> PatchProject {
        guard let url = Bundle.main.url(forResource: "VitvangR8", withExtension: "payload"),
              let expected = Bundle.main.object(forInfoDictionaryKey: "VitvangProjectSHA256") as? String else {
            throw VitvangError.denied("Bản cài thiếu dữ liệu VitvangR8.")
        }
        let bytes = try Data(contentsOf: url)
        let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        guard digest == expected else { throw VitvangError.denied("Dữ liệu VitvangR8 không khớp bản gốc.") }
        let project = try PropertyListDecoder().decode(PatchProject.self, from: bytes)
        return try VitvangFolderProject.relative(project)
    }

    nonisolated private static func requireResources(project: PatchProject, folder: URL) throws {
        for rule in project.rules {
            let url = try PatchPathValidator.resolveContainedTargetURL(relativePath: rule.relativePath, containerRoot: folder)
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true else {
                throw VitvangError.denied("Thư mục phải chứa đủ tệp tài nguyên gốc 1.64.1, không dùng liên kết tệp.")
            }
        }
    }
}
