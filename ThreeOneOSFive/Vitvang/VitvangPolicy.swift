import Foundation

enum VitvangConfiguration {
    static let gameBundleID = "com.garena.game.kgvn"
    static let resourceDirectory = "Documents/Resources/1.64.1"
    static let maximumLease: TimeInterval = 45
}

enum VitvangError: LocalizedError {
    case denied(String)
    var errorDescription: String? {
        switch self { case .denied(let message): return message }
    }
}

enum VitvangFolderProject {
    // Files exposes the selected Documents-equivalent directory itself.
    // Remove only that one known prefix; every remaining path is validated.
    static func relative(_ project: PatchProject) throws -> PatchProject {
        guard project.allBundleIdentifiers == [VitvangConfiguration.gameBundleID],
              project.rules.count == 7,
              project.rules.allSatisfy({ $0.relativePath.hasPrefix(VitvangConfiguration.resourceDirectory + "/") }) else {
            throw PatchPackageError.invalidProject
        }
        var result = project
        func strip(_ path: String) throws -> String {
            guard path.hasPrefix("Documents/") else { throw PatchPackageError.unsafeTargetPath }
            return try PatchPathValidator.canonicalRelativePath(String(path.dropFirst("Documents/".count)))
        }
        result.directories = try result.directories.filter { $0.relativePath != "Documents" }.map { original in
            var item = original; item.relativePath = try strip(item.relativePath); return item
        }
        result.rules = try result.rules.map { original in
            var item = original; item.relativePath = try strip(item.relativePath); return item
        }
        return result
    }
}
