import Foundation

enum VitvangConfiguration {
    static let apiBase = URL(string: "https://thiepmoicuoi.click/api")!
    static let purchaseURL = URL(string: "https://thiepmoicuoi.click")!
    static let gameBundleID = "com.garena.game.kgvn"
    static let gameSessionPath = "Documents/vitvang_webkey_session_v2.json"
    static let resourceDirectory = "Documents/Resources/1.64.1"
    static let product = "FULL"
    static let maximumLease: TimeInterval = 45
}

enum VitvangError: LocalizedError {
    case denied(String)
    var errorDescription: String? {
        switch self { case .denied(let message): return message }
    }
}

struct WebKeySession: Codable {
    var version = 2
    var apiBase = VitvangConfiguration.apiBase.absoluteString
    var uid = ""
    var keyId = ""
    var cookies: [String: String] = [:]

    func validatedGameData() throws -> Data {
        guard version == 2, apiBase == VitvangConfiguration.apiBase.absoluteString,
              UUID(uuidString: uid) != nil, UUID(uuidString: keyId) != nil,
              let access = cookies["wk_user_access"], !access.isEmpty,
              let refresh = cookies["wk_user_refresh"], !refresh.isEmpty,
              cookies.keys.allSatisfy({ ["wk_csrf", "wk_user_access", "wk_user_refresh"].contains($0) }),
              cookies.values.allSatisfy({ value in
                  !value.isEmpty && value.utf8.count <= 8192 &&
                  value.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil &&
                  !value.contains(";") && !value.contains(",")
              }) else {
            throw VitvangError.denied("Phiên game không hợp lệ. Chưa ghi dữ liệu vào game.")
        }
        return try JSONEncoder().encode(self)
    }
}

struct WebKeyGrant: Codable {
    let id: String
    let userId: String
    let status: String
    let product: String
    let toolProduct: String
    let current: Bool
    let expiresAt: String?

    func lease(serverDate: Date, elapsed: TimeInterval, session: WebKeySession) throws -> TimeInterval {
        guard status == "ACTIVE", current,
              product == VitvangConfiguration.product, toolProduct == VitvangConfiguration.product,
              UUID(uuidString: id) != nil, UUID(uuidString: userId) != nil,
              (session.uid.isEmpty || session.uid == userId),
              (session.keyId.isEmpty || session.keyId == id),
              elapsed.isFinite, elapsed >= 0, elapsed < VitvangConfiguration.maximumLease else {
            throw VitvangError.denied("Cần key Full 10.000đ còn hiệu lực và phiên đăng nhập đầy đủ.")
        }
        var remaining = VitvangConfiguration.maximumLease - elapsed
        if let expiresAt {
            let fractional = ISO8601DateFormatter()
            fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            guard let expiry = fractional.date(from: expiresAt) ?? ISO8601DateFormatter().date(from: expiresAt) else {
                throw VitvangError.denied("Không xác minh được thời hạn key.")
            }
            remaining = min(remaining, expiry.timeIntervalSince(serverDate) - elapsed - 1)
        }
        guard remaining > 0 else { throw VitvangError.denied("Key đã hết hạn.") }
        return remaining
    }
}

enum VitvangFolderProject {
    // Files exposes the selected Documents-equivalent directory itself.
    // Remove only that one known prefix; every remaining path is validated.
    static func relative(_ project: PatchProject) throws -> PatchProject {
        guard project.allBundleIdentifiers == [VitvangConfiguration.gameBundleID] else {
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
