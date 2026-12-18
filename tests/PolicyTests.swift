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
        let manager = FileManager.default
        let temporary = manager.temporaryDirectory.appendingPathComponent("ipavitvang-test-" + UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: temporary) }
        let folder = temporary.appendingPathComponent("selected", isDirectory: true)
        let backup = temporary.appendingPathComponent("backups", isDirectory: true)
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        let data = try Data(contentsOf: URL(fileURLWithPath: "ThreeOneOSFive/Vitvang/VitvangR8.payload"))
        let original = try PropertyListDecoder().decode(PatchProject.self, from: data)
        let project = try VitvangFolderProject.relative(original)
        let paths = Set(project.rules.map(\.relativePath))
        let sessionName = "vitvang_webkey_session_v2.json"
        let sessionURL = folder.appendingPathComponent(sessionName)
        expect(paths.count == 7 && !paths.contains(sessionName), "only R8 resources are patch targets")
        var invalid = original
        invalid.rules[0].relativePath = "Documents/" + sessionName
        denied("non-resource target") { _ = try VitvangFolderProject.relative(invalid) }
        expect(project.rules[0].relativePath.hasPrefix("Resources/1.64.1/"), "selected folder is Documents-equivalent")
        expect(!project.rules.contains(where: { $0.relativePath.hasPrefix("Documents/") }), "no nested Documents directory")
        for rule in project.rules {
            let target = folder.appendingPathComponent(rule.relativePath)
            try manager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("ORIGINAL".utf8).write(to: target)
        }
        expect(try ResourceFolder.find(in: folder, project: project) == [""], "direct selection")
        expect(try ResourceFolder.find(in: temporary, project: project) == ["selected"], "discover child")
        let copy = temporary.appendingPathComponent("Archive/Documents")
        try manager.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
        try manager.copyItem(at: folder, to: copy)
        try manager.createSymbolicLink(at: temporary.appendingPathComponent("Link"), withDestinationURL: folder)
        expect(try ResourceFolder.find(in: temporary, project: project) == ["Archive/Documents", "selected"], "multiple copies and symlink exclusion")
        expect(try ResourceFolder.find(in: temporary, project: project, saved: "selected") == ["selected"], "remember chosen copy")
        denied("missing saved folder must not switch copies") { _ = try ResourceFolder.find(in: temporary, project: project, saved: "missing") }
        let resolver: (String) throws -> URL = { _ in folder }
        denied("mid-transaction failure") {
            _ = try PatchTransaction.apply(project: project, backupRoot: backup, containerResolver: resolver,
                                           beforeWrite: { if $0 == 3 { throw VitvangError.denied("Injected write failure") } })
        }
        for rule in project.rules {
            expect(try Data(contentsOf: folder.appendingPathComponent(rule.relativePath)) == Data("ORIGINAL".utf8), "rollback original bytes")
        }
        expect(PatchTransaction.latestReceipt(projectID: project.id, backupRoot: backup) == nil, "failed transaction is not active")
        let receipt = try PatchTransaction.apply(project: project, backupRoot: backup, containerResolver: resolver)
        for rule in project.rules {
            expect(try Data(contentsOf: folder.appendingPathComponent(rule.relativePath)) == rule.replacementData, "applied bytes")
        }
        expect(try ResourceFolder.find(in: temporary, project: project, restoring: receipt) == ["selected"], "restore to recorded folder")
        denied("double apply must not overwrite backup") { _ = try PatchTransaction.apply(project: project, backupRoot: backup, containerResolver: resolver) }
        expect(!manager.fileExists(atPath: sessionURL.path), "patch does not create game session")
        let current = Data("GAME_OWNED_DATA".utf8)
        try current.write(to: sessionURL)
        let resource = folder.appendingPathComponent(project.rules[0].relativePath)
        try Data("USER_EDIT".utf8).write(to: resource)
        denied("modified resource protected") {
            try PatchTransaction.restore(receipt: receipt, resourcePaths: paths, containerResolver: resolver)
        }
        try project.rules[0].replacementData.write(to: resource)
        try PatchTransaction.restore(receipt: receipt, resourcePaths: paths, containerResolver: resolver)
        for rule in project.rules {
            expect(try Data(contentsOf: folder.appendingPathComponent(rule.relativePath)) == Data("ORIGINAL".utf8), "restore original bytes")
        }
        expect(try Data(contentsOf: sessionURL) == current, "session created by game survives restore")
        let second = try PatchTransaction.apply(project: project, backupRoot: backup, containerResolver: resolver)
        expect(try Data(contentsOf: sessionURL) == current, "existing session survives patch")
        try PatchTransaction.restore(receipt: second, resourcePaths: paths, containerResolver: resolver)
        var legacy = project
        legacy.rules.append(PatchRule(bundleID: VitvangConfiguration.gameBundleID, relativePath: sessionName,
                                     replacementFilename: sessionName, replacementData: Data("OLD".utf8)))
        let old = try PatchTransaction.apply(project: legacy, backupRoot: backup, containerResolver: resolver)
        let updated = Data("GAME_UPDATED_DATA".utf8)
        try updated.write(to: sessionURL)
        try PatchTransaction.restore(receipt: old, resourcePaths: paths, containerResolver: resolver)
        expect(try Data(contentsOf: sessionURL) == updated, "legacy restore preserves game-owned data")
        expect(try Data(contentsOf: resource) == Data("ORIGINAL".utf8), "legacy restore recovers resources")
        denied("directory traversal") { _ = try PatchPathValidator.resolveContainedTargetURL(relativePath: "../outside", containerRoot: folder) }
        print("PASS \(checks) session isolation, R8 byte preservation, rollback and restore checks")
    }
}
