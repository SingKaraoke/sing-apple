#if os(macOS)
import Foundation
import SingCore

extension HostController {
    func handleShow(_ message: ClientMessage, from pad: PadIdentity) async throws {}
}
#endif
