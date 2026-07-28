import Foundation

struct ProviderSnapshot: Sendable {
    let provider: Provider
    let usedPercent: Double
    let resetDate: Date
    let period: QuotaPeriod
    let accountLabel: String?
    let secondaryQuota: SecondaryQuota?
}

struct ProviderSyncOutcome: Sendable {
    let provider: Provider
    let accountIndex: Int
    let snapshot: ProviderSnapshot?
    let message: String?

    init(provider: Provider, accountIndex: Int = 0, snapshot: ProviderSnapshot?, message: String?) {
        self.provider = provider
        self.accountIndex = accountIndex
        self.snapshot = snapshot
        self.message = message
    }
}

enum CLIUsageError: LocalizedError {
    case executableMissing(String)
    case connectorMissing(String)
    case commandFailed(String)
    case outputNotRecognized(String)
    case providerUnavailable(String)

    var errorDescription: String? {
        switch self {
        case .executableMissing(let name): "\(name) CLI was not found"
        case .connectorMissing(let name): "Connector \(name) is missing"
        case .commandFailed(let name): "\(name) CLI did not respond"
        case .outputNotRecognized(let name): "\(name) did not expose usage data"
        case .providerUnavailable(let message): message
        }
    }
}

final class CLIUsageService: @unchecked Sendable {
    func fetchAll(accounts: [UsageAccount] = []) async -> [ProviderSyncOutcome] {
        let geminiCount = max(1, accounts.filter { $0.provider == .gemini }.count)
        return await withTaskGroup(of: ProviderSyncOutcome.self) { group in
            for provider in Provider.allCases {
                if provider == .gemini {
                    for index in 0..<geminiCount {
                        group.addTask {
                            do {
                                let executable = ExecutableLocator.path(for: .gemini)
                                let snapshot = try await AntigravityUsageConnector.fetch(accountIndex: index, executablePath: executable)
                                return ProviderSyncOutcome(
                                    provider: .gemini,
                                    accountIndex: index,
                                    snapshot: snapshot,
                                    message: nil
                                )
                            } catch {
                                return ProviderSyncOutcome(
                                    provider: .gemini,
                                    accountIndex: index,
                                    snapshot: nil,
                                    message: error.localizedDescription
                                )
                            }
                        }
                    }
                } else {
                    group.addTask {
                        do {
                            return ProviderSyncOutcome(
                                provider: provider,
                                snapshot: try await Self.fetch(provider),
                                message: nil
                            )
                        } catch {
                            return ProviderSyncOutcome(
                                provider: provider,
                                snapshot: nil,
                                message: error.localizedDescription
                            )
                        }
                    }
                }
            }

            group.addTask {
                if let sessionKey = ClaudeWebSessionStore.load() {
                    do {
                        return ProviderSyncOutcome(
                            provider: .claude,
                            accountIndex: 1,
                            snapshot: try await ClaudeWebUsageConnector.fetch(sessionKey: sessionKey),
                            message: nil
                        )
                    } catch {
                        return ProviderSyncOutcome(
                            provider: .claude,
                            accountIndex: 1,
                            snapshot: nil,
                            message: error.localizedDescription
                        )
                    }
                }

                let secondProfile = FileManager.default.homeDirectoryForCurrentUser
                    .appendingPathComponent(".claude-account-2", isDirectory: true)
                guard FileManager.default.fileExists(atPath: secondProfile.path) else {
                    return ProviderSyncOutcome(
                        provider: .claude,
                        accountIndex: 1,
                        snapshot: nil,
                        message: "Connect a second Claude account in Settings"
                    )
                }
                do {
                    return ProviderSyncOutcome(
                        provider: .claude,
                        accountIndex: 1,
                        snapshot: try Self.fetchClaude(configDirectory: secondProfile.path),
                        message: nil
                    )
                } catch {
                    return ProviderSyncOutcome(
                        provider: .claude,
                        accountIndex: 1,
                        snapshot: nil,
                        message: error.localizedDescription
                    )
                }
            }

            var outcomes: [ProviderSyncOutcome] = []
            for await outcome in group { outcomes.append(outcome) }
            return outcomes
        }
    }

    private static func fetch(_ provider: Provider) async throws -> ProviderSnapshot {
        switch provider {
        case .kimi:
            return try await KimiUsageConnector.fetch()
        case .grok:
            return try await GrokUsageConnector.fetch()
        case .gemini:
            let executable = ExecutableLocator.path(for: .gemini)
            return try await AntigravityUsageConnector.fetch(executablePath: executable)
        case .claude, .codex:
            break
        }

        guard let executable = ExecutableLocator.path(for: provider) else {
            throw CLIUsageError.executableMissing(provider.name)
        }
        let output: String
        if provider == .claude {
            return try fetchClaude(executable: executable)
        } else {
            guard let script = Bundle.module.url(
                forResource: provider.rawValue,
                withExtension: "exp",
                subdirectory: "Connectors"
            ) else {
                throw CLIUsageError.connectorMissing(provider.name)
            }
            output = try ProcessRunner.run(
                executable: "/usr/bin/expect",
                arguments: [script.path, executable],
                timeout: 14,
                environment: ConnectorEnvironment.forExecutable(executable)
            )
        }

        switch provider {
        case .claude: return try UsageOutputParser.claude(output)
        case .codex: return try UsageOutputParser.codex(output)
        case .kimi, .grok, .gemini: throw CLIUsageError.outputNotRecognized(provider.name)
        }
    }

    private static func fetchClaude(configDirectory: String? = nil) throws -> ProviderSnapshot {
        guard let executable = ExecutableLocator.path(for: .claude) else {
            throw CLIUsageError.executableMissing(Provider.claude.name)
        }
        return try fetchClaude(executable: executable, configDirectory: configDirectory)
    }

    private static func fetchClaude(executable: String, configDirectory: String? = nil) throws -> ProviderSnapshot {
        var environment = ProcessInfo.processInfo.environment
        if let configDirectory { environment["CLAUDE_CONFIG_DIR"] = configDirectory }
        environment.removeValue(forKey: "ANTHROPIC_API_KEY")
        environment.removeValue(forKey: "CLAUDE_CODE_OAUTH_TOKEN")
        let output = try ProcessRunner.run(
            executable: executable,
            arguments: ["--safe-mode", "--print", "/usage", "--output-format", "json", "--no-session-persistence", "--tools", ""],
            timeout: 12,
            environment: environment
        )
        let usage = try UsageOutputParser.claude(output)
        let statusOutput = try? ProcessRunner.run(
            executable: executable,
            arguments: ["auth", "status", "--json"],
            timeout: 8,
            environment: environment
        )
        let email = statusOutput.flatMap(UsageOutputParser.claudeAuthEmail)
        return ProviderSnapshot(
            provider: usage.provider,
            usedPercent: usage.usedPercent,
            resetDate: usage.resetDate,
            period: usage.period,
            accountLabel: email ?? usage.accountLabel,
            secondaryQuota: usage.secondaryQuota
        )
    }
}

enum ConnectorEnvironment {
    static func forExecutable(
        _ executable: String,
        base: [String: String] = ProcessInfo.processInfo.environment
    ) -> [String: String] {
        var environment = base
        let executableDirectory = URL(fileURLWithPath: executable)
            .deletingLastPathComponent()
            .path
        let fallbackDirectories = [
            executableDirectory,
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/usr/bin",
            "/bin",
            "/usr/sbin",
            "/sbin",
        ]
        let existing = (base["PATH"] ?? "")
            .split(separator: ":")
            .map(String.init)
        var seen = Set<String>()
        let resolved = (fallbackDirectories + existing).filter { seen.insert($0).inserted }
        environment["PATH"] = resolved.joined(separator: ":")
        return environment
    }
}

private enum ExecutableLocator {
    static func path(for provider: Provider) -> String? {
        let home = NSHomeDirectory()
        let fixedCandidates: [String]
        switch provider {
        case .claude:
            fixedCandidates = ["\(home)/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
        case .kimi:
            fixedCandidates = ["\(home)/.kimi-code/bin/kimi", "\(home)/.local/bin/kimi", "/opt/homebrew/bin/kimi"]
        case .grok:
            fixedCandidates = ["\(home)/.local/bin/grok", "\(home)/.grok/bin/grok", "/opt/homebrew/bin/grok"]
        case .codex:
            fixedCandidates = nvmCandidates(named: "codex", home: home) + ["/opt/homebrew/bin/codex", "/usr/local/bin/codex"]
        case .gemini:
            fixedCandidates = [
                "\(home)/.local/bin/agy",
                "/opt/homebrew/bin/agy",
                "/usr/local/bin/agy",
                "\(home)/.local/bin/antigravity",
                "/opt/homebrew/bin/antigravity",
                "/usr/local/bin/antigravity"
            ] + nvmCandidates(named: "gemini", home: home) + ["/opt/homebrew/bin/gemini", "/usr/local/bin/gemini"]
        }
        return fixedCandidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    private static func nvmCandidates(named name: String, home: String) -> [String] {
        let root = "\(home)/.nvm/versions/node"
        let versions = (try? FileManager.default.contentsOfDirectory(atPath: root)) ?? []
        return versions.sorted().reversed().map { "\(root)/\($0)/bin/\(name)" }
    }
}

enum ProcessRunner {
    static func run(
        executable: String,
        arguments: [String],
        timeout: TimeInterval,
        environment: [String: String]? = nil
    ) throws -> String {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        if let environment { process.environment = environment }
        process.standardOutput = output
        process.standardError = output

        try process.run()
        let timeoutWork = DispatchWorkItem {
            if process.isRunning { process.terminate() }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timeoutWork)
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        timeoutWork.cancel()

        guard !data.isEmpty else {
            throw CLIUsageError.commandFailed(arguments.last ?? executable)
        }
        return String(decoding: data, as: UTF8.self)
    }
}

enum UsageOutputParser {
    static func codex(_ output: String) throws -> ProviderSnapshot {
        for rawLine in output.split(whereSeparator: \.isNewline).reversed() {
            let line = String(rawLine).trimmingCharacters(in: .whitespacesAndNewlines)
            guard let start = line.firstIndex(of: "{"),
                  let data = String(line[start...]).data(using: .utf8),
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  (root["id"] as? NSNumber)?.intValue == 2,
                  let result = root["result"] as? [String: Any],
                  let limits = result["rateLimits"] as? [String: Any],
                  let primary = limits["primary"] as? [String: Any],
                  let used = (primary["usedPercent"] as? NSNumber)?.doubleValue,
                  let resetEpoch = (primary["resetsAt"] as? NSNumber)?.doubleValue else { continue }

            let duration = (primary["windowDurationMins"] as? NSNumber)?.doubleValue ?? 10_080
            let period: QuotaPeriod = duration <= 1_440 ? .daily : .weekly
            let plan = (limits["planType"] as? String)?.capitalized
            let secondary = parseCodexSecondary(limits["secondary"] as? [String: Any])
            return ProviderSnapshot(
                provider: .codex,
                usedPercent: used,
                resetDate: Date(timeIntervalSince1970: resetEpoch),
                period: period,
                accountLabel: plan,
                secondaryQuota: secondary
            )
        }
        throw CLIUsageError.outputNotRecognized("Codex")
    }

    static func claude(_ output: String) throws -> ProviderSnapshot {
        let payload: String
        if let data = output.data(using: .utf8),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let result = json["result"] as? String {
            payload = result
        } else {
            payload = output
        }
        let clean = stripTerminalCodes(payload)
        guard let weekly = firstMatch(
            #"Current\s+week\s+\(all\s+models\)[\s\S]{0,500}?(\d+)%\s+used[\s\S]{0,180}?Resets\s+([^\r\n]+)"#,
            in: clean
        ), let used = Double(weekly[1]) else {
            throw CLIUsageError.outputNotRecognized("Claude")
        }
        let reset = parseClaudeDate(weekly[2]) ?? Date().addingTimeInterval(7 * 86_400)

        var secondary: SecondaryQuota?
        if let session = firstMatch(
            #"Current\s+session[\s\S]{0,350}?(\d+)%\s+used[\s\S]{0,160}?Resets\s+([^\r\n]+)"#,
            in: clean
        ), let sessionUsed = Double(session[1]) {
            secondary = SecondaryQuota(
                label: "Current session",
                usedPercent: sessionUsed,
                resetDate: parseClaudeDate(session[2]) ?? Date().addingTimeInterval(5 * 3_600)
            )
        }

        return ProviderSnapshot(
            provider: .claude,
            usedPercent: used,
            resetDate: reset,
            period: .weekly,
            accountLabel: "Max",
            secondaryQuota: secondary
        )
    }

    static func claudeAuthEmail(_ output: String) -> String? {
        guard let data = output.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              root["loggedIn"] as? Bool == true,
              let rawEmail = root["email"] as? String else { return nil }
        let email = rawEmail.trimmingCharacters(in: .whitespacesAndNewlines)
        return email.contains("@") ? email : nil
    }

    static func kimi(_ output: String) throws -> ProviderSnapshot {
        let clean = stripTerminalCodes(output)
        guard let weekly = firstMatch(
            #"Weekly\s+limit[^\r\n]*?(\d+)%\s+used\s+resets\s+in\s+([^\r\n│]+)"#,
            in: clean
        ), let used = Double(weekly[1]) else {
            throw CLIUsageError.outputNotRecognized("Kimi")
        }
        let reset = Date().addingTimeInterval(parseDuration(weekly[2]))

        var secondary: SecondaryQuota?
        if let shortWindow = firstMatch(
            #"5h\s+limit[^\r\n]*?(\d+)%\s+used\s+resets\s+in\s+([^\r\n│]+)"#,
            in: clean
        ), let shortUsed = Double(shortWindow[1]) {
            secondary = SecondaryQuota(
                label: "5-hour limit",
                usedPercent: shortUsed,
                resetDate: Date().addingTimeInterval(parseDuration(shortWindow[2]))
            )
        }

        return ProviderSnapshot(
            provider: .kimi,
            usedPercent: used,
            resetDate: reset,
            period: .weekly,
            accountLabel: "Kimi Code",
            secondaryQuota: secondary
        )
    }

    static func grok(_ output: String) throws -> ProviderSnapshot {
        let clean = stripTerminalCodes(output)
        guard let usage = firstMatch(#"Weekly\s+limit:\s*(\d+)%"#, in: clean),
              let used = Double(usage[1]),
              let resetMatch = firstMatch(#"Next\s+reset:\s*([A-Za-z]+\s+\d+,\s+\d{1,2}:\d{2})"#, in: clean),
              let reset = parseMonthDayTime(resetMatch[1]) else {
            throw CLIUsageError.outputNotRecognized("Grok")
        }
        return ProviderSnapshot(
            provider: .grok,
            usedPercent: used,
            resetDate: reset,
            period: .weekly,
            accountLabel: "Grok Build",
            secondaryQuota: nil
        )
    }

    private static func parseCodexSecondary(_ window: [String: Any]?) -> SecondaryQuota? {
        guard let window,
              let used = (window["usedPercent"] as? NSNumber)?.doubleValue,
              let reset = (window["resetsAt"] as? NSNumber)?.doubleValue else { return nil }
        return SecondaryQuota(label: "Secondary limit", usedPercent: used, resetDate: Date(timeIntervalSince1970: reset))
    }

    private static func firstMatch(_ pattern: String, in text: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (0..<match.numberOfRanges).compactMap { index in
            guard let range = Range(match.range(at: index), in: text) else { return nil }
            return String(text[range]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    private static func stripTerminalCodes(_ text: String) -> String {
        let pattern = #"\u001B(?:\[[0-?]*[ -/]*[@-~]|\][^\u0007]*(?:\u0007|\u001B\\)|.)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        return regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "")
    }

    private static func parseDuration(_ text: String) -> TimeInterval {
        var seconds: TimeInterval = 0
        if let value = firstMatch(#"(\d+)\s*d"#, in: text).flatMap({ Double($0[1]) }) { seconds += value * 86_400 }
        if let value = firstMatch(#"(\d+)\s*h"#, in: text).flatMap({ Double($0[1]) }) { seconds += value * 3_600 }
        if let value = firstMatch(#"(\d+)\s*m"#, in: text).flatMap({ Double($0[1]) }) { seconds += value * 60 }
        return max(seconds, 60)
    }

    private static func parseClaudeDate(_ raw: String) -> Date? {
        let cleaned = raw
            .replacingOccurrences(of: #"\s*\([^)]*\)"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let now = Date()
        let calendar = Calendar.current

        for format in ["MMM d 'at' ha", "MMM d 'at' h:mma"] {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = format
            formatter.defaultDate = calendar.date(from: DateComponents(year: calendar.component(.year, from: now)))
            if var date = formatter.date(from: cleaned) {
                if date < now.addingTimeInterval(-86_400) { date = calendar.date(byAdding: .year, value: 1, to: date) ?? date }
                return date
            }
        }

        for format in ["ha", "h:mma"] {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = format
            formatter.defaultDate = now
            if var date = formatter.date(from: cleaned) {
                if date <= now { date = calendar.date(byAdding: .day, value: 1, to: date) ?? date }
                return date
            }
        }
        return nil
    }

    private static func parseMonthDayTime(_ raw: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "MMMM d, HH:mm"
        let now = Date()
        formatter.defaultDate = Calendar.current.date(from: DateComponents(year: Calendar.current.component(.year, from: now)))
        guard var date = formatter.date(from: raw) else { return nil }
        if date < now.addingTimeInterval(-86_400) {
            date = Calendar.current.date(byAdding: .year, value: 1, to: date) ?? date
        }
        return date
    }
}
