import Foundation
import Testing
@testable import SingHost
@testable import SingCore

@MainActor @Suite(.serialized)
struct DevicesTests {
    @Test func twoPeopleChangingSettingsKeepBothChanges() async throws {
        let h = try await makePartyHost(songs: 1)
        let a = PadIdentity(padID: "a", name: "A", role: .host), b = PadIdentity(padID: "b", name: "B", role: .host)
        let seen = h.settings
        var one = seen, two = seen
        one.playback.musicVolume = 0.31
        one.playback.mutedMicSources = ["phone-a"]
        two.playback.micGain = 0.42
        two.playback.mutedMicSources = ["phone-b"]
        two.tv.lyricSize = 101
        try await h.handle(.updateSettings(one, base: seen), from: a)
        try await h.handle(.updateSettings(two, base: seen), from: b)
        #expect(h.settings.playback.musicVolume == 0.31)
        #expect(h.settings.playback.micGain == 0.42)
        #expect(h.settings.tv.lyricSize == 101)
        #expect(Set(h.settings.playback.mutedMicSources) == ["phone-a", "phone-b"])
        // Turning something off travels too.
        var off = h.settings
        off.system.maintenanceHour = nil
        h.applyOwnerSettings(off, base: h.settings)
        #expect(h.settings.system.maintenanceHour == nil)
        #expect(h.settings.playback.musicVolume == 0.31)
    }

    @Test func theMessageCarriesItsBaseAndOldAppsStillWork() throws {
        var s = SingSettings(); s.tv.lyricSize = 99
        let data = try SingProtocol.encoder().encode(ClientMessage.updateSettings(s, base: SingSettings()))
        guard case .updateSettings(let got, let base) = try SingProtocol.decoder().decode(ClientMessage.self, from: data) else { Issue.record("wrong case"); return }
        #expect(got == s && base == SingSettings())
        let old = try SingProtocol.encoder().encode(ClientMessage.updateSettings(s))
        guard case .updateSettings(_, let none) = try SingProtocol.decoder().decode(ClientMessage.self, from: old) else { Issue.record("wrong case"); return }
        #expect(none == nil)
        let owner = try SingProtocol.decoder().decode(OwnerSettingsUpdate.self, from: SingProtocol.encoder().encode(OwnerSettingsUpdate(settings: s, base: SingSettings())))
        #expect(owner.settings == s && owner.base == SingSettings())
        #expect(try SingProtocol.decoder().decode(OwnerSettingsUpdate.self, from: SingProtocol.encoder().encode(s)).base == nil)
    }

    @Test func aDeviceIsListedOnceAndLeavesWhenItDisconnects() async throws {
        let h = try await makePartyHost(songs: 1)
        let ask = PairRequest(code: h.hostCode, deviceName: "Tablet", deviceModel: "android", deviceID: "one")
        let first = try await h.pair(ask)
        let second = try await h.pair(ask)
        #expect(await h.padList().count == 1)
        #expect(await h.authenticate(token: first.token) == nil)
        let me = try #require(await h.authenticate(token: second.token))
        await h.padLeft(me)
        #expect(await h.padList().isEmpty)
        #expect(await h.authenticate(token: second.token) == nil)
    }

    @Test func youAreUpSoonIsSaidOncePerPlaceGained() async throws {
        let h = try await makePartyHost()
        let e = h.songs.enumerated().map { QueueEntry(id: "e\($0.offset)", song: $0.element, singers: []) }
        h.queue = QueueModel(entries: e)
        h.notifyUpcoming()
        #expect(h.toldUpcoming == ["e0": 1, "e1": 2, "e2": 3])
        try h.moveInQueue("e2", to: 0)
        #expect(h.toldUpcoming == ["e0": 1, "e1": 2, "e2": 1])
        h.queue = QueueModel(entries: [e[1]])
        h.notifyUpcoming()
        #expect(h.toldUpcoming == ["e1": 1])
    }

    @Test(.enabled(if: FileManager.default.fileExists(atPath: SingPaths.default.root.appendingPathComponent("Sing.apk").path)))
    func theOfferedAppSaysItsVersion() {
        let v = ApkVersion.of(SingPaths.default.root.appendingPathComponent("Sing.apk"))
        print("offered app:", v ?? "nil")
        #expect(v?.split(separator: ".").count == 3)
    }
    @Test func aBrokenAppFileHasNoVersion() {
        #expect(ApkVersion.versionName(manifest: Data([3, 0, 8, 0, 1, 2, 3, 4, 9, 9])) == nil)
        #expect(ApkVersion.versionName(manifest: Data()) == nil)
    }
}
