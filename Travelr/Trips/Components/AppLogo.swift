import SwiftUI

/// The We Should Go logo: the app icon's smiling suitcase, plus an optional wordmark.
struct AppLogo: View {
    var size: CGFloat = 96
    var showsWordmark = true

    var body: some View {
        VStack(spacing: 10) {
            Image("Logo")
                .resizable()
                .scaledToFit()
                .frame(width: size, height: size)
                .clipShape(.rect(cornerRadius: size * 0.225, style: .continuous))
                .shadow(color: .black.opacity(0.12), radius: 8, y: 4)
                .accessibilityHidden(true)
            if showsWordmark {
                Text("Travelr")
                    .font(.title2.weight(.bold))
                    .fontDesign(.rounded)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Travelr")
    }
}

#Preview {
    AppLogo()
}
