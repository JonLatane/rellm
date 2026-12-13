import SwiftUI

@main
struct RellmApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                // Universal links (`https://<server>/post/...`) and the app's own `rellm-profile:` mentions.
                .onOpenURL { model.open($0) }
        }
    }
}
