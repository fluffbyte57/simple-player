import AVFoundation
import Combine
import MetricKit
import os
import UIKit

// Keeps the music going, and writes down why it stopped when it did. The last reason is in the Settings app, all of them
// are in "Why it stopped.txt" next to the music.
@MainActor
final class Steady: NSObject, MXMetricManagerSubscriber {
    static let shared = Steady()
    // Is the app in the background? Heavy work asks this from everywhere, because iOS closes apps that are too busy there.
    nonisolated private static let hidden = OSAllocatedUnfairLock(initialState: false)
    nonisolated static var away: Bool { hidden.withLock { $0 } }
    // Everything that isn't the music stops in the background, and goes on when the app is opened again
    static func rest(_ away: Bool) {
        guard away != Steady.away else { return }
        hidden.withLock { $0 = away }
        Ears.shared.rest(away); Timing.shared.rest(away)
        if let p = shared.player { p.away = away; if !away { Ears.shared.listen(p) } }
        if away { Indexing.shared.stop(); Deep.forget(); Space.shared?.forget(); Task { await Covers.shared.forget() }; Night.shared.ask() }
    }

    // Between two songs there's a moment without sound, and an app without sound may be put to sleep. This asks for a few
    // seconds of patience. Every request is given back, or iOS would close the app.
    private var holding = UIBackgroundTaskIdentifier.invalid
    private(set) var holds = 0                              // for the self test
    func hold(_ seconds: Double = 15) {
        guard holding == .invalid else { return }
        holding = UIApplication.shared.beginBackgroundTask(withName: "next song") { [weak self] in MainActor.assumeIsolated { self?.letGo() } }
        guard holding != .invalid else { return }
        holds += 1
        let mine = holding
        Task { try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9)); if holding == mine { letGo() } }
    }
    private func letGo() { guard holding != .invalid else { return }; let h = holding; holding = .invalid; UIApplication.shared.endBackgroundTask(h) }

    private weak var player: Player?
    private var watching = Set<AnyCancellable>(), beat: Timer?
    private var reason: (text: String, at: Date)?, stopped = Date.distantPast
    private var interrupted = false, resume = false
    private var lost: (id: String, name: String, at: Date)?
    private var tried = Date.distantPast
    private let file = Playlist.music.appendingPathComponent("Why it stopped.txt")
    private(set) var diary: [String] = []

    func watch(_ p: Player) {
        guard player == nil else { return }
        player = p
        p.stopping = { [weak self] why in self?.reason = (why, Date()) }
        let c = NotificationCenter.default, d = UserDefaults.standard
        if d.bool(forKey: "was playing") {
            let t = Date(timeIntervalSince1970: d.double(forKey: "last beat")), hid = d.bool(forKey: "was hidden")
            write("The app was closed while music was playing, at about \(t.formatted(date: .omitted, time: .shortened)), \(hid ? "in the background. iOS probably did that" : "with the app open").")
        }
        d.set(false, forKey: "was playing")
        func on(_ n: Notification.Name, _ object: Any? = nil, _ action: @escaping (Notification) -> Void) { c.publisher(for: n).receive(on: DispatchQueue.main).sink { action($0) }.store(in: &watching) }
        p.almostOver = { [weak self] in self?.hold() }
        on(UIApplication.didEnterBackgroundNotification) { _ in Steady.rest(true) }
        on(UIApplication.willEnterForegroundNotification) { _ in Steady.rest(false) }
        on(UIApplication.didBecomeActiveNotification) { _ in Steady.rest(false) }
        on(UIApplication.willTerminateNotification) { _ in d.set(false, forKey: "was playing") }
        on(AVAudioSession.interruptionNotification) { [weak self] n in self?.interruption(n.userInfo) }
        on(AVAudioSession.routeChangeNotification) { [weak self] n in
            guard let why = (n.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt).flatMap(AVAudioSession.RouteChangeReason.init) else { return }
            let before = (n.userInfo?[AVAudioSessionRouteChangePreviousRouteKey] as? AVAudioSessionRouteDescription)?.outputs.first, now = AVAudioSession.sharedInstance().currentRoute.outputs.first
            if why == .oldDeviceUnavailable { self?.gone(before?.uid ?? "", before?.portName ?? "Headphones") } else if why == .newDeviceAvailable { self?.back(now?.uid ?? "") }
        }
        on(AVAudioSession.mediaServicesWereResetNotification) { [weak self] _ in self?.reset() }
        on(AVPlayerItem.failedToPlayToEndTimeNotification) { [weak self] n in
            guard let p = self?.player, let i = n.object as? AVPlayerItem, i === p.av.currentItem else { return }
            self?.write("The song broke off: \((n.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error)?.localizedDescription ?? "no reason given"). Loaded it again.")
            p.again()
        }
        p.$playing.removeDuplicates().dropFirst().sink { [weak self] now in
            UserDefaults.standard.set(now, forKey: "was playing")
            if now { Night.shared.stop() }
            if now, UIApplication.shared.applicationState == .background { Steady.rest(true) }      // Siri can start the music without ever opening the app
            if !now { self?.stopped = Date(); Task { try? await Task.sleep(nanoseconds: 1_600_000_000); self?.look() } }
        }.store(in: &watching)
        let t = Timer(timeInterval: 20, repeats: true) { [weak self] _ in MainActor.assumeIsolated { if self?.player?.playing == true { d.set(Date().timeIntervalSince1970, forKey: "last beat"); d.set(Steady.away, forKey: "was hidden") } } }
        t.tolerance = 10; RunLoop.main.add(t, forMode: .common); beat = t
        MXMetricManager.shared.add(self)
    }

    // The music has stopped for a moment. Did anybody want that?
    private func look() {
        guard let p = player, !p.playing, let item = p.av.currentItem else { return }
        if let r = reason, abs(r.at.timeIntervalSince(stopped)) < 3 { if r.text != "you" { write(r.text) }; return }
        guard !interrupted, lost == nil || Date().timeIntervalSince(lost!.at) > 20 else { return }
        let t = p.av.currentTime().seconds
        write("Stopped by itself at \(Song.time(t)) of \(Song.time(p.length))\(item.error.map { ", \($0.localizedDescription)" } ?? "").")
        guard item.status == .readyToPlay, t.isFinite, t < p.length - 1, Date().timeIntervalSince(tried) > 20 else { return }
        tried = Date(); carryOn("Started it again.")
    }
    private func carryOn(_ what: String) {
        guard let p = player, p.current != nil else { return }
        try? AVAudioSession.sharedInstance().setActive(true); p.av.play()
        Task {
            // Right after a phone call the first try can be too early
            for _ in 0..<3 where !p.playing { try? await Task.sleep(nanoseconds: 900_000_000); if !p.playing, !interrupted { try? AVAudioSession.sharedInstance().setActive(true); p.av.play() } }
            write(p.playing ? what : "Couldn't start it again.")
        }
    }

    // A phone call, an alarm, another app
    func interruption(_ info: [AnyHashable: Any]?) {
        guard let p = player, let type = (info?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init) else { return }
        if type == .began { resume = p.playing || Date().timeIntervalSince(stopped) < 2; interrupted = true; if resume { write("Something else took over the sound, like a call or another app.") }; return }
        let fine = AVAudioSession.InterruptionOptions(rawValue: info?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0).contains(.shouldResume)
        interrupted = false
        if resume && fine { carryOn("Carried on after that.") } else if resume { write("It's over, but iOS says not to carry on.") }
        resume = false
    }

    // Headphones unplugged or out of reach: stop, instead of playing out loud. Back within a few seconds: carry on.
    func gone(_ id: String, _ name: String) {
        guard let p = player else { return }
        let was = p.playing || Date().timeIntervalSince(stopped) < 2
        p.halt("\(name) lost the connection.")
        lost = was ? (id, name, Date()) : nil
    }
    func back(_ id: String) {
        guard let l = lost, let p = player else { return }
        lost = nil
        guard l.id == id, Date().timeIntervalSince(l.at) < 20, !p.playing, !interrupted else { return }
        Task { try? await Task.sleep(nanoseconds: 700_000_000); if !p.playing { carryOn("\(l.name) came back, carried on.") } }
    }

    // iOS restarted its whole sound system. Everything has to be set up again.
    private func reset() {
        guard let p = player else { return }
        write("iOS restarted its sound system.")
        let was = p.playing || Date().timeIntervalSince(stopped) < 3
        p.soundSession(); p.again(play: was)
    }

    func write(_ what: String) {
        let on = AVAudioSession.sharedInstance().currentRoute.outputs.first?.portName
        let what = what + (on.map { " [\($0)]" } ?? "")           // which headphones or speaker
        let line = "\(Date().formatted(.dateTime.month(.abbreviated).day().hour().minute().second()))  \(what)"
        diary = Array((diary + [line]).suffix(200))
        UserDefaults.standard.set("\(Date().formatted(date: .omitted, time: .shortened)): \(what)", forKey: "why stopped")
        let old = (try? String(contentsOf: file, encoding: .utf8))?.split(separator: "\n").suffix(199).joined(separator: "\n") ?? ""
        try? ((old.isEmpty ? "" : old + "\n") + line + "\n").write(to: file, atomically: true, encoding: .utf8)
    }

    // Once a day iOS tells how often it closed the app, and why
    nonisolated func didReceive(_ payloads: [MXMetricPayload]) {
        for p in payloads {
            guard let b = p.applicationExitMetrics?.backgroundExitData else { continue }
            let all = [("too busy", b.cumulativeCPUResourceLimitExitCount), ("too much memory", b.cumulativeMemoryResourceLimitExitCount), ("memory needed elsewhere", b.cumulativeMemoryPressureExitCount), ("crashed", b.cumulativeAbnormalExitCount + b.cumulativeBadAccessExitCount + b.cumulativeIllegalInstructionExitCount), ("didn't answer", b.cumulativeAppWatchdogExitCount)].filter { $0.1 > 0 }
            if !all.isEmpty { Task { @MainActor in self.write("iOS says it closed the app in the background: " + all.map { "\($0.0) \($0.1)x" }.joined(separator: ", ") + ".") } }
        }
    }
}

// Runs work away from the screen and stops it when nobody waits for it any more. Task.detached alone goes on forever.
func aside<T>(_ priority: TaskPriority, _ work: @escaping @Sendable () async -> T) async -> T {
    let job = Task.detached(priority: priority, operation: work)
    return await withTaskCancellationHandler { await job.value } onCancel: { job.cancel() }
}
