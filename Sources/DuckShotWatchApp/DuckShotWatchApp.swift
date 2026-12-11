import SwiftUI

@main
struct DuckShotWatchApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var sender: WatchSessionSender
    @StateObject private var controller: MotionController

    init() {
        let sessionSender = WatchSessionSender()
        _sender = StateObject(wrappedValue: sessionSender)
        _controller = StateObject(wrappedValue: MotionController(sender: sessionSender))
    }

    var body: some Scene {
        WindowGroup {
            WatchContentView(controller: controller, sender: sender)
        }
        .onChange(of: scenePhase) { _, newPhase in
            switch newPhase {
            case .active:
                controller.handleLifecycleActive()
            case .inactive:
                // Always On / kararmış ekranda sensörü kesme; yalnızca sistem izin verdiği sürece devam et.
                break
            case .background:
                controller.handleLifecycleBackground()
            @unknown default:
                break
            }
        }
    }
}
