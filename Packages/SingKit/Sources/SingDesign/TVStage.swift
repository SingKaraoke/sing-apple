import SwiftUI
import SingCore

/// Everything the TV needs for one frame, apart from the clock.
public struct TVStageModel {
    public var nowPlaying: NowPlaying
    public var lyrics: Lyrics?
    public var upNext: QueueEntry?
    public var settings: TVDisplaySettings
    public var artwork: Image?
    public var joinURL: String
    public var guestCode: String
    public var preparingProgress: Double?
    public var countdownEnd: Date?
    public var duration: TimeInterval
    public var queuePreview: [QueueEntry]
    public var pitch: PitchTrack?
    public var result: PerformanceResult?
    public var leaderboard: [RankedName] = []
    public var recap: PartyRecap?
    public var funFacts: [String] = []
    /// Only the Mac's own TV window knows it; other screens leave it empty.
    public var hostCode: String?
    /// How far the Mac's clock is ahead of this screen's, so the score show plays in step everywhere.
    public var clockOffset: TimeInterval = 0
    public var videoURL: URL?
    /// The artwork already blurred, for the "blurred artwork" background; without it the screen blurs `artwork` itself.
    public var backdrop: Image?
    public var artworkFor: (SongID) -> Image? = { _ in nil }
    public var meters: () -> [Float] = { [] }
    public var live: () -> (points: [LivePitchPoint], score: Int?) = { ([], nil) }
    public var voices: () -> [LiveVoice] = { [] }
    /// nil while nobody has picked a mode: the TV shows the mode picker.
    public var mode: AppMode? = .karaoke
    public var quiz: QuizState?
    public var quizSettings = QuizSettings()
    public var quizResumable = false
    public var show: ShowState?
    public var showSettings = ShowSettings()
    public var showResumable = false
    /// The live ranking of a battle, asked for a few times a second; also for a battle queued in the karaoke.
    public var showScores: () -> ShowScores? = { nil }

    public init(nowPlaying: NowPlaying, lyrics: Lyrics?, upNext: QueueEntry?, settings: TVDisplaySettings, artwork: Image?, joinURL: String, guestCode: String, preparingProgress: Double?, countdownEnd: Date?, duration: TimeInterval, queuePreview: [QueueEntry]) {
        self.nowPlaying = nowPlaying
        self.lyrics = lyrics
        self.upNext = upNext
        self.settings = settings
        self.artwork = artwork
        self.joinURL = joinURL
        self.guestCode = guestCode
        self.preparingProgress = preparingProgress
        self.countdownEnd = countdownEnd
        self.duration = duration
        self.queuePreview = queuePreview
    }
}

public struct TVStageView: View {
    var model: TVStageModel
    var time: () -> TimeInterval
    @Environment(\.singTheme) private var theme

    public init(model: TVStageModel, time: @escaping () -> TimeInterval) {
        self.model = model
        self.time = time
    }

    private var palette: [Color] {
        (model.nowPlaying.entry?.song.paletteColors ?? theme.blobs).vivid(with: theme)
    }

    public var body: some View {
        GeometryReader { geo in
            let scale = geo.size.height / 1080
            ZStack {
                background
                content(scale: scale)
                    .padding(.horizontal, 140 * scale)
                    .padding(.vertical, 80 * scale)
                if model.settings.showHostCode, let code = model.hostCode {
                    Text("Host code \(code)")
                        .font(.system(size: 20 * scale, weight: .semibold, design: .monospaced))
                        .padding(.horizontal, 16 * scale).padding(.vertical, 8 * scale)
                        .glassEffect(.regular, in: .capsule)
                        .padding(30 * scale)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                }
            }
            .environment(\.tvScale, scale)
            .environment(\.singTheme, { var t = theme; t.fontStyle = model.settings.lyricFont == "default" ? nil : model.settings.lyricFont; return t }())
        }
        .foregroundStyle(.white)
        .ignoresSafeArea()
    }

    @ViewBuilder private var background: some View {
        switch model.settings.background {
        case .artworkBlobs:
            BlobBackground(colors: palette, base: theme.background, period: model.settings.backgroundSpeed)
        case .artwork:
            ZStack {
                theme.background
                if let soft = model.backdrop {
                    soft.resizable().interpolation(.high).scaledToFill().opacity(0.6)
                } else {
                    model.artwork?.resizable().scaledToFill().blur(radius: 60).opacity(0.6)
                }
                Color.black.opacity(0.35)
            }.ignoresSafeArea()
        case .plain:
            theme.background.ignoresSafeArea()
        case .video:
            ZStack {
                theme.background
                if let url = model.videoURL { LoopingVideo(url: url).opacity(0.75) }
                Color.black.opacity(0.3)
            }.ignoresSafeArea()
        }
    }

    @ViewBuilder private func content(scale: CGFloat) -> some View {
        switch model.mode {
        case nil:
            ModePickerStage(model: model, scale: scale).transition(.blurFade)
        case .quiz:
            QuizStage(model: model, scale: scale).transition(.opacity)
        case .show:
            ShowStage(model: model, time: time, scale: scale).transition(.opacity)
        case .karaoke:
            karaoke(scale: scale)
        }
    }

    @ViewBuilder private func karaoke(scale: CGFloat) -> some View {
        switch model.nowPlaying.state {
        case .idle:
            if let recap = model.recap {
                RecapStage(recap: recap, scale: scale).transition(.blurFade)
            } else {
                IdleStage(model: model, scale: scale).transition(.blurFade)
            }
        case .preparing:
            PreparingStage(model: model, scale: scale).transition(.blurFade)
        case .countdown:
            CountdownStage(model: model, scale: scale).transition(.blurFade)
        case .finished:
            if model.settings.showScoreReveal, let r = model.result {
                ScoreRevealStage(result: r, settings: model.settings, scale: scale, clockOffset: model.clockOffset).transition(.blurFade)
            } else {
                FinishedStage(model: model, scale: scale).transition(.blurFade)
            }
        case .playing, .paused:
            if model.nowPlaying.entry?.liveBattle == true {
                HStack(spacing: 50 * scale) {
                    SingingStage(model: model, time: time, scale: scale)
                    LiveBattleBoard(scores: model.showScores, scale: scale).frame(width: 400 * scale)
                }
                .transition(.blurFade)
            } else {
                SingingStage(model: model, time: time, scale: scale).transition(.blurFade)
            }
        }
    }
}

private struct TVScaleKey: EnvironmentKey { static let defaultValue: CGFloat = 1 }
extension EnvironmentValues {
    var tvScale: CGFloat {
        get { self[TVScaleKey.self] }
        set { self[TVScaleKey.self] = newValue }
    }
}

extension AnyTransition {
    static var blurFade: AnyTransition {
        .modifier(active: BlurFade(amount: 1), identity: BlurFade(amount: 0))
    }
}

struct BlurFade: ViewModifier {
    var amount: Double
    func body(content: Content) -> some View {
        content.opacity(1 - amount).blur(radius: 18 * amount).scaleEffect(1 - 0.04 * amount)
    }
}

// MARK: Singing

struct SingingStage: View {
    var model: TVStageModel
    var time: () -> TimeInterval
    var scale: CGFloat
    @Environment(\.offscreenRender) private var offscreen
    @Environment(\.singTheme) private var theme

    private var playing: Bool { model.nowPlaying.state == .playing }

    /// Each part follows the clock at its own pace; the glass and the still text are never redrawn by it.
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            topBar
            if battle, let lyrics = model.lyrics, lyrics.voices.count >= 2 {
                BattleTurns(lyrics: lyrics, singers: model.nowPlaying.entry?.singers ?? [], clock: time, scale: scale).padding(.top, 14 * scale)
            }
            Spacer(minLength: 0)
            if let lyrics = model.lyrics, lyrics.kind != .plain {
                LyricsColumn(lyrics: lyrics, clock: time, settings: stageSettings, singers: model.nowPlaying.entry?.singers ?? [], scale: scale)
            } else if let lyrics = model.lyrics {
                TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                    PlainLyrics(lyrics: lyrics, progress: model.duration > 0 ? time() / model.duration : 0, scale: scale)
                }
            } else {
                Text("No lyrics for this song yet")
                    .font(theme.lyricFont(size: 56 * scale))
                    .opacity(0.6)
            }
            Spacer(minLength: 0)
            if model.settings.showPitchGuide, let track = model.pitch {
                pitchGuide(track)
                .frame(height: 150 * scale)
                .padding(.horizontal, -140 * scale)
                .padding(.bottom, 6 * scale)
                .transition(.opacity)
            }
            if model.settings.showProgress {
                TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                    ProgressLine(progress: model.duration > 0 ? time() / model.duration : 0)
                }
                .frame(height: 4 * scale)
            }
        }
        .overlay {
            if model.nowPlaying.state == .paused {
                Image(systemName: "pause.fill")
                    .font(.system(size: 90 * scale, weight: .bold))
                    .padding(50 * scale)
                    .glassEffect(.regular, in: .circle)
                    .transition(.scale.combined(with: .opacity))
            }
        }
    }

    private var battle: Bool { model.nowPlaying.entry?.battle == true }

    /// A battle cannot be followed without its colors, whatever the setting for duets.
    private var stageSettings: TVDisplaySettings {
        var s = model.settings
        if battle { s.showSingerNames = true }
        return s
    }

    @ViewBuilder private func pitchGuide(_ track: PitchTrack) -> some View {
        let color = model.nowPlaying.entry?.singers.first?.color ?? theme.accent
        let showScore = model.settings.showLiveScore && !model.settings.justForFun
        if offscreen {
            let live = model.live()
            PitchGuideView(track: track, time: time(), live: live.points, color: color, score: live.score, showScore: showScore, scale: scale, voices: model.voices(), showNames: model.settings.showSingerNames)
        } else {
            PitchGuideLayers(track: track, color: color, scale: scale, showScore: showScore, showNames: model.settings.showSingerNames,
                             clock: time, points: { [live = model.live] in live().points }, singers: model.voices)
                .overlay(alignment: .topTrailing) {
                    if showScore {
                        TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                            if let score = model.live().score { LivePitchScore(score: score, scale: scale) }
                        }
                    }
                }
        }
    }

    private var topBar: some View {
        HStack(alignment: .center, spacing: 20 * scale) {
            if model.settings.showSongInfo, let song = model.nowPlaying.entry?.song {
                Group {
                    if let art = model.artwork { art.resizable().scaledToFill() } else { ArtworkPlaceholder(palette: song.paletteColors) }
                }
                .frame(width: 64 * scale, height: 64 * scale)
                .clipShape(RoundedRectangle(cornerRadius: 12 * scale))
                .shadow(color: .black.opacity(0.35), radius: 15 * scale, y: 6 * scale)
                VStack(alignment: .leading, spacing: 2 * scale) {
                    Text(song.title).font(.system(size: 24 * scale, weight: .bold))
                    Text(song.artist).font(.system(size: 20 * scale)).opacity(0.7)
                }
                .lineLimit(1)
            }
            Spacer()
            TimelineView(.animation(minimumInterval: 1 / 12, paused: !playing)) { _ in
                let levels = model.meters()
                if !levels.isEmpty { MicMeters(levels: levels, scale: scale) }
            }
            if model.settings.showUpNext, let next = model.upNext {
                HStack(spacing: 12 * scale) {
                    if let s = next.singers.first { SingerChip(s, compact: true).scaleEffect(1.6 * scale) }
                    Text("Next").opacity(0.7)
                    Text(next.singers.map(\.name).joined(separator: " & ").nilIfEmpty ?? next.song.title).fontWeight(.bold)
                }
                .font(.system(size: 20 * scale))
                .padding(.horizontal, 20 * scale)
                .padding(.vertical, 12 * scale)
                .glassEffect(.regular, in: .capsule)
            }
        }
        .opacity(0.9)
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

/// Battle: who sings now, each name in the color of their lines.
struct BattleTurns: View {
    var lyrics: Lyrics
    var singers: [Singer]
    var clock: () -> TimeInterval
    var scale: CGFloat

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.1)) { _ in
            let now = current
            HStack(spacing: 14 * scale) {
                ForEach(Array(lyrics.voices.enumerated()), id: \.element) { i, v in
                    let on = v == now
                    let color = Color(hex: VoicePalette.hex[i % VoicePalette.hex.count])
                    HStack(spacing: 10 * scale) {
                        Image(systemName: "music.mic").opacity(on ? 1 : 0)
                        if singers.indices.contains(i), let e = singers[i].emoji { Text(e) }
                        Text(lyrics.agents.first { $0.id == v }?.name ?? "").fontWeight(.heavy)
                    }
                    .font(.system(size: 26 * scale))
                    .foregroundStyle(on ? .black : color)
                    .padding(.horizontal, 20 * scale).padding(.vertical, 9 * scale)
                    .background(on ? color : color.opacity(0.16), in: .capsule)
                    .scaleEffect(on ? 1.06 : 1)
                }
            }
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: now)
        }
    }

    /// The line being sung, or the next one as soon as it is over, so its singer gets ready.
    private var current: String? {
        let t = clock()
        return (lyrics.lines.first { $0.agent != nil && $0.end > t } ?? lyrics.lines.last)?.agent
    }
}

struct ProgressLine: View {
    var progress: Double
    var body: some View {
        GeometryReader { g in
            Capsule().fill(.white.opacity(0.16))
                .overlay(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.85)).frame(width: g.size.width * min(1, max(0, progress)))
                }
        }
    }
}

/// Apple Music style scrolling column: the sung line sits at the same height and the whole column glides
/// up to it in a short staggered wave. Neighbours are smaller, dimmer and softly blurred, every line is shown
/// whole, and a long silence scrolls in the three dots alone, with every line faded out around them.
public struct LyricsColumn: View {
    var lyrics: Lyrics
    var clock: () -> TimeInterval
    var settings: TVDisplaySettings
    var singers: [Singer]
    var scale: CGFloat
    /// Where the sung line sits, as a fraction of the height.
    var anchor: CGFloat = 0.36
    @Environment(\.singTheme) private var theme
    @State private var heights: [Int: CGFloat] = [:]
    @State private var watcher = ClockWatcher<Moment>()

    /// What the column shows; it is laid out again only when this changes, not on every frame.
    private struct Moment: Equatable {
        var focus: Int
        var waiting: Bool
        var pausing: Bool
    }

    private func moment() -> Moment? {
        guard !lyrics.lines.isEmpty else { return nil }
        let t = clock()
        let focus = focusIndex(lyrics, at: t)
        let pausing = settings.showCountdown && lyrics.breakProgress(at: t) != nil
        return Moment(focus: focus, waiting: !pausing && t < lyrics.lines[focus].start - 0.2, pausing: pausing)
    }

    public init(lyrics: Lyrics, clock: @escaping () -> TimeInterval, settings: TVDisplaySettings, singers: [Singer] = [], scale: CGFloat) {
        self.lyrics = lyrics
        self.clock = clock
        self.settings = settings
        self.singers = singers
        self.scale = scale
    }

    /// A row of the column: a lyric line, or the dots standing before line `i` during a long silence.
    private enum Row: Hashable {
        case line(Int), dots(Int)
        var id: Int { switch self { case .line(let i): i * 2 + 1; case .dots(let i): i * 2 } }
        var lineIndex: Int { switch self { case .line(let i), .dots(let i): i } }
    }

    /// Voices alternate sides: first on the left, second on the right, and so on.
    private func alignment(_ line: LyricLine, in l: Lyrics) -> HorizontalAlignment {
        guard let i = l.voiceIndex(of: line) else { return .leading }
        return i % 2 == 1 ? .trailing : .leading
    }

    private func voiceColor(_ line: LyricLine, in l: Lyrics) -> Color? {
        guard settings.showSingerNames else { return nil }
        return l.voiceIndex(of: line).map { Color(hex: VoicePalette.hex[$0 % VoicePalette.hex.count]) }
    }

    /// The line to show: the one being sung, or the next one during a short break.
    private func focusIndex(_ l: Lyrics, at time: TimeInterval) -> Int {
        let lines = l.lines
        guard let i = l.lineIndex(at: time + 0.25) else { return 0 }
        if time > lines[i].end + 0.4, i + 1 < lines.count { return i + 1 }
        return i
    }

    /// True when a long silence (shown as dots) lies between lines `a` and `b`.
    private func breakBetween(_ a: Int, _ b: Int, in l: Lyrics) -> Bool {
        guard settings.showCountdown, a != b else { return false }
        return (min(a, b) + 1...max(a, b)).contains { l.hasBreak(before: $0) }
    }

    public var body: some View {
        let _ = watcher.read = moment
        let _ = watcher.value
        Group {
            if let m = moment() { column(m) } else { Color.clear }
        }
        .task { await watcher.run(every: .milliseconds(33)) }
    }

    private func column(_ m: Moment) -> some View {
        GeometryReader { geo in
            let size = settings.lyricSize * scale
            let maxChars = max(14, Int(geo.size.width / (size * 0.5)))
            let l = lyrics
            let lines = l.lines
            let focus = m.focus
            let waiting = m.waiting
            let before = settings.showPreviousLine ? max(1, settings.contextLines) : 0
            let after = settings.showNextLine ? max(1, settings.contextLines) : 0
            let lo = max(0, focus - before - 2), hi = min(lines.count - 1, focus + after + 2)
            let rows: [Row] = (lo...hi).flatMap { i -> [Row] in
                settings.showCountdown && l.hasBreak(before: i) ? [.dots(i), .line(i)] : [.line(i)]
            }
            let focusRow: Row = m.pausing && rows.contains(.dots(focus)) ? .dots(focus) : .line(focus)
            let fpos = rows.firstIndex(of: focusRow) ?? 0
            let gap = size * 0.34
            let neighbour: CGFloat = 0.7

            let scales = rows.map { r -> CGFloat in
                r == focusRow ? (waiting ? 0.9 : 1) : neighbour
            }
            let tops: [CGFloat] = {
                var y = [CGFloat](repeating: 0, count: rows.count)
                func h(_ k: Int) -> CGFloat { (heights[rows[k].id] ?? size * 1.3) * scales[k] }
                y[fpos] = geo.size.height * 0.44 - h(fpos) / 2
                if fpos + 1 < rows.count { for k in fpos + 1..<rows.count { y[k] = y[k - 1] + h(k - 1) + gap } }
                if fpos > 0 { for k in stride(from: fpos - 1, through: 0, by: -1) { y[k] = y[k + 1] - gap - h(k) } }
                return y
            }()

            ZStack(alignment: .topLeading) {
                ForEach(Array(rows.enumerated()), id: \.element.id) { k, row in
                    let line = lines[row.lineIndex]
                    let align = alignment(line, in: l)
                    let d = row.lineIndex - focus
                    let visible: Bool = {
                        if case .dots = focusRow { return row == focusRow }
                        if case .dots = row { return false }
                        return d >= -before && d <= after && !breakBetween(row.lineIndex, focus, in: l)
                    }()
                    let isFocus = row == focusRow
                    Group {
                        switch row {
                        case .dots:
                            CountdownDots(progress: { isFocus ? l.breakProgress(at: clock()) ?? 0 : 0 }, running: isFocus, scale: scale)
                                .padding(.vertical, size * 0.25)
                        case .line(let i):
                            lineView(line, in: l, state: isFocus ? (waiting ? .upcoming : .current) : (i < focus ? .past : .upcoming),
                                     size: fitted(size, line, rowChars: maxChars))
                        }
                    }
                    .frame(width: geo.size.width, alignment: Alignment(horizontal: align, vertical: .top))
                    .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { h in
                        if abs((heights[row.id] ?? 0) - h) > 0.5 {
                            withAnimation(.easeInOut(duration: 0.35)) { heights[row.id] = h }
                        }
                    }
                    .scaleEffect(scales[k], anchor: align == .trailing ? .topTrailing : .topLeading)
                    .blur(radius: isFocus ? 0 : min(8, 1.6 + CGFloat(max(1, abs(d)) - 1) * 2.2) * scale)
                    .opacity(visible ? opacity(d, focus: isFocus, waiting: waiting) : 0)
                    .offset(y: tops[k])
                    .animation(.spring(response: 0.75, dampingFraction: 0.86).delay(Double(max(0, d)) * 0.06), value: focusRow)
                    .animation(.easeInOut(duration: 0.45), value: waiting)
                    .transition(.opacity)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.1), .init(color: .black, location: 0.9), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
        }
    }

    private func opacity(_ d: Int, focus: Bool, waiting: Bool) -> Double {
        if focus { return waiting ? 0.8 : 1 }
        if d > 0 { return max(0.2, 0.6 - Double(d - 1) * 0.18) }
        return max(0.15, 0.42 - Double(-d - 1) * 0.15)
    }

    /// Type size for a line: full size up to two rows, then smaller (down to 70%) so it stays on about two rows.
    private func fitted(_ size: CGFloat, _ line: LyricLine, rowChars: Int) -> CGFloat {
        let chars = line.text.count
        guard chars > rowChars * 2 else { return size }
        return size * max(0.7, CGFloat(rowChars * 2) / CGFloat(chars))
    }

    enum LineState { case past, current, upcoming }

    private func lineView(_ line: LyricLine, in l: Lyrics, state: LineState, size: CGFloat) -> some View {
        let align = alignment(line, in: l)
        // One voice: white text. Several voices: each voice keeps its own color, sung or not.
        let voice = voiceColor(line, in: l)
        let isCurrent = state == .current
        let sung = voice ?? .white
        // Lines around the sung one are drawn plain: the column's fade and blur do the dimming.
        let dim = isCurrent ? (voice ?? .white).opacity(0.4) : sung
        let wipe = (l.kind >= .word || settings.estimatedWordWipe) && isCurrent
        let phase: KaraokeLineView.Phase = state == .past ? .past : (state == .upcoming ? .upcoming : .live)
        return VStack(alignment: align, spacing: 10 * scale) {
            KaraokeLineView(segments: line.segments, clock: clock, phase: phase, font: theme.lyricFont(size: size), wordSpacing: size * 0.26,
                            sung: sung, dim: dim, glow: (voice ?? .white).mix(with: .white, by: 0.35), alignment: align, wipe: wipe)
            if isCurrent, settings.showBackingVocals, !line.background.isEmpty {
                KaraokeLineView(segments: line.background, clock: clock, phase: phase, font: theme.lyricFont(size: size * 0.42).italic(), wordSpacing: size * 0.1,
                                sung: sung.opacity(0.9), dim: (voice ?? .white).opacity(0.3), glow: voice ?? .white, alignment: align, wipe: wipe)
            }
            if isCurrent || state == .upcoming, settings.showRomanization, let ro = line.romanization {
                Text(ro).font(.system(size: size * 0.36, weight: .medium)).opacity(isCurrent ? 0.75 : 0.5)
            }
            if isCurrent, settings.showTranslation, let tr = line.translation {
                Text(tr).font(.system(size: size * 0.34, weight: .semibold)).opacity(0.6)
            }
        }
        .lineLimit(nil)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Three dots that stand in for a line during a long silence, like Apple Music: they grow in,
/// fill one after another while breathing, swell a little, then shrink away just before the next line.
/// Everything follows `progress`, so they move with the song and never jump.
public struct CountdownDots: View {
    /// 0 when the dots appear, 1 when the next line takes their place.
    var progress: () -> Double
    var running: Bool
    var scale: CGFloat

    public init(progress: @escaping () -> Double, running: Bool = true, scale: CGFloat) {
        self.progress = progress
        self.running = running
        self.scale = scale
    }

    public var body: some View {
        TimelineView(.animation(paused: !running)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            let progress = self.progress()
            let breathe = 1 + 0.07 * sin(t * 2 * .pi / 2.4)
            let fillPart = min(1, progress / 0.9)
            let enter = min(1, progress / 0.06)
            let swell = progress > 0.88 ? min(1, (progress - 0.88) / 0.06) : 0
            let leave = progress > 0.94 ? min(1, (progress - 0.94) / 0.06) : 0
            let group = (0.6 + 0.4 * ease(enter)) * (1 + 0.14 * ease(swell)) * (1 - 0.85 * ease(leave))
            HStack(spacing: 26 * scale) {
                ForEach(0..<3) { i in
                    let fill = max(0, min(1, fillPart * 3 - Double(i)))
                    Circle()
                        .fill(.white.opacity(0.22 + 0.73 * fill))
                        .frame(width: 30 * scale, height: 30 * scale)
                        .scaleEffect((0.82 + 0.18 * fill) * breathe)
                        .shadow(color: .white.opacity(0.5 * fill), radius: 12 * scale * fill)
                }
            }
            .scaleEffect(group)
            .opacity(ease(enter) * (1 - ease(leave)))
        }
    }

    private func ease(_ x: Double) -> Double { x * x * (3 - 2 * x) }
}

struct PlainLyrics: View {
    var lyrics: Lyrics
    var progress: Double
    var scale: CGFloat
    @Environment(\.singTheme) private var theme

    var body: some View {
        let i = min(lyrics.lines.count - 1, max(0, Int(Double(lyrics.lines.count) * progress)))
        VStack(alignment: .leading, spacing: 20 * scale) {
            ForEach(lyrics.lines[i..<min(lyrics.lines.count, i + 3)]) { l in
                Text(l.text).font(theme.lyricFont(size: 64 * scale)).opacity(l.id == i ? 1 : 0.4)
            }
        }
        .animation(.spring(response: 0.7, dampingFraction: 0.85), value: i)
    }
}

// MARK: Other states

struct IdleStage: View {
    var model: TVStageModel
    var scale: CGFloat
    @Environment(\.singTheme) private var theme

    var body: some View {
        HStack(alignment: .center, spacing: 90 * scale) {
            VStack(alignment: .leading, spacing: 24 * scale) {
                Text("Sing!")
                    .font(.system(size: 150 * scale, weight: .black, design: .rounded))
                    .foregroundStyle(LinearGradient(colors: [theme.accentSoft, theme.accent], startPoint: .top, endPoint: .bottom))
                Text(model.queuePreview.isEmpty ? "Pick a song on your phone or tablet to start." : "Up next")
                    .font(.system(size: 38 * scale, weight: .semibold))
                    .opacity(0.85)
                ForEach(model.queuePreview.prefix(4)) { e in
                    HStack(spacing: 24 * scale) {
                        cover(e.song)
                        VStack(alignment: .leading, spacing: 4 * scale) {
                            Text(e.song.title).font(.system(size: 34 * scale, weight: .bold))
                            HStack(spacing: 10 * scale) {
                                ForEach(e.singers) { s in Circle().fill(s.color).frame(width: 14 * scale, height: 14 * scale) }
                                Text(e.singers.map(\.name).joined(separator: " & ").nilIfEmpty ?? e.song.artist)
                            }
                            .font(.system(size: 26 * scale, weight: .medium)).opacity(0.75)
                        }
                        .lineLimit(1)
                    }
                }
                if model.settings.showLeaderboard, !model.settings.justForFun, !model.leaderboard.isEmpty {
                    LeaderboardPanel(board: model.leaderboard, scale: scale).padding(.top, 20 * scale)
                }
                if model.settings.showFunStats, !model.funFacts.isEmpty {
                    FunFacts(facts: model.funFacts, scale: scale).padding(.top, 16 * scale)
                }
            }
            Spacer()
            if model.settings.showJoinQR {
                VStack(spacing: 20 * scale) {
                    QRCodeView(model.joinURL)
                        .padding(24 * scale)
                        .background(.white, in: RoundedRectangle(cornerRadius: 28 * scale))
                        .frame(width: 340 * scale, height: 340 * scale)
                    Text("Scan to join").font(.system(size: 30 * scale, weight: .bold))
                    Text("or enter code \(model.guestCode)").font(.system(size: 24 * scale, weight: .medium, design: .monospaced)).opacity(0.75)
                }
                .padding(36 * scale)
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 44 * scale))
            }
        }
    }
}

private extension IdleStage {
    func cover(_ song: SongSummary) -> some View {
        Group {
            if let art = model.artworkFor(song.id) { art.resizable().scaledToFill() } else { ArtworkPlaceholder(palette: song.paletteColors) }
        }
        .frame(width: 92 * scale, height: 92 * scale)
        .clipShape(RoundedRectangle(cornerRadius: 16 * scale))
    }
}

struct PreparingStage: View {
    var model: TVStageModel
    var scale: CGFloat

    var body: some View {
        VStack(spacing: 34 * scale) {
            if let song = model.nowPlaying.entry?.song {
                Group {
                    if let a = model.artwork { a.resizable().scaledToFill() } else { ArtworkPlaceholder(palette: song.paletteColors) }
                }
                .frame(width: 320 * scale, height: 320 * scale)
                .clipShape(RoundedRectangle(cornerRadius: 36 * scale))
                .shadow(color: .black.opacity(0.4), radius: 40 * scale, y: 20 * scale)
                Text(song.title).font(.system(size: 64 * scale, weight: .heavy))
                Text(song.artist).font(.system(size: 34 * scale, weight: .semibold)).opacity(0.7)
                HStack(spacing: 16 * scale) {
                    ProgressView(value: model.preparingProgress ?? 0)
                        .progressViewStyle(.linear)
                        .tint(.white)
                        .frame(width: 420 * scale)
                    Text("Preparing \(Int((model.preparingProgress ?? 0) * 100))%")
                        .font(.system(size: 26 * scale, weight: .semibold))
                        .monospacedDigit()
                }
                .padding(.top, 20 * scale)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct CountdownStage: View {
    var model: TVStageModel
    var scale: CGFloat

    var body: some View {
        HStack(spacing: 110 * scale) {
            if let entry = model.nowPlaying.entry {
                Group {
                    if let a = model.artwork { a.resizable().scaledToFill() } else { ArtworkPlaceholder(palette: entry.song.paletteColors) }
                }
                .frame(width: 520 * scale, height: 520 * scale)
                .clipShape(RoundedRectangle(cornerRadius: 48 * scale))
                .shadow(color: .black.opacity(0.4), radius: 50 * scale, y: 24 * scale)
                VStack(alignment: .leading, spacing: 18 * scale) {
                    if !entry.singers.isEmpty {
                        HStack(spacing: 28 * scale) {
                            ForEach(entry.singers) { s in Text(s.name).foregroundStyle(s.color) }
                        }
                        .font(.system(size: 60 * scale, weight: .heavy))
                        .lineLimit(1).minimumScaleFactor(0.5)
                    }
                    Text(entry.song.title).font(.system(size: 76 * scale, weight: .heavy)).lineLimit(2).minimumScaleFactor(0.6)
                    Text(entry.song.artist).font(.system(size: 38 * scale, weight: .semibold)).opacity(0.75).lineLimit(1)
                    count.padding(.top, 26 * scale)
                }
                .frame(maxWidth: 900 * scale, alignment: .leading)
            } else {
                count
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottomTrailing) {
            if model.settings.showLeaderboard, !model.settings.justForFun, !model.leaderboard.isEmpty {
                LeaderboardPanel(board: Array(model.leaderboard.prefix(3)), scale: scale * 0.8)
            }
        }
    }

    private var count: some View {
        TimelineView(.periodic(from: .now, by: 0.1)) { ctx in
            let remaining = max(0, (model.countdownEnd ?? ctx.date).timeIntervalSince(ctx.date))
            let n = Int(ceil(remaining))
            ZStack {
                Circle().stroke(.white.opacity(0.18), lineWidth: 10 * scale)
                Circle().trim(from: 0, to: min(1, remaining / 3))
                    .stroke(.white, style: StrokeStyle(lineWidth: 10 * scale, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.linear(duration: 0.1), value: remaining)
                Text("\(n)")
                    .font(.system(size: 96 * scale, weight: .black, design: .rounded))
                    .contentTransition(.numericText(countsDown: true))
                    .animation(.spring(response: 0.4, dampingFraction: 0.7), value: n)
            }
            .frame(width: 170 * scale, height: 170 * scale)
        }
    }
}

struct FinishedStage: View {
    var model: TVStageModel
    var scale: CGFloat
    @State private var shownAt = Date.now

    var body: some View {
        let entry = model.nowPlaying.entry
        let colors = (entry?.singers ?? []).compactMap { ScoreShow.color(hex: $0.colorHex) } + ScoreShow.vivid
        ZStack {
            ScoreShowEffects(start: model.result?.endedAt ?? shownAt.addingTimeInterval(model.clockOffset - 0.9), clockOffset: model.clockOffset,
                             key: model.result?.entryID ?? entry?.id ?? "bravo", tier: .bright, colors: colors,
                             confetti: model.settings.showConfetti, scale: scale, focus: UnitPoint(x: 0.5, y: 0.45))
                .padding(.horizontal, -140 * scale).padding(.vertical, -80 * scale)
            VStack(spacing: 24 * scale) {
                Text("Bravo!").font(.system(size: 160 * scale, weight: .black, design: .rounded))
                    .foregroundStyle(LinearGradient(colors: [.white, ScoreShow.vivid[0], ScoreShow.vivid[1]], startPoint: .top, endPoint: .bottom))
                    .shadow(color: ScoreShow.vivid[0].opacity(0.5), radius: 30 * scale)
                if let entry, !entry.singers.isEmpty {
                    Text(entry.singers.map(\.name).joined(separator: " & ")).font(.system(size: 54 * scale, weight: .heavy)).opacity(0.85)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Tonight's best scores, shown between songs.
struct LeaderboardPanel: View {
    var board: [RankedName]
    var scale: CGFloat
    @Environment(\.singTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 12 * scale) {
            Text("Tonight's top scores").font(.system(size: 26 * scale, weight: .bold)).opacity(0.85)
            ForEach(Array(board.prefix(5).enumerated()), id: \.element.id) { i, r in
                HStack(spacing: 14 * scale) {
                    Text(["🥇", "🥈", "🥉", "4", "5"][i]).frame(width: 40 * scale)
                    Circle().fill(r.colorHex.map { Color(hex: $0) } ?? theme.accent).frame(width: 14 * scale, height: 14 * scale)
                    Text(r.name).fontWeight(.semibold)
                    Spacer(minLength: 30 * scale)
                    Text("\(r.count)").font(.system(size: 28 * scale, weight: .black, design: .rounded)).monospacedDigit()
                }
                .font(.system(size: 26 * scale))
            }
        }
        .padding(28 * scale)
        .frame(width: 520 * scale)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 32 * scale))
    }
}

/// The end-of-party summary.
struct RecapStage: View {
    var recap: PartyRecap
    var scale: CGFloat
    @Environment(\.singTheme) private var theme

    var body: some View {
        VStack(spacing: 40 * scale) {
            Text("What a night!")
                .font(.system(size: 120 * scale, weight: .black, design: .rounded))
                .foregroundStyle(LinearGradient(colors: [theme.accentSoft, theme.accent], startPoint: .top, endPoint: .bottom))
            HStack(spacing: 30 * scale) {
                stat("\(recap.songs)", "songs")
                stat("\(recap.minutes)", "minutes")
                stat("\(recap.singers)", "singers")
                if let b = recap.bestScore { stat("\(b.count)", "best score") }
            }
            VStack(spacing: 14 * scale) {
                ForEach(recap.highlights, id: \.self) { h in
                    Text(HostWords.show(h)).font(.system(size: 34 * scale, weight: .semibold))
                }
            }
            if let reel = recap.reelURL {
                HStack(spacing: 20 * scale) {
                    QRCodeView(reel).padding(12 * scale).background(.white, in: RoundedRectangle(cornerRadius: 18 * scale)).frame(width: 170 * scale, height: 170 * scale)
                    Text("The night's highlights,\nscan to take them home").font(.system(size: 28 * scale, weight: .semibold))
                }
            }
            Text("Thanks for singing.").font(.system(size: 28 * scale)).opacity(0.7)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(spacing: 6 * scale) {
            Text(value).font(.system(size: 80 * scale, weight: .black, design: .rounded)).monospacedDigit()
            Text(label).font(.system(size: 26 * scale, weight: .semibold)).opacity(0.75)
        }
        .frame(width: 260 * scale, height: 200 * scale)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 32 * scale))
    }
}

/// One fact about tonight at a time, gently cycling.
struct FunFacts: View {
    var facts: [String]
    var scale: CGFloat

    var body: some View {
        TimelineView(.periodic(from: .now, by: 6)) { ctx in
            let i = Int(ctx.date.timeIntervalSinceReferenceDate / 6) % max(1, facts.count)
            Label(HostWords.show(facts[i]), systemImage: "sparkles")
                .font(.system(size: 28 * scale, weight: .semibold))
                .contentTransition(.opacity)
                .animation(.easeInOut(duration: 0.6), value: i)
        }
    }
}

/// Small level bars for each mic, shown while someone sings.
public struct MicMeters: View {
    var levels: [Float]
    var scale: CGFloat

    public init(levels: [Float], scale: CGFloat = 1) {
        self.levels = levels
        self.scale = scale
    }

    public var body: some View {
        HStack(spacing: 6 * scale) {
            ForEach(Array(levels.enumerated()), id: \.offset) { _, l in
                Capsule().fill(.white.opacity(0.18)).frame(width: 8 * scale, height: 36 * scale)
                    .overlay(alignment: .bottom) {
                        Capsule().fill(l > 0.85 ? Color.red : .white).frame(width: 8 * scale, height: 36 * scale * CGFloat(min(1, max(0.04, l * 1.6))))
                    }
            }
        }
        .animation(.linear(duration: 0.1), value: levels)
    }
}
