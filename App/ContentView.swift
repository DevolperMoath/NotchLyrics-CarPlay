import SwiftUI
import UniformTypeIdentifiers
import UIKit

@MainActor
struct ContentView: View {
    @ObservedObject var model: AppModel
    @State private var showSettings = false
    @State private var showImporter = false
    @State private var importError: String?
    private let accent = Color(red: 0.60, green: 0.85, blue: 1.0)

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    header
                    lyricCard
                    if model.mode != .idle {
                        progressCard
                        offsetCard
                        sessionActions
                    } else {
                        startActions
                    }
                    if !model.message.isEmpty {
                        Text(model.message)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let importError {
                        Text(importError).font(.footnote).foregroundStyle(.orange)
                    }
                    if !model.liveMessage.isEmpty {
                        Label(model.liveMessage, systemImage: model.liveActive ? "checkmark.circle" : "info.circle")
                            .font(.footnote)
                            .foregroundStyle(model.liveActive ? accent : .secondary)
                    }
                    safetyNote
                }
                .padding(22)
                .padding(.bottom, 24)
                .frame(maxWidth: 570)
                .frame(maxWidth: .infinity)
            }
            .background {
                ZStack {
                    Color(red: 0.035, green: 0.045, blue: 0.065)
                    RadialGradient(colors: [Color(red: 0.12, green: 0.24, blue: 0.36), .clear],
                                   center: .topTrailing, startRadius: 0, endRadius: 460)
                }
                .ignoresSafeArea()
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showSettings = true } label: {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel("Settings")
                    .disabled(model.busy)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .tint(accent)
        }
        .sheet(isPresented: $showSettings) {
            SettingsView(model: model)
                .preferredColorScheme(.dark)
        }
        .fileImporter(isPresented: $showImporter,
                      allowedContentTypes: [UTType(filenameExtension: "lrc") ?? .plainText, .plainText],
                      allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls):
                if let url = urls.first {
                    importError = nil
                    Task { await model.importLRC(url: url) }
                }
            case .failure(let error): importError = error.localizedDescription
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Image(systemName: "quote.bubble.fill")
                    .font(.system(size: 27, weight: .medium))
                    .foregroundStyle(accent)
                Text("NotchLyrics")
                    .font(.system(size: 35, weight: .bold, design: .rounded))
                    .tracking(-1.4)
            }
            Text("Synced words. No audio playback.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            HStack(spacing: 6) {
                Circle().fill(model.playerConnected ? Color.green : (model.connected ? Color.orange : Color.secondary)).frame(width: 7, height: 7)
                Text(model.playerConnected ? "Spotify player connected" : (model.connected ? "Spotify authorized · player not connected" : "Spotify not authorized"))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var lyricCard: some View {
        let s = model.state
        let ready = model.mode == .idle
        return VStack(alignment: .leading, spacing: 19) {
            HStack(alignment: .center, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14)
                        .fill(accent.opacity(0.14))
                    Image(systemName: s.status.symbol)
                        .font(.system(size: 25, weight: .semibold))
                        .foregroundStyle(accent)
                }
                .frame(width: 54, height: 54)
                VStack(alignment: .leading, spacing: 4) {
                    Text(ready ? "No active session" : s.title)
                        .font(.headline)
                        .lineLimit(1)
                    Text(ready ? "Start the demo or connect Spotify" : (s.artist.isEmpty ? "Waiting for music" : s.artist))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 4)
                if model.liveActive {
                    Image(systemName: "dot.radiowaves.left.and.right")
                        .foregroundStyle(accent)
                        .accessibilityLabel("Live Activity active")
                }
            }
            Divider().overlay(.white.opacity(0.06))
            VStack(alignment: .leading, spacing: 10) {
                Text(ready ? "Your lyrics,\nat a glance." : s.currentLine)
                    .font(.system(size: 30, weight: .semibold, design: .default))
                    .foregroundStyle(.white)
                    .lineLimit(4)
                    .minimumScaleFactor(0.72)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .multilineTextAlignment(.leading)
                    .environment(\.layoutDirection, LyricDirection.isRTL(s.currentLine) ? .rightToLeft : .leftToRight)
                    .accessibilityLabel("Current line")
                    .accessibilityValue(Text(ready ? "No active lyrics" : s.currentLine))
                if !s.nextLine.isEmpty && !ready {
                    Text(s.nextLine)
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .multilineTextAlignment(.leading)
                        .environment(\.layoutDirection, LyricDirection.isRTL(s.nextLine) ? .rightToLeft : .leftToRight)
                        .accessibilityLabel("Next line")
                        .accessibilityValue(Text(s.nextLine))
                }
            }
            .frame(minHeight: 110, alignment: .topLeading)
            HStack {
                Label(ready ? "Ready" : s.status.title, systemImage: s.status.symbol)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(s.status == .playing ? accent : Color.secondary)
                Spacer()
                if !ready { Text(s.source).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
            }
        }
        .padding(22)
        .background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 27))
        .overlay {
            RoundedRectangle(cornerRadius: 27)
                .strokeBorder(.white.opacity(0.12), lineWidth: 1)
        }
    }

    private var progressCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Playback position").font(.subheadline.weight(.semibold))
                Spacer()
                if let url = model.track?.spotifyURL {
                    Link(destination: url) {
                        Label("Open Spotify", systemImage: "arrow.up.right")
                            .font(.caption)
                    }
                }
            }
            let duration = max(1, model.track?.duration ?? 1)
            if model.mode == .local {
                Slider(value: Binding(get: { min(duration, model.position) }, set: { model.seekLocal($0) }),
                       in: 0...duration)
                    .accessibilityLabel("Demo playback position")
            } else {
                ProgressView(value: min(duration, model.position), total: duration)
                    .tint(accent)
            }
            HStack {
                Text(clock(model.position))
                Spacer()
                Text(clock(model.track?.duration ?? 0))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            if model.mode == .local {
                Button { model.toggleLocalPlayback() } label: {
                    Label(model.localPlaying ? "Pause demo" : "Resume demo",
                          systemImage: model.localPlaying ? "pause.fill" : "play.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass)
                Text("Local timeline only; the app never plays audio.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(18)
        .background(.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 22))
    }

    private var offsetCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Sync offset").font(.subheadline.weight(.semibold))
            HStack(spacing: 14) {
                Button { model.setOffset(model.offset - 0.25) } label: {
                    Image(systemName: "minus").frame(width: 44, height: 44)
                }
                .buttonStyle(.glass)
                .disabled(model.offset <= -10)
                .accessibilityLabel("Delay lyrics by 0.25 seconds")

                VStack(spacing: 4) {
                    Text(String(format: "%+.2f s", model.offset))
                        .font(.system(size: 26, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(accent)
                    Button("Reset") { model.setOffset(0) }
                        .font(.caption)
                        .disabled(model.offset == 0)
                }
                .frame(maxWidth: .infinity)

                Button { model.setOffset(model.offset + 0.25) } label: {
                    Image(systemName: "plus").frame(width: 44, height: 44)
                }
                .buttonStyle(.glass)
                .disabled(model.offset >= 10)
                .accessibilityLabel("Advance lyrics by 0.25 seconds")
            }
            Text("Positive = earlier lyrics. Negative = later. Saved on this iPhone.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(18)
        .background(.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 22))
    }

    private var startActions: some View {
        VStack(spacing: 12) {
            Button {
                if model.connected { Task { await model.startSpotify() } }
                else { showSettings = true }
            } label: {
                Label(model.connected ? "Start Spotify sync" : "Connect Spotify", systemImage: "waveform")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
            }
            .buttonStyle(.glassProminent)
            .disabled(model.busy || (model.connected && !model.lrclibConfigured))
            if !model.spotifyApproved {
                Text("Open Spotify connection to set up an authorized integration. Demo and local LRC need no account.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Button { Task { await model.startDemo() } } label: {
                Label("Run demo", systemImage: "play.circle")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 5)
            }
            .buttonStyle(.glass)
            .disabled(model.busy)
            Button { showImporter = true } label: {
                Label("Import my LRC file", systemImage: "doc.badge.plus")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 5)
            }
            .buttonStyle(.glass)
            .disabled(model.busy)
        }
        .controlSize(.large)
    }

    private var sessionActions: some View {
        VStack(spacing: 10) {
            if model.mode == .spotify {
                Button { model.openSpotify() } label: {
                    Label("Open Spotify on this iPhone", systemImage: "music.note")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass)
                Button { model.retryNow() } label: {
                    Label("Refresh playback & lyrics", systemImage: "arrow.clockwise")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                }
                .buttonStyle(.glass)
                .disabled(model.busy)
            }
            if !model.liveActive {
                Button { Task { await model.restartActivity() } } label: {
                    Label("Start Live Activity", systemImage: "rectangle.on.rectangle")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                }
                .buttonStyle(.glass)
                .disabled(model.busy)
            }
            Button(role: .destructive) { Task { await model.stop() } } label: {
                Label("End session", systemImage: "stop.circle")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 5)
            }
            .buttonStyle(.glass)
            .disabled(model.busy)
        }
        .controlSize(.large)
    }

    private var safetyNote: some View {
        Label {
            Text("Live Activities may appear in CarPlay, on the Lock Screen and in Dynamic Island. Sync requires this app in the foreground; set up while parked.")
        } icon: {
            Image(systemName: "info.circle")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func clock(_ seconds: Double) -> String {
        guard seconds.isFinite else { return "0:00" }
        let total = Int(max(0, seconds))
        return "\(total / 60):" + String(format: "%02d", total % 60)
    }
}

@MainActor
private struct SettingsView: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var clientID = ""
    @State private var confirmDisconnect = false
    @State private var confirmClear = false
    @State private var confirmEnable = false
    @State private var confirmDisable = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Spotify connection") {
                    if model.spotifyApproved {
                        Label("Spotify connection available", systemImage: "checkmark.shield")
                            .foregroundStyle(.green)
                            .font(.subheadline.weight(.medium))
                        Link("Open Spotify Developer Dashboard",
                             destination: URL(string: "https://developer.spotify.com/dashboard")!)
                        Text("Experimental App Remote SDK. Register the callback below and paste your Client ID. Free account support is not guaranteed. Never enter a Client Secret.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        TextField("32-character Client ID", text: $clientID)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .font(.system(.body, design: .monospaced))
                            .disabled(model.busy)
                            .onChange(of: clientID) { _, value in model.saveClientID(value) }
                        Button {
                            Task { await model.connect(clientID: clientID) }
                        } label: {
                            if model.busy { ProgressView() }
                            else { Text(model.connected ? "Reconnect App Remote" : "Sign in for App Remote") }
                        }
                        .disabled(model.busy || clientID.trimmingCharacters(in: .whitespacesAndNewlines).count != 32)
                        if !model.lrclibConfigured {
                            Text("Set LRCLIBContact in App/Info.plist. No LRCLIB API key is required.")
                                .font(.footnote)
                                .foregroundStyle(.orange)
                        }
                        if model.connected {
                            Button("Disconnect & delete cache", role: .destructive) { confirmDisconnect = true }
                                .disabled(model.busy)
                        }
                        Button("Disable Spotify integration", role: .destructive) { confirmDisable = true }
                            .disabled(model.busy)
                    } else {
                        Label(model.spotifyIntegrationAvailable ? "Set up Spotify" : "Integration unavailable in this build",
                              systemImage: "lock.shield")
                            .font(.subheadline.weight(.medium))
                        Text("Spotify’s developer policy restricts combining Spotify content with third-party lyrics. Only enable this integration with the required Spotify approval and rights to display and cache lyrics. A Client ID alone is not permission.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        Link("Read Spotify Developer Policy",
                             destination: URL(string: "https://developer.spotify.com/policy")!)
                        if model.spotifyIntegrationAvailable {
                            Button("Enable authorized Spotify integration") { confirmEnable = true }
                                .disabled(model.busy)
                        }
                    }
                    Text("OAuth callback: " + Configuration.redirectURI)
                        .font(.caption2.monospaced())
                        .textSelection(.enabled)
                    Button {
                        UIPasteboard.general.string = Configuration.redirectURI
                    } label: {
                        Label("Copy callback URL", systemImage: "doc.on.doc")
                    }
                    if !model.message.isEmpty {
                        Text(model.message).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Section("Display") {
                    Toggle("Keep screen awake during a session", isOn: Binding(
                        get: { model.keepScreenAwake },
                        set: { model.setKeepScreenAwake($0) }
                    ))
                    Text("Prevents automatic locking only while NotchLyrics is open. Manually locking the iPhone or switching apps still suspends sync.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Section("Privacy") {
                    Text("Access and refresh tokens stay in the iPhone Keychain. Authorized Spotify track metadata is sent to LRCLIB for lookup; lyrics are cached locally. No audio, analytics or custom server.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Button("Clear cached lyrics", role: .destructive) { confirmClear = true }
                        .disabled(model.busy)
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .disabled(model.busy)
                }
            }
            .onAppear {
                clientID = model.spotifyClientIDDraft
            }
            .alert("Authorized use only", isPresented: $confirmEnable) {
                Button("I have the required permission") { model.enableSpotifyIntegration() }
                Button("Cancel", role: .cancel) { }
            } message: {
                Text("Confirm only if you have the necessary Spotify approval and rights to display and cache third-party lyrics. This app cannot grant that permission. Authorized track metadata will be sent to LRCLIB.")
            }
            .confirmationDialog("Disable Spotify and delete local tokens and lyrics?", isPresented: $confirmDisable, titleVisibility: .visible) {
                Button("Disable integration", role: .destructive) { Task { await model.disableSpotifyIntegration() } }
            }
            .confirmationDialog("Disconnect Spotify and clear local data?", isPresented: $confirmDisconnect, titleVisibility: .visible) {
                Button("Disconnect", role: .destructive) { Task { await model.disconnect() } }
            }
            .confirmationDialog("Clear cached lyrics and end the current session?", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("Clear cache", role: .destructive) { Task { await model.clearCache() } }
            }
        }
    }
}
