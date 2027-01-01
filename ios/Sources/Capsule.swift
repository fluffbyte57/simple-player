import SwiftUI

// A song and a note, put away until the last day of the year. Nobody can read it before that, and the cat keeps it safe.
@MainActor
final class TimeCapsule: ObservableObject {
    static let shared = TimeCapsule()
    struct Item: Codable, Identifiable, Equatable { var id = UUID(); var path: String, title: String, artist: String, note: String, sealed: Date, opens: Date; var opened: Date? }
    @Published private(set) var items: [Item] = []
    private let file: URL
    init(_ f: URL = Playlist.folder.appendingPathComponent("time-capsule.json")) { file = f; if let d = try? Data(contentsOf: f), let i = try? JSONDecoder().decode([Item].self, from: d) { items = i } }

    // The last day of this year, or of the next one in December
    nonisolated static func opening(_ now: Date = Date(), _ cal: Calendar = .current) -> Date {
        let c = cal.dateComponents([.year, .month], from: now), y = (c.year ?? 2026) + (c.month == 12 ? 1 : 0)
        return cal.date(from: DateComponents(year: y, month: 12, day: 31)) ?? now.addingTimeInterval(365 * 86400)
    }
    var closed: Item? { items.last { $0.opened == nil && $0.opens > Date() } }
    var ready: Item? { items.first { $0.opened == nil && $0.opens <= Date() } }
    var old: [Item] { items.filter { $0.opened != nil }.reversed() }

    @discardableResult func seal(_ s: Song, _ note: String, now: Date = Date()) -> Item {
        let hidden = Data(note.trimmingCharacters(in: .whitespacesAndNewlines).utf8).base64EncodedString()      // not to read it by accident in the file
        let i = Item(path: Playlist.short(s.id), title: s.title, artist: s.artist, note: hidden, sealed: now, opens: TimeCapsule.opening(now))
        items.append(i); save(); return i
    }
    func note(_ i: Item) -> String { Data(base64Encoded: i.note).flatMap { String(data: $0, encoding: .utf8) } ?? "" }
    func open(_ i: Item) { if let n = items.firstIndex(where: { $0.id == i.id }) { items[n].opened = Date(); save() } }
    func throwAway(_ i: Item) { items.removeAll { $0.id == i.id }; save() }
    private func save() { try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true); try? JSONEncoder().encode(items).write(to: file, options: .atomic) }
}

struct CapsulePage: View {
    @EnvironmentObject var player: Player
    @ObservedObject private var capsule = TimeCapsule.shared
    @State private var song: Song?
    @State private var note = ""
    @State private var picking = false
    @State private var sealing = false
    @State private var throwing = false
    @State private var reading: TimeCapsule.Item?
    static let most = 500

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                if let r = capsule.ready { waiting(r) } else if let c = capsule.closed { sealed(c) } else { new }
                if !capsule.old.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Opened").font(.title3.weight(.semibold))
                        ForEach(capsule.old) { i in Button { reading = i } label: { HStack { VStack(alignment: .leading, spacing: 1) { Text(i.title); Text("From \(i.sealed.formatted(date: .long, time: .omitted))").font(.subheadline).foregroundColor(.secondary) }; Spacer(); Image(systemName: "chevron.right").foregroundColor(.secondary) }.contentShape(Rectangle()) }.buttonStyle(.plain) }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(.top, 10)
                }
            }.frame(maxWidth: .infinity).padding(20)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color(0x17191D)).navigationTitle("Time capsule").navigationBarTitleDisplayMode(.inline)
        .onAppear { if song == nil { song = player.current } }
        .sheet(isPresented: $picking) { SongPicker { song = $0; picking = false } }
        .sheet(item: $reading) { CapsuleCard(item: $0) }
        .confirmationDialog("Throw the time capsule away?", isPresented: $throwing, titleVisibility: .visible) { Button("Throw away", role: .destructive) { if let c = capsule.closed { withAnimation { capsule.throwAway(c) } } } } message: { Text("You won't get to read it, and it can't be brought back.") }
    }

    private func cat(_ mood: Cat.Mood) -> some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { t in
            let s = t.date.timeIntervalSinceReferenceDate
            Canvas { c, _ in
                c.scaleBy(x: 2, y: 2); var k = c; k.translateBy(x: 9, y: -2); Cat.draw(k, mood, s, 0, asleep: false, party: NewYear.today)
                // It sits on the box
                c.fill(Path(roundedRect: CGRect(x: 4, y: 52, width: 72, height: 34), cornerRadius: 4), with: .color(Color(0xB98A5E))); c.fill(Path(roundedRect: CGRect(x: 1, y: 49, width: 78, height: 10), cornerRadius: 3), with: .color(Color(0xCFA174)))
                c.fill(Path(CGRect(x: 36, y: 49, width: 8, height: 37)), with: .color(Color(0xEDB24C)))
            }
        }.frame(width: 160, height: 176).accessibilityHidden(true)
    }

    private var new: some View {
        VStack(spacing: 18) {
            cat(.awake)
            Text("Put a song and a note away for later").font(.title2.weight(.bold)).multilineTextAlignment(.center)
            Text("The cat sits on it until \(TimeCapsule.opening().formatted(date: .long, time: .omitted)). No peeking.").foregroundColor(.secondary).multilineTextAlignment(.center)
            Button { picking = true } label: {
                HStack(spacing: 12) {
                    if let song { Thumb(song: song, size: 52); VStack(alignment: .leading, spacing: 1) { Text(song.title).font(.headline); Text(song.artist).font(.subheadline).foregroundColor(.secondary) }.lineLimit(1) } else { Image(systemName: "music.note").frame(width: 52, height: 52); Text("Choose a song").font(.headline) }
                    Spacer(); Text("Change").font(.subheadline.weight(.semibold)).foregroundColor(.accent)
                }.padding(12).background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 16)).contentShape(Rectangle())
            }.buttonStyle(.plain)
            TextField("Dear me, a year from now...", text: $note, axis: .vertical).lineLimit(5...12).padding(14).background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 16)).onChange(of: note) { n in if n.count > CapsulePage.most { note = String(n.prefix(CapsulePage.most)) } }
            Button { guard let song else { return }; UIImpactFeedbackGenerator(style: .heavy).impactOccurred(); withAnimation(.spring(response: 0.5, dampingFraction: 0.7)) { _ = capsule.seal(song, note); note = "" } } label: { Label("Seal it", systemImage: "lock.fill").font(.headline).foregroundColor(.black).frame(maxWidth: .infinity).frame(height: 52).contentShape(Capsule()) }.buttonStyle(.plain).glass(tint: .accent).disabled(song == nil).opacity(song == nil ? 0.5 : 1)
        }
    }
    private func sealed(_ c: TimeCapsule.Item) -> some View {
        let days = max(1, Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: Date()), to: c.opens).day ?? 1)
        return VStack(spacing: 12) {
            cat(.sleepy)
            Text(days == 1 ? "1 day to go" : "\(days) days to go").font(.system(size: 34, weight: .heavy, design: .rounded))
            Text("Sealed on \(c.sealed.formatted(date: .long, time: .omitted)).\nIt opens on \(c.opens.formatted(date: .long, time: .omitted)).").foregroundColor(.secondary).multilineTextAlignment(.center)
            Text("The cat isn't moving.").font(.subheadline).foregroundColor(.secondary).padding(.top, 4)
            Button("Throw it away", role: .destructive) { throwing = true }.font(.subheadline).padding(.top, 16)
        }
    }
    private func waiting(_ c: TimeCapsule.Item) -> some View {
        VStack(spacing: 14) {
            cat(.awake)
            Text("It's time.").font(.system(size: 34, weight: .heavy, design: .rounded))
            Button { capsule.open(c); reading = c } label: { Text("Open it").font(.headline).foregroundColor(.black).frame(maxWidth: .infinity).frame(height: 52).contentShape(Capsule()) }.buttonStyle(.plain).glass(tint: .accent)
        }
    }
}

// What was in it
struct CapsuleCard: View {
    let item: TimeCapsule.Item
    @EnvironmentObject var player: Player
    @Environment(\.dismiss) private var dismiss
    private var song: Song? { player.library[Playlist.music.path + "/" + item.path] ?? player.library.values.first { $0.title == item.title && $0.artist == item.artist } }
    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                TimelineView(.animation(minimumInterval: 1 / 30)) { t in let s = t.date.timeIntervalSinceReferenceDate; Canvas { c, _ in c.scaleBy(x: 1.7, y: 1.7); Cat.draw(c, .awake, s, 0.25 + 0.25 * sin(s * 5), asleep: false, party: true) }.frame(width: 104, height: 100) }.padding(.top, 34).accessibilityHidden(true)
                Text("The cat kept this for you").font(.title.weight(.bold)).multilineTextAlignment(.center)
                Text("From \(item.sealed.formatted(date: .long, time: .omitted))").foregroundColor(.secondary)
                if let song { Thumb(song: song, size: 180, corner: 16, large: true).shadow(color: .black.opacity(0.4), radius: 16, y: 8) }
                VStack(spacing: 2) { Text(item.title).font(.title3.weight(.semibold)); Text(item.artist).foregroundColor(.secondary) }.multilineTextAlignment(.center)
                let note = TimeCapsule.shared.note(item)
                if !note.isEmpty { Text(note).font(.body).frame(maxWidth: .infinity, alignment: .leading).padding(18).background(Color(0xF4EDE2), in: RoundedRectangle(cornerRadius: 16)).foregroundColor(Color(0x24201D)) }
                if let song { Button { player.play(.song(song)); dismiss() } label: { Label("Play it", systemImage: "play.fill").font(.headline).foregroundColor(.black).frame(maxWidth: .infinity).frame(height: 52).contentShape(Capsule()) }.buttonStyle(.plain).glass(tint: .accent) } else { Text("This song isn't on your iPhone any more.").font(.footnote).foregroundColor(.secondary) }
                Button("Close") { dismiss() }.padding(.bottom, 20)
            }.padding(.horizontal, 24)
        }.background(Color(0x17191D)).preferredColorScheme(.dark)
    }
}

struct SongPicker: View {
    let done: (Song) -> Void
    @EnvironmentObject var player: Player
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var all: [Song] = []
    var body: some View {
        let shown = search.split(separator: " ").reduce(all) { l, w in l.filter { s in [s.title, s.artist, s.album].contains { $0.localizedStandardContains(w) } } }
        NavigationStack {
            List(shown) { s in Button { done(s) } label: { HStack(spacing: 12) { Thumb(song: s, size: 42); VStack(alignment: .leading, spacing: 1) { Text(s.title).foregroundColor(.primary); Text(s.artist).font(.subheadline).foregroundColor(.secondary) }.lineLimit(1) } }.listRowBackground(Color.clear) }
                .listStyle(.plain).scrollContentBackground(.hidden).background(Color(0x17191D)).searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search")
                .navigationTitle("Choose a song").navigationBarTitleDisplayMode(.inline).toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }.onAppear { all = player.everySong }.preferredColorScheme(.dark)
    }
}
