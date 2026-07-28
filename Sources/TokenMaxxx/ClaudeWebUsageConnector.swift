import Foundation
import Security

enum ClaudeWebUsageConnector {
    private static let baseURL = "https://claude.ai/api"

    static func fetch(
        sessionKey: String,
        session: URLSession? = nil
    ) async throws -> ProviderSnapshot {
        let client = session ?? ephemeralSession()
        let organizationsData = try await request(
            path: "/organizations",
            sessionKey: sessionKey,
            session: client
        )
        let organizations = try JSONDecoder().decode([Organization].self, from: organizationsData)
        guard let organization = organizations.first(where: \.hasChatCapability)
            ?? organizations.first(where: { !$0.isAPIOnly })
            ?? organizations.first else {
            throw ClaudeWebUsageError.noOrganization
        }

        let usageData = try await request(
            path: "/organizations/\(organization.uuid)/usage",
            sessionKey: ClaudeWebSessionStore.load() ?? sessionKey,
            session: client
        )
        let usage = try parse(usageData)
        let accountData = try? await request(
            path: "/account",
            sessionKey: ClaudeWebSessionStore.load() ?? sessionKey,
            session: client
        )
        let email = accountData.flatMap(accountEmail)
        return ProviderSnapshot(
            provider: usage.provider,
            usedPercent: usage.usedPercent,
            resetDate: usage.resetDate,
            period: usage.period,
            accountLabel: email,
            secondaryQuota: usage.secondaryQuota
        )
    }

    static func parse(_ data: Data, now: Date = Date()) throws -> ProviderSnapshot {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let weekly = root["seven_day"] as? [String: Any],
              let weeklyUsed = number(weekly["utilization"]) else {
            throw ClaudeWebUsageError.invalidResponse
        }

        let weeklyReset = date(weekly["resets_at"] as? String)
            ?? now.addingTimeInterval(7 * 86_400)
        var secondary: SecondaryQuota?
        if let short = root["five_hour"] as? [String: Any],
           let shortUsed = number(short["utilization"]) {
            secondary = SecondaryQuota(
                label: "Current session",
                usedPercent: clamp(shortUsed),
                resetDate: date(short["resets_at"] as? String) ?? now.addingTimeInterval(5 * 3_600)
            )
        }

        return ProviderSnapshot(
            provider: .claude,
            usedPercent: clamp(weeklyUsed),
            resetDate: weeklyReset,
            period: .weekly,
            accountLabel: nil,
            secondaryQuota: secondary
        )
    }

    static func accountEmail(from data: Data) -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        let rawEmail = (root["email_address"] as? String) ?? (root["email"] as? String)
        let email = rawEmail?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return email.contains("@") ? email : nil
    }

    private static func request(
        path: String,
        sessionKey: String,
        session: URLSession
    ) async throws -> Data {
        guard let url = URL(string: baseURL + path) else {
            throw ClaudeWebUsageError.invalidResponse
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 15
        request.setValue("sessionKey=\(sessionKey)", forHTTPHeaderField: "Cookie")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("TokenMaxxx/0.4", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw ClaudeWebUsageError.invalidResponse
        }
        if let renewedKey = renewedSessionKey(from: http) {
            try? ClaudeWebSessionStore.save(renewedKey)
        }
        switch http.statusCode {
        case 200:
            return data
        case 401, 403:
            throw ClaudeWebUsageError.unauthorized
        case 429:
            throw ClaudeWebUsageError.rateLimited
        default:
            throw ClaudeWebUsageError.serverError(http.statusCode)
        }
    }

    private static func renewedSessionKey(from response: HTTPURLResponse) -> String? {
        for (rawKey, rawValue) in response.allHeaderFields {
            guard String(describing: rawKey).caseInsensitiveCompare("Set-Cookie") == .orderedSame else {
                continue
            }
            let value = String(describing: rawValue)
            guard let match = value.range(
                of: #"(?i)(?:^|[,\s])sessionKey=([^;,\s]+)"#,
                options: .regularExpression
            ) else { continue }
            let cookie = String(value[match])
            guard let separator = cookie.firstIndex(of: "=") else { continue }
            let key = String(cookie[cookie.index(after: separator)...])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if key.hasPrefix("sk-ant-") { return key }
        }
        return nil
    }

    private static func ephemeralSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }

    private static func number(_ value: Any?) -> Double? {
        if let value = value as? NSNumber { return value.doubleValue }
        if let value = value as? String { return Double(value) }
        return nil
    }

    private static func clamp(_ value: Double) -> Double {
        min(max(value, 0), 100)
    }

    private static func date(_ raw: String?) -> Date? {
        guard let raw else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let result = formatter.date(from: raw) { return result }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: raw)
    }

    private struct Organization: Decodable {
        let uuid: String
        let capabilities: [String]?

        var normalizedCapabilities: Set<String> {
            Set((capabilities ?? []).map { $0.lowercased() })
        }

        var hasChatCapability: Bool { normalizedCapabilities.contains("chat") }
        var isAPIOnly: Bool {
            !normalizedCapabilities.isEmpty && normalizedCapabilities == ["api"]
        }
    }
}

enum ClaudeWebUsageError: LocalizedError {
    case unauthorized
    case rateLimited
    case noOrganization
    case invalidResponse
    case serverError(Int)

    var errorDescription: String? {
        switch self {
        case .unauthorized: "Claude web session expired; reconnect in Settings"
        case .rateLimited: "Claude usage is rate limited; try again in a few minutes"
        case .noOrganization: "Claude account has no subscription organization"
        case .invalidResponse: "Claude web usage response changed; reconnect or update TokenMaxxx"
        case .serverError(let status): "Claude web usage request failed (HTTP \(status))"
        }
    }
}

enum ClaudeWebSessionStore {
    private static let service = "app.tokengauge.claude-web"
    private static let account = "secondary"

    static var hasSession: Bool { load() != nil }

    static func load() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              let value = String(data: data, encoding: .utf8),
              value.hasPrefix("sk-ant-") else { return nil }
        return value
    }

    static func save(_ rawValue: String) throws {
        let normalized = normalize(rawValue)
        guard normalized.hasPrefix("sk-ant-") else {
            throw ClaudeWebSessionStoreError.invalidSession
        }
        let data = Data(normalized.utf8)
        let identity: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let updateStatus = SecItemUpdate(
            identity as CFDictionary,
            [kSecValueData as String: data] as CFDictionary
        )
        if updateStatus == errSecSuccess { return }
        guard updateStatus == errSecItemNotFound else {
            throw ClaudeWebSessionStoreError.keychain(updateStatus)
        }
        var item = identity
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let addStatus = SecItemAdd(item as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw ClaudeWebSessionStoreError.keychain(addStatus)
        }
    }

    static func delete() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }

    private static func normalize(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.lowercased().hasPrefix("sessionkey=") {
            value = String(value.dropFirst("sessionKey=".count))
        }
        return value
    }
}

enum ClaudeWebSessionStoreError: LocalizedError {
    case invalidSession
    case keychain(OSStatus)

    var errorDescription: String? {
        switch self {
        case .invalidSession: "Claude did not provide a valid web session"
        case .keychain(let status): "Could not secure the Claude session in Keychain (\(status))"
        }
    }
}
