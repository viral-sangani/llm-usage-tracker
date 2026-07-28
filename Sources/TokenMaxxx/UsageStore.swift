import Foundation

@MainActor
final class UsageStore: ObservableObject {
    @Published private(set) var accounts: [UsageAccount]
    @Published var isRefreshing = false
    @Published var selectedAccountID: UUID?

    private let defaults: UserDefaults
    private let cliUsageService: CLIUsageService
    private let storageKey = "tokenGauge.accounts.v1"
    private let storageVersionKey = "tokenGauge.storageVersion"

    init(defaults: UserDefaults = .standard, cliUsageService: CLIUsageService = CLIUsageService()) {
        self.defaults = defaults
        self.cliUsageService = cliUsageService
        if let data = defaults.data(forKey: storageKey),
           let saved = try? JSONDecoder().decode([UsageAccount].self, from: data) {
            accounts = saved
        } else {
            accounts = UsageAccount.defaults()
        }
        migrateIfNeeded()
        rollOverExpiredAccounts()
    }

    var visibleAccounts: [UsageAccount] {
        accounts.filter(\.isEnabled)
    }

    var averageFractionUsed: Double {
        let tracked = visibleAccounts.filter(\.hasUsageData)
        guard !tracked.isEmpty else { return 0 }
        return tracked.map(\.fractionUsed).reduce(0, +) / Double(tracked.count)
    }

    var mostUrgent: UsageAccount? {
        visibleAccounts.filter(\.hasUsageData).max { $0.fractionUsed < $1.fractionUsed }
    }

    func update(_ account: UsageAccount) {
        guard let index = accounts.firstIndex(where: { $0.id == account.id }) else { return }
        var manualAccount = account
        manualAccount.source = .manual
        manualAccount.syncMessage = nil
        accounts[index] = manualAccount
        save()
    }

    func setEnabled(_ enabled: Bool, for id: UUID) {
        guard let index = accounts.firstIndex(where: { $0.id == id }) else { return }
        accounts[index].isEnabled = enabled
        save()
    }

    func resetSampleData() {
        accounts = UsageAccount.defaults()
        save()
    }

    func disconnectSecondaryClaudeWebAccount() {
        ClaudeWebSessionStore.delete()
        let claudeIndices = accounts.indices.filter { accounts[$0].provider == .claude }
        guard claudeIndices.count > 1 else { return }
        let index = claudeIndices[1]
        accounts[index].used = 0
        accounts[index].limit = 0
        accounts[index].source = .sample
        accounts[index].secondaryQuota = nil
        accounts[index].syncMessage = "Connect a second Claude account in Settings"
        accounts[index].lastUpdated = Date()
        save()
    }

    func addAccount(provider: Provider, customLabel: String? = nil) {
        let sameProviderAccounts = accounts.filter { $0.provider == provider }
        let count = sameProviderAccounts.count
        let defaultLabel: String = switch provider {
        case .gemini: count == 0 ? "Antigravity CLI" : "Google Account #\(count + 1)"
        case .claude: "Claude Account #\(count + 1)"
        case .codex: "ChatGPT / Codex #\(count + 1)"
        case .kimi: "Kimi Code #\(count + 1)"
        case .grok: "Grok #\(count + 1)"
        }

        let labelToUse = customLabel?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            ? customLabel!
            : defaultLabel

        let newAccount = UsageAccount(
            id: UUID(),
            provider: provider,
            label: labelToUse,
            used: 0,
            limit: 100,
            unit: "%",
            period: provider == .gemini ? .monthly : .weekly,
            resetDate: Calendar.current.date(byAdding: .month, value: 1, to: Date()) ?? Date(),
            isEnabled: true,
            lastUpdated: Date(),
            source: .sample,
            secondaryQuota: nil,
            syncMessage: provider == .gemini ? "Waiting for Antigravity CLI (`agy`)" : "Waiting for \(provider.name)"
        )
        accounts.append(newAccount)
        selectedAccountID = newAccount.id
        save()
    }

    func deleteAccount(id: UUID) {
        guard canDeleteAccount(accounts.first(where: { $0.id == id })) else { return }
        accounts.removeAll { $0.id == id }
        if selectedAccountID == id {
            selectedAccountID = accounts.first?.id
        }
        save()
    }

    func canDeleteAccount(_ account: UsageAccount?) -> Bool {
        guard let account else { return false }
        let countForProvider = accounts.filter { $0.provider == account.provider }.count
        return countForProvider > 1 || accounts.count > 6
    }

    func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        try? await Task.sleep(for: .milliseconds(280))
        let now = Date()
        rollOverExpiredAccounts(at: now)
        let outcomes = await cliUsageService.fetchAll(accounts: accounts)

        for outcome in outcomes {
            let matchingIndices = accounts.indices.filter { accounts[$0].provider == outcome.provider }
            guard matchingIndices.indices.contains(outcome.accountIndex) else { continue }
            let index = matchingIndices[outcome.accountIndex]
            if let snapshot = outcome.snapshot {
                accounts[index].used = snapshot.usedPercent
                accounts[index].limit = 100
                accounts[index].unit = "%"
                accounts[index].period = snapshot.period
                accounts[index].resetDate = snapshot.resetDate
                accounts[index].lastUpdated = now
                accounts[index].source = .cli
                accounts[index].secondaryQuota = snapshot.secondaryQuota
                accounts[index].syncMessage = nil
                if let label = snapshot.accountLabel, accounts[index].label.isEmpty {
                    accounts[index].label = label
                }
            } else {
                accounts[index].syncMessage = outcome.message
                if outcome.provider == .claude,
                   outcome.accountIndex == 1,
                   outcome.message?.localizedCaseInsensitiveContains("expired") == true {
                    accounts[index].used = 0
                    accounts[index].limit = 0
                    accounts[index].source = .sample
                    accounts[index].secondaryQuota = nil
                }
                if accounts[index].resolvedSource == .sample {
                    accounts[index].used = 0
                    accounts[index].limit = 0
                }
            }
        }
        save()
        isRefreshing = false
    }

    func rollOverExpiredAccounts(at now: Date = Date()) {
        let calendar = Calendar.current
        accounts = accounts.map { account in
            guard account.resetDate <= now else { return account }
            var copy = account
            copy.used = 0

            while copy.resetDate <= now {
                let component: Calendar.Component = switch copy.period {
                case .daily: .day
                case .weekly: .weekOfYear
                case .monthly: .month
                }
                guard let nextReset = calendar.date(byAdding: component, value: 1, to: copy.resetDate) else {
                    break
                }
                copy.resetDate = nextReset
            }
            copy.lastUpdated = now
            return copy
        }
        save()
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(accounts) else { return }
        defaults.set(data, forKey: storageKey)
    }

    private func migrateIfNeeded() {
        guard defaults.integer(forKey: storageVersionKey) < 2 else { return }
        accounts = accounts.map { account in
            var copy = account
            copy.source = .sample
            copy.secondaryQuota = nil
            switch copy.provider {
            case .claude:
                copy.syncMessage = copy.label == accounts.first(where: { $0.provider == .claude })?.label
                    ? "Waiting for Claude Code"
                    : "Needs a separate CLI profile"
            case .codex: copy.syncMessage = "Waiting for Codex CLI"
            case .gemini: copy.syncMessage = "Gemini CLI is not signed in"
            case .kimi: copy.syncMessage = "Waiting for Kimi CLI"
            case .grok: copy.syncMessage = "Waiting for Grok CLI"
            }
            return copy
        }
        defaults.set(2, forKey: storageVersionKey)
        save()
    }
}
