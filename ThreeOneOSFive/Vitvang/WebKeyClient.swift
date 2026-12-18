import Foundation
import Security

private final class NoWebKeyRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

private enum SessionVault {
    private static let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "ipavitvang.webkey.native.v1",
        kSecAttrAccount as String: "session"
    ]

    static func read() throws -> WebKeySession? {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else {
            throw VitvangError.denied("Không đọc được phiên đã lưu trong Keychain.")
        }
        return try JSONDecoder().decode(WebKeySession.self, from: data)
    }

    static func save(_ session: WebKeySession) throws {
        let attributes: [String: Any] = [
            kSecValueData as String: try JSONEncoder().encode(session),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            attributes.forEach { item[$0.key] = $0.value }
            guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else {
                throw VitvangError.denied("Không lưu được phiên đăng nhập trong Keychain.")
            }
        } else if status != errSecSuccess {
            throw VitvangError.denied("Không cập nhật được phiên đăng nhập trong Keychain.")
        }
    }

    static func clear() throws {
        let result = SecItemDelete(query as CFDictionary)
        guard result == errSecSuccess || result == errSecItemNotFound else {
            throw VitvangError.denied("Không xóa được phiên trong Keychain.")
        }
    }
}

private struct WebKeyAPIError: Error {
    let code: String
    let status: Int
}

@MainActor
final class WebKeyClient {
    private(set) var session = WebKeySession()
    private let transport: URLSession
    private var csrf: String?

    init() {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.timeoutIntervalForRequest = 25
        config.timeoutIntervalForResource = 30
        transport = URLSession(configuration: config, delegate: NoWebKeyRedirects(), delegateQueue: nil)
    }

    func load() throws {
        session = try SessionVault.read() ?? WebKeySession()
        guard session.apiBase == VitvangConfiguration.apiBase.absoluteString, session.version == 2 else {
            throw VitvangError.denied("Phiên đã lưu không thuộc máy chủ key hiện tại.")
        }
    }

    func requireBackend() async throws {
        let (data, _, _) = try await request("GET", "/auth/native-capabilities")
        guard (data["protocol"] as? Int) == 1,
              data["product"] as? String == VitvangConfiguration.product,
              data["independentGameSession"] as? Bool == true else {
            throw VitvangError.denied("Máy chủ chưa hỗ trợ ipavitvang. Cần cài phần tích hợp backend trước khi đăng nhập.")
        }
    }

    func login(key: String) async throws -> TimeInterval {
        // Detect missing backend BEFORE consuming a single-use key.
        try await requireBackend()
        if session.cookies["wk_user_refresh"] != nil {
            throw VitvangError.denied("Đang có phiên đã lưu. Kiểm tra lại phiên hoặc đăng xuất trước khi nhập key mới.")
        }
        let (data, _, _) = try await post("/auth/login", body: ["key": key.trimmingCharacters(in: .whitespacesAndNewlines)])
        guard let uid = data["id"] as? String, UUID(uuidString: uid) != nil,
              data["kind"] as? String == "user", data["status"] as? String == "ACTIVE" else {
            throw VitvangError.denied("Máy chủ chưa xác nhận tài khoản hoạt động.")
        }
        session.uid = uid
        // Never submit this key again automatically if /keys/me subsequently fails.
        try SessionVault.save(session)
        return try await check()
    }

    func check() async throws -> TimeInterval {
        let result: ([String: Any], Date, TimeInterval)
        do {
            result = try await request("GET", "/keys/me")
        } catch let error as WebKeyAPIError where error.code == "ACCESS_EXPIRED" {
            _ = try await post("/auth/refresh", body: [:])
            result = try await request("GET", "/keys/me")
        }
        let raw = try JSONSerialization.data(withJSONObject: result.0)
        let grant = try JSONDecoder().decode(WebKeyGrant.self, from: raw)
        let lease = try grant.lease(serverDate: result.1, elapsed: result.2, session: session)
        session.uid = grant.userId
        session.keyId = grant.id
        _ = try session.validatedGameData()
        try SessionVault.save(session)
        return lease
    }

    func makeGameSession() async throws -> WebKeySession {
        let (data, _, _) = try await post("/auth/game-session", body: [:])
        let raw = try JSONSerialization.data(withJSONObject: data)
        let game = try JSONDecoder().decode(WebKeySession.self, from: raw)
        _ = try game.validatedGameData()
        guard game.uid == session.uid, game.keyId == session.keyId,
              game.cookies["wk_user_refresh"] != session.cookies["wk_user_refresh"] else {
            throw VitvangError.denied("Máy chủ chưa cấp phiên riêng cho game.")
        }
        return game
    }

    func logout() async throws {
        _ = try await post("/auth/logout", body: [:])
        try SessionVault.clear()
        session = WebKeySession()
        csrf = nil
    }

    private func post(_ path: String, body: [String: Any]) async throws -> ([String: Any], Date, TimeInterval) {
        let (data, _, _) = try await request("GET", "/auth/csrf")
        guard let value = data["csrfToken"] as? String, !value.isEmpty,
              session.cookies["wk_csrf"] == value else {
            throw VitvangError.denied("Không xác minh được mã CSRF của máy chủ.")
        }
        csrf = value
        return try await request("POST", path, body: body)
    }

    private func request(_ method: String, _ path: String, body: [String: Any]? = nil) async throws -> ([String: Any], Date, TimeInterval) {
        let url = URL(string: VitvangConfiguration.apiBase.absoluteString + path)!
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        request.setValue(VitvangConfiguration.product, forHTTPHeaderField: "X-Webkey-Product")
        let cookies = session.cookies.filter { name, _ in name != "wk_user_refresh" || path.hasPrefix("/auth/") }
        request.setValue(cookies.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "; "), forHTTPHeaderField: "Cookie")
        if let body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue(csrf, forHTTPHeaderField: "X-CSRF-Token")
        }
        let started = ProcessInfo.processInfo.systemUptime
        let (bytes, response) = try await transport.data(for: request)
        let elapsed = ProcessInfo.processInfo.systemUptime - started
        guard let http = response as? HTTPURLResponse, http.url == url,
              !(300..<400).contains(http.statusCode), bytes.count <= 1024 * 1024 else {
            throw VitvangError.denied("API trả về địa chỉ hoặc dữ liệu không hợp lệ.")
        }
        // Preserve rotated cookies even if a later decode/check fails.
        let headers = http.allHeaderFields.reduce(into: [String: String]()) { result, pair in
            result[String(describing: pair.key)] = String(describing: pair.value)
        }
        for cookie in HTTPCookie.cookies(withResponseHeaderFields: headers, for: url)
        where ["wk_csrf", "wk_user_access", "wk_user_refresh"].contains(cookie.name) {
            session.cookies[cookie.name] = cookie.value.isEmpty ? nil : cookie.value
        }
        try SessionVault.save(session)
        guard let envelope = try JSONSerialization.jsonObject(with: bytes) as? [String: Any] else {
            throw VitvangError.denied("Phản hồi API không đúng định dạng.")
        }
        guard (200..<300).contains(http.statusCode), envelope["success"] as? Bool == true else {
            throw WebKeyAPIError(code: envelope["code"] as? String ?? "API_ERROR", status: http.statusCode)
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        guard let header = http.value(forHTTPHeaderField: "Date"), let date = formatter.date(from: header),
              let data = envelope["data"] as? [String: Any] else {
            throw VitvangError.denied("Không xác minh được thời gian hoặc dữ liệu máy chủ.")
        }
        return (data, date, elapsed)
    }

    static func displayError(_ error: Error) -> String {
        if let error = error as? WebKeyAPIError {
            switch error.code {
            case "KEY_ALREADY_USED": return "Key đã dùng để đăng nhập. Kiểm tra phiên đã lưu hoặc đổi key trên web."
            case "KEY_PRODUCT_REQUIRED": return "Cần key Full 10.000đ; key Skin / Cam không mở bản này."
            case "KEY_EXPIRED": return "Key đã hết hạn."
            case "KEY_REVOKED", "KEY_REPLACED", "KEY_LOCKED", "USER_LOCKED": return "Key hoặc tài khoản đã mất quyền sử dụng."
            case "INVALID_SESSION", "UNAUTHORIZED": return "Phiên đã kết thúc. Đăng xuất rồi đăng nhập bằng key mới."
            default:
                if error.status == 404 { return "Máy chủ chưa cài phần tích hợp ipavitvang trong thư mục backend-integration." }
                return "Chưa xác minh được key với máy chủ (\(error.code))."
            }
        }
        if let error = error as? VitvangError { return error.localizedDescription }
        return "Chưa hoàn tất thao tác. Kiểm tra mạng, dữ liệu game và quyền truy cập rồi thử lại."
    }
}
