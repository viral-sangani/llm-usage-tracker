import SwiftUI

struct SettingsView: View {
    @ObservedObject var store: UsageStore
    @State private var selectedID: UUID?
    @State private var showDeleteConfirmation = false
    @State private var accountToDelete: UsageAccount?

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider().opacity(0.4)

            NavigationSplitView {
                sidebarList
                    .navigationSplitViewColumnWidth(min: 220, ideal: 240)
            } detail: {
                detailView
            }
        }
        .frame(minWidth: 720, minHeight: 490)
        .background(GaugeTheme.panel)
        .onAppear {
            if selectedID == nil || !store.accounts.contains(where: { $0.id == selectedID }) {
                selectedID = store.selectedAccountID ?? store.accounts.first?.id
            }
            store.selectedAccountID = nil
        }
        .confirmationDialog(
            "Delete \(accountToDelete?.label ?? "Account")?",
            isPresented: $showDeleteConfirmation,
            titleVisibility: .visible
        ) {
            Button("Delete Account", role: .destructive) {
                if let accountToDelete {
                    store.deleteAccount(id: accountToDelete.id)
                    selectedID = store.accounts.first?.id
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This will remove this account slot from Token Maxxx.")
        }
    }

    private var headerBar: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color.orange.opacity(0.8), Color.purple.opacity(0.8)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 32, height: 32)
                Image(systemName: "gauge.with.dots.needle.67percent")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.white)
            }

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text("Token Maxxx")
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                    Text("Preferences")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text("v0.4.1")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.primary.opacity(0.08)))
                }
                Text("Manage subscription limits, CLI connectors, and Google accounts")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            HStack(spacing: 6) {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.green)
                Text("Local-Only")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(GaugeTheme.card)
    }

    private var sidebarList: some View {
        VStack(spacing: 0) {
            List(store.accounts, selection: $selectedID) { account in
                HStack(spacing: 10) {
                    ProviderBadge(provider: account.provider, size: 26)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            Text(account.provider.name)
                                .font(.system(size: 13, weight: .semibold))
                                .lineLimit(1)

                            if account.provider == .gemini {
                                Text("Google")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(.blue)
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 1)
                                    .background(Capsule().fill(Color.blue.opacity(0.12)))
                            }
                        }

                        Text(account.label)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }

                    Spacer()

                    Circle()
                        .fill(account.resolvedSource == .cli ? Color.green : Color.primary.opacity(0.2))
                        .frame(width: 6, height: 6)
                        .help(account.resolvedSource == .cli ? "Live CLI Connected" : "Manual / Sample")
                }
                .padding(.vertical, 3)
                .tag(account.id)
            }
            .listStyle(.sidebar)

            Divider().opacity(0.4)

            HStack(spacing: 8) {
                Menu {
                    Button {
                        store.addAccount(provider: .gemini, customLabel: "Google Account")
                    } label: {
                        Label("Add Google / Gemini Account", systemImage: "sparkles")
                    }

                    Button {
                        store.addAccount(provider: .claude, customLabel: "Claude Account")
                    } label: {
                        Label("Add Claude Account", systemImage: "brain")
                    }

                    Button {
                        store.addAccount(provider: .codex, customLabel: "ChatGPT Account")
                    } label: {
                        Label("Add ChatGPT / Codex Account", systemImage: "terminal")
                    }

                    Button {
                        store.addAccount(provider: .kimi, customLabel: "Kimi Code Account")
                    } label: {
                        Label("Add Kimi Code Account", systemImage: "cpu")
                    }

                    Button {
                        store.addAccount(provider: .grok, customLabel: "Grok Account")
                    } label: {
                        Label("Add Grok Account", systemImage: "bolt")
                    }
                } label: {
                    Label("Add Account", systemImage: "plus.circle.fill")
                        .font(.system(size: 12, weight: .semibold))
                }
                .menuStyle(.borderedButton)

                Spacer()

                Button {
                    store.resetSampleData()
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 11))
                }
                .buttonStyle(.plain)
                .help("Reset to defaults")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(GaugeTheme.card.opacity(0.5))
        }
    }

    private var detailView: some View {
        Group {
            if let selectedID,
               let account = store.accounts.first(where: { $0.id == selectedID }) {
                let claudeAccounts = store.accounts.filter { $0.provider == .claude }
                let isSecondaryClaude = account.provider == .claude && claudeAccounts.dropFirst().first?.id == account.id
                AccountEditor(
                    account: account,
                    isSecondaryClaude: isSecondaryClaude,
                    canDelete: store.canDeleteAccount(account),
                    onSave: store.update,
                    onAddGoogleAccount: {
                        store.addAccount(provider: .gemini, customLabel: "Google Account")
                    },
                    onDeleteRequested: {
                        accountToDelete = account
                        showDeleteConfirmation = true
                    },
                    onClaudeWebConnected: {
                        Task { await store.refresh() }
                    },
                    onClaudeWebDisconnected: store.disconnectSecondaryClaudeWebAccount
                )
                .id(selectedID)
            } else {
                ContentUnavailableView(
                    "Select an account",
                    systemImage: "slider.horizontal.3",
                    description: Text("Choose a provider from the sidebar to edit settings or click '+ Add Account' to add a new Google account.")
                )
            }
        }
    }
}

private struct AccountEditor: View {
    @State var account: UsageAccount
    @State private var showClaudeWebLogin = false
    @State private var claudeWebConnected = ClaudeWebSessionStore.hasSession
    let isSecondaryClaude: Bool
    let canDelete: Bool
    let onSave: (UsageAccount) -> Void
    let onAddGoogleAccount: () -> Void
    let onDeleteRequested: () -> Void
    let onClaudeWebConnected: () -> Void
    let onClaudeWebDisconnected: () -> Void

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    ProviderBadge(provider: account.provider, size: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 8) {
                            Text(account.provider.name)
                                .font(.title2.bold())
                            if account.provider == .gemini {
                                Text("Google AI")
                                    .font(.caption.bold())
                                    .foregroundStyle(.blue)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Capsule().fill(Color.blue.opacity(0.12)))
                            }
                        }
                        Text(account.label)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("Show in deck", isOn: $account.isEnabled)
                        .toggleStyle(.switch)
                }

                LabeledContent("Source Protocol") {
                    HStack(spacing: 6) {
                        Image(systemName: account.resolvedSource == .cli ? "checkmark.seal.fill" : "pencil")
                            .foregroundStyle(account.resolvedSource == .cli ? .green : .orange)
                        Text(account.resolvedSource == .cli ? "Live CLI (`agy` / Protocol)" : "Manual / Custom")
                            .font(.callout.weight(.medium))
                    }
                }

                if let message = account.syncMessage {
                    LabeledContent("Sync Status") {
                        Text(message)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Account Overview")
            }

            if account.provider == .gemini {
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 10) {
                            Image(systemName: "sparkles")
                                .font(.title3)
                                .foregroundStyle(.blue)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Google Gemini / Antigravity CLI Integration")
                                    .font(.headline)
                                Text("Token Maxxx reads quota data from the installed `agy` CLI session.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }

                        Divider().opacity(0.5)

                        Text("You can connect multiple Google accounts by adding additional Google cards. Each account slot can track quotas for separate Google AI / Antigravity profiles.")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        HStack {
                            Button {
                                onAddGoogleAccount()
                            } label: {
                                Label("Add another Google Account", systemImage: "plus.circle.fill")
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.blue)

                            Spacer()
                        }
                    }
                    .padding(.vertical, 4)
                } header: {
                    Text("Google Accounts")
                }
            }

            if isSecondaryClaude {
                Section("Claude Web Connector") {
                    if claudeWebConnected {
                        LabeledContent("Status") {
                            Label("Connected", systemImage: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                        }
                        Text("This account is independent from the Claude Code CLI login. Its web session is stored in macOS Keychain.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        HStack {
                            Button("Reconnect account") { showClaudeWebLogin = true }
                            Spacer()
                            Button("Disconnect", role: .destructive) {
                                ClaudeWebSessionStore.delete()
                                claudeWebConnected = false
                                account.used = 0
                                account.limit = 0
                                account.source = .sample
                                account.secondaryQuota = nil
                                account.syncMessage = "Connect a second Claude account in Settings"
                                onClaudeWebDisconnected()
                            }
                        }
                    } else {
                        Text("Sign in through an isolated Claude web window.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Button("Connect second Claude account") {
                            showClaudeWebLogin = true
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
            }

            Section("Profile Settings") {
                TextField("Account Label", text: $account.label)
                Picker("Reset Period", selection: $account.period) {
                    ForEach(QuotaPeriod.allCases) { period in
                        Text(period.label).tag(period)
                    }
                }
                DatePicker("Next Reset Window", selection: $account.resetDate, displayedComponents: [.date, .hourAndMinute])
            }

            Section("Quota & Limits") {
                Text("Editing these fields switches this account to manual tracking until the CLI updates it again.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Used").font(.caption).foregroundStyle(.secondary)
                        TextField("Used", value: $account.used, format: .number.precision(.fractionLength(0...2)))
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Limit").font(.caption).foregroundStyle(.secondary)
                        TextField("Limit", value: $account.limit, format: .number.precision(.fractionLength(0...2)))
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Unit").font(.caption).foregroundStyle(.secondary)
                        TextField("Unit", text: $account.unit)
                    }
                }

                Slider(value: $account.used, in: 0...max(account.limit, 1))
                    .tint(account.status.color)

                HStack {
                    MeterBar(progress: account.fractionUsed, tint: account.status.color)
                    Text("\(Int(account.fractionUsed * 100))% used")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 65, alignment: .trailing)
                }
            }

            Section {
                HStack {
                    if canDelete {
                        Button("Delete Account", role: .destructive) {
                            onDeleteRequested()
                        }
                    }

                    Spacer()

                    Button("Save Changes") {
                        onSave(account)
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(account.label.isEmpty ? account.provider.name : account.label)
        .sheet(isPresented: $showClaudeWebLogin) {
            ClaudeWebLoginView {
                claudeWebConnected = true
                onClaudeWebConnected()
            }
        }
    }
}
