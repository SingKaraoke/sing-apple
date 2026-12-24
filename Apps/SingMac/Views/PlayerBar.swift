import SingCore
import SingDesign
import SingHost
import SwiftUI

/// The song, its transport and the levels people reach for, at the bottom of every page.
struct PlayerBar: View {
    var host: HostController
    @Environment(AppModel.self) private var app

    var body: some View {
        let np = host.nowPlaying
        let has = np.entry != nil
        HStack(spacing: 18) {
            Button { app.pane = .nowPlaying } label: { song(np) }
                .buttonStyle(.plain)
                .frame(minWidth: 150, idealWidth: 220, maxWidth: 260, alignment: .leading)
                .help("Open the stage")

            HStack(spacing: 6) {
                control("backward.end.fill", "Restart the song", size: 14) { host.restart() }.disabled(!has)
                Button { host.togglePause() } label: {
                    Image(systemName: np.state == .playing ? "pause.fill" : "play.fill")
                        .font(.system(size: 19, weight: .bold))
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: 42, height: 42)
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .background(.white.opacity(0.14), in: .circle)
                .help("Play or pause (space)")
                control("forward.end.fill", "Next song (⌘→)", size: 14) { Task { await host.playNext() } }
            }

            SeekBar(host: host)
                .frame(minWidth: 160)
                .disabled(!has)
                .opacity(has ? 1 : 0.4)

            HStack(spacing: 16) {
                LevelKnob(symbol: "person.wave.2.fill", help: "Guide vocal", value: Binding(get: { host.nowPlaying.guideVocal }, set: { host.setGuideVocal($0) }))
                LevelKnob(symbol: "speaker.wave.2.fill", help: "Music volume", value: Binding(get: { host.settings.playback.musicVolume }, set: { host.settings.playback.musicVolume = $0 }))
                Button { host.settings.playback.micEnabled.toggle() } label: {
                    Image(systemName: host.settings.playback.micEnabled ? "mic.fill" : "mic.slash.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .contentTransition(.symbolEffect(.replace))
                        .foregroundStyle(host.settings.playback.micEnabled ? AnyShapeStyle(.primary) : AnyShapeStyle(.orange))
                        .frame(width: 30, height: 30)
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .help(host.settings.playback.micEnabled ? "Turn the Mac's mic off" : "Turn the Mac's mic on")
            }
        }
        .padding(.leading, 10).padding(.trailing, 18).padding(.vertical, 9)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 24))
    }

    @ViewBuilder private func song(_ np: NowPlaying) -> some View {
        HStack(spacing: 12) {
            if let e = np.entry {
                CoverView(song: e.song, size: 46, radius: 12, host: host)
                VStack(alignment: .leading, spacing: 2) {
                    Text(e.song.title).font(.callout.weight(.semibold)).lineLimit(1)
                    Text(e.singers.map(\.name).joined(separator: " & ").nilIfEmpty ?? e.song.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            } else {
                RoundedRectangle(cornerRadius: 12).fill(.white.opacity(0.08)).frame(width: 46, height: 46)
                    .overlay { Image(systemName: "music.mic").foregroundStyle(.secondary) }
                Text("Nothing playing").font(.callout).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .contentShape(.rect)
    }

    private func control(_ symbol: String, _ help: LocalizedStringKey, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: size, weight: .bold)).frame(width: 34, height: 34).contentShape(.circle)
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// Follows the song twice a second. The song jumps when the knob is let go, not at every step of the drag.
struct SeekBar: View {
    var host: HostController
    @State private var dragged: Double?

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.5, paused: host.nowPlaying.state != .playing && dragged == nil)) { _ in
            let length = max(host.duration, 1)
            let at = min(length, max(0, dragged ?? host.position))
            HStack(spacing: 10) {
                Text(Self.time(at)).frame(width: 38, alignment: .trailing)
                Slider(value: Binding(get: { at }, set: { dragged = $0 }), in: 0...length) { editing in
                    if editing { dragged = at } else if let to = dragged { host.seek(to: to); dragged = nil }
                }
                .controlSize(.small)
                .tint(.white)
                Text(host.nowPlaying.entry == nil ? "0:00" : "-" + Self.time(length - at)).frame(width: 44, alignment: .leading)
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }

    static func time(_ t: Double) -> String {
        let s = Int(max(0, t))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

private struct LevelKnob: View {
    var symbol: String
    var help: LocalizedStringKey
    @Binding var value: Double

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).frame(width: 18)
            Slider(value: $value, in: 0...1).controlSize(.mini).tint(.white).frame(width: 74)
        }
        .help(help)
        .accessibilityLabel(Text(help))
    }
}
