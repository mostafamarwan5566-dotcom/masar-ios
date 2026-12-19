import SwiftUI

@main
struct MasarApp: App {
    @StateObject private var controller = BrowserController()

    var body: some Scene {
        WindowGroup {
            BrowserRootView()
                .environmentObject(controller)
                .environment(\.layoutDirection, .rightToLeft)
                .preferredColorScheme(nil)
        }
    }
}
