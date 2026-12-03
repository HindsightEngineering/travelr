import SwiftUI
#if os(iOS)
import PassKit

/// "Open boarding pass" on travel day (spec §6.18). Opens the pass in Wallet if it's already there
/// (Wallet provides the flight Live Activity, airport maps and Find My luggage), otherwise offers Add to Wallet.
struct WalletPassButton: View {
    let passData: Data

    @State private var isAdding = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button("Open boarding pass", systemImage: "wallet.pass") {
            guard let pass = try? PKPass(data: passData) else { return }
            let library = PKPassLibrary()
            if library.containsPass(pass), let url = pass.passURL {
                openURL(url)
            } else {
                isAdding = true
            }
        }
        .sheet(isPresented: $isAdding) {
            AddPassView(data: passData)
        }
    }
}

private struct AddPassView: UIViewControllerRepresentable {
    let data: Data

    func makeUIViewController(context: Context) -> UIViewController {
        guard let pass = try? PKPass(data: data), let controller = PKAddPassesViewController(pass: pass) else {
            return UIViewController()
        }
        return controller
    }

    func updateUIViewController(_ controller: UIViewController, context: Context) {}
}
#endif
