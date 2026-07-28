import Foundation

enum KimiUsageConnector {
    private static let endpoint = URL(string: "https://api.kimi.com/coding/v1/usages")!

    static func fetch(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        session: URLSession = .shared
    ) async throws -> ProviderSnapshot {
        let credentialsURL = homeDirectory
            .appendingPathComponent(".kimi-code", isDirectory: true)
            .appendingPathComponent("credentials", isDirectory: true)
            .appendingPathComponent("kimi-code.json")
        guard let data = try? Data(contentsOf: credentialsURL),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let token = root["access_token"] as? String,
              !token.isEmpty else {
            throw CLIUsageError.providerUnavailable("Kimi CLI is not signed in")
        }

        if let expiry = epoch(root["expires_at"]), expiry <= Date().timeIntervalSince1970 + 60 {
            throw CLIUsageError.providerUnavailable("Kimi CLI login has expired; run `kimi` to sign in again")
        }

        let deviceURL = homeDirectory
            .appendingPathComponent(".kimi-code", isDirectory: true)
            .appendingPathComponent("device_id")
        let deviceID = (try? String(contentsOf: deviceURL, encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let deviceID, !deviceID.isEmpty else {
            throw CLIUsageError.providerUnavailable("Kimi CLI device identity is missing; run `kimi` once")
        }

        var request = URLRequest(url: endpoint)
        request.timeoutInterval = 12
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("TokenMaxxx/1.0", forHTTPHeaderField: "User-Agent")
        request.setValue("kimi_code_cli", forHTTPHeaderField: "X-Msh-Platform")
        request.setValue("1.0", forHTTPHeaderField: "X-Msh-Version")
        request.setValue(deviceID, forHTTPHeaderField: "X-Msh-Device-Id")
        request.setValue(ProcessInfo.processInfo.hostName, forHTTPHeaderField: "X-Msh-Device-Name")
        request.setValue("macOS \(ProcessInfo.processInfo.operatingSystemVersionString)", forHTTPHeaderField: "X-Msh-Device-Model")
        request.setValue(ProcessInfo.processInfo.operatingSystemVersionString, forHTTPHeaderField: "X-Msh-Os-Version")

        let (responseData, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw CLIUsageError.providerUnavailable("Kimi usage request failed (HTTP \(status))")
        }
        return try parse(responseData)
    }

    static func parse(_ data: Data, now: Date = Date()) throws -> ProviderSnapshot {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let usage = root["usage"] as? [String: Any],
              let used = number(usage["used"]),
              let limit = number(usage["limit"]),
              limit > 0 else {
            throw CLIUsageError.outputNotRecognized("Kimi")
        }

        let reset = date(usage["resetTime"]) ?? now.addingTimeInterval(7 * 86_400)
        let primaryPercent = min(max(used / limit * 100, 0), 100)
        var secondary: SecondaryQuota?
        if let limits = root["limits"] as? [[String: Any]] {
            let shortWindow = limits.compactMap { item -> (duration: Double, used: Double, limit: Double, reset: Date?)? in
                guard let detail = item["detail"] as? [String: Any],
                      let itemUsed = number(detail["used"]),
                      let itemLimit = number(detail["limit"]), itemLimit > 0 else { return nil }
                let window = item["window"] as? [String: Any]
                let duration = number(window?["duration"]) ?? .greatestFiniteMagnitude
                return (duration, itemUsed, itemLimit, date(detail["resetTime"]))
            }.min(by: { $0.duration < $1.duration })
            if let shortWindow {
                secondary = SecondaryQuota(
                    label: shortWindow.duration == 300 ? "5-hour limit" : "Short-term limit",
                    usedPercent: min(max(shortWindow.used / shortWindow.limit * 100, 0), 100),
                    resetDate: shortWindow.reset ?? now.addingTimeInterval(shortWindow.duration * 60)
                )
            }
        }

        return ProviderSnapshot(
            provider: .kimi,
            usedPercent: primaryPercent,
            resetDate: reset,
            period: .weekly,
            accountLabel: "Kimi Code",
            secondaryQuota: secondary
        )
    }

    private static func number(_ value: Any?) -> Double? {
        if let number = value as? NSNumber { return number.doubleValue }
        if let string = value as? String { return Double(string) }
        return nil
    }

    private static func epoch(_ value: Any?) -> TimeInterval? {
        number(value)
    }

    private static func date(_ value: Any?) -> Date? {
        guard let raw = value as? String else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let result = formatter.date(from: raw) { return result }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: raw)
    }
}
