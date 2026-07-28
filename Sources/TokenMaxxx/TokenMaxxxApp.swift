import SwiftUI

@main
struct TokenMaxxxApp: App {
    @StateObject private var store = UsageStore()

    var body: some Scene {
        MenuBarExtra {
            DashboardView(store: store)
        } label: {
            Image(systemName: menuBarSymbol)
                .accessibilityLabel("Token Maxxx")
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView(store: store)
        }
    }

    private var menuBarSymbol: String {
        switch store.mostUrgent?.status {
        case .critical: "gauge.with.dots.needle.100percent"
        case .watch: "gauge.with.dots.needle.67percent"
        case .healthy, .none: "gauge.with.dots.needle.33percent"
        }
    }
}
