import AppKit
import SingCore
import SingDesign
import SingHost
import SwiftUI

/// What is happening on stage: the song and its words, what comes next, and the sound.
struct NowPlayingPane: View {
    var host: HostController
    @Environment(\.singTheme) private var theme

    var body: some View {
        let np = host.nowPlaying
        ZStack {
            BlobBackground(colors: (np.entry?.song.paletteColors ?? theme.blobs).vivid(with: theme), base: theme.background, period: 48, dim: 0.5, still: np.state != .playing)
            GeometryReader { geo in
                let wide = geo.size.width > 900
                ScrollView {
                    VStack(spacing: 20) {
                        if wide {
                            HStack(alignment: .top, spacing: 20) {
                                stage(np)
                                UpNextCard(host: host).frame(width: 320)
                            }
                        } else {
                            stage(np)
                            UpNextCard(host: host)
                        }
                        if np.entry == nil {
                            MicCard(host: host)
                        } else if wide {
                            HStack(alignment: .top, spacing: 20) { SongMixCard(host: host); MicCard(host: host) }
                        } else {
                            SongMixCard(host: host)
                            MicCard(host: host)
                        }
                    }
                    .padding(24)
                    .frame(maxWidth: 1280)
                    .frame(maxWidth: .infinity)
                }
                .scrollIndicators(.never)
            }
        }
        .environment(\.colorScheme, .dark)
        .foregroundStyle(.white)
        .navigationTitle("On stage")
    }

    @ViewBuilder private func stage(_ np: NowPlaying) -> some View {
        if let entry = np.entry {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 22) {
                    CoverView(song: entry.song, size: 132, radius: 20, host: host)
                        .shadow(color: .black.opacity(0.35), radius: 20, y: 10)
                        .id(entry.song.id)
                        .transition(.scale(scale: 0.9).combined(with: .opacity))
                    VStack(alignment: .leading, spacing: 6) {
                        Text(label(np.state)).font(.subheadline.weight(.semibold)).foregroundStyle(theme.accentSoft)
                        Text(entry.song.title).font(.system(size: 34, weight: .bold)).lineLimit(2).minimumScaleFactor(0.7)
                        Text(entry.song.artist).font(.title3).opacity(0.75).lineLimit(1)
                        if !entry.singers.isEmpty { HStack(spacing: 14) { ForEach(entry.singers) { SingerChip($0) } }.padding(.top, 4) }
                    }
                    Spacer(minLength: 0)
                }
                if np.state == .preparing { PreparingRow(host: host, id: entry.song.id) } else { StageLyrics(host: host) }
            }
            .animation(.spring(response: 0.6, dampingFraction: 0.85), value: entry.id)
        } else {
            QuickStart(host: host)
        }
    }

    private func label(_ s: PlaybackState) -> LocalizedStringKey {
        switch s {
        case .idle: "Waiting for a song"
        case .preparing: "Preparing"
        case .countdown: "Get ready"
        case .playing: "Now singing"
        case .paused: "Paused"
        case .finished: "Finished"
        }
    }
}

private struct PreparingRow: View {
    var host: HostController
    var id: SongID

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Separating the voice from the music…").font(.headline)
            ProgressView(value: host.preparing[id] ?? 0).tint(.white)
            Text("The song starts by itself when it is ready.").font(.callout).opacity(0.7)
        }
        .frame(maxWidth: .infinity, minHeight: 220, alignment: .leading)
        .padding(24)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 24))
    }
}

/// The same scrolling words as the TV, in small.
private struct StageLyrics: View {
    var host: HostController

    private var settings: TVDisplaySettings {
        var tv = host.settings.tv
        tv.lyricSize = 68
        tv.contextLines = 2
        if host.nowPlaying.entry?.battle == true { tv.showSingerNames = true }
        tv.showPreviousLine = true
        tv.showNextLine = true
        tv.showTranslation = false
        return tv
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let lyrics = host.lyrics, lyrics.kind != .plain {
                LyricsColumn(lyrics: lyrics, clock: { [host] in host.lyricTime }, settings: settings, singers: host.nowPlaying.entry?.singers ?? [], scale: 0.42)
                    .frame(height: 230)
                HStack(spacing: 6) {
                    Image(systemName: "text.quote")
                    Text(sync(lyrics.kind)) + Text(verbatim: " · \(lyrics.source.rawValue)")
                    Spacer()
                    TimingControl(host: host)
                }
                .font(.caption).opacity(0.75)
            } else {
                ContentUnavailableView("No synced lyrics for this song", systemImage: "text.quote", description: Text("Right-click it in the library to look for lyrics again or to time them yourself."))
                    .frame(height: 230)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 24))
    }

    private func sync(_ k: LyricsKind) -> LocalizedStringKey {
        switch k {
        case .syllable: "Synced by syllable"
        case .word: "Synced by word"
        case .line: "Synced by line"
        case .plain: "Not synced"
        }
    }
}

/// Words too early or too late for this song: fixed on the spot and remembered.
private struct TimingControl: View {
    var host: HostController

    var body: some View {
        let ms = host.nowPlaying.lyricOffsetMs
        HStack(spacing: 8) {
            Text("Words")
            Button { host.setLyricOffset(ms - 100) } label: { Image(systemName: "minus.circle.fill") }.help("Show the words earlier")
            Text(verbatim: ms == 0 ? "0 s" : String(format: "%+.1f s", Double(ms) / 1000)).monospacedDigit().frame(minWidth: 44)
            Button { host.setLyricOffset(ms + 100) } label: { Image(systemName: "plus.circle.fill") }.help("Show the words later")
        }
        .buttonStyle(.plain)
        .font(.callout)
    }
}

/// Nothing playing: songs that can start right now.
private struct QuickStart: View {
    var host: HostController
    @Environment(AppModel.self) private var app
    @State private var songs: [SongSummary] = []
    @State private var queueFor: SongSummary?
    @State private var checking = false

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 6) {
                if let first = host.queue.entries.first {
                    // Songs wait but nothing plays: back from the quiz, or Sing! was reopened.
                    Text("Everyone ready?").font(.system(size: 34, weight: .bold))
                    Text(verbatim: [first.song.title, first.singers.map(\.name).joined(separator: " & ").nilIfEmpty].compactMap { $0 }.joined(separator: " · ")).font(.title3).opacity(0.75).lineLimit(1)
                    Button { host.play() } label: { Label("Let's go!", systemImage: "play.fill").font(.title2.weight(.bold)).padding(.horizontal, 10).padding(.vertical, 6) }
                        .buttonStyle(.glassProminent).controlSize(.extraLarge).padding(.top, 8)
                } else {
                    Text("What shall we sing?").font(.system(size: 34, weight: .bold))
                    Text("Pick a song here, in the library or from a phone.").font(.title3).opacity(0.75)
                }
                Button { checking = true } label: { Label("Sound check", systemImage: "waveform.badge.mic") }.buttonStyle(.glass).controlSize(.large).padding(.top, 6)
            }
            if songs.isEmpty {
                Button { app.pane = .library } label: { Label("Open the library", systemImage: "square.stack") }.buttonStyle(.glassProminent).controlSize(.large)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 128, maximum: 170), spacing: 16, alignment: .top)], alignment: .leading, spacing: 18) {
                    ForEach(songs) { s in SongTile(song: s, host: host, size: 128) { queueFor = s } }
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 300, alignment: .topLeading)
        .task(id: host.songs.count) {
            let shelves = (try? await host.browse(singer: nil, limit: 10))?.shelves ?? []
            songs = (shelves.first { $0.kind == .mostSung && $0.songs.count >= 4 } ?? shelves.first { $0.kind == .ready } ?? shelves.first)?.songs.prefix(10).map { $0 } ?? []
        }
        .sheet(item: $queueFor) { QueueSheet(host: host, song: $0) }
        .sheet(isPresented: $checking) { SoundCheckSheet(host: host) }
    }
}

private struct UpNextCard: View {
    var host: HostController
    @Environment(AppModel.self) private var app

    var body: some View {
        let entries = host.queue.withEstimates(remainingCurrent: max(0, host.duration - host.lyricTime))
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Up next").font(.headline)
                Spacer()
                if !entries.isEmpty { Button("See all") { app.pane = .queue }.buttonStyle(.plain).font(.callout).opacity(0.75) }
            }
            if entries.isEmpty {
                Text("The queue is empty").opacity(0.6)
            }
            ForEach(entries.prefix(6)) { e in
                HStack(spacing: 11) {
                    CoverView(song: e.song, size: 42, radius: 9, host: host)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(e.song.title).font(.callout.weight(.semibold)).lineLimit(1)
                        HStack(spacing: 5) {
                            ForEach(e.singers.prefix(3)) { s in Circle().fill(s.color).frame(width: 7, height: 7) }
                            Text(e.singers.map(\.name).joined(separator: " & ").nilIfEmpty ?? e.song.artist).font(.caption).opacity(0.7).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 4)
                    if let t = e.estimatedStart { Text(t, style: .time).font(.caption.monospacedDigit()).opacity(0.65) }
                }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 24))
    }
}

private struct SongMixCard: View {
    var host: HostController

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Song").font(.headline)
            HStack(spacing: 14) {
                StepField(title: "Key", text: host.nowPlaying.keyShift == 0 ? "0" : String(format: "%+d", host.nowPlaying.keyShift),
                          down: { host.setKey(host.nowPlaying.keyShift - 1) }, up: { host.setKey(host.nowPlaying.keyShift + 1) }, reset: { host.setKey(0) })
                StepField(title: "Tempo", text: "\(Int((host.nowPlaying.tempo * 100).rounded())) %",
                          down: { host.setTempo(host.nowPlaying.tempo - 0.05) }, up: { host.setTempo(host.nowPlaying.tempo + 0.05) }, reset: { host.setTempo(1) })
            }
            .disabled(host.nowPlaying.entry == nil)
            if host.nowPlaying.loopStartMs != nil {
                Button { host.setLoop(start: nil, end: nil) } label: { Label("Stop practice loop", systemImage: "repeat") }.buttonStyle(.glassProminent)
            } else {
                Button { loopLine() } label: { Label("Practice: loop this line", systemImage: "repeat") }.buttonStyle(.glass).disabled(host.lyrics == nil)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 24))
    }

    private func loopLine() {
        guard let l = host.lyrics, let i = l.lineIndex(at: host.lyricTime) ?? l.lines.firstIndex(where: { $0.start > host.lyricTime }) else { return }
        host.setLoop(start: Int(max(0, l.lines[i].start - 1) * 1000), end: Int((l.lines[i].end + 0.6) * 1000))
    }
}

private struct StepField: View {
    var title: LocalizedStringKey
    var text: String
    var down: () -> Void
    var up: () -> Void
    var reset: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.callout)
            HStack(spacing: 0) {
                Button(action: down) { Image(systemName: "minus").frame(width: 34, height: 30).contentShape(.rect) }
                Text(text).monospacedDigit().fontWeight(.semibold).frame(maxWidth: .infinity).contentShape(.rect).onTapGesture(count: 2, perform: reset).help("Double-click to reset")
                Button(action: up) { Image(systemName: "plus").frame(width: 34, height: 30).contentShape(.rect) }
            }
            .buttonStyle(.plain)
            .background(.white.opacity(0.1), in: .capsule)
        }
        .frame(maxWidth: .infinity)
    }
}

private struct MicCard: View {
    @Bindable var host: HostController

    var body: some View {
        let on = host.settings.playback.micEnabled
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Text("Microphone").font(.headline)
                MicMeter(level: { [host] in host.micLevel }, active: host.micRunning)
                Spacer()
                Toggle("Microphone", isOn: $host.settings.playback.micEnabled).toggleStyle(.switch).labelsHidden()
            }
            if on, let msg = host.micStateText {
                VStack(alignment: .leading, spacing: 8) {
                    Label(msg, systemImage: "mic.slash.fill").font(.callout)
                    HStack {
                        Button("Reset microphone permission") { host.resetMicPermission() }
                        Button("Open Privacy Settings") {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
                        }
                    }
                    .buttonStyle(.glass)
                }
                .padding(12)
                .background(.orange.opacity(0.18), in: RoundedRectangle(cornerRadius: 16))
            }
            LabeledSlider(title: "Mic volume", value: $host.settings.playback.micGain, format: { "\(Int($0 * 100)) %" })
            Picker("Effect", selection: $host.settings.playback.micPreset) {
                ForEach(MicPreset.allCases, id: \.rawValue) { Text(LocalizedStringKey($0.name)).tag($0.rawValue) }
            }
            HStack(spacing: 18) {
                LabeledSlider(title: "Reverb", value: $host.settings.playback.micReverb, format: { "\(Int($0 * 100)) %" })
                LabeledSlider(title: "Echo", value: $host.settings.playback.micEcho, format: { "\(Int($0 * 100)) %" })
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 24))
    }
}

struct LabeledSlider: View {
    var title: LocalizedStringKey
    @Binding var value: Double
    var range: ClosedRange<Double> = 0...1
    var format: (Double) -> String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text(format(value)).monospacedDigit().opacity(0.7)
            }
            .font(.callout)
            Slider(value: $value, in: range).controlSize(.small).tint(.white)
        }
    }
}

/// Mic level bars drawn with plain layers: updating them never re-lays out the SwiftUI window.
struct MicMeter: NSViewRepresentable {
    var level: () -> Float
    var active: Bool

    func makeNSView(context: Context) -> MeterView { MeterView() }
    func updateNSView(_ view: MeterView, context: Context) {
        view.level = level
        view.active = active
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: MeterView, context: Context) -> CGSize? {
        CGSize(width: 12 * 4 + 11 * 2, height: 14)
    }

    final class MeterView: NSView {
        var level: () -> Float = { 0 }
        var active = false { didSet { if active != oldValue { updateTimer() } } }
        private var bars: [CALayer] = []
        private var lit = -1
        private var timer: Timer?

        init() {
            super.init(frame: NSRect(x: 0, y: 0, width: 70, height: 14))
            wantsLayer = true
            for i in 0..<12 {
                let b = CALayer()
                b.cornerRadius = 1.5
                b.backgroundColor = (i > 9 ? NSColor.systemRed : (i > 7 ? NSColor.systemYellow : NSColor.systemGreen)).cgColor
                b.frame = CGRect(x: CGFloat(i) * 6, y: 0, width: 4, height: 14)
                b.opacity = 0.18
                b.actions = ["opacity": NSNull()]
                layer?.addSublayer(b)
                bars.append(b)
            }
        }
        required init?(coder: NSCoder) { fatalError() }

        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); updateTimer() }

        private func updateTimer() {
            let run = active && window != nil
            if run, timer == nil {
                let t = Timer(timeInterval: 1 / 15, repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated { self?.step() }
                }
                RunLoop.main.add(t, forMode: .common)
                timer = t
            } else if !run {
                timer?.invalidate()
                timer = nil
                show(0)
            }
        }

        private func step() {
            guard window?.occlusionState.contains(.visible) == true else { return }
            show(Int((min(1, level() * 1.6) * 12).rounded(.up)))
        }

        private func show(_ n: Int) {
            guard n != lit else { return }
            lit = n
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for (i, b) in bars.enumerated() { b.opacity = i < n ? 1 : 0.18 }
            CATransaction.commit()
        }
    }
}
