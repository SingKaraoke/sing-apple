import SingCore
import SingDesign
import SingHost
import SwiftUI
import UniformTypeIdentifiers

struct LibraryPane: View {
    var host: HostController
    @AppStorage("libraryGrid") private var grid = true
    @AppStorage("librarySort") private var sort = LibrarySort.artist
    @State private var query = ""
    @State private var found: [SongID]?
    @State private var filter = LibraryFilter()
    @State private var importing = false
    @State private var dropTargeted = false
    @State private var sheet: LibrarySheet?

    var body: some View {
        let songs = shown
        VStack(spacing: 0) {
            LibraryFilterBar(host: host, filter: $filter, sort: $sort, count: songs.count)
            if songs.isEmpty, !host.songs.isEmpty {
                ContentUnavailableView {
                    Label("No song matches", systemImage: "magnifyingglass")
                } description: {
                    Text("Try another spelling or remove the filters.")
                } actions: {
                    if filter != LibraryFilter() { Button("Remove the filters") { filter = LibraryFilter() }.buttonStyle(.glass) }
                }
            } else if grid {
                LibraryGrid(songs: songs, host: host, open: { sheet = $0 })
            } else {
                LibraryTable(songs: songs, host: host, open: { sheet = $0 })
            }
        }
        .searchable(text: $query, placement: .toolbar, prompt: "Title, artist or album")
        .task(id: query) { await search() }
        .overlay {
            if host.songs.isEmpty {
                ContentUnavailableView {
                    Label("Your library is empty", systemImage: "music.note.list")
                } description: {
                    Text("Drop audio files or folders here (MP3, FLAC, WAV, AAC, ALAC).")
                } actions: {
                    Button("Add Music…") { importing = true }.buttonStyle(.glassProminent)
                }
            }
        }
        .overlay {
            if dropTargeted {
                ZStack {
                    RoundedRectangle(cornerRadius: 24).fill(.ultraThinMaterial)
                    RoundedRectangle(cornerRadius: 24).strokeBorder(.tint, style: StrokeStyle(lineWidth: 3, dash: [10, 6]))
                    Label("Drop to add to the library", systemImage: "plus.circle.fill").font(.title2.bold())
                }
                .padding(16)
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.15), value: dropTargeted)
        .overlay(alignment: .bottom) { ImportProgress(host: host) }
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            Task {
                var urls: [URL] = []
                for p in providers {
                    if let url = try? await p.loadItem(forTypeIdentifier: UTType.fileURL.identifier) as? Data, let u = URL(dataRepresentation: url, relativeTo: nil) { urls.append(u) }
                }
                await host.importFiles(urls)
            }
            return true
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.audio, .folder], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { Task { await host.importFiles(urls) } }
        }
        .toolbar {
            ToolbarItemGroup {
                Picker("View", selection: $grid) {
                    Label("Covers", systemImage: "square.grid.2x2").tag(true)
                    Label("List", systemImage: "list.bullet").tag(false)
                }
                .pickerStyle(.segmented)
                Button { importing = true } label: { Label("Add Music", systemImage: "plus") }.help("Add music files or a folder")
            }
        }
        .sheet(item: $sheet) { s in
            switch s {
            case .queue(let song): QueueSheet(host: host, song: song)
            case .settings(let song): SongSettingsSheet(host: host, song: song)
            case .sync(let song): NavigationStack { SyncEditorView(host: host, song: song) }
            case .info(let song): SongInfoSheet(host: host, song: song)
            }
        }
        .navigationTitle("Library")
    }

    private var shown: [SongSummary] {
        let all = host.songs
        guard let found, !query.isEmpty else { return sort.apply(all.filter(filter.keeps)) }
        // Search results keep the order of relevance.
        let byID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
        return found.compactMap { byID[$0] }.filter(filter.keeps)
    }

    private func search() async {
        guard !query.isEmpty else { found = nil; return }
        try? await Task.sleep(for: .milliseconds(80))
        guard !Task.isCancelled else { return }
        let ids = await host.searchLibrary(query)
        guard !Task.isCancelled else { return }
        found = ids
        // The online catalogs are asked once the typing rests; a missing song then goes to the downloads.
        try? await Task.sleep(for: .milliseconds(900))
        guard !Task.isCancelled else { return }
        _ = try? await host.search(query, filters: SearchFilters())
    }
}

enum LibrarySheet: Identifiable {
    case queue(SongSummary), settings(SongSummary), sync(SongSummary), info(SongSummary)
    var id: String {
        switch self {
        case .queue(let s): "queue\(s.id)"
        case .settings(let s): "settings\(s.id)"
        case .sync(let s): "sync\(s.id)"
        case .info(let s): "info\(s.id)"
        }
    }
}

struct LibraryFilter: Equatable {
    var genre: String?
    var language: String?
    var readyOnly = false
    var duets = false

    func keeps(_ s: SongSummary) -> Bool {
        (genre == nil || s.genre == genre) && (language == nil || s.language == language) && (!readyOnly || s.readiness == .ready) && (!duets || s.isDuet)
    }
}

enum LibrarySort: String, CaseIterable {
    case artist, title, plays, recent

    var name: LocalizedStringKey {
        switch self {
        case .artist: "Artist"
        case .title: "Title"
        case .plays: "Most sung"
        case .recent: "Recently added"
        }
    }

    func apply(_ songs: [SongSummary]) -> [SongSummary] {
        switch self {
        case .artist: songs
        case .title: songs.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .plays: songs.sorted { $0.playCount > $1.playCount }
        case .recent: songs.sorted { $0.id > $1.id }
        }
    }
}

private struct LibraryFilterBar: View {
    var host: HostController
    @Binding var filter: LibraryFilter
    @Binding var sort: LibrarySort
    var count: Int

    var body: some View {
        HStack(spacing: 10) {
            Toggle("Ready", isOn: $filter.readyOnly)
            Toggle("Duets", isOn: $filter.duets)
            let genres = Set(host.songs.compactMap(\.genre)).sorted()
            if !genres.isEmpty {
                Picker("Genre", selection: $filter.genre) {
                    Text("All genres").tag(String?.none)
                    ForEach(genres, id: \.self) { Text($0).tag(Optional($0)) }
                }
                .labelsHidden().fixedSize()
            }
            let languages = Set(host.songs.compactMap(\.language)).sorted()
            if languages.count > 1 {
                Picker("Language", selection: $filter.language) {
                    Text("All languages").tag(String?.none)
                    ForEach(languages, id: \.self) { Text(Locale.current.localizedString(forLanguageCode: $0) ?? $0).tag(Optional($0)) }
                }
                .labelsHidden().fixedSize()
            }
            Spacer()
            Text("\(count) songs").font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            Picker("Sort by", selection: $sort) { ForEach(LibrarySort.allCases, id: \.self) { Text($0.name).tag($0) } }.fixedSize()
        }
        .toggleStyle(.button)
        .buttonBorderShape(.capsule)
        .padding(.horizontal, 24).padding(.vertical, 12)
    }
}

private struct ImportProgress: View {
    var host: HostController

    var body: some View {
        if let p = host.importProgress {
            ProgressView(value: Double(p.done), total: Double(max(p.total, 1))) { Text("Importing \(p.done) of \(p.total)") }
                .padding(16)
                .frame(width: 360)
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 18))
                .padding(20)
        }
    }
}

private struct LibraryGrid: View {
    var songs: [SongSummary]
    var host: HostController
    var open: (LibrarySheet) -> Void

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 190), spacing: 20, alignment: .top)], spacing: 24) {
                ForEach(songs) { s in
                    SongTile(song: s, host: host, size: 150) { open(.queue(s)) }
                        .contextMenu { SongMenu(song: s, host: host, open: open) }
                }
            }
            .padding(.horizontal, 24).padding(.vertical, 8)
        }
    }
}

/// A cover with its title: a click picks who sings, the small button plays it next.
struct SongTile: View {
    var song: SongSummary
    var host: HostController
    var size: CGFloat
    var action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                CoverView(song: song, size: size, radius: 14, host: host)
                    .overlay(alignment: .topTrailing) { status }
                    .overlay {
                        if hovered {
                            RoundedRectangle(cornerRadius: 14).fill(.black.opacity(0.35))
                            Image(systemName: "plus").font(.system(size: 26, weight: .bold)).foregroundStyle(.white)
                        }
                    }
                VStack(alignment: .leading, spacing: 2) {
                    Text(song.title).font(.callout.weight(.semibold)).lineLimit(1)
                    Text(song.artist).font(.caption).opacity(0.65).lineLimit(1)
                }
                .frame(width: size, alignment: .leading)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hovered = h } }
        .help("\(song.title) · \(song.artist)")
        .accessibilityLabel(Text(verbatim: "\(song.title), \(song.artist)"))
    }

    /// Only what needs attention: a ready song shows nothing.
    @ViewBuilder private var status: some View {
        if song.readiness != .ready {
            Group {
                switch song.readiness {
                case .processing, .queuedForProcessing: ProgressView(value: host.preparing[song.id] ?? 0).progressViewStyle(.circular).controlSize(.mini)
                case .failed: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                case .missingFile: Image(systemName: "questionmark.folder.fill")
                default: Image(systemName: "circle.dashed")
                }
            }
            .font(.caption.bold())
            .frame(width: 26, height: 26)
            .background(.black.opacity(0.55), in: .circle)
            .foregroundStyle(.white)
            .padding(7)
        }
    }
}

private struct LibraryTable: View {
    var songs: [SongSummary]
    var host: HostController
    var open: (LibrarySheet) -> Void
    @State private var selection = Set<SongID>()

    var body: some View {
        Table(songs, selection: $selection) {
            TableColumn("Title") { s in
                HStack(spacing: 10) {
                    CoverView(song: s, size: 34, radius: 7, host: host)
                    Text(s.title).fontWeight(.medium).lineLimit(1)
                    if s.isDuet { Image(systemName: "person.2.fill").font(.caption).foregroundStyle(.secondary).help("Duet") }
                }
            }
            TableColumn("Artist", value: \.artist)
            TableColumn("Time") { s in Text(s.durationText).monospacedDigit().foregroundStyle(.secondary) }.width(56)
            TableColumn("Lyrics") { s in Text(lyrics(s.lyricsKind)).foregroundStyle(.secondary) }.width(80)
            TableColumn("Status") { s in ReadinessBadge(s.readiness, progress: host.preparing[s.id]) }.width(130)
            TableColumn("Sung") { s in Text("\(s.playCount)").monospacedDigit().foregroundStyle(.secondary) }.width(46)
        }
        .scrollContentBackground(.hidden)
        .contextMenu(forSelectionType: SongID.self) { ids in
            if let song = songs.first(where: { ids.contains($0.id) }) { SongMenu(song: song, host: host, open: open) }
        } primaryAction: { ids in
            if let song = songs.first(where: { ids.contains($0.id) }) { open(.queue(song)) }
        }
    }

    private func lyrics(_ k: LyricsKind?) -> LocalizedStringKey {
        switch k {
        case .syllable: "Syllable"
        case .word: "Word"
        case .line: "Line"
        case .plain: "Text only"
        case nil: "–"
        }
    }
}

struct SongMenu: View {
    var song: SongSummary
    var host: HostController
    var open: (LibrarySheet) -> Void

    var body: some View {
        let id = song.id
        Button("Queue…", systemImage: "plus") { open(.queue(song)) }
        Button("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward") { Task { try? await host.enqueue(songID: id, singerIDs: [], playNext: true, by: nil) } }
        Divider()
        Button("Song Settings…", systemImage: "slider.horizontal.3") { open(.settings(song)) }
        Button("Correct or Remove…", systemImage: "pencil") { open(.info(song)) }
        Menu("Lyrics") {
            Button("Edit Lyric Timing…") { open(.sync(song)) }
            Button("Find Lyrics Again (providers, then AI timing)") { Task { await host.refreshLyrics(id, force: true) } }
            Button("Lyrics Checked, OK to Share") { Task { await host.markLyricsReviewed(id) } }
        }
        Menu("Storage") {
            Button("Keep Stems (never auto-delete)") { Task { await host.setPinned(id, true) } }
            Button("Allow Auto-Delete of Stems") { Task { await host.setPinned(id, false) } }
            Button("Clear This Song's Cache") { Task { _ = await host.clearCache(ClearCacheRequest(songID: id)) } }
        }
    }
}

struct QueueSheet: View {
    var host: HostController
    var song: SongSummary
    @Environment(\.dismiss) private var dismiss
    @State private var chosen = Set<SingerID>()
    @State private var newName = ""
    @State private var error: String?
    @State private var battle = false
    @State private var together = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                CoverView(song: song, size: 64, radius: 12, host: host)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Who is singing?").font(.title2.bold())
                    Text(verbatim: "\(song.title) · \(song.artist)").foregroundStyle(.secondary).lineLimit(1)
                }
            }
            if song.isDuet { Label("Duet: pick two singers", systemImage: "person.2.wave.2").foregroundStyle(.secondary) }
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 140))], spacing: 10) {
                    ForEach(host.singers) { s in
                        Button {
                            if chosen.contains(s.id) { chosen.remove(s.id) } else { chosen.insert(s.id) }
                        } label: {
                            SingerChip(s).frame(maxWidth: .infinity, alignment: .leading).padding(8)
                        }
                        .buttonStyle(.glass)
                        .tint(chosen.contains(s.id) ? s.color : nil)
                    }
                }
            }
            .frame(maxHeight: 220)
            HStack {
                TextField("New singer", text: $newName).textFieldStyle(.roundedBorder).onSubmit(add)
                Button("Add", action: add).disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if chosen.count >= 2 {
                Toggle(isOn: $battle) { Label("Battle: take turns line by line, best score wins", systemImage: "flag.2.crossed") }
                    .onChange(of: battle) { if battle { together = false } }
                Toggle(isOn: $together) { Label("Live battle: everyone sings together, each on their own mic", systemImage: "chart.bar.fill") }
                    .onChange(of: together) { if together { battle = false } }
            }
            if let i = host.queue.entries.firstIndex(where: { $0.song.id == song.id }) {
                Label("Already in the queue, number \(i + 1). You can still add it again.", systemImage: "exclamationmark.circle").foregroundStyle(.orange).font(.callout)
            }
            if let error { Text(error).foregroundStyle(.red).font(.callout) }
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Play Next") { queue(next: true) }
                Button("Add to Queue") { queue(next: false) }.buttonStyle(.glassProminent).keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 520)
    }

    private func add() {
        let name = newName
        Task {
            if let s = try? await host.addSinger(name: name, emoji: nil, padID: nil) { chosen.insert(s.id) }
            newName = ""
        }
    }

    private func queue(next: Bool) {
        Task {
            do {
                try await host.enqueue(songID: song.id, singerIDs: Array(chosen), playNext: next, by: nil, battle: battle && chosen.count >= 2, liveBattle: together && chosen.count >= 2)
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
