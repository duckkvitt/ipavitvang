import CryptoKit
import Foundation
import SwiftUI

@MainActor
final class VitvangStore: ObservableObject {
    @Published private(set) var authorized = false
    @Published private(set) var busy = false
    @Published private(set) var hasSession = false
    @Published private(set) var applied = false
    @Published var message = "Mua key Full 10.000đ và đăng nhập để vào ipavitvang."
    private let client = WebKeyClient()
    private var leaseUntil: TimeInterval = 0
    private var foreground = true
    private var project: PatchProject?
    @Published private(set) var folderName = "Chưa chọn thư mục"
    private var selectedFolder: URL?
    private var nextCheck: TimeInterval = 0

    init() {
        do {
            try client.load()
            hasSession = client.session.cookies["wk_user_refresh"] != nil
            if hasSession { message = "Đang có phiên đã lưu. Bấm kiểm tra phiên để tiếp tục." }
        } catch { message = WebKeyClient.displayError(error) }
        do {
            let loaded = try Self.loadProject()
            project = loaded
            applied = latestReceipt(projectID: loaded.id) != nil
            try loadFolder()
        } catch { message = WebKeyClient.displayError(error) }
    }

    func login(_ key: String) async {
        await run {
            let lease = try await self.client.login(key: key)
            self.grant(lease)
        }
    }

    func check() async {
        await run {
            self.authorized = false
            let lease = try await self.client.check()
            self.grant(lease)
        }
    }

    func expireIfNeeded() {
        if authorized && ProcessInfo.processInfo.systemUptime >= leaseUntil { authorized = false }
    }

    func setForeground(_ active: Bool) {
        foreground = active
        if !active { authorized = false; leaseUntil = 0 }
    }

    func apply() async {
        await run {
            guard self.foreground, self.authorized,
                  ProcessInfo.processInfo.systemUptime < self.leaseUntil,
                  var project = self.project, let folder = self.selectedFolder else {
                throw VitvangError.denied("Cần xác minh key và chọn thư mục được iOS cấp quyền trước khi patch.")
            }
            guard self.latestReceipt(projectID: project.id) == nil else {
                throw VitvangError.denied("Patch R8 đang hoạt động. Khôi phục trước khi áp dụng lại để giữ bản sao gốc.")
            }
            // Preflight before issuing a game session or writing any target.
            let original = project
            try await Task.detached(priority: .userInitiated) {
                try Self.withFolder(folder) { try Self.requireResources(project: original, folder: folder) }
            }.value
            let lease = try await self.client.check()
            self.grant(lease)
            let game = try await self.client.makeGameSession()
            let sessionData = try game.validatedGameData()
            project.rules.append(PatchRule(
                bundleID: VitvangConfiguration.gameBundleID,
                relativePath: VitvangConfiguration.gameSessionPath,
                replacementFilename: "vitvang_webkey_session_v2.json",
                replacementData: sessionData
            ))
            try Task.checkCancellation()
            guard self.foreground, ProcessInfo.processInfo.systemUptime < self.leaseUntil else {
                throw VitvangError.denied("Phiên cần kiểm tra lại trước khi patch. Giữ app ở màn hình trước.")
            }
            let ready = try VitvangFolderProject.relative(project)
            let backup = try Self.backupRoot()
            let deadline = self.leaseUntil
            // Ordinary local 3105 transaction; the resolver is limited to the
            // directory explicitly selected through the iOS document picker.
            _ = try await Task.detached(priority: .userInitiated) {
                try Self.withFolder(folder) {
                    try PatchTransaction.apply(project: ready, backupRoot: backup, containerResolver: { _ in folder },
                                               beforeWrite: { _ in
                        guard ProcessInfo.processInfo.systemUptime < deadline else {
                            throw VitvangError.denied("Phiên hết hạn trong lúc ghi. Đã yêu cầu hoàn tác thay đổi.")
                        }
                    })
                }
            }.value
            self.applied = true
            self.message = "Đã patch VitvangR8 trong thư mục đã chọn. Menu R8 vẫn xác minh key với máy chủ khi sử dụng."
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
                    let resolver: (String) throws -> URL = { _ in folder }
                    let inspection = try PatchTransaction.inspectRestore(receipt: receipt, containerResolver: resolver)
                    guard inspection.changedTargets.allSatisfy({
                        $0.bundleID == VitvangConfiguration.gameBundleID &&
                        $0.relativePath == "vitvang_webkey_session_v2.json"
                    }) else {
                        throw VitvangError.denied("Tệp đã thay đổi sau khi patch. Chưa ghi đè; giữ bản sao lưu để kiểm tra.")
                    }
                    try PatchTransaction.restore(receipt: receipt, allowChangedTargets: !inspection.changedTargets.isEmpty,
                                                 containerResolver: resolver)
                }
            }.value
            self.applied = false
            self.message = "Đã khôi phục dữ liệu trước khi cài R8 trong thư mục đã chọn."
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
        } catch { message = WebKeyClient.displayError(error) }
    }

    func tick() async {
        expireIfNeeded()
        if foreground && authorized && !busy && ProcessInfo.processInfo.systemUptime >= nextCheck {
            await check()
        }
    }

    var canPatch: Bool { selectedFolder != nil && authorized && !applied }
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

    func logout() async {
        authorized = false
        leaseUntil = 0
        await run {
            try await self.client.logout()
            self.hasSession = false
            self.message = "Đã đăng xuất ipavitvang. Menu trong game vẫn tuân theo trạng thái key trên máy chủ."
        }
    }

    private func grant(_ lease: TimeInterval) {
        leaseUntil = ProcessInfo.processInfo.systemUptime + lease
        nextCheck = ProcessInfo.processInfo.systemUptime + min(30, max(1, lease - 2))
        authorized = foreground
        hasSession = true
        message = "Key Full hợp lệ. Chọn thư mục được iOS cấp quyền để patch R8."
    }

    private func run(_ operation: () async throws -> Void) async {
        guard !busy else { return }
        busy = true
        defer {
            busy = false
            hasSession = client.session.cookies["wk_user_refresh"] != nil
            expireIfNeeded()
        }
        do { try await operation() }
        catch {
            authorized = false
            leaseUntil = 0
            message = WebKeyClient.displayError(error)
        }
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
        guard project.rules.count == 7,
              project.allBundleIdentifiers == [VitvangConfiguration.gameBundleID],
              project.rules.allSatisfy({ $0.relativePath.hasPrefix(VitvangConfiguration.resourceDirectory + "/") }) else {
            throw VitvangError.denied("Gói patch không đúng bản Liên Quân R8.")
        }
        return project
    }

    nonisolated private static func requireResources(project: PatchProject, folder: URL) throws {
        let local = try VitvangFolderProject.relative(project)
        for rule in local.rules {
            let url = try PatchPathValidator.resolveContainedTargetURL(relativePath: rule.relativePath, containerRoot: folder)
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true else {
                throw VitvangError.denied("Thư mục phải chứa đủ tệp tài nguyên gốc 1.64.1, không dùng liên kết tệp.")
            }
        }
    }
}
