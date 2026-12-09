import Foundation
import GRDB
import Testing
@testable import SingHost
@testable import SingCore

@Suite struct BrowseTests {
    @Test func shelvesTilesAndSort() async throws {
        let db = try SingDatabase.inMemory()
        let store = LibraryStore(db: db, paths: tempPaths())
        try await db.writer.write { db in
            var a = SongRecord(title: "Zebra", artist: "A", durationMs: 3000, year: 1984, genre: "Pop", filePath: "/a", audioHash: "a")
            a.addedAt = Date(timeIntervalSince1970: 100)
            try a.insert(db)
            var b = SongRecord(title: "Apple", artist: "B", durationMs: 1000, year: 2012, genre: "Rock", filePath: "/b", audioHash: "b")
            b.isDuet = true
            b.addedAt = Date(timeIntervalSince1970: 300)
            try b.insert(db)
            var c = SongRecord(title: "Mango", artist: "C", durationMs: 2000, year: 1987, genre: "Pop", filePath: "/c", audioHash: "c")
            c.addedAt = Date(timeIntervalSince1970: 200)
            try c.insert(db)
            try db.execute(sql: "INSERT INTO singer (name, colorHex, createdAt) VALUES ('Leo', '#FF8A3D', ?)", arguments: [Date.now])
            let old = Date.now.addingTimeInterval(-86400 * 3)
            for (song, at) in [(1, old), (1, old), (3, Date.now)] {
                try db.execute(sql: "INSERT INTO play (songId, startedAt) VALUES (?, ?)", arguments: [song, at])
            }
            try db.execute(sql: "INSERT INTO rating (songId, singerId, favorite) VALUES (2, 1, 1)")
            try db.execute(sql: "INSERT INTO wish (singerId, songId, addedAt) VALUES (1, 3, ?)", arguments: [Date.now])
        }
        let since = Date.now.addingTimeInterval(-3600)
        #expect(try await store.shelf(.mostSung, singer: nil, since: since).map(\.title) == ["Zebra", "Mango"])
        #expect(try await store.shelf(.tonight, singer: nil, since: since).map(\.title) == ["Mango"])
        #expect(try await store.shelf(.favorites, singer: 1, since: since).map(\.title) == ["Apple"])
        #expect(try await store.shelf(.everyoneFavorites, singer: nil, since: since).map(\.title) == ["Apple"])
        #expect(try await store.shelf(.wishes, singer: 1, since: since).map(\.title) == ["Mango"])
        #expect(try await store.shelf(.duets, singer: nil, since: since).map(\.title) == ["Apple"])
        #expect(try await store.shelf(.recent, singer: nil, since: since).map(\.title) == ["Apple", "Mango", "Zebra"])
        #expect(try await store.shelf(.neverSung, singer: nil, since: since).map(\.title) == ["Apple"])
        #expect(try await store.shelf(.favorites, singer: nil, since: since).isEmpty)

        let t = try await store.tiles()
        #expect(t.genres.first == RankedName(name: "Pop", count: 2))
        #expect(t.decades.map(\.name) == ["1980", "2010"])

        func sorted(_ s: SearchSort, _ q: String = "") async throws -> [String] {
            var f = SearchFilters(); f.sort = s
            return try await store.search(q, filters: f).map(\.title)
        }
        #expect(try await sorted(.alpha) == ["Apple", "Mango", "Zebra"])
        #expect(try await sorted(.mostSung) == ["Zebra", "Mango", "Apple"])
        #expect(try await sorted(.recent) == ["Apple", "Mango", "Zebra"])
        #expect(try await sorted(.duration) == ["Apple", "Mango", "Zebra"])
    }

    @Test func filtersDecodeWithoutSort() throws {
        let f = try JSONDecoder().decode(SearchFilters.self, from: Data("{\"readyOnly\":true,\"duetOnly\":false}".utf8))
        #expect(f.sort == nil && f.readyOnly)
    }
}
