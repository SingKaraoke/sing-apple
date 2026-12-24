import SwiftUI

/// Redraws every frame until `until`, then only every `rest` seconds: entrances stay smooth and a screen
/// that has settled stops costing anything.
public struct SettlingTimeline<Content: View>: View {
    var until: Date
    var rest: TimeInterval
    var content: (Date) -> Content
    @State private var settledFor: Date?

    public init(until: Date, rest: TimeInterval = 0.25, @ViewBuilder content: @escaping (Date) -> Content) {
        self.until = until
        self.rest = rest
        self.content = content
    }

    public var body: some View {
        let settled = settledFor == until || until <= .now
        TimelineView(.animation(minimumInterval: settled ? rest : nil)) { content($0.date) }
            .task(id: until) {
                let left = until.timeIntervalSinceNow
                if left > 0 { try? await Task.sleep(for: .seconds(left)) }
                if !Task.isCancelled { settledFor = until }
            }
    }
}
