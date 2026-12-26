import AppKit
import Charts
import SingCore
import SingDesign
import SingHost
import SwiftUI

struct QueuePane: View {
    var host: HostController
    @Environment(AppModel.self) private var app

    var body: some View {
        let entries = host.queue.withEstimates(remainingCurrent: max(0, host.duration - host.lyricTime))
        List {
            ForEach(Array(entries.enumerated()), id: \.element.id) { i, e in
                QueueRow(position: i + 1, entry: e, host: host)
            }
            .onMove { from, to in
                guard let f = from.first else { return }
                try? host.moveInQueue(entries[f].id, to: to > f ? to - 1 : to)
            }
            if !host.requests.isEmpty {
                Section("Requested, not in your library") {
                    ForEach(host.requests) { r in
                        HStack(spacing: 14) {
                            AsyncImage(url: r.track.artworkURL.flatMap(URL.init(string:))) { $0.resizable().scaledToFill() } placeholder: { Color.gray.opacity(0.2) }
                                .frame(width: 44, height: 44).clipShape(RoundedRectangle(cornerRadius: 9))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(r.track.title).fontWeight(.semibold)
                                Text(verbatim: "\(r.track.artist) · \(r.track.sources.joined(separator: ", "))").foregroundStyle(.secondary)
                                Text(requestDownloadStatus(r.track.id, host: host))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            HStack { ForEach(r.singers) { SingerChip($0, compact: true) } }
                            Text(verbatim: "\(r.votes) ♥").monospacedDigit().foregroundStyle(.secondary)
                            Button { host.dismissRequest(r.id) } label: { Image(systemName: "checkmark.circle") }
                                .buttonStyle(.borderless).help("Mark as handled")
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: entries.map(\.id))
        .overlay {
            if entries.isEmpty, host.requests.isEmpty {
                ContentUnavailableView {
                    Label("The queue is empty", systemImage: "list.triangle")
                } description: {
                    Text("Songs queued from the library or from a phone show up here.")
                } actions: {
                    Button("Open the library") { app.pane = .library }.buttonStyle(.glassProminent)
                }
            }
        }
        .navigationTitle("Queue")
        .navigationSubtitle(host.session.map { Text("Party started \($0.startedAt.formatted(date: .omitted, time: .shortened))") } ?? Text("No party running"))
        .toolbar {
            ToolbarItem {
                if host.session != nil {
                    Button("End Party") { Task { await host.endSession() } }.help("Shows the evening's summary on the TV")
                } else {
                    Button("Start Party") { Task { await host.startSession() } }
                }
            }
        }
    }
}

private struct QueueRow: View {
    var position: Int
    var entry: QueueEntry
    var host: HostController
    @State private var hovered = false

    var body: some View {
        HStack(spacing: 14) {
            Text("\(position)").font(.title3.monospacedDigit().bold()).foregroundStyle(.secondary).frame(width: 26)
            CoverView(song: entry.song, size: 48, radius: 10, host: host)
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.song.title).fontWeight(.semibold).lineLimit(1)
                Text(entry.song.artist).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            HStack(spacing: 12) { ForEach(entry.singers) { SingerChip($0) } }
            if entry.song.readiness != .ready { ReadinessBadge(entry.song.readiness, progress: host.preparing[entry.song.id]) }
            if let t = entry.estimatedStart { Text(t, style: .time).monospacedDigit().foregroundStyle(.secondary).frame(width: 54, alignment: .trailing) }
            HStack(spacing: 8) {
                Button { try? host.moveInQueue(entry.id, to: 0) } label: { Image(systemName: "arrow.up.to.line") }.help("Sing next").disabled(position == 1)
                Button(role: .destructive) { try? host.removeFromQueue(entry.id, by: nil) } label: { Image(systemName: "xmark") }.help("Remove from the queue")
            }
            .buttonStyle(.borderless)
            .opacity(hovered ? 1 : 0.35)
        }
        .padding(.vertical, 6)
        .contentShape(.rect)
        .onHover { hovered = $0 }
        .contextMenu {
            Button("Sing next") { try? host.moveInQueue(entry.id, to: 0) }
            Button("Remove from the queue", role: .destructive) { try? host.removeFromQueue(entry.id, by: nil) }
        }
    }
}

struct DownloadsPane: View {
    var host: HostController
    var openSettings: () -> Void

    var body: some View {
        List {
            if !host.antraDownloads.enabled {
                Section {
                    Label("Automatic Antra downloads are off.", systemImage: "pause.circle")
                    Text("Turn them on in Settings to download songs requested from a pad.")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("Open Settings", action: openSettings)
                }
            } else if !host.antraDownloads.passwordIsStored {
                Section {
                    Label("Waiting for Antra credentials", systemImage: "key.horizontal")
                    Text("Save the Antra password in Settings. Songs already waiting here will resume automatically.")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("Open Settings", action: openSettings)
                }
            }

            if host.antraDownloads.items.isEmpty {
                ContentUnavailableView(
                    "No Antra downloads yet",
                    systemImage: "arrow.down.circle",
                    description: Text("Songs requested from a pad or searched outside the library will appear here.")
                )
            } else {
                Section("Antra download queue") {
                    ForEach(Array(host.antraDownloads.items.reversed())) { item in
                        HStack(spacing: 12) {
                            AsyncImage(url: item.track.artworkURL.flatMap(URL.init(string:))) { image in
                                image.resizable().scaledToFill()
                            } placeholder: {
                                Color.gray.opacity(0.2)
                            }
                            .frame(width: 44, height: 44)
                            .clipShape(RoundedRectangle(cornerRadius: 8))

                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.track.title).fontWeight(.semibold).lineLimit(1)
                                Text(item.track.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                Text(item.detail)
                                    .font(.caption)
                                    .foregroundStyle(item.state == .failed ? .red : .secondary)
                                    .lineLimit(2)
                                Text("Updated \(item.updatedAt, style: .relative) ago")
                                    .font(.caption2).foregroundStyle(.tertiary)
                            }
                            Spacer(minLength: 10)
                            switch item.state {
                            case .waiting, .downloading:
                                ProgressView().controlSize(.small)
                            case .failed:
                                Button("Retry") { host.antraDownloads.retry(item.id) }
                            case .imported:
                                Label("In library", systemImage: "checkmark.circle.fill")
                                    .font(.caption).foregroundStyle(.green)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
        }
        .navigationTitle("Downloads")
        .navigationSubtitle("Antra queue · FLAC downloads are imported automatically")
    }
}

@MainActor private func requestDownloadStatus(_ id: String, host: HostController) -> String {
    if let item = host.antraDownloads.items.first(where: { $0.id == id }) { return item.detail }
    if !host.antraDownloads.enabled { return String(localized: "Automatic Antra downloads are off") }
    return String(localized: "No Antra job is queued for this request")
}

struct SingersPane: View {
    var host: HostController
    @State private var name = ""
    @State private var stats: [SingerID: SingerStats] = [:]
    @State private var editing: Singer?

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 250), spacing: 16)], spacing: 16) {
                ForEach(host.singers) { s in
                    HStack(spacing: 14) {
                        Text(s.emoji ?? String(s.name.prefix(1)).uppercased())
                            .font(.system(size: 24, weight: .bold, design: .rounded))
                            .foregroundStyle(.black.opacity(0.75))
                            .frame(width: 54, height: 54)
                            .background(s.color, in: .circle)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(s.name).font(.headline).lineLimit(1)
                                if s.isGuest == true { Text("Guest").font(.caption2.bold()).padding(.horizontal, 7).padding(.vertical, 2).background(.quaternary, in: .capsule) }
                            }
                            Text("\(stats[s.id]?.plays ?? 0) songs sung").font(.callout).foregroundStyle(.secondary)
                            if let top = stats[s.id]?.topSongs.first {
                                Text("Favourite: \(top.song.title)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(16)
                    .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 20))
                    .contentShape(Rectangle())
                    .onTapGesture { editing = s }
                    .task { stats[s.id] = try? await host.singerStats(s.id) }
                }
            }
            .padding(24)
        }
        .overlay {
            if host.singers.isEmpty { ContentUnavailableView("No singers yet", systemImage: "person.2", description: Text("Singers are created from the pads or here.")) }
        }
        .toolbar {
            ToolbarItem {
                HStack {
                    TextField("New singer", text: $name).frame(width: 160).onSubmit(add)
                    Button("Add", action: add)
                }
            }
        }
        .navigationTitle("Singers")
        .sheet(item: $editing) { SingerSheet(host: host, singer: $0, year: stats[$0.id]?.year) }
    }

    private func add() {
        let n = name
        name = ""
        Task { _ = try? await host.addSinger(name: n, emoji: nil, padID: nil) }
    }
}

struct StatsPane: View {
    var host: HostController
    @State private var period: StatsPeriod = .allTime
    @State private var data: StatsResponse?
    @State private var recordings: [RecordingInfo] = []
    @State private var files: [Int64: URL] = [:]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Picker("Period", selection: $period) {
                    Text("Tonight").tag(StatsPeriod.tonight)
                    Text("This year").tag(StatsPeriod.year)
                    Text("All time").tag(StatsPeriod.allTime)
                }
                .pickerStyle(.segmented)
                .frame(width: 320)
                if let d = data {
                    HStack(spacing: 16) {
                        StatTile(value: "\(d.totalPlays)", label: "songs sung")
                        StatTile(value: "\(d.totalMinutes)", label: "minutes")
                        StatTile(value: "\(d.distinctSongs)", label: "different songs")
                        StatTile(value: "\(d.topSingers.count)", label: "singers")
                    }
                    HStack(alignment: .top, spacing: 16) {
                        RankCard(title: "Top songs", rows: d.topSongs.map { ("\($0.song.title) · \($0.song.artist)", $0.count, nil) })
                        RankCard(title: "Top singers", rows: d.topSingers.map { ($0.name, $0.count, $0.colorHex) })
                    }
                    HStack(alignment: .top, spacing: 16) {
                        RankCard(title: "Top artists", rows: d.topArtists.map { ($0.name, $0.count, nil) })
                        RankCard(title: "Most skipped", rows: d.mostSkipped.map { ($0.song.title, $0.count, nil) })
                    }
                    if !d.decades.isEmpty {
                        VStack(alignment: .leading) {
                            Text("Decades").font(.headline)
                            Chart(d.decades) { Bar in
                                BarMark(x: .value("Decade", Bar.name), y: .value("Plays", Bar.count)).foregroundStyle(.orange.gradient)
                            }
                            .frame(height: 180)
                        }
                        .padding(18)
                        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 20))
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("Recordings").font(.headline)
                    RecordingsList(
                        recordings: recordings,
                        audioURL: { files[$0.id] ?? URL(fileURLWithPath: "/dev/null") },
                        shareURL: { host.shareURL($0.shareToken) },
                        canManage: true,
                        onKeep: { r in Task { await host.keepRecording(r.id, !r.kept); await loadRecordings() } },
                        onDelete: { r in Task { await host.deleteRecording(r.id); await loadRecordings() } },
                        onReplay: { r in Task { do { try await host.replay(r.id) } catch { host.report(error) } } }
                    )
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(18)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 20))
            }
            .padding(24)
        }
        .task(id: period) { data = try? await host.stats(period) }
        .task(id: host.lastResult?.recordingID) { await loadRecordings() }
        .navigationTitle("Stats")
    }

    private func loadRecordings() async {
        let list = await host.recordings(singerID: nil)
        var found: [Int64: URL] = [:]
        for r in list { found[r.id] = await host.recordingFile(id: r.id) }
        files = found
        recordings = list
    }
}

struct StatTile: View {
    var value: String
    var label: LocalizedStringKey

    var body: some View {
        VStack(alignment: .leading) {
            Text(value).font(.system(size: 34, weight: .heavy, design: .rounded)).contentTransition(.numericText())
            Text(label).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 20))
    }
}

struct RankCard: View {
    var title: LocalizedStringKey
    var rows: [(String, Int, String?)]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            if rows.isEmpty { Text("Nothing yet").foregroundStyle(.secondary) }
            ForEach(Array(rows.prefix(8).enumerated()), id: \.offset) { i, r in
                HStack {
                    Text("\(i + 1)").foregroundStyle(.secondary).monospacedDigit().frame(width: 20)
                    if let hex = r.2 { Circle().fill(Color(hex: hex)).frame(width: 10, height: 10) }
                    Text(r.0).lineLimit(1)
                    Spacer()
                    Text("\(r.1)").monospacedDigit().fontWeight(.semibold)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 20))
    }
}

struct PadsPane: View {
    var host: HostController
    @State private var pads: [PadInfo] = []
    @State private var audit: [AuditEntry] = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack(alignment: .top, spacing: 24) {
                    codeCard(title: "Host pads", subtitle: "Full control: transport, mixer, settings. Keep this code private.", code: host.hostCode, url: host.hostJoinURL)
                    codeCard(title: "Guests", subtitle: "Search and queue their own songs. This QR is also shown on the TV.", code: host.guestCode, url: host.joinURL) {
                        Button("New guest code") { host.regenerateGuestCode() }
                    }
                }
                devices
            }
            .padding(24)
        }
        .navigationTitle("Devices")
        .task(id: host.connectedPads.map(\.padID)) { pads = await host.padList(); audit = await host.auditLog() }
    }

    private var listHeight: CGFloat {
        let devices: Int = max(1, pads.count) * 52
        let entries: Int = min(20, audit.count) * 50
        return CGFloat(220 + devices + entries)
    }

    private var address: String {
        let link: String = host.hostJoinURL.replacingOccurrences(of: "sing://", with: "")
        return link.components(separatedBy: "?").first ?? ""
    }

    private var devices: some View {
        Form {
            PadListSection(pads: pads) { p in Task { await host.revokePad(p.id); pads = await host.padList() } }
            Section {
                Text("Address: \(address)").font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                Button("Unpair every device", role: .destructive) { Task { await host.revokeAllPads(); pads = await host.padList() } }
            }
            AuditLogSection(entries: Array(audit.prefix(20)))
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .scrollDisabled(true)
        .padding(.horizontal, -20)
        .frame(maxWidth: .infinity, minHeight: listHeight)
    }

    private func codeCard(title: LocalizedStringKey, subtitle: LocalizedStringKey, code: String, url: String, @ViewBuilder extra: () -> some View = { EmptyView() }) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.title3.bold())
            Text(subtitle).font(.callout).foregroundStyle(.secondary)
            HStack(alignment: .center, spacing: 20) {
                QRCodeView(url).padding(10).background(.white, in: RoundedRectangle(cornerRadius: 14)).frame(width: 150, height: 150)
                VStack(alignment: .leading) {
                    Text("Code").font(.caption).foregroundStyle(.secondary)
                    Text(code).font(.system(size: 34, weight: .bold, design: .monospaced)).textSelection(.enabled)
                    extra()
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 20))
    }
}

struct StoragePane: View {
    var host: HostController
    @State private var report: StorageReport?
    @State private var pending: ClearCacheRequest?
    @State private var preview: ClearCacheResult?

    var body: some View {
        Form {
            if let report {
                StorageDashboard(report: report) { req in
                    Task {
                        var dry = req
                        dry.dryRun = true
                        preview = await host.clearCache(dry)
                        pending = req
                    }
                }
            } else {
                ProgressView("Measuring…")
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Storage")
        .task { report = await host.storageReport() }
        .refreshable { report = await host.storageReport() }
        .confirmationDialog("Free \(ByteCountFormatter.string(fromByteCount: preview?.freedBytes ?? 0, countStyle: .file))?",
                            isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }), titleVisibility: .visible) {
            Button("Clear", role: .destructive) {
                guard let req = pending else { return }
                Task { _ = await host.clearCache(req); report = await host.storageReport() }
            }
        } message: {
            Text(preview.map { "\($0.songs) songs are affected. They are processed again when queued." } ?? "")
        }
    }
}

struct SingerSheet: View {
    var host: HostController
    var singer: Singer
    var year: YearInKaraoke?
    @Environment(\.dismiss) private var dismiss
    @State private var prefs = SingerPrefs()
    @State private var name = ""
    @State private var emoji = ""
    @State private var pin = ""
    @State private var mergeInto: SingerID?
    @State private var confirmDelete = false

    var body: some View {
        NavigationStack {
            Form {
                if let year { Section { YearRecapCard(year: year) } }
                Section("Profile") {
                    TextField("Name", text: $name)
                    TextField("Emoji", text: $emoji)
                }
                SingerPrefsForm(prefs: $prefs)
                Section {
                    SecureField(prefs.hasPIN ? "PIN set, type a new one" : "No PIN", text: $pin)
                    HStack {
                        Button(prefs.hasPIN ? "Change PIN" : "Set PIN") { Task { try? await host.setSingerPIN(singer.id, pin: pin, pad: nil); pin = ""; dismiss() } }.disabled(pin.count < 4)
                        if prefs.hasPIN { Button("Remove PIN", role: .destructive) { Task { try? await host.setSingerPIN(singer.id, pin: nil, pad: nil); dismiss() } } }
                    }
                } header: { Text("Profile PIN") } footer: { Text("With a PIN, other guests cannot queue or change settings as this singer.") }
                Section {
                    Picker("Same person as", selection: $mergeInto) {
                        Text("Choose…").tag(SingerID?.none)
                        ForEach(host.singers.filter { $0.id != singer.id }) { Text($0.name).tag(Optional($0.id)) }
                    }
                    Button("Merge into that profile") { if let m = mergeInto { Task { try? await host.mergeSingers(from: singer.id, into: m, by: "Mac"); dismiss() } } }.disabled(mergeInto == nil)
                    Button("Delete this singer", role: .destructive) { confirmDelete = true }
                } header: { Text("Merge or delete") } footer: { Text("Merging moves every song, score and favorite to the other profile.") }
            }
            .formStyle(.grouped)
            .navigationTitle(singer.name)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        Task {
                            await host.renameSinger(singer.id, name: name, emoji: emoji.isEmpty ? nil : emoji, colorHex: nil)
                            try? await host.updateSingerPrefs(singer.id, prefs, pad: nil)
                            dismiss()
                        }
                    }
                }
            }
            .confirmationDialog("Delete \(singer.name)? Their history stays in the totals but loses the name.", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) { Task { await host.deleteSinger(singer.id, by: "Mac"); dismiss() } }
            }
        }
        .frame(minWidth: 480, minHeight: 620)
        .onAppear { prefs = singer.prefs ?? SingerPrefs(); name = singer.name; emoji = singer.emoji ?? "" }
    }
}
