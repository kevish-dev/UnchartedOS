import SwiftUI

struct SettingsGlass: View {
    var cornerRadius: CGFloat = 18

    var body: some View {
        Color.clear
            .glassEffect(.regular, in: .rect(cornerRadius: cornerRadius))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
