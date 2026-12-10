#if os(macOS)
import Foundation

/// Raw mic signal by source ("input-0", "input-any", "phone-<padID>"), before any effect, for whoever needs a clean voice.
final class DryTaps: @unchecked Sendable {
    typealias Sink = @Sendable (UnsafePointer<Float>, Int, Double) -> Void
    private let lock = NSLock()
    private var sinks: [String: Sink] = [:]
    private var _active = false

    var active: Bool { lock.withLock { _active } }

    func set(_ id: String, _ sink: Sink?) {
        lock.withLock {
            sinks[id] = sink
            _active = !sinks.isEmpty
        }
    }

    func removeAll() { lock.withLock { sinks = [:]; _active = false } }

    func feed(_ id: String, _ samples: UnsafePointer<Float>, _ count: Int, _ sampleRate: Double) {
        guard let sink = lock.withLock({ sinks[id] }) else { return }
        sink(samples, count, sampleRate)
    }
}
#endif
