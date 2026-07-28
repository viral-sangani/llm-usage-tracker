import SwiftUI
import WebKit

struct ClaudeWebLoginView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var statusText = "Sign in to the Claude account you want on the second card."
    @State private var connected = false

    let onConnected: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                ProviderBadge(provider: .claude, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(connected ? "Claude account connected" : "Connect Claude web account")
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                    Text(statusText)
                        .font(.system(size: 10.5, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if connected {
                    Label("Secured in Keychain", systemImage: "checkmark.shield.fill")
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(.green)
                }
                Button("Close") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(14)

            Divider()

            ClaudeLoginWebView { result in
                switch result {
                case .success:
                    connected = true
                    statusText = "The session is isolated from Claude Code and stored only in macOS Keychain."
                    onConnected()
                    Task {
                        try? await Task.sleep(for: .milliseconds(900))
                        dismiss()
                    }
                case .failure(let error):
                    statusText = error.localizedDescription
                }
            }
        }
        .frame(width: 760, height: 620)
        .background(GaugeTheme.panel)
    }
}

private struct ClaudeLoginWebView: NSViewRepresentable {
    let onResult: (Result<Void, Error>) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onResult: onResult)
    }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.allowsMagnification = true
        context.coordinator.webView = webView
        if let url = URL(string: "https://claude.ai/login?returnTo=%2Fsettings%2Fusage") {
            webView.load(URLRequest(url: url))
        }
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        weak var webView: WKWebView?
        private let onResult: (Result<Void, Error>) -> Void
        private var didConnect = false

        init(onResult: @escaping (Result<Void, Error>) -> Void) {
            self.onResult = onResult
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation?) {
            guard !didConnect else { return }
            webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { [weak self] cookies in
                guard let self, !self.didConnect,
                      let cookie = cookies.first(where: {
                          $0.name == "sessionKey" && $0.domain.localizedCaseInsensitiveContains("claude.ai")
                      }) else { return }
                do {
                    try ClaudeWebSessionStore.save(cookie.value)
                    self.didConnect = true
                    DispatchQueue.main.async { self.onResult(.success(())) }
                } catch {
                    DispatchQueue.main.async { self.onResult(.failure(error)) }
                }
            }
        }

        func webView(
            _ webView: WKWebView,
            didFail navigation: WKNavigation?,
            withError error: Error
        ) {
            guard !didConnect else { return }
            onResult(.failure(error))
        }
    }
}
