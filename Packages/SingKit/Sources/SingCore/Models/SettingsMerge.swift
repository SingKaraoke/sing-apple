import Foundation

extension SingSettings {
    /// Two people change settings at the same time: only what this device really changed (from `base` to `changed`)
    /// is put on top of the settings as they are now, so nobody undoes someone else's choice.
    public func applying(_ changed: SingSettings, from base: SingSettings) -> SingSettings {
        func json(_ s: SingSettings) -> [String: Any]? {
            (try? SingProtocol.encoder().encode(s)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        }
        guard let now = json(self), let old = json(base), let new = json(changed),
              let data = try? JSONSerialization.data(withJSONObject: Self.merge(now, old, new)),
              let out = try? SingProtocol.decoder().decode(SingSettings.self, from: data) else { return changed }
        return out
    }

    private static func merge(_ now: [String: Any], _ old: [String: Any], _ new: [String: Any]) -> [String: Any] {
        var out = now
        for key in Set(old.keys).union(new.keys) {
            let a = old[key], b = new[key]
            if let a = a as? NSObject, let b = b as? NSObject, a == b { continue }
            if let a = a as? [String: Any], let b = b as? [String: Any], let n = now[key] as? [String: Any] {
                out[key] = merge(n, a, b)
            } else if key == "mutedMicSources", let a = a as? [String], let b = b as? [String], let n = now[key] as? [String] {
                // Each person mutes a mic of their own: the list keeps both.
                out[key] = n.filter { b.contains($0) || !a.contains($0) } + b.filter { !a.contains($0) && !n.contains($0) }
            } else {
                out[key] = b
            }
        }
        return out
    }
}
