import SwiftUI

@main
struct DuckShotWatchApp: App {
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
    }
}
