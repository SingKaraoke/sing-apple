import AVFoundation
import SingCore
import SingDesign
import SingHost
import SwiftUI

struct SongSettingsSheet: View {
    var host: HostController
    var song: SongSummary
    @Environment(\.dismiss) private var dismiss
    @State private var settings: SongSettings?

    var body: some View {
        NavigationStack {
            Form {
                if settings != nil {
                    SongSettingsForm(settings: Binding(get: { settings ?? SongSettings() }, set: { settings = $0 }))
                } else {
                    ProgressView()
                }
            }
            .formStyle(.grouped)
            .navigationTitle(song.title)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard let settings else { return }
                        Task { await host.updateSongSettings(song.id, settings); dismiss() }
                    }
                }
            }
        }
        .frame(minWidth: 460, minHeight: 520)
        .task { settings = await host.songSettings(song.id) }
    }
}

/// Fix lyric timing by ear: play the song, then nudge lines or tap them in as they are sung.
struct SyncEditorView: View {
    var host: HostController
    var song: SongSummary
    @Environment(\.dismiss) private var dismiss
    @State private var lyrics: Lyrics?
    @State private var player: AVPlayer?
    @State private var now: Double = 0
    @State private var playing = false
    @State private var selected: Int?
    @State private var reaction = 0.15
    @State private var saving = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Button { toggle() } label: { Image(systemName: playing ? "pause.fill" : "play.fill").frame(width: 26) }
                    .keyboardShortcut("p", modifiers: [])
                Button { seek(now - 5) } label: { Image(systemName: "gobackward.5") }
                Button { seek(now + 5) } label: { Image(systemName: "goforward.5") }
                Text(Self.time(now)).monospacedDigit().frame(width: 80, alignment: .leading)
                Slider(value: Binding(get: { now }, set: { seek($0) }), in: 0...max(1, Double(song.durationMs) / 1000))
                Divider().frame(height: 20)
                Button("Shift all −0.1 s") { shiftAll(-0.1) }
                Button("+0.1 s") { shiftAll(0.1) }
            }
            .padding(14)
            Text("Select a line and press Space as it starts to set it, then the next line is selected. Or nudge a line with the arrows.")
                .font(.caption).foregroundStyle(.secondary).padding(.bottom, 8)
            ScrollViewReader { proxy in
                List(selection: $selected) {
                    if let lyrics {
                        ForEach(lyrics.lines.indices, id: \.self) { i in
                            let line = lyrics.lines[i]
                            HStack(spacing: 12) {
                                Text(Self.time(line.start)).monospacedDigit().foregroundStyle(.secondary).frame(width: 80, alignment: .leading)
                                Text(line.text).fontWeight(isCurrent(i) ? .bold : .regular).foregroundStyle(isCurrent(i) ? Color.orange : .primary)
                                Spacer()
                                Button { nudge(i, -0.1) } label: { Image(systemName: "chevron.left") }.buttonStyle(.borderless)
                                Button { nudge(i, 0.1) } label: { Image(systemName: "chevron.right") }.buttonStyle(.borderless)
                                Button("Set here") { setLine(i, at: now) }.buttonStyle(.borderless)
                                Button { seek(max(0, line.start - 1.5)); if !playing { toggle() } } label: { Image(systemName: "play.circle") }.buttonStyle(.borderless)
                            }
                            .tag(i)
                            .id(i)
                        }
                    }
                }
                .onChange(of: selected) { _, v in if let v { withAnimation { proxy.scrollTo(v, anchor: .center) } } }
            }
            .focusable()
            .focused($focused)
            .onKeyPress(.space) {
                guard let i = selected, let l = lyrics, l.lines.indices.contains(i) else { return .ignored }
                setLine(i, at: now - reaction)
                selected = l.lines.indices.contains(i + 1) ? i + 1 : nil
                return .handled
            }
        }
        .frame(minWidth: 820, minHeight: 600)
        .navigationTitle("Lyric timing: \(song.title)")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { player?.pause(); dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    guard let lyrics else { return }
                    saving = true
                    player?.pause()
                    Task {
                        try? await host.saveSyncedLyrics(song.id, lyrics)
                        dismiss()
                    }
                }
                .disabled(lyrics == nil || saving)
            }
        }
        .task {
            let settings = await host.songSettings(song.id)
            lyrics = await host.rawLyrics(song.id).map { $0.shifted(by: Double(settings?.lyricOffsetMs ?? 0) / 1000) }
            if let url = await host.songFileURL(song.id) { player = AVPlayer(url: url) }
            focused = true
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(50))
                if let p = player { now = p.currentTime().seconds.isFinite ? p.currentTime().seconds : now }
            }
        }
        .onDisappear { player?.pause() }
    }

    private func isCurrent(_ i: Int) -> Bool { lyrics?.lineIndex(at: now) == i }

    static func time(_ t: Double) -> String {
        let v = max(0, t)
        return String(format: "%d:%05.2f", Int(v) / 60, v.truncatingRemainder(dividingBy: 60))
    }

    private func toggle() {
        guard let player else { return }
        if playing { player.pause() } else { player.play() }
        playing.toggle()
    }

    private func seek(_ t: Double) {
        let v = max(0, min(t, Double(song.durationMs) / 1000))
        player?.seek(to: CMTime(seconds: v, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        now = v
    }

    private func nudge(_ i: Int, _ d: Double) {
        guard let l = lyrics else { return }
        setLine(i, at: l.lines[i].start + d)
    }

    /// Moves a line with all its words, keeping it before the next line.
    private func setLine(_ i: Int, at t: Double) {
        guard var l = lyrics, l.lines.indices.contains(i) else { return }
        let delta = max(0, t) - l.lines[i].start
        var line = l.lines[i]
        line.start += delta
        line.end += delta
        line.segments = line.segments.map { var s = $0; s.start += delta; s.end += delta; return s }
        line.background = line.background.map { var s = $0; s.start += delta; s.end += delta; return s }
        l.lines[i] = line
        if i > 0, l.lines[i - 1].end > line.start { l.lines[i - 1].end = line.start }
        if l.kind < .line { l.kind = .line }
        lyrics = l
    }

    private func shiftAll(_ d: Double) { lyrics = lyrics?.shifted(by: d) }
}

/// Corrects what the file's tags got wrong, or takes the song out of the library.
struct SongInfoSheet: View {
    var host: HostController
    var song: SongSummary
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var artist = ""
    @State private var album = ""
    @State private var year = ""
    @State private var genre = ""
    @State private var removing = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Title", text: $title)
                    TextField("Artist", text: $artist)
                    TextField("Album", text: $album)
                    TextField("Year", text: $year)
                    TextField("Genre", text: $genre)
                }
                Section {
                    Button("Remove from the library…", role: .destructive) { removing = true }
                } footer: { Text("It leaves the library and the queue. The music file and the history stay.") }
                if let error { Text(verbatim: error).foregroundStyle(.red) }
            }
            .formStyle(.grouped)
            .navigationTitle("Correct this song")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { run { try await host.editSong(song.id, SongInfo(title: title, artist: artist, album: album, year: Int(year), genre: genre), by: "Mac") } }
                        .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty || artist.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .frame(minWidth: 460, minHeight: 440)
        .onAppear {
            title = song.title
            artist = song.artist
            album = song.album ?? ""
            year = song.year.map(String.init) ?? ""
            genre = song.genre ?? ""
        }
        .confirmationDialog("Remove “\(song.title)” from the library?", isPresented: $removing) {
            Button("Remove", role: .destructive) { run { try await host.removeSong(song.id, by: "Mac") } }
        }
    }

    private func run(_ work: @escaping () async throws -> Void) {
        Task {
            do { try await work(); dismiss() } catch { self.error = HostWords.show((error as? ErrorBody)?.message ?? error.localizedDescription) }
        }
    }
}

/// Before the party: the speakers, the TV and every mic, in one go.
struct SoundCheckSheet: View {
    var host: HostController
    @Environment(\.dismiss) private var dismiss
    @State private var result: SoundCheck?
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Sound check").font(.title2.bold())
            switch host.soundCheckStep {
            case .listen: Label("Do you hear the music?", systemImage: "speaker.wave.3.fill").font(.title3)
            case .speak: Label("Now speak into each mic", systemImage: "mic.fill").font(.title3)
            case nil:
                if let r = result {
                    row(r.musicVolume > 0.05, Text("Sound"), sound(r))
                    row(r.tvOn, Text("TV"), Text(r.tvOn ? "The TV window is open." : "The TV window is closed: open it from the sidebar."))
                    if r.mics.isEmpty { row(false, Text("Mics"), Text("No mic is on.")) }
                    ForEach(r.mics) { m in
                        row(m.heard, Text(verbatim: m.name), m.heard ? Text("Heard") : m.problem.map { Text(verbatim: HostWords.show($0)) } ?? Text("Not heard: speak louder or turn it up."))
                    }
                } else {
                    Text("First you hear the music, then everyone speaks into their mic.").foregroundStyle(.secondary)
                }
            }
            if let error { Text(verbatim: error).foregroundStyle(.red) }
            HStack {
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(result == nil ? "Start" : "Again") {
                    error = nil
                    Task {
                        do { result = try await host.soundCheck() } catch { self.error = HostWords.show((error as? ErrorBody)?.message ?? error.localizedDescription) }
                    }
                }
                .buttonStyle(.glassProminent).keyboardShortcut(.defaultAction).disabled(host.soundCheckStep != nil)
            }
        }
        .padding(24)
        .frame(width: 480)
        .frame(minHeight: 260, alignment: .top)
    }

    private func sound(_ r: SoundCheck) -> Text {
        if r.musicVolume <= 0.05 { return Text("The music volume is at zero.") }
        switch r.outputKind {
        case "airplay": return Text("AirPlay always adds about two seconds: plug the speakers into the Mac instead.")
        case "bluetooth": return Text("Bluetooth speakers add 150 to 300 ms: use a cable to sing live.")
        default: return Text(verbatim: r.outputName ?? "Mac")
        }
    }

    private func row(_ ok: Bool, _ title: Text, _ detail: Text) -> some View {
        HStack(spacing: 12) {
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill").font(.title2).foregroundStyle(ok ? .green : .orange)
            VStack(alignment: .leading, spacing: 2) {
                title.font(.headline)
                detail.font(.callout).foregroundStyle(.secondary)
            }
        }
    }
}
