import MediaRemoteAdapter
import SwiftUI

struct ListeningSettings: View {
    @ObservedObject var session: ListeningSession
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var observer = UUID()
    @State private var selectedMac: NearbyListeningMac?
    @State private var code = ""
    @FocusState private var codeFocused: Bool

    private enum Page { case nearby, code, hosting, syncing, listening }

    private var page: Page {
        switch session.mode {
        case .idle: selectedMac == nil ? .nearby : .code
        case .hosting: .hosting
        case .joining: session.audioPhase == .waiting || session.audioPhase == .streaming ? .listening : .syncing
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            switch page {
            case .nearby: nearbyMacs.transition(pageTransition)
            case .code:
                if let selectedMac { joinForm(selectedMac).transition(pageTransition) }
            case .hosting: hostCode.transition(pageTransition)
            case .syncing, .listening: currentSession.transition(pageTransition)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(reduceMotion ? nil : .smooth(duration: 0.28), value: page)
        .onAppear { session.startDiscovery(for: observer) }
        .onDisappear { session.stopDiscovery(for: observer) }
        .onChange(of: session.mode) { _, mode in
            if mode == .idle, selectedMac != nil { codeFocused = true }
        }
        .onChange(of: session.audioPhase) { _, phase in
            if session.mode == .joining, phase == .waiting { selectedMac = nil }
        }
    }

    private var pageTransition: AnyTransition {
        reduceMotion ? .opacity : .offset(x: 10).combined(with: .opacity)
    }

    private var nearbyMacs: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Nearby Macs").font(.headline)
                Spacer()
                Button {
                    session.refreshDiscovery()
                } label: {
                    Label("Refresh nearby Macs", systemImage: "arrow.clockwise")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.glass)
                .help("Refresh nearby Macs")
            }

            if session.nearbyMacs.isEmpty {
                switch session.discovery {
                case .searching:
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Looking for nearby Macs…").foregroundStyle(.secondary)
                    }
                case .ready:
                    message("Waiting for a host. On the other Mac, open Listen Together and choose Host.")
                case .unavailable(let reason):
                    message(reason)
                }
            } else {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(session.nearbyMacs) { mac in
                            Button {
                                session.clearStatus()
                                selectedMac = mac
                                code = ""
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: "laptopcomputer").foregroundStyle(.secondary)
                                    Text(mac.name).lineLimit(1)
                                    Spacer(minLength: 8)
                                    Image(systemName: "chevron.right")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 9)
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .background(.primary.opacity(0.06), in: .rect(cornerRadius: 10))
                            .help("Join \(mac.name)")
                        }
                    }
                }
                .frame(height: min(132, CGFloat(session.nearbyMacs.count) * 42))
            }

            if let status = session.status { message(status) }
            Button {
                session.host()
            } label: {
                Label("Host", systemImage: "plus")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
        }
    }

    private func joinForm(_ mac: NearbyListeningMac) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(mac.name, systemImage: "laptopcomputer").font(.headline)
            message("Enter the six-digit code shown on the host Mac.")
            SecureField("Pairing code", text: $code)
                .font(.title3.monospacedDigit())
                .textFieldStyle(.roundedBorder)
                .focused($codeFocused)
                .onChange(of: code) { _, value in
                    let digits = ListeningPairing.digits(in: value)
                    if digits != value { code = digits }
                }
                .onSubmit { join(mac) }
                .onAppear { codeFocused = true }
            if let status = session.status { message(status) }
            HStack {
                Button("Back", action: resetForm).buttonStyle(.glass)
                Spacer()
                Button("Join") { join(mac) }
                    .buttonStyle(.glassProminent)
                    .disabled(code.count != 6)
            }
        }
    }

    private var hostCode: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Hosting", systemImage: "hifispeaker.2").font(.headline)
                Spacer()
                Text("\(session.guestCount)/\(ListeningSession.maximumGuests) guests")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            if session.audioPhase == .streaming {
                ListeningNowPlaying(player: session.nowPlaying).transition(pageTransition)
            }
            if let code = session.pairingCode {
                VStack(spacing: 4) {
                    Text("Pairing code").font(.caption).foregroundStyle(.secondary)
                    Text(code.prefix(3) + " " + code.suffix(3))
                        .font(.system(size: 34, weight: .semibold, design: .monospaced))
                        .accessibilityLabel(code.map(String.init).joined(separator: " "))
                        .contentTransition(.numericText())
                }
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity)
                .background(.primary.opacity(0.06), in: .rect(cornerRadius: 14))
            }
            if let status = session.status {
                message(status)
            }
            Button("Stop Hosting", action: leave).buttonStyle(.glass)
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: session.audioPhase)
    }

    private var currentSession: some View {
        VStack(alignment: .leading, spacing: 12) {
            if session.audioPhase == .streaming {
                ListeningNowPlaying(player: session.nowPlaying)
                    .transition(pageTransition)
            } else {
                HStack(spacing: 9) {
                    if session.audioPhase == .waiting {
                        Image(systemName: "hifispeaker.2").foregroundStyle(.secondary)
                    } else {
                        ProgressView().controlSize(.small)
                    }
                    Text(session.audioPhase == .waiting ? "Waiting for audio" :
                            (session.audioPhase == .syncing ? "Syncing speakers…" : "Connecting…"))
                        .font(.headline)
                }
            }
            if let host = session.guestHostName {
                message("Host · \(host)")
            }
            if session.audioPhase == .waiting, let status = session.status { message(status) }
            if session.audioPhase == .waiting || session.audioPhase == .streaming {
                DisclosureGroup("Speaker delay") {
                    Stepper(value: $session.guestDelayMilliseconds, in: -150...150, step: 1) {
                        Text("\(session.guestDelayMilliseconds) ms").monospacedDigit()
                            .accessibilityLabel("Guest speaker delay \(session.guestDelayMilliseconds) milliseconds")
                    }
                    .padding(.top, 6)
                }
                .font(.caption)
            }
            Button(page == .syncing ? "Cancel" : "Leave Session", action: leave)
                .buttonStyle(.glass)
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: session.audioPhase)
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func resetForm() {
        selectedMac = nil
        code = ""
        session.clearStatus()
    }

    private func leave() {
        resetForm()
        session.leave()
    }

    private func join(_ mac: NearbyListeningMac) {
        guard code.count == 6 else { return }
        session.join(mac, code: code)
        if session.mode == .joining { code = "" }
    }
}

private struct ListeningNowPlaying: View {
    @ObservedObject var player: PlaybackManager
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 11).fill(.primary.opacity(0.08))
                if let image = player.coverArtwork {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFill()
                        .id(ObjectIdentifier(image))
                        .transition(reduceMotion ? .opacity : .offset(x: 12).combined(with: .opacity))
                } else {
                    Image(systemName: "waveform").foregroundStyle(.secondary)
                }
            }
            .frame(width: 50, height: 50)
            .clipShape(.rect(cornerRadius: 11))
            .accessibilityHidden(true)
            .animation(reduceMotion ? nil : .smooth(duration: 0.32), value: player.coverArtwork.map(ObjectIdentifier.init))

            VStack(alignment: .leading, spacing: 3) {
                Text(player.track?.title ?? "Listening together").font(.headline)
                if let subtitle = player.track?.artist ?? player.track?.applicationName {
                    Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
        }
    }
}
