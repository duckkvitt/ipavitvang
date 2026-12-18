import CryptoKit
import Foundation
import SwiftUI

@MainActor
final class VitvangStore: ObservableObject {
    @Published private(set) var busy = false
    @Published private(set) var applied = false
    @Published var message = "Chọn thư mục chứa dữ liệu Liên Quân trong Tệp để tự tìm tài nguyên."
    private var project: PatchProject?
    @Published private(set) var folderName = "Chưa chọn thư mục"
    private let bookmarkKey = "ipavitvang.selectedFolder"
    private var scope: URL?
    private var selectedPath: String?
    @Published private(set) var choices: [String] = []

    init() {
        do {
            let loaded = try Self.loadProject()
            project = loaded
            applied = latestReceipt(projectID: loaded.id) != nil
            if applied { message = "Đã có bản sao lưu. Chọn đúng thư mục đã patch để khôi phục." }
        } catch { message = Self.displayError(error) }
    }

    func apply() async {
        await run {
            guard let project = self.project, let scope = self.scope, let path = self.selectedPath else {
                throw VitvangError.denied("Chọn thư mục chứa tài nguyên trước khi patch.")
            }
            let backup = try Self.backupRoot()
            try await Task.detached(priority: .userInitiated) {
                try Self.withFolder(scope) {
                    let folder = try ResourceFolder.resolve(in: scope, path: path)
                    guard ResourceFolder.containsResources(project, in: folder) else {
                        throw VitvangError.denied("Tài nguyên đã thay đổi. Hãy kiểm tra lại thư mục.")
                    }
                    _ = try PatchTransaction.apply(project: project, backupRoot: backup,
                                                   containerResolver: { _ in folder })
                }
            }.value
            self.message = "Đã patch 7 tệp R8 trong thư mục đã chọn."
        }
    }

    func restore() async {
        await run {
            guard let project = self.project, let scope = self.scope, let path = self.selectedPath,
                  let receipt = self.latestReceipt(projectID: project.id) else {
                throw VitvangError.denied("Chọn lại đúng thư mục đã patch để khôi phục bản sao lưu.")
            }
            try await Task.detached(priority: .userInitiated) {
                try Self.withFolder(scope) {
                    let folder = try ResourceFolder.resolve(in: scope, path: path)
                    try PatchTransaction.restore(receipt: receipt,
                        resourcePaths: Set(project.rules.map(\.relativePath)),
                        containerResolver: { _ in folder })
                }
            }.value
            self.message = "Đã khôi phục 7 tệp gốc trong thư mục đã chọn."
        }
    }

    func selectFolder(_ url: URL, saved: String? = nil) async {
        await run {
            self.scope = nil
            self.selectedPath = nil
            self.folderName = "Chưa chọn thư mục"
            self.choices = []
            guard let project = self.project else { throw PatchPackageError.invalidProject }
            let receipt = self.latestReceipt(projectID: project.id)
            let matches = try await Task.detached(priority: .userInitiated) {
                try Self.withFolder(url) {
                    try ResourceFolder.find(in: url, project: project, saved: saved, restoring: receipt)
                }
            }.value
            self.scope = url
            guard matches.count == 1 else {
                self.choices = matches
                self.message = "Có nhiều thư mục chứa tài nguyên. Chọn bản bạn muốn dùng."
                return
            }
            let path = matches[0]
            self.selectedPath = path
            self.folderName = path.isEmpty ? url.lastPathComponent : url.lastPathComponent + "/" + path
            self.message = "Đã chọn thư mục " + self.folderName + "."
            do {
                let data = try Self.withFolder(url) {
                    try url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
                }
                UserDefaults.standard.set(["bookmark": data, "path": path], forKey: self.bookmarkKey)
            } catch {
                UserDefaults.standard.removeObject(forKey: self.bookmarkKey)
                self.message += " Lần mở sau cần chọn lại trong Tệp."
            }
        }
    }

    func choose(_ path: String) async {
        guard let scope, choices.contains(path) else { return }
        await selectFolder(scope, saved: path)
    }

    var canPatch: Bool { project != nil && selectedPath != nil && !applied }
    var canRestore: Bool { selectedPath != nil && applied }

    func resumeFolder() async {
        guard scope == nil, project != nil else { return }
        let defaults = UserDefaults.standard
        let saved = defaults.dictionary(forKey: bookmarkKey)
        guard let data = (saved?["bookmark"] as? Data) ?? defaults.data(forKey: bookmarkKey) else { return }
        do {
            var stale = false
            let url = try URL(resolvingBookmarkData: data, options: .withoutUI, relativeTo: nil, bookmarkDataIsStale: &stale)
            await selectFolder(url, saved: saved?["path"] as? String)
        } catch { message = "Hãy cấp lại quyền cho thư mục Liên Quân trong Tệp." }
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

}
