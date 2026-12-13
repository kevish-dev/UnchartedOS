import AppKit
import SwiftUI

struct ListeningSettings: View {
    @ObservedObject var session: ListeningSession
    @State private var invitation = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(session.status)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.updatesFrequently)

            if session.mode == .idle {
                VStack(alignment: .leading, spacing: 8) {
                    Button("Host Audio Session") { session.host() }
                    Text("Shares audio from this Mac, including browser tabs and system sounds.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Divider()
                HStack {
                    SecureField("Invitation from the host Mac", text: $invitation)
                        .onSubmit(join)
                    Button("Join", action: join)
                        .disabled(invitation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            } else {
                if let text = session.invitation {
                    Button("Copy Invitation") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(text, forType: .string)
                    }
                    Text("Send the invitation to the other Mac on the same network.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if session.guestIsPlaying {
                    Stepper(value: $session.guestDelayMilliseconds, in: -150...150, step: 1) {
                        Text("Guest speaker delay \(session.guestDelayMilliseconds) ms")
                    }
                    Text("Increase the delay if this Mac sounds early. Decrease it if this Mac sounds late.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Button(session.mode == .hosting ? "End Session" : "Leave Session") { session.leave() }
            }
        }
        .padding(24)
        .frame(width: 420)
    }

    private func join() {
        session.join(invitation)
        if session.mode != .idle { invitation = "" }
    }
}
