import Foundation
import AppKit
import Network
import CryptoKit
import Security

struct GoogleClient: Codable {
    var client_id: String; var client_secret: String?
    static func load(_ data: Data) throws -> Self {
        struct Envelope: Decodable { var installed: GoogleClient? }
        guard let client = try JSONDecoder().decode(Envelope.self, from: data).installed,
              client.client_id.hasSuffix(".apps.googleusercontent.com") else {
            throw BriefError.message("Нужен JSON OAuth-клиента типа Desktop app (ключ installed).")
        }
        return client
    }
}
struct GoogleTokens: Codable {
    var access_token: String; var refresh_token: String?; var expires_in: Double?; var expiresAt: Date?; var scope: String?; var accountKey: String?
}
enum Vault {
    static let service = "ru.briefing.desktop"
    static func read(_ account: String) -> Data? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account, kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var result: CFTypeRef?; guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess else { return nil }; return result as? Data
    }
    static func save(_ account: String, _ data: Data) throws {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
        var status = SecItemUpdate(q as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var item = q; item[kSecValueData as String] = data; item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw BriefError.message("Не удалось сохранить данные в Связке ключей (\(status)).") }
    }
    static func remove(_ account: String) { SecItemDelete([kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account] as CFDictionary) }
}
@MainActor final class GoogleAuth: ObservableObject {
    @Published var connected = false
    @Published var authorizing = false
    var client: GoogleClient?
    private var tokens: GoogleTokens?
    private var listener: NWListener?
    private var continuation: CheckedContinuation<String, Error>?
    private var timeout: Task<Void, Never>?
    private var refreshTask: Task<String, Error>?
    @Published private(set) var sessionID = UUID()
    var accountKey: String? { tokens?.accountKey }
    private var expectedState = ""
    private var redirect = ""
    var hasClient: Bool { client != nil }
    var hasPhotosAccess: Bool { tokens?.scope?.components(separatedBy: " ").contains("https://www.googleapis.com/auth/photospicker.mediaitems.readonly") == true }
    init(loadSavedCredentials: Bool = true) {
        guard loadSavedCredentials else { return }
        client = Vault.read("google-client").flatMap { try? JSONDecoder().decode(GoogleClient.self, from: $0) }
        tokens = Vault.read("google-tokens").flatMap { try? JSONDecoder().decode(GoogleTokens.self, from: $0) }
        connected = tokens?.refresh_token != nil
    }
    func importClient(_ data: Data) throws {
        guard !authorizing else { throw BriefError.message("Сначала отмените текущий вход.") }
        let new = try GoogleClient.load(data)
        if client?.client_id != new.client_id { signOut() }
        try Vault.save("google-client", JSONEncoder().encode(new)); client = new; objectWillChange.send()
    }
    static func form(_ values: [String: String]) -> Data {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        return values.sorted { $0.key < $1.key }.map { "\($0.key.addingPercentEncoding(withAllowedCharacters: allowed)!)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed)!)" }.joined(separator: "&").data(using: .utf8)!
    }
    private func exchange(_ values: [String: String]) async throws -> GoogleTokens {
        let stamp = sessionID
        let response = try await GoGoogle.send(url: URL(string: "https://oauth2.googleapis.com/token")!, method: "POST", token: "", form: values)
        guard sessionID == stamp else { throw BriefError.message("Вход отменён.") }
        if let message = response.error { throw BriefError.message(message) }
        let data = response.data ?? Data()
        guard response.status == 200 else {
            let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            if obj?["error"] as? String == "invalid_grant" { if values["grant_type"] == "refresh_token" { signOut() }; throw BriefError.message("Google завершил доступ. Войдите снова в настройках.") }
            throw BriefError.message("Google не разрешил вход. Проверьте OAuth-клиент, тестового пользователя и включённые API.")
        }
        var result = try JSONDecoder().decode(GoogleTokens.self, from: data)
        let renewing = values["grant_type"] == "refresh_token"
        if renewing {
            result.refresh_token = result.refresh_token ?? tokens?.refresh_token
            result.scope = result.scope ?? tokens?.scope
            result.accountKey = tokens?.accountKey
        } else {
            guard result.refresh_token != nil else { throw BriefError.message("Google не предоставил доступ для фоновой синхронизации. Повторите вход.") }
            result.accountKey = nil
        }
        result.expiresAt = Date().addingTimeInterval(result.expires_in ?? 3600)
        try Vault.save("google-tokens", JSONEncoder().encode(result))
        tokens = result
        if !renewing { refreshTask?.cancel(); refreshTask = nil; sessionID = UUID() }
        connected = true
        return result
    }
    func bindAccount(_ key: String, session: UUID) throws {
        guard sessionID == session, var value = tokens else { throw CancellationError() }
        value.accountKey = key
        try Vault.save("google-tokens", JSONEncoder().encode(value))
        tokens = value
    }
    func accessToken(for session: UUID, force: Bool) async throws -> String {
        guard session == sessionID, connected else { throw CancellationError() }
        let token = try await accessToken(force: force)
        guard session == sessionID, connected else { throw CancellationError() }
        return token
    }
    func accessToken(force: Bool = false) async throws -> String {
        if !force, let t = tokens, (t.expiresAt ?? .distantPast) > Date().addingTimeInterval(60) { return t.access_token }
        if let refreshTask { return try await refreshTask.value }
        guard let client, let refresh = tokens?.refresh_token else { throw BriefError.message("Подключите Google в настройках.") }
        let task = Task { () throws -> String in
            var p = ["client_id": client.client_id, "refresh_token": refresh, "grant_type": "refresh_token"]
            if let secret = client.client_secret { p["client_secret"] = secret }
            return try await exchange(p).access_token
        }
        let stamp = sessionID
        refreshTask = task
        defer { if sessionID == stamp { refreshTask = nil } }
        return try await task.value
    }
    func signIn(includePhotos: Bool = false) async throws {
        guard let client else { throw BriefError.message("Сначала импортируйте Google OAuth JSON.") }
        guard !authorizing else { return }
        authorizing = true; defer { authorizing = false }
        let verifier = Self.random(); expectedState = Self.random()
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URL
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        let server = try NWListener(using: parameters); listener = server
        let code: String = try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            server.newConnectionHandler = { [weak self] connection in Task { @MainActor in self?.receive(connection) } }
            server.stateUpdateHandler = { [weak self] state in
                Task { @MainActor in
                    guard let self else { return }
                    switch state {
                    case .ready:
                        guard let port = server.port else { self.finish(.failure(BriefError.message("Не удалось открыть локальный порт."))); return }
                        self.redirect = "http://127.0.0.1:\(port.rawValue)/oauth/callback"
                        var url = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
                        let scopes = "https://www.googleapis.com/auth/tasks https://www.googleapis.com/auth/calendar.events https://www.googleapis.com/auth/calendar.calendarlist.readonly https://www.googleapis.com/auth/gmail.modify" + (includePhotos || self.hasPhotosAccess ? " https://www.googleapis.com/auth/photospicker.mediaitems.readonly" : "")
                        url.queryItems = ["client_id": client.client_id, "redirect_uri": self.redirect, "response_type": "code", "scope": scopes, "access_type": "offline", "prompt": "consent", "state": self.expectedState, "code_challenge": challenge, "code_challenge_method": "S256"].map { URLQueryItem(name: $0.key, value: $0.value) }
                        if !NSWorkspace.shared.open(url.url!) { self.finish(.failure(BriefError.message("Не удалось открыть браузер для входа."))) }
                    case .failed(let error): self.finish(.failure(error))
                    default: break
                    }
                }
            }
            server.start(queue: .main)
            timeout = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 180_000_000_000)
                guard !Task.isCancelled else { return }
                self?.finish(.failure(BriefError.message("Время входа истекло. Попробуйте снова.")))
            }
        }
        var p = ["client_id": client.client_id, "code": code, "code_verifier": verifier, "redirect_uri": redirect, "grant_type": "authorization_code"]
        if let secret = client.client_secret { p["client_secret"] = secret }
        _ = try await exchange(p)
    }
    private func receive(_ connection: NWConnection) {
        connection.start(queue: .main)
        read(connection, accumulated: Data())
    }
    private func read(_ connection: NWConnection, accumulated: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] chunk, _, complete, error in
            Task { @MainActor in
                guard let self else { connection.cancel(); return }
                var all = accumulated; all.append(chunk ?? Data())
                guard all.count < 32768 else { connection.cancel(); return }
                let request = String(data: all, encoding: .utf8) ?? ""
                if !request.contains("\r\n\r\n"), !complete, error == nil { self.read(connection, accumulated: all); return }
                let target = request.components(separatedBy: " ").dropFirst().first ?? ""
                let url = URLComponents(string: "http://127.0.0.1" + target)
                let query = url?.queryItems ?? []
                let valid = request.hasPrefix("GET ") && url?.path == "/oauth/callback" && query.first(where: { $0.name == "state" })?.value == self.expectedState
                let code = query.first { $0.name == "code" }?.value
                let body = valid ? "<html><meta charset='utf-8'><body style='font:20px system-ui;padding:60px;color:#5743a9'>Вернитесь в приложение «blant».</body></html>" : "Invalid callback"
                let response = "HTTP/1.1 \(valid ? "200 OK" : "400 Bad Request")\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
                connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
                if valid {
                    if let code, !code.isEmpty { self.finish(.success(code)) }
                    else { self.finish(.failure(BriefError.message("Вход отменён или доступ не предоставлен."))) }
                }
            }
        }
    }
    private func finish(_ result: Result<String, Error>) {
        guard let c = continuation else { return }; continuation = nil
        timeout?.cancel(); timeout = nil; listener?.cancel(); listener = nil; c.resume(with: result)
    }
    func cancelSignIn() { finish(.failure(BriefError.message("Вход отменён."))) }
    func signOut() { cancelSignIn(); refreshTask?.cancel(); refreshTask = nil; tokens = nil; connected = false; sessionID = UUID(); Vault.remove("google-tokens") }
    private static func random() -> String {
        var bytes = [UInt8](repeating: 0, count: 32); _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes); return Data(bytes).base64URL
    }
}
