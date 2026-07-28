import SwiftUI

struct DashboardView: View {
    @ObservedObject var store: UsageStore
    @Environment(\.openSettings) private var openSettings
    @State private var didRequestInitialSync = false

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().opacity(0.5)
            quotaList
            Divider().opacity(0.5)
            footer
        }
        .frame(width: 360)
        .fixedSize(horizontal: false, vertical: true)
        .background(GaugeTheme.panel)
        .task {
            guard !didRequestInitialSync else { return }
            didRequestInitialSync = true
            await store.refresh()
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Token Maxxx")
                    .font(.system(size: 19, weight: .semibold))
                Text(subtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(GaugeTheme.secondaryText)
            }
            Spacer(minLength: 8)
            Button {
                Task { await store.refresh() }
            } label: {
                Group {
                    if store.isRefreshing {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 12, weight: .semibold))
                    }
                }
                .frame(width: 30, height: 30)
                .overlay { Circle().stroke(Color.primary.opacity(0.22)) }
                .contentShape(Circle())
            }
            .buttonStyle(PressableButtonStyle())
            .disabled(store.isRefreshing)
            .help("Refresh all usage limits")
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 12)
    }

    private var quotaList: some View {
        Group {
            if store.visibleAccounts.isEmpty {
                ContentUnavailableView(
                    "No accounts shown",
                    systemImage: "gauge.with.dots.needle.0percent",
                    description: Text("Enable a provider in Settings.")
                )
                .frame(height: 180)
            } else {
                // No ScrollView: the popover grows to fit every provider so the
                // whole list is visible at a glance.
                VStack(spacing: 0) {
                    ForEach(Array(store.visibleAccounts.enumerated()), id: \.element.id) { index, account in
                        if index > 0 {
                            Divider().opacity(0.4).padding(.horizontal, 16)
                        }
                        QuotaRow(account: account) {
                            store.selectedAccountID = account.id
                            openSettings()
                        }
                    }
                }
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Label("In memory only", systemImage: "lock")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Spacer()
            Button("Settings") { openSettings() }
                .buttonStyle(.plain)
            Divider().frame(height: 12)
            Button("Quit") { NSApplication.shared.terminate(nil) }
                .buttonStyle(.plain)
        }
        .font(.system(size: 12, weight: .medium))
        .padding(.horizontal, 16)
        .frame(height: 40)
    }

    private var subtitle: String {
        let live = store.visibleAccounts.filter(\.hasUsageData).count
        guard let updatedAt = latestUpdate else {
            return store.isRefreshing ? "Syncing…" : "\(live) active"
        }
        return "\(live) active · synced \(Self.relative.localizedString(for: updatedAt, relativeTo: Date()))"
    }

    private var latestUpdate: Date? {
        store.visibleAccounts.filter(\.hasUsageData).map(\.lastUpdated).max()
    }

    private static let relative: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter
    }()
}

/// One provider's usage: logo, identity, headline percentage, meter, and a
/// reset/status line beneath.
private struct QuotaRow: View {
    let account: UsageAccount
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 11) {
                    ProviderBadge(provider: account.provider, size: 34)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(account.provider.name)
                            .font(.system(size: 15, weight: .semibold))
                        Text(account.label)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer(minLength: 8)
                    if account.hasUsageData {
                        percentage
                    } else {
                        Text("Set up")
                            .font(.system(size: 11.5, weight: .medium))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(GaugeTheme.logoTile, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .stroke(GaugeTheme.hairline)
                            }
                    }
                }

                if account.hasUsageData {
                    MeterBar(progress: account.fractionUsed, tint: account.status.color)
                    HStack(spacing: 6) {
                        Text("Resets \(account.resetDescription)")
                            .foregroundStyle(isResetImminent ? UsageStatus.watch.color : .secondary)
                        Spacer(minLength: 6)
                        trailingDetail
                    }
                    .font(.system(size: 11.5))
                } else {
                    Text(setupMessage)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityLabel(accessibilityDescription)
    }

    /// Big number with a small trailing "%", as in the design.
    private var percentage: some View {
        HStack(alignment: .firstTextBaseline, spacing: 1) {
            Text("\(Int(account.fractionRemaining * 100))")
                .font(.system(size: 26, weight: .bold).monospacedDigit())
                .contentTransition(.numericText())
            Text("%")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
        }
        .foregroundStyle(.primary)
    }

    /// Either the secondary quota summary or a plain "Live" dot.
    @ViewBuilder
    private var trailingDetail: some View {
        if let secondary = account.secondaryQuota {
            let isTight = secondary.usedPercent >= 80
            HStack(spacing: 5) {
                Circle()
                    .fill(isTight ? UsageStatus.critical.color : Color.secondary)
                    .frame(width: 5, height: 5)
                Text("\(Int(secondary.usedPercent))% · ") + Text(secondary.resetDate, style: .relative)
            }
            .foregroundStyle(isTight ? UsageStatus.critical.color : .secondary)
            .lineLimit(1)
        } else {
            HStack(spacing: 5) {
                Circle()
                    .fill(UsageStatus.healthy.color)
                    .frame(width: 5, height: 5)
                Text("Live")
            }
            .foregroundStyle(.secondary)
        }
    }

    /// Highlight the reset line once the window is within a day of rolling over.
    private var isResetImminent: Bool {
        account.resetDate.timeIntervalSinceNow < 86_400
    }

    private var setupMessage: String {
        let raw = account.syncMessage ?? "Connect this provider in Settings."
        if account.provider == .claude, raw.contains("CLAUDE_CONFIG_DIR") {
            return "Sign in to the second Claude profile"
        }
        if account.provider == .gemini {
            return "Install Antigravity CLI to connect"
        }
        return raw
    }

    private var accessibilityDescription: String {
        guard account.hasUsageData else {
            return "\(account.provider.name), \(account.label), setup required"
        }
        return "\(account.provider.name), \(account.label), \(Int(account.fractionRemaining * 100)) percent remaining"
    }
}
