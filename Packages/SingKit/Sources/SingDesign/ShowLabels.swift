import SingCore
import SwiftUI

/// Names of the show's games, shared by every Apple screen.
public extension ShowKind {
    var title: String {
        switch self {
        case .relay: say("Le Relais")
        case .battle: say("Battle")
        case .blind: say("Blind test")
        case .evening: say("Le Grand Show")
        }
    }

    var subtitle: String {
        switch self {
        case .relay: say("Une chanson passe de voix en voix, par surprise. Ne casse pas la chaîne.")
        case .battle: say("Tout le monde chante en même temps, chacun à son micro. Le classement bouge en direct.")
        case .blind: say("Reconnais la chanson avant les autres. Un téléphone suffit pour jouer.")
        case .evening: say("Toute la soirée en équipes : les jeux s'enchaînent, un seul tableau, une finale.")
        }
    }

    var symbol: String {
        switch self {
        case .relay: "arrow.triangle.swap"
        case .battle: "flag.2.crossed.fill"
        case .blind: "ear.fill"
        case .evening: "theatermasks.fill"
        }
    }

    var color: Color {
        switch self {
        case .relay: ShowLook.orange
        case .battle: ShowLook.gold
        case .blind: ShowLook.violet
        case .evening: ShowLook.green
        }
    }
}

public extension ShowSegmentKind {
    var title: String {
        switch self {
        case .battle: ShowKind.battle.title
        case .relay: ShowKind.relay.title
        case .blind: ShowKind.blind.title
        case .ensemble: say("La Suite !")
        case .solo: say("Solo")
        }
    }

    var symbol: String {
        switch self {
        case .battle: ShowKind.battle.symbol
        case .relay: ShowKind.relay.symbol
        case .blind: ShowKind.blind.symbol
        case .ensemble: "text.word.spacing"
        case .solo: "music.mic"
        }
    }

    var color: Color {
        switch self {
        case .battle: ShowKind.battle.color
        case .relay: ShowKind.relay.color
        case .blind: ShowKind.blind.color
        case .ensemble: ShowLook.lime
        case .solo: ShowLook.green
        }
    }

    /// One line that says how it is played.
    var rule: String {
        switch self {
        case .battle: say("Tous ensemble sur la même chanson : 10 000 points à prendre.")
        case .relay: say("Ton écran s'allume trois secondes avant ton tour.")
        case .blind: say("Réponds vite : les points fondent.")
        case .ensemble: say("Chantez la suite des paroles, chacun en secret.")
        case .solo: say("Un chanteur, son équipe derrière lui.")
        }
    }
}

public extension BlindKind {
    var title: String {
        switch self {
        case .layers: say("Couche par couche")
        case .riff: say("Le riff")
        case .intro: say("L'intro")
        case .helium: say("Voix de souris")
        case .missingWords: say("Mots manquants")
        }
    }

    var rule: String {
        switch self {
        case .layers: say("La batterie, puis la basse, puis tout le reste.")
        case .riff: say("Quelques secondes de musique, rien de plus.")
        case .intro: say("Avant que quelqu'un chante.")
        case .helium: say("La voix seule, perchée très haut.")
        case .missingWords: say("Trouve ce qui manque dans la phrase.")
        }
    }

    var symbol: String {
        switch self {
        case .layers: "square.3.layers.3d"
        case .riff: "guitars.fill"
        case .intro: "hourglass.tophalf.filled"
        case .helium: "balloon.fill"
        case .missingWords: "text.magnifyingglass"
        }
    }
}

public extension ShowTrophy {
    var title: String {
        switch kind {
        case "singer": say("Plus belle voix")
        case "chain": say("Plus longue chaîne")
        default: say("Oreille la plus rapide")
        }
    }

    var detail: String {
        switch kind {
        case "singer": say("\(value) % de justesse")
        case "chain": say("\(value) passages d'affilée")
        default: say("\((Double(value) / 1000).formatted(.number.precision(.fractionLength(1)))) secondes")
        }
    }

    var symbol: String {
        switch kind {
        case "singer": "music.mic"
        case "chain": "link"
        default: "bolt.fill"
        }
    }
}

public extension ShowState {
    /// What a right answer is worth now: screens count it down by themselves between two states.
    func blindValue(at now: Date, settings: ShowSettings) -> Int {
        guard let b = blind else { return 0 }
        guard b.layer == nil, phase == .question, !paused, let end = timerEndsAt else { return b.value }
        let left = max(0, end.timeIntervalSince(now))
        let k = max(0, min(1, 1 - left / settings.answerSeconds))
        return Int(((1000 - 800 * k) / 10).rounded()) * 10
    }

    /// Whose turn it is to answer, sing or listen, by player id.
    func isOnStage(_ id: String) -> Bool {
        relay?.current?.playerIDs.contains(id) == true || singers.contains(id) || blind?.buzzed == id
    }
}

/// The look of "Le Grand Show" on the Mac's screens: the same warm night as the quiz, with flat bright blocks.
public enum ShowLook {
    public static let gold = Color(hex: "#FFC145")
    public static let orange = Color(hex: "#FF8A3D")
    public static let green = Color(hex: "#7BE07B")
    public static let violet = Color(hex: "#B28DFF")
    public static let lime = Color(hex: "#C6F06B")
    public static let wrong = Color(hex: "#FF7A45")
    public static let ink = Color(hex: "#1B0F1C")
    public static let panel = Color.white.opacity(0.09)
    /// The four answers keep their colour and letter on every screen.
    public static let answers = [gold, green, violet, orange]
    public static let letters = ["A", "B", "C", "D"]
}
