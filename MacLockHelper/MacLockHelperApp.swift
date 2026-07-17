import SwiftUI

@main
struct MacLockHelperApp: App {
    @StateObject private var server = HelperServer()

    var body: some Scene {
        WindowGroup {
            HelperContentView(server: server)
                .frame(minWidth: 420, minHeight: 360)
        }
    }
}
