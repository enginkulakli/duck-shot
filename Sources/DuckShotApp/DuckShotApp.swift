import SwiftUI
import UIKit

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        // iPhone ekranını yatay (landscape) kullanım için kilitler.
        .landscape
    }
}

@main
struct DuckShotApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    init() {
        PerformanceProfiler.shared.start()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}
