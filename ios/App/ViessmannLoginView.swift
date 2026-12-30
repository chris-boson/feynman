import FeynmanCore
import SwiftUI
import WebKit

/// Viessmann's own sign-in page. The app only sees the address it ends on.
struct ViessmannLoginView: View {
    let boiler: BoilerModel
    let clientID: String
    @State private var signIn: ViessmannSignIn
    @State private var error: String?
    @State private var isBusy = false
    @Environment(\.dismiss) private var dismiss

    init(boiler: BoilerModel, clientID: String) {
        self.boiler = boiler
        self.clientID = clientID
        _signIn = State(initialValue: ViessmannSignIn(clientID: clientID))
    }

    var body: some View {
        NavigationStack {
            Group {
                if let error {
                    ContentUnavailableView {
                        Label("Not signed in", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(error)
                    } actions: {
                        Button("Try again") {
                            signIn = ViessmannSignIn(clientID: clientID)
                            self.error = nil
                        }
                        .buttonStyle(.borderedProminent)
                    }
                } else if isBusy {
                    ProgressView()
                } else {
                    SignInPage(page: signIn.page, finish: finish) { error = $0 }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle("Viessmann")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .interactiveDismissDisabled(isBusy)
        }
    }

    private func finish(_ callback: URL) {
        guard !isBusy else { return }
        isBusy = true
        Task {
            defer { isBusy = false }
            do {
                let token = try await signIn.finish(callback, send: BoilerModel.send)
                if boiler.signedIn(token, clientID: clientID) { dismiss() } else { error = "The sign-in couldn't be stored in the keychain." }
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

private struct SignInPage: UIViewRepresentable {
    let page: URL
    let finish: (URL) -> Void
    let fail: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let settings = WKWebViewConfiguration()
        settings.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: settings)
        view.navigationDelegate = context.coordinator
        view.load(URLRequest(url: page))
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {}

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate {
        private let parent: SignInPage
        private var isFinished = false

        init(_ parent: SignInPage) { self.parent = parent }

        func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
            guard let url = action.request.url, ViessmannSignIn.isCallback(url) else { return decisionHandler(.allow) }
            decisionHandler(.cancel)
            isFinished = true
            parent.finish(url)
        }

        func webView(_ view: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            // Cancelling the last step also ends up here.
            if !isFinished, (error as? URLError)?.code != .cancelled { parent.fail(error.localizedDescription) }
        }
    }
}
