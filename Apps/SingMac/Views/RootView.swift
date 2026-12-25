import SingCore
import SingDesign
import SingHost
import SwiftUI
import Translation

enum Pane: String, CaseIterable, Identifiable {
    case nowPlaying, queue, library, quiz, show, singers, stats, pads, downloads, settings, storage
    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .nowPlaying: "On stage"
        case .queue: "Queue"
        case .downloads: "Downloads"
        case .library: "Library"
        case .quiz: "La Suite !"
        case .show: "Le Grand Show"
        case .singers: "Singers"
        case .stats: "Stats"
        case .pads: "Devices"
        case .storage: "Storage"
        case .settings: "Settings"
        }
    }

    var symbol: String {
        switch self {
        case .nowPlaying: "music.mic"
        case .queue: "list.triangle"
        case .downloads: "arrow.down.circle"
        case .library: "square.stack"
        case .quiz: "text.word.spacing"
        case .show: "theatermasks"
        case .singers: "person.2"
        case .stats: "chart.bar"
        case .pads: "ipad.and.iphone"
        case .storage: "internaldrive"
        case .settings: "slider.horizontal.3"
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        if let host = app.host {
            @Bindable var app = app
            NavigationSplitView {
                List(selection: $app.pane) {
                    Section("Tonight's show") {
                        ForEach([Pane.nowPlaying, .queue, .quiz, .show]) { SidebarRow(pane: $0, host: host) }
                    }
                    Section("Music") {
                        ForEach([Pane.library, .downloads]) { SidebarRow(pane: $0, host: host) }
                    }
                    Section("Party") {
                        ForEach([Pane.singers, .stats, .pads]) { SidebarRow(pane: $0, host: host) }
                    }
                    Section("Mac") {
                        ForEach([Pane.storage, .settings]) { SidebarRow(pane: $0, host: host) }
                    }
                }
                .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 260)
                .safeAreaInset(edge: .bottom) { SidebarFooter(host: host, app: app).padding(12) }
            } detail: {
                PaneContent(pane: app.pane ?? .nowPlaying, host: host)
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        if host.mode != .quiz, host.mode != .show { PlayerBar(host: host).padding(.horizontal, 16).padding(.bottom, 14).padding(.top, 6) }
                    }
                    .toolbar {
                        ToolbarItem(placement: .principal) { ModeToolbarPicker(host: host) }
                    }
            }
            .overlay {
                if host.mode == nil {
                    ModePickerOverlay(host: host).transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.4), value: host.mode)
            .onChange(of: host.mode) { _, m in
                if m == .quiz { app.pane = .quiz } else if m == .show { app.pane = .show } else if app.pane == .quiz || app.pane == .show { app.pane = .nowPlaying }
            }
            .translationTask(host.pendingTranslationDownload.map { TranslationSession.Configuration(source: .init(identifier: $0.source), target: .init(identifier: $0.target)) }) { session in
                nonisolated(unsafe) let s = session
                try? await s.prepareTranslation()
                host.translationDownloadFinished()
            }
            .overlay(alignment: .top) { ErrorBanner(host: host) }
        } else if let error = app.startupError {
            ContentUnavailableView("Sing! could not start", systemImage: "exclamationmark.triangle", description: Text(error))
        } else {
            ProgressView("Starting Sing!…")
        }
    }
}

private struct PaneContent: View {
    var pane: Pane
    var host: HostController
    @Environment(AppModel.self) private var app

    var body: some View {
        switch pane {
        case .nowPlaying: NowPlayingPane(host: host)
        case .queue: QueuePane(host: host)
        case .downloads: DownloadsPane(host: host) { app.pane = .settings }
        case .library: LibraryPane(host: host)
        case .quiz: QuizPane(host: host)
        case .show: ShowPane(host: host)
        case .singers: SingersPane(host: host)
        case .stats: StatsPane(host: host)
        case .pads: PadsPane(host: host)
        case .storage: StoragePane(host: host)
        case .settings: SettingsPane(host: host)
        }
    }
}

/// Each row reads its own counter, so a new pad or queue entry only redraws that row.
private struct SidebarRow: View {
    var pane: Pane
    var host: HostController

    private var count: Int {
        switch pane {
        case .queue: host.queue.entries.count + host.requests.count
        case .pads: host.connectedPads.count
        case .downloads: host.antraDownloads.items.count { $0.state == .waiting || $0.state == .downloading }
        default: 0
        }
    }

    var body: some View {
        Label(pane.title, systemImage: pane.symbol).badge(count).tag(pane)
    }
}

/// A problem, told once at the top of the window; it leaves by itself.
private struct ErrorBanner: View {
    var host: HostController

    var body: some View {
        ZStack {
            if let error = host.lastError {
                HStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text(verbatim: HostWords.show(error)).font(.callout).lineLimit(3)
                    Button { host.clearError() } label: { Image(systemName: "xmark").font(.caption.bold()) }
                        .buttonStyle(.plain).foregroundStyle(.secondary).help("Close")
                }
                .padding(.horizontal, 18).padding(.vertical, 12)
                .frame(maxWidth: 640)
                .fixedSize(horizontal: false, vertical: true)
                .glassEffect(.regular, in: .capsule)
                .padding(16)
                .transition(.move(edge: .top).combined(with: .opacity))
                .task(id: error) {
                    try? await Task.sleep(for: .seconds(12))
                    if !Task.isCancelled { host.clearError() }
                }
            }
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: host.lastError)
    }
}

/// Karaoke or quiz, always one click away.
struct ModeToolbarPicker: View {
    var host: HostController

    var body: some View {
        Picker("Mode", selection: Binding(get: { host.mode ?? .karaoke }, set: { host.setMode($0) })) {
            ForEach(AppMode.allCases, id: \.self) { m in Label(m.title, systemImage: m.symbol).tag(m) }
        }
        .pickerStyle(.segmented)
        .labelStyle(.titleAndIcon)
        .fixedSize()
        .help("Karaoke, La Suite ! or Le Grand Show (⌘⇧M)")
    }
}

struct SidebarFooter: View {
    var host: HostController
    var app: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { app.toggleTV() } label: {
                HStack(spacing: 10) {
                    Image(systemName: app.tv.isVisible ? "tv.fill" : "tv").font(.title3).frame(width: 24)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("TV screen").font(.callout.weight(.semibold))
                        Text(app.tv.isVisible ? "On, click to hide" : "Off, click to show").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12).padding(.vertical, 9)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .glassEffect(app.tv.isVisible ? .regular.tint(.accentColor.opacity(0.35)).interactive() : .regular.interactive(), in: RoundedRectangle(cornerRadius: 14))
            .help("Show or hide the TV (⌘⇧T)")
            HStack(spacing: 6) {
                Circle().fill(host.serverRunning ? .green : .red).frame(width: 7, height: 7)
                Text(host.serverRunning ? "Devices can connect" : "Device server off").font(.caption).foregroundStyle(.secondary)
            }
            .padding(.leading, 4)
        }
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
