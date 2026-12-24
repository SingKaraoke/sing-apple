import SwiftUI
import SingCore

public struct FlowLayout: Layout {
    public var spacing: CGFloat
    public var lineSpacing: CGFloat
    public var alignment: HorizontalAlignment

    public init(spacing: CGFloat = 8, lineSpacing: CGFloat = 4, alignment: HorizontalAlignment = .leading) {
        self.spacing = spacing
        self.lineSpacing = lineSpacing
        self.alignment = alignment
    }

    /// Children are measured once per change, not on every layout pass.
    public struct Cache { var sizes: [CGSize] }

    public func makeCache(subviews: Subviews) -> Cache { Cache(sizes: subviews.map { $0.sizeThatFits(.unspecified) }) }
    public func updateCache(_ cache: inout Cache, subviews: Subviews) { cache = makeCache(subviews: subviews) }

    private func rows(_ sizes: [CGSize], width: CGFloat) -> [Range<Int>] {
        var rows: [Range<Int>] = []
        var x: CGFloat = 0, first = 0
        for (i, s) in sizes.enumerated() {
            if x > 0, x + s.width > width {
                rows.append(first..<i)
                first = i
                x = 0
            }
            x += s.width + spacing
        }
        rows.append(first..<sizes.count)
        return rows
    }

    private func measure(_ sizes: ArraySlice<CGSize>) -> CGSize {
        CGSize(width: sizes.reduce(0) { $0 + $1.width } + spacing * CGFloat(max(0, sizes.count - 1)), height: sizes.reduce(0) { max($0, $1.height) })
    }

    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let sizes = cache.sizes
        let rs = rows(sizes, width: proposal.width ?? .infinity).map { measure(sizes[$0]) }
        let h = rs.reduce(0) { $0 + $1.height } + lineSpacing * CGFloat(max(0, rs.count - 1))
        return CGSize(width: proposal.width ?? rs.reduce(0) { max($0, $1.width) }, height: h)
    }

    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        let sizes = cache.sizes
        var y = bounds.minY
        for r in rows(sizes, width: bounds.width) {
            let row = measure(sizes[r])
            var x: CGFloat
            switch alignment {
            case .trailing: x = bounds.maxX - row.width
            case .center: x = bounds.midX - row.width / 2
            default: x = bounds.minX
            }
            for i in r {
                subviews[i].place(at: CGPoint(x: x, y: y + row.height - sizes[i].height), proposal: ProposedViewSize(sizes[i]))
                x += sizes[i].width + spacing
            }
            y += row.height + lineSpacing
        }
    }
}

public enum KaraokeTiming {
    public static func progress(of word: [LyricSegment], at t: TimeInterval) -> Double {
        let total = word.reduce(0) { $0 + max(1, $1.text.count) }
        var acc = 0.0
        for s in word {
            let d = max(0.001, s.end - s.start)
            let f = min(1, max(0, (t - s.start) / d))
            acc += f * Double(max(1, s.text.count))
        }
        return acc / Double(total)
    }
}

/// Watches the song's clock and tells SwiftUI only when `value` changes, so nothing redraws between two events.
@MainActor
@Observable
final class ClockWatcher<Value: Equatable> {
    private(set) var value: Value?
    @ObservationIgnored var read: () -> Value? = { nil }

    func run(every interval: Duration = .milliseconds(16)) async {
        while !Task.isCancelled {
            let v = read()
            if v != value { value = v }
            try? await Task.sleep(for: interval)
        }
    }
}

/// One lyric line whose words fill from left to right as they are sung.
/// Only the word being sung follows the clock; the others are still.
public struct KaraokeLineView: View {
    public enum Phase: Equatable { case upcoming, live, past }

    var words: [[LyricSegment]]
    var clock: () -> TimeInterval
    var phase: Phase
    var font: Font
    var sung: Color
    var dim: Color
    var glow: Color
    var alignment: HorizontalAlignment
    var wipe: Bool
    var wordSpacing: CGFloat
    @State private var watcher = ClockWatcher<[WordState]>()

    enum WordState: Equatable { case before, active, after }

    public init(segments: [LyricSegment], clock: @escaping () -> TimeInterval, phase: Phase = .live, font: Font, wordSpacing: CGFloat = 16, sung: Color = .white, dim: Color = .white.opacity(0.35), glow: Color = .white, alignment: HorizontalAlignment = .leading, wipe: Bool = true) {
        self.words = Self.group(segments)
        self.clock = clock
        self.phase = phase
        self.font = font
        self.sung = sung
        self.dim = dim
        self.glow = glow
        self.alignment = alignment
        self.wipe = wipe
        self.wordSpacing = wordSpacing
    }

    private static func group(_ segments: [LyricSegment]) -> [[LyricSegment]] {
        var result: [[LyricSegment]] = []
        var current: [LyricSegment] = []
        for s in segments {
            current.append(s)
            if s.endsWord { result.append(current); current = [] }
        }
        if !current.isEmpty { result.append(current) }
        return result
    }

    private func states() -> [WordState] {
        switch phase {
        case .upcoming: return Array(repeating: .before, count: words.count)
        case .past: return Array(repeating: .after, count: words.count)
        case .live:
            let t = clock()
            return words.map { w in
                guard let a = w.first?.start, let b = w.last?.end else { return .after }
                guard wipe else { return t >= a ? .after : .before }
                // A little early, so the wipe is already running when the word starts.
                return t < a - 0.05 ? .before : (t >= b ? .after : .active)
            }
        }
    }

    public var body: some View {
        let _ = watcher.read = states
        let _ = watcher.value
        let now = states()
        FlowLayout(spacing: wordSpacing, lineSpacing: 2, alignment: alignment) {
            ForEach(words.indices, id: \.self) { i in
                WordView(text: words[i].map(\.text).joined(), segments: words[i], state: now[i], clock: clock, font: font, sung: sung, dim: dim, glow: glow)
                    .equatable()
            }
        }
        .task(id: phase) {
            if phase == .live { await watcher.run() }
        }
    }
}

struct WordView: View, @MainActor Equatable {
    var text: String
    var segments: [LyricSegment]
    var state: KaraokeLineView.WordState
    var clock: () -> TimeInterval
    var font: Font
    var sung: Color
    var dim: Color
    var glow: Color
    @Environment(\.offscreenRender) private var offscreen

    static func == (a: WordView, b: WordView) -> Bool {
        a.state == b.state && a.segments == b.segments && a.font == b.font && a.sung == b.sung && a.dim == b.dim && a.glow == b.glow
    }

    var body: some View {
        let active = state == .active
        Text(text)
            .font(font)
            .foregroundStyle(state == .after ? sung : dim)
            // Animating the text itself would have it drawn again on every frame.
            .animation(nil, value: state)
            .overlay {
                if active {
                    if offscreen {
                        Text(text).font(font).foregroundStyle(sung)
                            .mask(alignment: .leading) { WipeMask(progress: KaraokeTiming.progress(of: segments, at: clock()), feather: 0.18) }
                    } else {
                        WipeLayers(text: text, font: font, sung: sung, glow: glow) { [segments, clock] in KaraokeTiming.progress(of: segments, at: clock()) }
                    }
                }
            }
            .fixedSize()
    }
}

/// A left-to-right reveal with a soft leading edge.
struct WipeMask: View {
    var progress: Double
    var feather: Double
    var inset: CGFloat = 0

    var body: some View {
        GeometryReader { g in
            let inner = max(1, g.size.width - inset * 2)
            let edge = inner * feather
            let reach = inset + (inner + edge) * progress
            LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: max(0, (reach - edge) / max(reach, 1))), .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing)
                .frame(width: progress >= 1 ? g.size.width : max(0, reach))
        }
    }
}
