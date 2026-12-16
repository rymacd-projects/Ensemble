import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct SettingsView: View {
    @State private var apiKey = Keychain.get(NameGenerator.keyAccount) ?? ""
    @ObservedObject private var themes = ThemeStore.shared
    @AppStorage(BounceWatcher.autoplayKey) private var bounceAutoplay = true
    @State private var defaultStatus = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Theme").font(.headline)
                Text("Also in the Theme menu at the top of the screen.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textSecondary)
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(34), spacing: 10), count: 10), spacing: 10) {
                    ForEach(Palette.all) { palette in
                        Circle()
                            .fill(LinearGradient(colors: [palette.secondary, palette.primary],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing))
                            .frame(width: 30, height: 30)
                            .overlay(Circle().strokeBorder(Color.white,
                                                           lineWidth: themes.selectedID == palette.id ? 2.5 : 0))
                            .contentShape(Circle())
                            .onTapGesture { themes.selectedID = palette.id }
                            .help(palette.name)
                    }
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Text("Creative names")
                    .font(.headline)
                Text("Ensemble can ask Claude to invent a title for each song. Paste an Anthropic API key to turn that on. Without a key, Ensemble makes names offline.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textSecondary)
                SecureField("Anthropic API key", text: $apiKey)
                    .textFieldStyle(.roundedBorder)
                    .onChange(of: apiKey) { _, newValue in
                        Keychain.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines),
                                     for: NameGenerator.keyAccount)
                    }
                Text("Stored in your Mac's Keychain. Only the file name, BPM and length are sent, never the audio.")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textSecondary)
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Text("Bounce from Ableton").font(.headline)
                Text("Export from Ableton into Music › Ensemble › Bounce. Ensemble adds the song to the top of your library within a few seconds, even if it was closed.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textSecondary)
                Toggle("Play new bounces right away", isOn: $bounceAutoplay)
                Button { BounceWatcher.showInFinder() } label: { ActionLabel("Show Bounce folder in Finder", icon: "folder") }
                    .buttonStyle(PrimaryButtonStyle())
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Text("Default music app").font(.headline)
                Text("Open music files (WAV, MP3, AIFF, M4A, FLAC) with Ensemble from Finder. The keyboard's play, pause, next and previous keys already control Ensemble while it is open. macOS asks you to confirm each file type.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textSecondary)
                Button {
                    Task { await makeDefaultForMusic() }
                } label: { ActionLabel("Make Ensemble the default for music files", icon: "music.note") }
                .buttonStyle(PrimaryButtonStyle())
                if !defaultStatus.isEmpty {
                    Text(defaultStatus)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textSecondary)
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Text("Your library").font(.headline)
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([Paths.base])
                } label: { ActionLabel("Show Ensemble's data folder in Finder", icon: "folder") }
                .buttonStyle(PrimaryButtonStyle())
            }
            Spacer()
        }
        .padding(24)
        .frame(width: 480, height: 580)
        .background(Theme.background)
    }
}

extension SettingsView {
    @MainActor
    func makeDefaultForMusic() async {
        let types: [UTType] = [.wav, .mp3, .aiff, .mpeg4Audio,
                               UTType("com.apple.m4a-audio"), UTType("org.xiph.flac")].compactMap { $0 }
        var done = 0
        for type in types {
            do {
                try await NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpen: type)
                done += 1
            } catch {
                continue
            }
        }
        defaultStatus = done == types.count
            ? "Done. Ensemble now opens music files."
            : "Ensemble is now the default for \(done) of \(types.count) file types. Skipped types stay with their current app."
    }
}
