import Foundation

enum VitvangConfiguration {
    static let gameBundleID = "com.garena.game.kgvn"
    static let resourceDirectory = "Documents/Resources/1.64.1"
}

// Paths are relative to the URL granted by Files. Never walk up from it.
enum ResourceFolder {
    private static func hasType(_ url: URL, _ type: FileAttributeType) -> Bool {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        return attributes?[.type] as? FileAttributeType == type
    }

    static func resolve(in scope: URL, path: String) throws -> URL {
        guard scope.isFileURL, hasType(scope, .typeDirectory) else {
            throw VitvangError.denied("Không mở được thư mục. Hãy cấp lại quyền trong Tệp.")
        }
        if path.isEmpty { return scope }
        let parts = path.split(separator: "/")
        guard try PatchPathValidator.canonicalRelativePath(path) == path,
              parts.count == 1 || (parts.count == 2 && parts.last == "Documents") else {
            throw PatchPackageError.unsafeTargetPath
        }
        var folder = scope
        for part in parts {
            folder.appendPathComponent(String(part), isDirectory: true)
            guard hasType(folder, .typeDirectory) else {
                throw VitvangError.denied("Thư mục đã lưu không còn ở vị trí cũ. Hãy chọn lại trong Tệp.")
            }
        }
        return folder
    }

    static func containsResources(_ project: PatchProject, in folder: URL) -> Bool {
        guard project.rules.count == 7 else { return false }
        var checked = Set<URL>()
        for rule in project.rules {
            guard let path = try? PatchPathValidator.canonicalRelativePath(rule.relativePath) else { return false }
            let parts = path.split(separator: "/")
            var cursor = folder
            for part in parts.dropLast() {
                cursor.appendPathComponent(String(part), isDirectory: true)
                if checked.insert(cursor).inserted && !hasType(cursor, .typeDirectory) { return false }
            }
            guard let name = parts.last,
                  hasType(cursor.appendingPathComponent(String(name)), .typeRegular) else { return false }
        }
        return true
    }

    static func find(in scope: URL, project: PatchProject, saved: String? = nil,
                     restoring: PatchTransactionReceipt? = nil) throws -> [String] {
        func matches(_ path: String) -> Bool {
            guard let folder = try? resolve(in: scope, path: path) else { return false }
            if let restoring {
                // A failed transaction may have left an incomplete set of files.
                return PatchTransaction.matchesFolder(folder, receipt: restoring)
            }
            return containsResources(project, in: folder)
        }
        // A missing saved target must never silently switch to a different copy.
        if let saved {
            guard matches(saved) else {
                throw VitvangError.denied("Không nhận diện được thư mục đã lưu. Hãy kiểm tra quyền và chọn lại dữ liệu Liên Quân.")
            }
            return [saved]
        }
        _ = try resolve(in: scope, path: "")
        if matches("") { return [""] }
        let children = try FileManager.default.contentsOfDirectory(at: scope,
            includingPropertiesForKeys: nil, options: [.skipsHiddenFiles, .skipsPackageDescendants])
        var matchesFound: [String] = []
        for child in children where hasType(child, .typeDirectory) {
            let name = child.lastPathComponent
            if matches(name) { matchesFound.append(name) }
            if name != "Documents", matches(name + "/Documents") {
                matchesFound.append(name + "/Documents")
            }
        }
        guard !matchesFound.isEmpty else {
            if restoring != nil {
                throw VitvangError.denied("Không tìm thấy thư mục khớp với bản sao lưu. Hãy chọn lại thư mục đã patch.")
            }
            throw VitvangError.denied("Không tìm thấy đủ 7 tệp Liên Quân trong Resources/1.64.1. Chọn thư mục chứa Resources hoặc thư mục cha.")
        }
        return matchesFound.sorted()
    }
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
