import SingCore
import SingDesign
import SingHost
import SwiftUI

/// "Le Grand Show" on the Mac: start a game, then run it as the host.
struct ShowPane: View {
    var host: HostController
    @State private var library: ShowLibrary?
    @State private var peeking = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack(alignment: .firstTextBaseline) {
                    Text(say("Le Grand Show")).font(.system(size: 40, weight: .black, design: .rounded))
                    Spacer()
                    if host.mode != .show, !(host.showStateForScreens != nil) {
                        Button(say("Passer au Grand Show")) { host.setMode(.show) }.buttonStyle(.glassProminent)
                    }
                }
                if let s = host.showStateForScreens, s.phase != .gameOver {
                    running(s)
                } else {
                    if let s = host.showStateForScreens { ShowRankingBars(ranks: s.evening?.board ?? s.board, top: max(1, s.board.first?.points ?? 1), scale: 0.8).frame(maxWidth: 520) }
                    ShowSetupForm(singers: host.singers, me: nil, pad: nil, settings: host.settings.show, library: library, resumable: host.showSuspended != nil, enabled: true,
                                  search: { q in let ids = await host.searchLibrary(q, limit: 40); return ids.compactMap { id in host.songs.first { $0.id == id } } },
                                  send: host.showFromMac)
                    stems
                }
            }
            .padding(24)
        }
        .navigationTitle(say("Le Grand Show"))
        .task(id: host.songs.count) { library = await host.showLibrary() }
    }

    private var stems: some View {
        HStack(spacing: 14) {
            Image(systemName: "square.3.layers.3d").font(.title2)
            Text(say("Couche par couche : \(library?.ready[BlindKind.layers.rawValue] ?? 0) chansons prêtes sur \(library?.songs ?? 0). Le Mac prépare les autres la nuit."))
            Spacer()
            Button(library?.preparing == true ? say("Préparation en cours…") : say("Préparer maintenant")) { Task { await host.prepareStems(); library = await host.showLibrary() } }
                .disabled(library?.preparing == true)
        }
        .padding(16)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 18))
    }

    @ViewBuilder private func running(_ s: ShowState) -> some View {
        HStack(spacing: 12) {
            Label(s.segment.title, systemImage: s.segment.symbol).font(.title2.weight(.black)).foregroundStyle(s.segment.color)
            if let song = s.song { Text("\(song.title) · \(song.artist)").foregroundStyle(.secondary).lineLimit(1) }
            if let b = s.blind { Text(say("Question \(b.index + 1) sur \(b.total)")).foregroundStyle(.secondary) }
        }
        ShowHostPanel(s: s, send: host.showFromMac)
        // Only this window can look at the answer, and only while the button is held: it may be on the TV.
        if let q = host.show?.blind?.question, [.question, .buzzed].contains(s.phase) {
            HStack {
                Image(systemName: peeking ? "eye.fill" : "eye.slash")
                Text(peeking ? "\(q.answer) · \(q.song.artist)" : say("Maintenir pour voir la réponse")).fontWeight(.bold)
            }
            .padding(.horizontal, 18).padding(.vertical, 12)
            .glassEffect(.regular.interactive(), in: .capsule)
            .onLongPressGesture(minimumDuration: 60, pressing: { peeking = $0 }, perform: {})
        }
        ForEach(s.teams.isEmpty ? [nil] : s.teams.map(Optional.some), id: \.?.id) { t in
            VStack(alignment: .leading, spacing: 8) {
                if let t { Text(say(t.name)).font(.headline.weight(.black)).foregroundStyle(Color(hex: t.colorHex)) }
                FlowLayout(spacing: 8) {
                    ForEach(t.map { s.members($0.id) } ?? s.players) { p in
                        Menu {
                            ForEach(s.teams) { other in Button(say(other.name)) { host.showFromMac(.showTeam(.init(playerID: p.id, teamID: other.id))) }.disabled(s.phase != .lobby) }
                            Button(say("Retirer")) { host.showFromMac(.showLeave(playerID: p.id)) }
                        } label: {
                            HStack(spacing: 6) {
                                ShowFace(p, size: 24)
                                Text(p.name).bold()
                                Image(systemName: s.micless.contains(p.id) ? "mic.slash" : "mic.fill").opacity(s.micless.contains(p.id) ? 0.4 : 1)
                                Image(systemName: p.padID == nil ? "ipad.slash" : "ipad").opacity(p.padID == nil ? 0.4 : 1)
                            }
                        }
                        .fixedSize()
                    }
                }
            }
        }
        if !s.board.isEmpty { ShowRankingBars(ranks: s.board, top: max(1, s.board.first?.points ?? 1), scale: 0.75).frame(maxWidth: 520) }
    }
}
