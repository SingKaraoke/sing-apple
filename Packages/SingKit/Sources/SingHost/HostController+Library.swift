#if os(macOS)
import Foundation
import GRDB
import SingCore

public enum SoundCheckStep: Sendable { case listen, speak }

/// Correcting and removing songs, and the sound check before the party.
extension HostController {

    // MARK: Library edits

    public func editSong(_ id: SongID, _ info: SongInfo, by who: String) async throws {
        let title = info.title.trimmingCharacters(in: .whitespacesAndNewlines), artist = info.artist.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, !artist.isEmpty else { throw ErrorBody(code: "name", message: "A song needs a title and an artist.") }
        guard let old = try await library.song(id) else { throw QueueError.notFound }
        @Sendable func clean(_ s: String?) -> String? { s.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 } }
        let year = info.year.flatMap { (1000...2999).contains($0) ? $0 : nil }
        try await library.update(id) { s in
            s.title = title
            s.artist = artist
            s.album = clean(info.album)
            s.year = year
            s.genre = clean(info.genre)
            s.edited = true
        }
        audit(who, "corrected \(title)")
        await reloadLibrary()
        refreshQueuedSong(id)
        // The right name may find the words that the wrong one missed.
        if old.title != title || old.artist != artist, (old.lyricsKind ?? .plain) == .plain { await refreshLyrics(id, force: true) }
    }

    /// The queue and the stage show the song as it is now.
    private func refreshQueuedSong(_ id: SongID) {
        guard let s = songs.first(where: { $0.id == id }) else { return }
        queue = QueueModel(entries: queue.entries.map { e in
            var e = e
            if e.song.id == id { e.song = s }
            return e
        })
        if nowPlaying.entry?.song.id == id { nowPlaying.entry?.song = s }
        scheduleBroadcast()
    }

    /// Takes the song out of the library with its prepared files. The music file and the evening's history stay.
    public func removeSong(_ id: SongID, by who: String) async throws {
        guard let s = try await library.song(id) else { throw QueueError.notFound }
        guard nowPlaying.entry?.song.id != id || [.idle, .finished].contains(nowPlaying.state), !(quizInProgress && quizSongRecord?.id == id), !(showInProgress && show?.blind?.question?.song.id == id) else {
            throw ErrorBody(code: "busy", message: "This song is on stage. Remove it once it is over.")
        }
        for e in queue.entries where e.song.id == id { try? queue.remove(e.id) }
        persistQueue()
        await separation.forget(id)
        preparing[id] = nil
        try await database.writer.write { db in _ = try SongRecord.deleteOne(db, key: id) }
        try? FileManager.default.removeItem(at: paths.songCache(s.audioHash))
        var removed = await removedSongs()
        removed.insert(s.audioHash)
        await saveRemovedSongs(removed)
        if songPrefs.removeValue(forKey: id) != nil { saveSongPrefs() }
        audit(who, "removed \(s.title) from the library")
        await reloadLibrary()
        scheduleBroadcast()
    }

    /// Songs removed on purpose, by audio hash, so the watched folder does not add them again.
    func removedSongs() async -> Set<String> {
        let stored = try? await database.writer.read { try SettingRecord.fetchOne($0, key: "removedSongs") }
        return Set(stored.flatMap { try? JSONDecoder().decode([String].self, from: Data($0.json.utf8)) } ?? [])
    }

    /// Songs added again by hand are ordinary songs once more.
    func forgetRemovals() async {
        let removed = await removedSongs()
        guard !removed.isEmpty else { return }
        let back = Set(((try? await library.all()) ?? []).map(\.audioHash)).intersection(removed)
        if !back.isEmpty { await saveRemovedSongs(removed.subtracting(back)) }
    }

    private func saveRemovedSongs(_ hashes: Set<String>) async {
        let json = String(decoding: (try? JSONEncoder().encode(hashes.sorted())) ?? Data("[]".utf8), as: UTF8.self)
        try? await database.writer.write { db in try SettingRecord(key: "removedSongs", json: json).save(db) }
    }

    // MARK: Sound check

    public func soundCheck() async throws -> SoundCheck { try await soundCheck(listenFor: 5) }

    /// Plays the jingle for everyone to hear, then listens to every mic for a few seconds.
    public func soundCheck(listenFor seconds: Double) async throws -> SoundCheck {
        guard !showRunning, soundCheckStep == nil else { throw ErrorBody(code: "busy", message: "The sound check works between songs.") }
        defer { soundCheckStep = nil }
        soundCheckStep = .listen
        if let j = Self.jingleURL {
            playback.playCue(jingle: j, bed: nil, volume: max(0.2, settings.playback.musicVolume))
            await server?.broadcast(.toast(.init(message: "Sound check: do you hear the music?")))
            try? await Task.sleep(for: .seconds(4))
            playback.stopCue(fade: 0.3)
            // The mics must hear people, not the end of the jingle.
            try? await Task.sleep(for: .milliseconds(700))
        }
        soundCheckStep = .speak
        await server?.broadcast(.toast(.init(message: "Sound check: speak into each mic")))
        var peaks: [String: Float] = [:]
        let end = Date.now.addingTimeInterval(seconds)
        while Date.now < end {
            for (id, l) in sourceLevels { peaks[id] = max(peaks[id] ?? 0, l) }
            try? await Task.sleep(for: .milliseconds(40))
        }
        let out = AudioDevices.device(uid: outputDeviceUID) ?? AudioDevices.defaultDevice(input: false).flatMap { id in AudioDevices.outputs.first { $0.id == id } }
        let status = micStatus
        var mics = micSources.map { s -> SoundCheck.Mic in
            let level = peaks[s.id] ?? 0
            let heard = level > 0.04 && !s.muted
            return .init(id: s.id, name: s.name, heard: heard, level: level, problem: s.muted ? "This mic is muted." : heard ? nil : s.kind == "input" ? status.message : nil)
        }
        if settings.playback.micEnabled, !mics.contains(where: { $0.id.hasPrefix("input-") }) {
            mics.insert(.init(id: "input-0", name: status.deviceName ?? "Mac mic", heard: false, level: 0, problem: status.message), at: 0)
        }
        return SoundCheck(outputName: out?.name, outputKind: out?.kind, musicVolume: settings.playback.musicVolume, tvOn: tvVisible, mics: mics)
    }
}
#endif
