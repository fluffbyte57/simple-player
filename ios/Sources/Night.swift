import BackgroundTasks
import UIKit

// Listening to the singer is heavy work, and iOS closes apps that do heavy work behind locked screens. But it has a
// place for it: while the iPhone lies on the charger and nobody uses it, it gives apps a few minutes. That's when the
// songs you listen to get their exact lyric times.
@MainActor
final class Night {
    static let shared = Night()
    nonisolated private static let name = "io.github.simple-player.night"
    private(set) var signed = false
    private var work: Task<Void, Never>?
    func stop() { work?.cancel() }                          // somebody pressed play

    // Has to happen while the app starts, otherwise iOS refuses
    func sign() {
        guard !signed, !CommandLine.arguments.contains("--selftest") else { return }
        signed = BGTaskScheduler.shared.register(forTaskWithIdentifier: Night.name, using: .main) { t in MainActor.assumeIsolated { if let t = t as? BGProcessingTask { Night.shared.run(t) } else { t.setTaskCompleted(success: false) } } }
    }

    func ask() {
        guard signed, Ears.wanted else { return }
        let r = BGProcessingTaskRequest(identifier: Night.name)
        r.requiresExternalPower = true; r.requiresNetworkConnectivity = false
        r.earliestBeginDate = Date().addingTimeInterval(20 * 60)
        try? BGTaskScheduler.shared.submit(r)
    }

    private func run(_ t: BGProcessingTask) {
        let p = Player.shared
        var done = false
        func finish(_ ok: Bool) { if !done { done = true; t.setTaskCompleted(success: ok) } }
        ask()                                               // and tomorrow again
        if p.playing { return finish(true) }                // never next to music
        if UIApplication.shared.applicationState == .background { Steady.rest(true) }
        let job = Task {
            await p.recall()
            let n = await Night.study(p)
            UserDefaults.standard.set("\(n) \(n == 1 ? "song" : "songs"), \(Date().formatted(date: .abbreviated, time: .shortened))", forKey: "night last")
            finish(!Task.isCancelled)
        }
        work = job
        t.expirationHandler = { job.cancel(); DispatchQueue.main.asyncAfter(deadline: .now() + 3) { MainActor.assumeIsolated { finish(false) } } }
    }

    // What you listen to comes first: the songs of the last weeks, most played on top, then everything else
    static func order(_ p: Player, _ listens: [Listen], now: Date = Date()) -> [Song] {
        var score: [String: Double] = [:]
        for l in listens where now.timeIntervalSince(l.start) < 60 * 86400 { score[l.path, default: 0] += l.seconds }
        return p.library.values.filter { !$0.unreadable && $0.duration <= 900 }.sorted { let a = score[Playlist.short($0.id)] ?? 0, b = score[Playlist.short($1.id)] ?? 0; return a != b ? a > b : $0.id < $1.id }
    }
    static func study(_ p: Player) async -> Int {
        var n = 0
        for s in order(p, History.shared.listens) {
            if Task.isCancelled || p.playing || Karaoke.blocked() != nil { break }
            if await Ears.shared.study(s, p) { n += 1 }
        }
        return n
    }
}
