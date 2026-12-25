import SingCore

/// French names for the quiz, shared by the Mac and the tablets.
public extension QuizFormat {
    var title: String {
        switch self {
        case .match: say("Le Match")
        case .parcours: say("Le Parcours")
        case .duel: say("Le Duel")
        case .ensemble: say("Tous ensemble")
        case .entrainement: say("Entraînement")
        }
    }

    var subtitle: String {
        switch self {
        case .match: say("Le tenant du titre contre un challenger : les thèmes, la chanson commune, puis la finale.")
        case .parcours: say("Seul ou en équipe : des niveaux de plus en plus durs, deux thèmes à chaque fois, puis quitte ou double.")
        case .duel: say("Deux joueurs sur la même chanson, chacun son tour, un mot de plus à chaque manche.")
        case .ensemble: say("Tout le monde répond en secret sur sa tablette, puis on révèle.")
        case .entrainement: say("Sans points, jokers illimités, la chanson de votre choix.")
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
        case .themes: say("Les thèmes")
        case .common: say("La chanson commune")
        case .finale: say("La finale")
        }
    }
}

public extension QuizJokerKind {
    var title: String {
        switch self {
        case .deuxMots: say("Deux mots")
        case .initiales: say("Initiales")
        case .reecoute: say("Réécoute")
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
        case .strict: say("Stricte")
        case .fair: say("Juste")
        case .lenient: say("Indulgente")
        }
    }
}

public extension AppMode {
    var title: String {
        switch self {
        case .karaoke: say("Karaoké")
        case .quiz: say("La Suite !")
        case .show: say("Le Grand Show")
        }
    }

    var symbol: String {
        switch self {
        case .karaoke: "music.mic"
        case .quiz: "text.word.spacing"
        case .show: "theatermasks.fill"
        }
    }
}

public extension QuizPhase {
    var title: String {
        switch self {
        case .intro: say("Générique")
        case .board: say("Choix du thème")
        case .songChoice: say("Choix de la chanson")
        case .roundIntro: say("La suite du match")
        case .songReveal: say("La chanson")
        case .playing: say("Ça chante")
        case .approach: say("Ça approche")
        case .stopped, .answering: say("À vous de chanter")
        case .locked: say("Réponse validée")
        case .suspense: say("Suspense")
        case .reveal: say("Révélation")
        case .outcome: say("Résultat")
        case .playOut: say("La suite")
        case .finaleOffer: say("Je m'arrête ou je continue ?")
        case .duelNext: say("Manche suivante")
        case .gameOver: say("Fin de partie")
        case .suspended: say("En pause")
        }
    }

    /// The player may answer: sing, type, use a joker.
    var answering: Bool { self == .stopped || self == .answering }
}
