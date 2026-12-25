#if os(macOS)
import Foundation
import SingCore

struct VoiceTrack {
    var points: [LivePitchPoint] = []
    var hits = 0
    var frames = 0
}

extension HostController {
    struct VoiceSource {
        var id: String
        var name: String
        var singer: Singer?
        var voice: String?
        var midi: Float?
    }

    /// Every mic with a singer of its own: each phone or tablet, then the Mac's inputs for the singers left without one.
    func voiceSources() -> [VoiceSource] {
        let entrySingers = nowPlaying.entry?.singers ?? []
        let streaming = Set(mic.phones.activeDevices.map(\.padID))
        var out: [VoiceSource] = []
        for d in mic.phones.devices {
            let singer = d.singerID.flatMap { id in entrySingers.first { $0.id == id } ?? singers.first { $0.id == id } }
            let voice = d.voice ?? entrySingers.firstIndex { $0.id == d.singerID }.flatMap { part(of: $0, nowPlaying.entry) }
            out.append(VoiceSource(id: "phone-\(d.padID)", name: singer?.name ?? d.name, singer: singer, voice: voice,
                                   midi: streaming.contains(d.padID) ? d.pitch.midi : nil))
        }
        guard settings.playback.micEnabled, mic.isRunning, mic.usesMacMic else { return out }
        let onPhone = Set(out.compactMap { $0.singer?.id })
        let left = entrySingers.enumerated().filter { !onPhone.contains($0.element.id) }
        if mic.channelCount > 1 {
            for (i, s) in left where i < 4 {
                let ch = settings.playback.micSlots.indices.contains(i) ? settings.playback.micSlots[i] : i
                guard ch < mic.channelCount else { continue }
                out.append(VoiceSource(id: "input-\(ch)", name: s.name, singer: s, voice: part(of: i, nowPlaying.entry), midi: mic.channelPitch[ch].midi))
            }
        } else if !out.isEmpty, let (i, s) = left.first.map({ ($0.offset, $0.element) }) {
            out.append(VoiceSource(id: "input-0", name: s.name, singer: s, voice: part(of: i, nowPlaying.entry), midi: mic.livePitch.midi))
        }
        return out
    }

    /// A duet part keeps the color its lines have on the TV; anyone else keeps their profile color when it stays distinct.
    func voiceColors(_ sources: [VoiceSource]) -> [String] {
        let parts = lyrics.map(\.voices) ?? []
        let wanted: [String?] = sources.map { s in
            if settings.tv.showSingerNames || nowPlaying.entry?.battle == true, parts.count >= 2, let v = s.voice, let i = parts.firstIndex(of: v) {
                return VoicePalette.hex[i % VoicePalette.hex.count]
            }
            return s.singer?.colorHex
        }
        return SingerColors.assign(wanted)
    }

    /// Each mic's color on the TV, by source id; empty while a single voice sings.
    var voiceColorMap: [String: String] {
        let sources = voiceSources()
        guard sources.count >= 2 else { return [:] }
        return Dictionary(uniqueKeysWithValues: zip(sources.map(\.id), voiceColors(sources)))
    }

    func partRanges(_ voice: String) -> [(Double, Double)] {
        if let cached = partRangeCache[voice] { return cached }
        let r = voiceRanges(voice) ?? []
        partRangeCache[voice] = r
        return r
    }

    /// Where a sung pitch goes on the guide and whether it counts. It is moved by octaves next to the bar on screen,
    /// or the closest bar between notes, so a tracker slip never leaves the guide. A hit is close to the bar
    /// or to the detailed melody it sums up.
    func judge(_ sung: Float, at t: Double) -> (midi: Float, counts: Bool, hit: Bool) {
        let shown = displayPitch?.note(at: t)
        let melody = pitchTrack?.target(at: t)
        let bar = shown.map { $0.midi(at: t) } ?? melody
        let anchor = bar ?? displayPitch.flatMap { d in
            d.notes(in: (t - 1.5)...(t + 1.5)).min { abs(($0.start + $0.end) / 2 - t) < abs(($1.start + $1.end) / 2 - t) }?.midi
        }
        let folded = anchor.map { PitchTrack.foldOctave(sung, toward: $0) } ?? sung
        let counts = bar != nil && shown?.guess != true
        let near = { (target: Float?) in target.map { abs(PitchTrack.foldOctave(sung, toward: $0) - $0) < self.scoreTolerance } ?? false }
        return (folded, counts, counts && (near(bar) || near(melody)))
    }

    /// One live line and live score per singer, judged like the main line against the bars on screen.
    func sampleVoices(at t: Double, shift: Float) {
        let sources = voiceSources().filter { s in micGate.map { gateLets(s.id, $0) } ?? true }
        guard sources.count >= 2 else {
            if !liveVoices.isEmpty { liveVoices = []; voiceTracks = [:] }
            return
        }
        let colors = voiceColors(sources)
        var out: [LiveVoice] = []
        for (k, s) in sources.enumerated() {
            var track = voiceTracks[s.id] ?? VoiceTrack()
            track.points.removeAll { $0.time < t - 6 || $0.time > t + 0.5 }
            if let sung = s.midi.map({ $0 - shift }) {
                let mine = s.voice.map { v in
                    let ranges = partRanges(v)
                    return ranges.isEmpty || ranges.contains { t >= $0.0 - 0.2 && t <= $0.1 + 0.2 }
                } ?? true
                let j = judge(sung, at: t)
                let counts = j.counts && mine, hit = j.hit && mine
                track.points.append(LivePitchPoint(time: t, midi: j.midi, onTarget: hit))
                if counts {
                    track.frames += 1
                    if hit { track.hits += 1 }
                }
            }
            voiceTracks[s.id] = track
            let score = track.frames > 0 ? Int((Double(track.hits) / Double(track.frames) * 100).rounded()) : nil
            out.append(LiveVoice(id: s.id, name: s.name, emoji: s.singer?.emoji, colorHex: colors[k], points: track.points, score: score))
        }
        liveVoices = out
    }
}
#endif
