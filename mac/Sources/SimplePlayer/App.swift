import SwiftUI

@main
struct SimplePlayerApp: App {
    @NSApplicationDelegateAdaptor(Delegate.self) private var delegate
    @StateObject private var player = Player()

    var body: some Scene {
        Window("Simple Player", id: "main") {
            ContentView().environmentObject(player).onAppear {
                delegate.attach(player)
                #if DEBUG
                SelfTest.runIfAsked(player)
                #endif
            }
        }
        .defaultSize(width: 1260, height: 760)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu("Playback") {
                Button("Play or Pause") { player.toggle() }
                Button("Next") { player.step(1) }.keyboardShortcut(.rightArrow)
                Button("Previous") { player.previous() }.keyboardShortcut(.leftArrow)
                Picker("Between songs", selection: $player.fade) { FadeChoices() }
                Divider()
                Button("Fancy Atmos") { player.setFancy(!player.fancy) }.keyboardShortcut("f", modifiers: [.command, .shift]).disabled(!player.canRoom && !player.fancy)
                Button("Rescan Music") { Task { await player.scan() } }.keyboardShortcut("r")
            }
        }
    }
}

final class Delegate: NSObject, NSApplicationDelegate {
    private weak var player: Player?
    private var keys: Any?

    func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool { true }
    @MainActor func applicationWillTerminate(_ n: Notification) { player?.feed?.stop() }

    @MainActor func attach(_ p: Player) {
        guard player == nil else { return }
        player = p
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            let key = e.keyCode, plain = e.modifierFlags.intersection([.command, .control, .option]).isEmpty
            let used = MainActor.assumeIsolated { () -> Bool in
                if key == 53 && p.fancy { p.setFancy(false); return true }                                                        // Esc
                if key == 49 && plain && p.current != nil && !(NSApp.keyWindow?.firstResponder is NSText) { p.toggle(); return true }       // Space
                return false
            }
            return used ? nil : e
        }
        NotificationCenter.default.addObserver(forName: NSWindow.didExitFullScreenNotification, object: nil, queue: .main) { _ in MainActor.assumeIsolated { p.fancy = false } }
    }
}
