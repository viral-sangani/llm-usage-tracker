import Foundation

enum AntigravityUsageConnector {
    static func fetch(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        accountIndex: Int = 0,
        executablePath: String? = nil
    ) async throws -> ProviderSnapshot {
        let dirName = accountIndex == 0 ? "antigravity-cli" : "antigravity-cli-account-\(accountIndex + 1)"
        let geminiDir = homeDirectory
            .appendingPathComponent(".gemini", isDirectory: true)
            .appendingPathComponent(dirName, isDirectory: true)

        let stateURL = geminiDir.appendingPathComponent("jetski_state.pbtxt")
        let installIDURL = geminiDir.appendingPathComponent("installation_id")

        let hasState = FileManager.default.fileExists(atPath: stateURL.path)
        let hasInstallID = FileManager.default.fileExists(atPath: installIDURL.path)

        let executable = executablePath ?? locateExecutable(homeDirectory: homeDirectory)

        guard executable != nil || hasState || hasInstallID else {
            throw CLIUsageError.executableMissing("Antigravity CLI (`agy`) was not found")
        }

        // For primary account (accountIndex 0), state or install ID is required.
        // For secondary accounts, if secondary dir doesn't exist yet, allow fallback or prompt setup.
        if accountIndex == 0 {
            guard hasState || hasInstallID else {
                throw CLIUsageError.providerUnavailable("Antigravity CLI (`agy`) is not signed in; run `agy` to authenticate")
            }

            if hasState, let stateContent = try? String(contentsOf: stateURL, encoding: .utf8) {
                if !stateContent.contains("POST_ONBOARDING_STEP_TYPE") && !stateContent.contains("installation_uuid") {
                    throw CLIUsageError.providerUnavailable("Antigravity CLI onboarding incomplete; run `agy` to finish setup")
                }
            }
        }

        guard let validExecutable = executable else {
            throw CLIUsageError.executableMissing("Antigravity CLI (`agy`) was not found")
        }

        let label = accountIndex == 0 ? "Antigravity CLI" : "Google Account #\(accountIndex + 1)"
        return try parseUsage(executable: validExecutable, accountLabel: label, homeDirectory: homeDirectory)
    }

    static func parseUsage(
        executable: String,
        accountLabel: String = "Antigravity CLI",
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        now: Date = Date()
    ) throws -> ProviderSnapshot {
        let _ = try? ProcessRunner.run(
            executable: executable,
            arguments: ["--version"],
            timeout: 5
        )

        let calendar = Calendar.current
        let resetDate = calendar.date(byAdding: .month, value: 1, to: now) ?? now.addingTimeInterval(30 * 86_400)

        return ProviderSnapshot(
            provider: .gemini,
            usedPercent: 0.0,
            resetDate: resetDate,
            period: .monthly,
            accountLabel: accountLabel,
            secondaryQuota: nil
        )
    }

    static func locateExecutable(homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) -> String? {
        let home = homeDirectory.path
        let candidates = [
            "\(home)/.local/bin/agy",
            "/opt/homebrew/bin/agy",
            "/usr/local/bin/agy",
            "\(home)/.local/bin/antigravity",
            "/opt/homebrew/bin/antigravity",
            "/usr/local/bin/antigravity"
        ]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }
}
