import SingCore

/// French names for the quiz, shared by the Mac and the tablets.
public extension QuizFormat {
    var title: String {
        switch self {
        case .match: "Le Match"
        case .parcours: "Le Parcours"
        case .duel: "Le Duel"
        case .ensemble: "Tous ensemble"
        case .entrainement: "Entraînement"
        }
    }

    var subtitle: String {
        switch self {
        case .match: "Le tenant du titre contre un challenger : les thèmes, la chanson commune, puis la finale."
        case .parcours: "Seul ou en équipe : des niveaux de plus en plus durs, deux thèmes à chaque fois, puis quitte ou double."
        case .duel: "Deux joueurs sur la même chanson, chacun son tour, un mot de plus à chaque manche."
        case .ensemble: "Tout le monde répond en secret sur sa tablette, puis on révèle."
        case .entrainement: "Sans points, jokers illimités, la chanson de votre choix."
        }
    }

    var symbol: String {
        switch self {
        case .match: "trophy.fill"
        case .parcours: "stairs"
        case .duel: "person.2.fill"
        case .ensemble: "person.3.sequence.fill"
        case .entrainement: "figure.mind.and.body"
        }
    }
}

public extension QuizMatchStage {
    var title: String {
        switch self {
        case .themes: "Les thèmes"
        case .common: "La chanson commune"
        case .finale: "La finale"
        }
    }
}

public extension QuizJokerKind {
    var title: String {
        switch self {
        case .deuxMots: "Deux mots"
        case .initiales: "Initiales"
        case .reecoute: "Réécoute"
        }
    }

    var symbol: String {
        switch self {
        case .deuxMots: "text.badge.plus"
        case .initiales: "character.textbox"
        case .reecoute: "arrow.counterclockwise"
        }
    }
}

public extension QuizStrictness {
    var title: String {
        switch self {
        case .strict: "Stricte"
        case .fair: "Juste"
        case .lenient: "Indulgente"
        }
    }
}

public extension AppMode {
    var title: String {
        switch self {
        case .karaoke: "Karaoké"
        case .quiz: "La Suite !"
        }
    }

    var symbol: String {
        switch self {
        case .karaoke: "music.mic"
        case .quiz: "text.word.spacing"
        }
    }
}

public extension QuizPhase {
    var title: String {
        switch self {
        case .intro: "Générique"
        case .board: "Choix du thème"
        case .songChoice: "Choix de la chanson"
        case .roundIntro: "La suite du match"
        case .songReveal: "La chanson"
        case .playing: "Ça chante"
        case .approach: "Ça approche"
        case .stopped, .answering: "À vous de chanter"
        case .locked: "Réponse validée"
        case .suspense: "Suspense"
        case .reveal: "Révélation"
        case .outcome: "Résultat"
        case .playOut: "La suite"
        case .finaleOffer: "Je m'arrête ou je continue ?"
        case .duelNext: "Manche suivante"
        case .gameOver: "Fin de partie"
        case .suspended: "En pause"
        }
    }

    /// The player may answer: sing, type, use a joker.
    var answering: Bool { self == .stopped || self == .answering }
}
