import SingCore
import SwiftUI

struct ShowStage: View {
    var model: TVStageModel
    var time: () -> TimeInterval
    var scale: CGFloat
    var body: some View { Text("Le Grand Show") }
}
