import Foundation
import SwiftUI

enum Provider: String, Codable, CaseIterable, Identifiable, Sendable {
    case claude
    case codex
    case gemini
    case kimi
    case grok

    var id: String { rawValue }

    var name: String {
        switch self {
        case .claude: "Claude"
        case .codex: "Codex"
        case .gemini: "Gemini / Antigravity"
        case .kimi: "Kimi"
        case .grok: "Grok"
        }
    }

    var tint: Color {
        switch self {
        case .claude: Color(red: 0.83, green: 0.42, blue: 0.25)
        case .codex: Color(red: 0.18, green: 0.72, blue: 0.58)
        case .gemini: Color(red: 0.38, green: 0.53, blue: 0.96)
        case .kimi: Color(red: 0.49, green: 0.38, blue: 0.92)
        case .grok: Color(red: 0.26, green: 0.28, blue: 0.34)
        }
    }
}

enum QuotaPeriod: String, Codable, CaseIterable, Identifiable, Sendable {
    case daily
    case weekly
    case monthly

    var id: String { rawValue }
    var label: String { rawValue.capitalized }
}

enum UsageSource: String, Codable, Sendable {
    case cli
    case manual
    case sample

    var label: String {
        switch self {
        case .cli: "Live"
        case .manual: "Manual"
        case .sample: "Not connected"
        }
    }
}

struct SecondaryQuota: Codable, Equatable, Sendable {
    var label: String
    var usedPercent: Double
    var resetDate: Date
}

struct UsageAccount: Codable, Identifiable, Equatable {
    var id: UUID
    var provider: Provider
    var label: String
    var used: Double
    var limit: Double
    var unit: String
    var period: QuotaPeriod
    var resetDate: Date
    var isEnabled: Bool
    var lastUpdated: Date
    var source: UsageSource?
    var secondaryQuota: SecondaryQuota?
    var syncMessage: String?

    var fractionUsed: Double {
        guard limit > 0 else { return 0 }
        return min(max(used / limit, 0), 1)
    }

    var resolvedSource: UsageSource { source ?? .sample }

    var hasUsageData: Bool {
        resolvedSource != .sample && limit > 0
    }

    var fractionRemaining: Double { 1 - fractionUsed }

    var remaining: Double { max(limit - used, 0) }

    var status: UsageStatus {
        switch fractionUsed {
        case 0..<0.70: .healthy
        case 0.70..<0.90: .watch
        default: .critical
        }
    }

    var resetDescription: String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: resetDate, relativeTo: Date())
    }
}

enum UsageStatus {
    case healthy
    case watch
    case critical

    var label: String {
        switch self {
        case .healthy: "On track"
        case .watch: "Running low"
        case .critical: "Almost out"
        }
    }

    var color: Color {
        switch self {
        case .healthy: Color(red: 0.22, green: 0.72, blue: 0.49)
        case .watch: Color(red: 0.94, green: 0.63, blue: 0.18)
        case .critical: Color(red: 0.91, green: 0.30, blue: 0.31)
        }
    }
}

extension UsageAccount {
    static func defaults(now: Date = Date(), calendar: Calendar = .current) -> [UsageAccount] {
        let day: TimeInterval = 86_400
        return [
            UsageAccount(id: UUID(), provider: .claude, label: "Active CLI account", used: 0, limit: 0, unit: "%", period: .weekly, resetDate: now.addingTimeInterval(3 * day), isEnabled: true, lastUpdated: now, source: .sample, secondaryQuota: nil, syncMessage: "Waiting for Claude Code"),
            UsageAccount(id: UUID(), provider: .claude, label: "Second account", used: 0, limit: 0, unit: "%", period: .weekly, resetDate: now.addingTimeInterval(3 * day), isEnabled: true, lastUpdated: now, source: .sample, secondaryQuota: nil, syncMessage: "Needs a separate CLI profile"),
            UsageAccount(id: UUID(), provider: .codex, label: "ChatGPT", used: 0, limit: 0, unit: "%", period: .weekly, resetDate: now.addingTimeInterval(4 * day), isEnabled: true, lastUpdated: now, source: .sample, secondaryQuota: nil, syncMessage: "Waiting for Codex CLI"),
            UsageAccount(id: UUID(), provider: .gemini, label: "Antigravity CLI", used: 0, limit: 0, unit: "%", period: .monthly, resetDate: calendar.date(byAdding: .month, value: 1, to: now) ?? now, isEnabled: true, lastUpdated: now, source: .sample, secondaryQuota: nil, syncMessage: "Waiting for Antigravity CLI (`agy`)"),
            UsageAccount(id: UUID(), provider: .kimi, label: "Kimi Code", used: 0, limit: 0, unit: "%", period: .weekly, resetDate: now.addingTimeInterval(7 * day), isEnabled: true, lastUpdated: now, source: .sample, secondaryQuota: nil, syncMessage: "Waiting for Kimi CLI"),
            UsageAccount(id: UUID(), provider: .grok, label: "Grok Build", used: 0, limit: 0, unit: "%", period: .weekly, resetDate: now.addingTimeInterval(7 * day), isEnabled: true, lastUpdated: now, source: .sample, secondaryQuota: nil, syncMessage: "Waiting for Grok CLI")
        ]
    }
}
