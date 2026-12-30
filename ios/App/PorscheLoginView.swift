import FeynmanCore
import SwiftUI
import WebKit

struct PorscheLoginView: View {
    let car: CarModel
    @State private var login: PorscheLogin?
    @State private var step: PorscheLogin.Step?
    @State private var email = ""
    @State private var password = ""
    @State private var letters = ""
    @State private var error: String?
    @State private var isBusy = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                switch step {
                case .captcha(let image): captcha(image)
                case .passkey: passkey
                default: credentials
                }
                if let error { Section { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) } }
            }
            .disabled(isBusy)
            .overlay { if isBusy { ProgressView() } }
            .navigationTitle("Porsche ID")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .interactiveDismissDisabled(isBusy)
        }
    }

    private var credentials: some View {
        Section {
            TextField("E-mail", text: $email)
                .textContentType(.username).keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
            SecureField("Password", text: $password).textContentType(.password)
            Button("Sign in") {
                let login = PorscheLogin(send: CarModel.send), email = email, secret = password
                self.login = login
                password = ""
                go { try await login.start(email: email, password: secret) }
            }
            .disabled(email.isEmpty || password.isEmpty)
        } footer: {
            Text("The app sends the password only to Porsche and doesn't store it. It keeps the access that Porsche gives it in this iPhone's keychain.")
        }
    }

    private func captcha(_ image: String) -> some View {
        Section {
            CaptchaPicture(image: image).frame(height: 120)
            TextField("Letters in the picture", text: $letters).textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("Continue") {
                guard let login else { return }
                let answer = letters
                letters = ""
                go { try await login.answer(captcha: answer) }
            }
            .disabled(letters.isEmpty)
        } footer: {
            Text("Porsche wants to know that you're a person. There is one attempt per sign-in.")
        }
    }

    private var passkey: some View {
        Section {
            Button("Skip and continue") {
                guard let login else { return }
                go { try await login.skipPasskey() }
            }
        } footer: {
            Text("Porsche offers to set up a passkey for your account. This app can't do that, so it has to skip the offer.")
        }
    }

    private func go(_ next: @escaping () async throws -> PorscheLogin.Step) {
        isBusy = true
        error = nil
        Task {
            defer { isBusy = false }
            do {
                let step = try await next()
                guard case .done(let token) = step else { return self.step = step }
                if car.signedIn(token) { dismiss() } else { fail("The sign-in couldn't be stored in the keychain.") }
            } catch {
                fail(error.localizedDescription)
            }
        }
    }

    /// Never tries again by itself. The owner starts over.
    private func fail(_ message: String) {
        step = nil
        login = nil
        error = message
    }
}

/// The picture is usually an SVG, which only a web view can show.
private struct CaptchaPicture: UIViewRepresentable {
    let image: String

    func makeUIView(context: Context) -> WKWebView {
        let settings = WKWebViewConfiguration()
        settings.defaultWebpagePreferences.allowsContentJavaScript = false
        settings.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: settings)
        view.scrollView.isScrollEnabled = false
        view.loadHTMLString(
            "<meta name=\"viewport\" content=\"width=device-width\"><body style=\"margin:0;background:#fff\"><img src=\"\(image)\" style=\"width:100%;height:100vh;object-fit:contain\">",
            baseURL: nil
        )
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {}
}
