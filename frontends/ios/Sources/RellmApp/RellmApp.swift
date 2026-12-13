import SwiftUI

@main
struct RellmApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .environmentObject(PushCenter.shared)
                .task { PushCenter.shared.attach(model) }
                // A notification that launched the app waits for the splash to end before showing where it points.
                .onChange(of: model.phase) { _, phase in
                    if phase == .ready { PushCenter.shared.appBecameReady() }
                }
                // Universal links (`https://<server>/post/...`) and the app's own `rellm-profile:` mentions.
                .onOpenURL { model.open($0) }
        }
    }
}
