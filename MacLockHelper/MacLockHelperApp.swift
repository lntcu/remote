import SwiftUI

@main
struct MacLockHelperApp: App {
    @StateObject private var server = HelperServer()

    var body: some Scene {
        WindowGroup {
            HelperContentView(server: server)
                .frame(minWidth: 460, minHeight: 480)
        }
    }
}
