import Combine
import SwiftUI

// Makes the lock screen's moving covers for all songs ahead of time, so they're there at once. That needs the graphics
// chip, which iOS only lends to the app that's open. So: on the charger, with the app open. After the covers it listens
// to the songs whose lyrics weren't fine-tuned yet.
@MainActor
final class Indexing: ObservableObject {
    static let shared = Indexing()
    @Published private(set) var running = false
    @Published private(set) var done = 0
    @Published private(set) var total = 0
    @Published private(set) var lyrics = false              // the second part
    private weak var player: Player?
    private var work: Task<Void, Never>?, watching = Set<AnyCancellable>(), failed = Set<String>()

    func watch(_ p: Player) {
        guard player == nil, !CommandLine.arguments.contains("--selftest") else { return }
        player = p; UIDevice.current.isBatteryMonitoringEnabled = true
        NotificationCenter.default.publisher(for: UIDevice.batteryStateDidChangeNotification).receive(on: DispatchQueue.main).sink { [weak self] _ in if let self, let p = self.player { self.look(p) } }.store(in: &watching)
        look(p)
    }
    private static var charging: Bool { [.charging, .full].contains(UIDevice.current.batteryState) }
    private static var fine: Bool { UIApplication.shared.applicationState != .background && !ProcessInfo.processInfo.isLowPowerModeEnabled && ProcessInfo.processInfo.thermalState.rawValue < ProcessInfo.ThermalState.serious.rawValue }

    func look(_ p: Player) {
        guard player != nil else { return }
        if Indexing.charging && Indexing.fine { start(p, Night.order(p, History.shared.listens)) } else { stop() }
    }
    func stop() { work?.cancel() }

    func start(_ p: Player, _ songs: [Song]) {
        guard work == nil else { return }
        let real = player != nil
        work = Task {
            defer { work = nil; if running { withAnimation { running = false }; Awake.keep("indexing", false) }; lyrics = false }
            let new = await Task.detached(priority: .utility) { songs.filter { !LockArt.ready($0) } }.value.filter { !failed.contains($0.id) }
            guard !Task.isCancelled else { return }
            if new.isEmpty { await tune(p, songs, real); return }
            lyrics = false; done = 0; total = new.count; withAnimation { running = true }
            Awake.keep("indexing", true)                                 // the screen stays on until it's finished
            for s in new {
                while p.roomShown, !Task.isCancelled { try? await Task.sleep(nanoseconds: 1_000_000_000) }       // the 3D room gets all the power
                if Task.isCancelled || !Indexing.fine || (real && !Indexing.charging) { return }
                _ = await Covers.shared.small(s)
                if await LockArt.video(s) == nil, !LockArt.ready(s) { if Indexing.fine { failed.insert(s.id) } else { return } }
                done += 1
                try? await Task.sleep(nanoseconds: 60_000_000)           // the screen stays smooth
            }
            await Task.detached(priority: .utility) { LockArt.tidy() }.value
            await tune(p, songs, real)
        }
    }

    // MARK: Lyrics

    private var step: Task<Bool, Never>?
    // The song that's playing needs the chip: it comes first, and this song is done again afterwards
    func giveWay() { step?.cancel() }

    private func tune(_ p: Player, _ songs: [Song], _ real: Bool) async {
        guard Ears.wanted, Karaoke.blocked() == nil else { return }
        let new = await Ears.shared.missing(songs).filter { !failed.contains("words " + $0.id) }
        guard !new.isEmpty, !Task.isCancelled else { return }
        lyrics = true; done = 0; total = new.count
        if !running { withAnimation { running = true }; Awake.keep("indexing", true) }
        Ears.quick.withLock { $0 = true }; defer { Ears.quick.withLock { $0 = false } }
        for s in new {
            while !Ears.shared.knows(s) {
                // Not next to karaoke, a 3D room or a song that's being listened to right now
                while p.roomShown || Karaoke.shared.on || Ears.shared.jobs > 0, !Task.isCancelled { try? await Task.sleep(nanoseconds: 1_000_000_000) }
                if Task.isCancelled || !Indexing.fine || Karaoke.blocked() != nil || (real && !Indexing.charging) { return }
                let t = Task(priority: .utility) { await Ears.shared.study(s, p) }; step = t
                let ok = await withTaskCancellationHandler { await t.value } onCancel: { t.cancel() }
                step = nil
                if !ok, !t.isCancelled { failed.insert("words " + s.id); break }
            }
            done += 1
        }
    }
}

struct IndexingNote: View {
    @ObservedObject private var i = Indexing.shared
    var body: some View {
        if i.running {
            VStack(alignment: .leading, spacing: 7) {
                HStack(alignment: .firstTextBaseline) {
                    Text(i.lyrics ? "Fine-tuning lyrics" : "Indexing thumbnails and optimizing for better performance").font(.footnote.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 10)
                    Text("\(i.done) of \(i.total)").font(.footnote).monospacedDigit().foregroundColor(.secondary)
                }
                ProgressView(value: Double(i.done), total: Double(max(1, i.total))).tint(.accent)
            }
            .padding(.horizontal, 16).padding(.vertical, 11).background(Color(0x17191D).opacity(0.72), in: RoundedRectangle(cornerRadius: 20, style: .continuous)).glass(RoundedRectangle(cornerRadius: 20, style: .continuous)).padding(.horizontal, 12).padding(.bottom, 8)
            .transition(.move(edge: .bottom).combined(with: .opacity)).accessibilityElement(children: .combine)
        }
    }
}
