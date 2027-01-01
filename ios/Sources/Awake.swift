import SwiftUI

// Keeps the screen on for as long as at least one thing wants it: lyrics, Fancy Atmos, the Replay story, indexing.
@MainActor
enum Awake {
    private(set) static var wanted: [String: Int] = [:]
    static func keep(_ why: String, _ on: Bool) {
        wanted[why] = max(0, (wanted[why] ?? 0) + (on ? 1 : -1))
        UIApplication.shared.isIdleTimerDisabled = wanted.values.contains { $0 > 0 }
    }
}

extension View {
    func staysOn(_ why: String) -> some View { onAppear { Awake.keep(why, true) }.onDisappear { Awake.keep(why, false) } }
}
