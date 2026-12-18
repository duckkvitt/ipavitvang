import Foundation

@main
struct PolicyTests {
    static var checks = 0
    static func expect(_ value: Bool, _ message: String) {
        precondition(value, message)
        checks += 1
    }
    static func denied(_ message: String, _ action: () throws -> Void) {
        do { try action(); preconditionFailure(message) } catch { checks += 1 }
    }

    static func main() throws {
        let uid = UUID().uuidString, keyID = UUID().uuidString
        let session = WebKeySession(uid: uid, keyId: keyID,
                                   cookies: ["wk_user_access": "signed.access.token", "wk_user_refresh": "random.refresh.token"])
        let date = ISO8601DateFormatter().date(from: "2026-12-18T10:00:00Z")!
        func grant(status: String = "ACTIVE", product: String = "FULL", tool: String = "FULL", current: Bool = true,
                   expiry: String? = nil, user: String? = nil) -> WebKeyGrant {
            WebKeyGrant(id: keyID, userId: user ?? uid, status: status, product: product,
                        toolProduct: tool, current: current, expiresAt: expiry)
        }
        expect(try grant().lease(serverDate: date, elapsed: 1, session: session) == 44, "lease uses monotonic elapsed time")
        for invalid in [grant(status: "REVOKED"), grant(status: "LOCKED"), grant(status: "EXPIRED"),
                        grant(status: "PENDING_ACTIVATION"), grant(product: "SKIN_CAMERA"), grant(tool: "SKIN_CAMERA"),
                        grant(current: false), grant(expiry: "invalid"), grant(expiry: "2026-12-18T09:59:59Z"), grant(user: UUID().uuidString)] {
            denied("invalid key must lock") { _ = try invalid.lease(serverDate: date, elapsed: 0, session: session) }
        }
        denied("stale response") { _ = try grant().lease(serverDate: date, elapsed: 45, session: session) }
        denied("invalid elapsed") { _ = try grant().lease(serverDate: date, elapsed: .nan, session: session) }
        let short = try grant(expiry: "2026-12-18T10:00:05.000Z").lease(serverDate: date, elapsed: 1, session: session)
        expect(short == 3, "expiry is based on server time")
        expect(try JSONDecoder().decode(WebKeySession.self, from: session.validatedGameData()).uid == uid, "original session format")
        var broken = session; broken.cookies["wk_user_refresh"] = "token;other=value"
        denied("cookie injection") { _ = try broken.validatedGameData() }
        broken = session; broken.apiBase = "https://example.invalid/api"
        denied("foreign API") { _ = try broken.validatedGameData() }
        broken = session; broken.cookies.removeValue(forKey: "wk_user_refresh")
        denied("missing refresh") { _ = try broken.validatedGameData() }

        let manager = FileManager.default
        let temporary = manager.temporaryDirectory.appendingPathComponent("ipavitvang-test-" + UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: temporary) }
        let folder = temporary.appendingPathComponent("selected", isDirectory: true)
        let backup = temporary.appendingPathComponent("backups", isDirectory: true)
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        let data = try Data(contentsOf: URL(fileURLWithPath: "ThreeOneOSFive/Vitvang/VitvangR8.payload"))
        var project = try PropertyListDecoder().decode(PatchProject.self, from: data)
        project.rules.append(PatchRule(bundleID: "com.garena.game.kgvn", relativePath: VitvangConfiguration.gameSessionPath,
                                       replacementFilename: "session.json", replacementData: try session.validatedGameData()))
        project = try VitvangFolderProject.relative(project)
        expect(project.rules[0].relativePath.hasPrefix("Resources/1.64.1/"), "selected folder is Documents-equivalent")
        expect(!project.rules.contains(where: { $0.relativePath.hasPrefix("Documents/") }), "no nested Documents directory")
        for rule in project.rules.dropLast() {
            let target = folder.appendingPathComponent(rule.relativePath)
            try manager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("ORIGINAL".utf8).write(to: target)
        }
        let resolver: (String) throws -> URL = { _ in folder }
        denied("mid-transaction failure") {
            _ = try PatchTransaction.apply(project: project, backupRoot: backup, containerResolver: resolver,
                                           beforeWrite: { if $0 == 3 { throw VitvangError.denied("Injected write failure") } })
        }
        for rule in project.rules.dropLast() {
            expect(try Data(contentsOf: folder.appendingPathComponent(rule.relativePath)) == Data("ORIGINAL".utf8), "rollback original bytes")
        }
        expect(PatchTransaction.latestReceipt(projectID: project.id, backupRoot: backup) == nil, "failed transaction is not active")
        let receipt = try PatchTransaction.apply(project: project, backupRoot: backup, containerResolver: resolver)
        for rule in project.rules {
            expect(try Data(contentsOf: folder.appendingPathComponent(rule.relativePath)) == rule.replacementData, "applied bytes")
        }
        denied("double apply must not overwrite backup") { _ = try PatchTransaction.apply(project: project, backupRoot: backup, containerResolver: resolver) }
        let sessionURL = folder.appendingPathComponent("vitvang_webkey_session_v2.json")
        try Data("ROTATED_GAME_SESSION".utf8).write(to: sessionURL)
        let inspection = try PatchTransaction.inspectRestore(receipt: receipt, containerResolver: resolver)
        expect(inspection.changedTargets.count == 1 && inspection.changedTargets[0].relativePath == "vitvang_webkey_session_v2.json", "session rotation detected")
        denied("changed target requires explicit handling") { try PatchTransaction.restore(receipt: receipt, containerResolver: resolver) }
        try PatchTransaction.restore(receipt: receipt, allowChangedTargets: true, containerResolver: resolver)
        for rule in project.rules.dropLast() {
            expect(try Data(contentsOf: folder.appendingPathComponent(rule.relativePath)) == Data("ORIGINAL".utf8), "restore original bytes")
        }
        expect(!manager.fileExists(atPath: sessionURL.path), "new session removed on restore")
        denied("directory traversal") { _ = try PatchPathValidator.resolveContainedTargetURL(relativePath: "../outside", containerRoot: folder) }
        print("PASS \(checks) policy, R8 byte preservation, rollback and restore checks")
    }
}
