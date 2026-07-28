import XCTest
@testable import TokenMaxxx

final class UsageAccountTests: XCTestCase {
    func testUsageMathIsClamped() {
        var account = UsageAccount.defaults()[0]
        account.used = 120
        account.limit = 100

        XCTAssertEqual(account.fractionUsed, 1)
        XCTAssertEqual(account.remaining, 0)
        XCTAssertEqual(account.status, .critical)
    }

    func testZeroLimitIsSafe() {
        var account = UsageAccount.defaults()[0]
        account.limit = 0

        XCTAssertEqual(account.fractionUsed, 0)
    }

    @MainActor
    func testExpiredQuotaRollsOver() {
        let suiteName = "TokenMaxxxTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = UsageStore(defaults: defaults)
        var account = store.accounts[0]
        account.used = 90
        account.period = .daily
        account.resetDate = Date(timeIntervalSinceNow: -60)
        store.update(account)

        store.rollOverExpiredAccounts(at: Date())

        XCTAssertEqual(store.accounts[0].used, 0)
        XCTAssertGreaterThan(store.accounts[0].resetDate, Date())
    }
}

final class UsageOutputParserTests: XCTestCase {
    func testConnectorEnvironmentPrependsCLIRuntimeDirectory() {
        let executable = "/Users/test/.nvm/versions/node/v24/bin/codex"
        let environment = ConnectorEnvironment.forExecutable(executable, base: ["PATH": "/usr/bin:/bin"])

        XCTAssertEqual(environment["PATH"]?.split(separator: ":").first, "/Users/test/.nvm/versions/node/v24/bin")
        XCTAssertTrue(environment["PATH"]?.contains("/usr/bin") == true)
    }

    func testParsesCodexRateLimitJSON() throws {
        let output = #"{"id":2,"result":{"rateLimits":{"primary":{"usedPercent":5,"windowDurationMins":10080,"resetsAt":1784966414},"secondary":null,"planType":"plus"}}}"#
        let snapshot = try UsageOutputParser.codex(output)

        XCTAssertEqual(snapshot.provider, .codex)
        XCTAssertEqual(snapshot.usedPercent, 5)
        XCTAssertEqual(snapshot.accountLabel, "Plus")
        XCTAssertEqual(snapshot.period, .weekly)
    }

    func testParsesClaudeUsageScreen() throws {
        let output = """
        Current session
        ███ 10% used
        Resets 11:59pm (America/Los_Angeles)

        Current week (all models)
        ██████████ 49% used
        Resets Jul 24 at 11am (America/Los_Angeles)
        """
        let snapshot = try UsageOutputParser.claude(output)

        XCTAssertEqual(snapshot.usedPercent, 49)
        XCTAssertEqual(snapshot.secondaryQuota?.usedPercent, 10)
    }

    func testParsesClaudeAuthEmail() {
        let output = #"{"loggedIn":true,"authMethod":"claude.ai","email":"person@example.com","subscriptionType":"max"}"#

        XCTAssertEqual(UsageOutputParser.claudeAuthEmail(output), "person@example.com")
        XCTAssertNil(UsageOutputParser.claudeAuthEmail(#"{"loggedIn":false,"email":"person@example.com"}"#))
    }

    func testParsesClaudeWebUsageAPIResponse() throws {
        let data = Data(#"""
        {
          "five_hour":{"utilization":12.5,"resets_at":"2026-07-20T08:00:00Z"},
          "seven_day":{"utilization":61,"resets_at":"2026-07-25T08:00:00Z"}
        }
        """#.utf8)

        let snapshot = try ClaudeWebUsageConnector.parse(data)

        XCTAssertEqual(snapshot.provider, .claude)
        XCTAssertEqual(snapshot.usedPercent, 61)
        XCTAssertEqual(snapshot.secondaryQuota?.usedPercent, 12.5)
        XCTAssertNil(snapshot.accountLabel)
    }

    func testParsesClaudeWebAccountEmail() {
        let data = Data(#"{"email_address":"second@example.com","full_name":"Example Person"}"#.utf8)

        XCTAssertEqual(ClaudeWebUsageConnector.accountEmail(from: data), "second@example.com")
    }

    func testParsesKimiStatusScreen() throws {
        let output = """
        Plan usage
        Weekly limit  ███░░░  16% used  resets in 6d 20h 2m
        5h limit      █████░  78% used  resets in 1h 2m
        """
        let snapshot = try UsageOutputParser.kimi(output)

        XCTAssertEqual(snapshot.usedPercent, 16)
        XCTAssertEqual(snapshot.secondaryQuota?.usedPercent, 78)
    }

    func testParsesGrokUsageScreen() throws {
        let output = """
        Weekly limit: 20%
        Next reset: July 21, 05:30
        """
        let snapshot = try UsageOutputParser.grok(output)

        XCTAssertEqual(snapshot.usedPercent, 20)
    }

    func testParsesKimiAPIResponse() throws {
        let data = Data(#"""
        {
          "usage":{"limit":"2048","used":"512","remaining":"1536","resetTime":"2026-07-27T01:00:00Z"},
          "limits":[{"window":{"duration":300,"timeUnit":"TIME_UNIT_MINUTE"},"detail":{"limit":"200","used":"50","remaining":"150","resetTime":"2026-07-20T03:00:00Z"}}]
        }
        """#.utf8)

        let snapshot = try KimiUsageConnector.parse(data)

        XCTAssertEqual(snapshot.usedPercent, 25)
        XCTAssertEqual(snapshot.secondaryQuota?.usedPercent, 25)
        XCTAssertEqual(snapshot.secondaryQuota?.label, "5-hour limit")
    }

    func testParsesGrokWebBillingProtobuf() throws {
        let resetEpoch: UInt64 = 1_800_000_000
        let percentBits = Float(20).bitPattern
        let resetField = Data([0x08]) + encodeVarint(resetEpoch)
        let nested = Data([
            0x0d,
            UInt8(percentBits & 0xff),
            UInt8((percentBits >> 8) & 0xff),
            UInt8((percentBits >> 16) & 0xff),
            UInt8((percentBits >> 24) & 0xff),
            0x2a,
            UInt8(resetField.count),
        ]) + resetField
        let payload = Data([0x0a, UInt8(nested.count)]) + nested
        let framed = Data([0, 0, 0, 0, UInt8(payload.count)]) + payload

        let snapshot = try GrokUsageConnector.parse(framed, now: Date(timeIntervalSince1970: 1_790_000_000))

        XCTAssertEqual(snapshot.usedPercent, 20)
        XCTAssertEqual(snapshot.resetDate.timeIntervalSince1970, TimeInterval(resetEpoch))
    }

    func testLiveCLIsWhenRequested() async throws {
        guard ProcessInfo.processInfo.environment["TOKEN_GAUGE_LIVE_TESTS"] == "1" else {
            throw XCTSkip("Set TOKEN_GAUGE_LIVE_TESTS=1 to query installed CLIs")
        }
        let outcomes = await CLIUsageService().fetchAll()
        for provider in [Provider.claude, .codex, .kimi, .grok] {
            let outcome = try XCTUnwrap(outcomes.first(where: {
                $0.provider == provider && $0.accountIndex == 0
            }))
            XCTAssertNotNil(outcome.snapshot, "\(provider.name): \(outcome.message ?? "unknown error")")
            if provider == .claude {
                XCTAssertTrue(
                    outcome.snapshot?.accountLabel?.contains("@") == true,
                    "Claude CLI did not return the signed-in account email"
                )
            }
        }
        if ClaudeWebSessionStore.hasSession,
           let webClaude = outcomes.first(where: { $0.provider == .claude && $0.accountIndex == 1 }) {
            XCTAssertNotNil(
                webClaude.snapshot,
                "Second Claude account: \(webClaude.message ?? "unknown error")"
            )
            XCTAssertTrue(
                webClaude.snapshot?.accountLabel?.contains("@") == true,
                "Claude web account did not return its email"
            )
        }
    }

    private func encodeVarint(_ input: UInt64) -> Data {
        var value = input
        var bytes: [UInt8] = []
        repeat {
            var byte = UInt8(value & 0x7f)
            value >>= 7
            if value != 0 { byte |= 0x80 }
            bytes.append(byte)
        } while value != 0
        return Data(bytes)
    }
}
