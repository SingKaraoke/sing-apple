import Foundation
import Testing
@testable import SingCore

@Suite struct HostWordsTests {
    @Test func theMacSpeaksFrench() {
        func fr(_ s: String) -> String { HostWords.show(s, french: true) }
        #expect(fr("Pitch perfect") == "Justesse parfaite")
        #expect(fr("Great run. Only rhythm kept it from the top.") == "Belle performance. Seul point à travailler pour atteindre le sommet : le rythme.")
        #expect(fr("Rhythm Nation is now in the library and queued") == "Rhythm Nation est maintenant dans la bibliothèque et dans la file")
        #expect(fr("Pitch 92") == "Justesse 92")
        #expect(fr("Une phrase inconnue") == "Une phrase inconnue")
    }

    @Test func theQuizSpeaksEnglish() {
        func en(_ s: String) -> String { HostWords.translate(s, HostWords.quizTable, shortest: 0) }
        #expect(en("Léa passe devant !") == "Léa takes the lead!")
        #expect(en("Léa chante la suite") == "Léa sings what comes next")
        #expect(en("Tenant du titre : Hugo, 2 victoires · cagnotte 5000 pts") == "Title holder: Hugo, 2 wins · jackpot 5000 pts")
        #expect(HostWords.show("Peace ou Love", french: false) == "Peace ou Love")
        #expect(HostWords.show("Impossible de lire Aline", french: false) == "Could not play Aline")
    }

    /// Everything the scorer says has its French.
    @Test func everyScoreSentenceIsTranslated() {
        for name in ["Pitch", "Rhythm", "Stability", "Dynamics", "Coverage"] {
            let title = ScoreKeeper.title(for: [ScoreCategory(name: name, value: 90, note: "")])
            #expect(HostWords.host[title] != nil, "\(title)")
            #expect(HostWords.host[name.lowercased()] != nil)
        }
    }
}
