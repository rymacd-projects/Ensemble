# Ensemble: notes for Claude

Native SwiftUI **macOS** music app (macOS 14+, Swift 5 mode). Black and blue, Spotify-style UI. The project is generated from `project.yml` with XcodeGen. Never hand-edit or commit `.xcodeproj`, `Ensemble/Info.plist` or `Ensemble/Ensemble.entitlements`. Change `project.yml` instead.

This Linux workspace cannot compile Swift. After any change, push to GitHub and read the `Build` Actions run. Fix any compile errors it reports. Do not tell the user a change works until CI is green.

## Layout
- `Ensemble/EnsembleApp.swift`: app entry, menu commands, Settings scene
- `Ensemble/Theme.swift`: ten color palettes (`Palette`), `ThemeStore` (selected theme, saved in UserDefaults, picked from the Theme menu), `Theme` colors (`blue` = main accent, `cyan` = lighter accent), glass panel, button styles
- `Ensemble/Models/Models.swift`: `Song`, `Playlist`, `UploadRecord`, `Paths`
- `Ensemble/Models/ColumnLayout.swift`: `ColumnSpec` + `ColumnLayout` (column order, widths, user-added `custom:<uuid>` columns; saved in UserDefaults key `columnLayout.v1`). `Song.columnText(id)` is the single source of text per column; custom values live in optional `Song.customValues`. LibraryView headers: drag to reorder, `ResizeHandle` drag to resize / double-click to fit. Window min is 900x600; RootView uses a compact sidebar under 1000pt wide.
- `Ensemble/Services/LibraryStore.swift`: import, drag-drop handling, editing, playlists, cover art, JSON persistence
- `Ensemble/Services/PlayerService.swift`: AVPlayer queue, shuffle/repeat, keyboard shortcuts (NSEvent monitor; ignores sheets, panels, text fields)
- Selection and keys: `PlayerService.select(_:in:)` is the single "selected song" for every tab (tabs call it on click); key monitor: Space = `spaceBar()`, Enter = `playSelected()`, Up/Down = `moveSelection`, Cmd+arrows = prev/next/volume. Every song list double-clicks to play.
- `PaneDivider` (Components.swift) is the draggable split between panes (sidebar width in AppStorage `sidebarWidth`, collapses to icons under 150pt; Samples/Master list widths too). `PlayerService` touches `Paths.base/.playing` every ~5 s while playing; `auto-update.sh` waits (keeps the built app, `built_sha`) while that file is under 20 s old so music is never interrupted.
- `Ensemble/Services/BPMDetector.swift`: tempo estimate
- `Ensemble/Services/SpectrumAnalyzer.swift`: per-song loudness of 48 pitch bands over time (FFT), computed when a song starts; `PlayerBar`'s `WaveBackground` reads it at the live playback time
- `Ensemble/Services/NameGenerator.swift`: creative names (Claude API if a key is saved in Keychain, otherwise offline)
- `Ensemble/Services/CoverArt.swift`: crop/convert to 3000x3000 JPEG plus thumbnail
- `Ensemble/Services/SampleFinder.swift`: ShazamKit windowed scan, Google link builder
- `Ensemble/Services/UploadService.swift`: `Platform` (BeatStars, Traktrain, Airbit, DistroKid; URLs live here), linked-account state, `WebSession` (WKWebView that answers file pickers with the song or cover)
- `Ensemble/Views/`: SwiftUI screens (`RootView`, `LibraryView`, `PlayerBar`, `UploadView`, `SamplesView`, `SettingsView`, `Components`)
- `scripts/install.sh`, `scripts/update.sh`: build and install to /Applications plus Desktop alias; install also runs `enable-auto-update.sh`
- `scripts/auto-update.sh` (+ `enable-auto-update.sh`, `disable-auto-update.sh`): launchd agent on the user's Mac, every 2 min. Works in its own clone under ~/Library/Application Support/EnsembleUpdater (avoids Documents permission prompts), builds new `origin/main` commits, sends SIGTERM to Ensemble, swaps /Applications/Ensemble.app and reopens it. Skips a commit that fails to build.
- `Ensemble/Services/MasterAnalyzer.swift` (measures LUFS, true peak, clipping, octave-band balance, stereo, loudness range; reuses `SpectrumAnalyzer.fft`), `MasterScorer.swift` (built-in reference targets `targetBands`/`tolerance`, mix/master/overall scores, verdict, red-to-green `color(for:)`), `MasterStore.swift` (cache `master-cache.json`, library comparison, background `learnLibrary`), `Views/MasterView.swift` (Master tab: drop a file or library song, stars, Canvas graphs). Scoring uses only the built-in references; the library is used only for the comparison card.
- Tabs added later: `Views/CoverArtView.swift` + `Services/ArtworkStore.swift` (`Paths.artwork`, `artwork.json`; photos only, `CoverArt.makeArtwork` converts to 3000x3000), `Views/CanvasView.swift` + `Services/CanvasStore.swift` (`Paths.canvas`, `canvas.json`; `CanvasExporter` crops/trims to 1080x1920 MP4/JPEG). Sample Finder auto-scans the selected song (Shazam) and offers Google search links; WhoSampled was removed at the user's request. Sidebar tab tiles live in `RootView.navRow`.
- CI: if `Build` can't get a macos-15 runner ("not acquired by Runner"), start the manual `Build (fallback)` workflow (`gh workflow run "Build (fallback)"`, macos-15-intel).
- `Ensemble/Services/BounceWatcher.swift`: watches `~/Music/Ensemble/Bounce` (Ableton export folder; needs the `assets.music.read-write` entitlement). Imports a file once its size is stable, prefers WAV/AIFF when several formats share a name, moves originals to `Bounce/Imported`, puts the song on top and plays it (Settings toggle `bounce.autoplay`). Menu: File › Show Bounce Folder (⇧⌘B).
- `scripts/enable-bounce.sh` (+ `bounce-launch.sh`, `disable-bounce.sh`): launchd agent `com.ensemble.bounce` with WatchPaths on the Bounce folder; opens Ensemble when a song lands there while it is closed. Run by install.sh, and once by auto-update.sh (marker `bounce_setup` in EnsembleUpdater; bump `BOUNCE_VERSION` to re-run).
- `Ensemble/Services/QuitSignal.swift`: turns SIGTERM into a normal quit so the library is saved
- `.github/workflows/`: `build.yml` (every push), `release.yml` (tags `v*`)

## Things to remember
- Sidebar tabs are reorderable by drag (`SidebarView.tabs`, order saved in AppStorage `tabOrder`; default has Upload last). Dropping a song on a tab still works; tab drags use a `tab:<key>` payload. Upload sites are listed A to Z via `Platform.sortedByName`. The library "Uploaded to" column shows names only (`Song.uploadNames`); `uploadSummary` keeps the "Uploaded to" wording for the Upload tab.
- Song titles start as the file name minus its extension (no generated names; `NameGenerator` is unused for songs). `Song.key` is the detected musical key (`Services/KeyDetector.swift`, chromagram + Krumhansl profiles), shown in the Key column right after BPM; `LibraryStore.detectKeysOnce` fills it for old songs. Library table: header and rows must both use `.frame(maxWidth: .infinity, alignment: .leading)` or the headings drift out of alignment.
- Master tab's Enhance button: `Services/MasterEnhancer.swift` is our own DSP (20 Hz high-pass, EQ toward `MasterScorer.targetBands`, 2:1 compression when PLR > 12.5, gain to -10 LUFS, look-ahead limiter, re-measure so true peak <= -1 dB). It writes a new 24-bit WAV; `LibraryStore.applyEnhanced` swaps the song's `audioFile` to it and keeps the original in `Song.originalAudioFile`; `revertToOriginal` swaps back and deletes the enhanced file (button shows "Revert to Original" while `originalAudioFile != nil`). Matchering and master_me are GPL (Python / plug-in), so they are not embedded. Tab rows pop up on hover (`hoveredTab`).
- Media keys: `PlayerService.updateNowPlaying` keeps `MPNowPlayingInfoCenter` (title, elapsed, rate, `playbackState`) current and `configureRemoteCommands` handles play/pause/next/previous/seek, so the keyboard keys go to Ensemble, not Music. Space always pauses/plays unless you clicked into a text field since the app came forward (`textFieldArmed`). Option-Command-arrows skip 10 s; Playback menu has Cmd+S shuffle, Cmd+R repeat. `project.yml` declares audio `CFBundleDocumentTypes`; `EnsembleAppDelegate.application(_:open:)` imports and plays opened files; Settings has a 'Make Ensemble the default for music files' button.
- Library order: new songs and songs added to a playlist go to the top. Old libraries are migrated once (`orderVersion`). `Song` fields added later must be optional so old `library.json` files still decode.
- Original name, BPM and time are read-only in the list; creative name and Notes (`userNotes`) are editable. `uploadSummary` is the automatic "Uploaded to" text.
- The four upload sites have no public upload API. Uploads are semi-automatic: an in-app browser opens the upload form and supplies the file; the user presses Publish and "Mark uploaded". If an official API appears, add it behind `Platform`.
- Sample detection is ShazamKit; it needs an internet connection and may need Shazam enabled for the app's bundle ID if matching errors appear.
- The user wants a custom app icon (`Ensemble/Resources/Assets.xcassets/AppIcon.appiconset`, source `icon-1024.png`).

## Shipping a change
1. Edit the Swift files or `project.yml`.
2. Commit and push to `main`; wait for CI.
3. For a downloadable build: bump `MARKETING_VERSION` in `project.yml`, push, then tag `vX.Y.Z`.
4. On the user's Mac the background updater picks up the new commit within a few minutes, restarts Ensemble on its own, and shows a notification. A green CI run is still the check that it compiles; the updater also refuses to swap in a build that fails locally. Manual update: `Update Ensemble.command` or `scripts/update.sh`.
5. This workspace cannot close or reopen the user's Mac apps, so never promise to do that directly; the updater does it.

## Buttons and resizing
- Every action button is `Button { } label: { ActionLabel("Title", icon: "sf.symbol") }.buttonStyle(PrimaryButtonStyle())`. `ActionLabel` shows icon + text and collapses to icon only (tooltip = title) via `ViewThatFits`; buttons never disappear. `GhostButtonStyle` is now an alias of `PrimaryButtonStyle` (same size, theme gradient); do not add new styles. Master header buttons keep their own `buttonLabel`.
- Window minimum is 800x560. Master/Samples list panes and the Cover Art inspector measure the pane width (`paneSpace`) and clamp their width so the detail pane keeps at least ~520pt (inspector: gallery ~420pt), so text never piles up.
- Sidebar playlists: new ones insert at the top; the PLAYLISTS heading toggles an A-Z view (display only, `sortedAZ`); right-click blank space = New Playlist, right-click a playlist = Rename / Delete (Yes/No alert).
- File drops from outside (Desktop, Finder, Apple Music): `DropLoader.types` = fileURL + audio (audio-only items are copied to a temp file). `LibraryStore.importFiles(_:playlist:before:toEnd:)` always adds songs to the library and, when `playlist` is set, to that playlist too; on a row they land just above it, on the end strip at the bottom, on the background/sidebar tab at the top. Dropping on a sidebar playlist adds every dropped song to it.
- Dragging files in from another app: `BringToFrontDropDelegate` on `RootView` plus `DropLoader.bringToFront()` in the row/end-strip/library/playlist drop targets bring Ensemble forward and deminiaturize it; imports insert each song as soon as it is ready (progressive), not after the whole batch.
