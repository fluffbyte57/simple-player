import CoreLocation
import MapKit
import SwiftUI

// Where music is listened to. Off until somebody switches it on. One reading per song, rounded to about 100 meters, kept in
// the listening history on this iPhone.
@MainActor
final class Places: NSObject, ObservableObject, CLLocationManagerDelegate {
    static let shared = Places()
    @Published var on = UserDefaults.standard.bool(forKey: "places") { didSet { guard on != oldValue else { return }; UserDefaults.standard.set(on, forKey: "places"); if on { ask() } else { manager.stopUpdatingLocation() } } }
    @Published private(set) var allowed = CLAuthorizationStatus.notDetermined
    @Published private(set) var names: [String: String] = [:]        // towns for spots, so they're only looked up once
    private let manager = CLLocationManager()
    private var waiting: ((CLLocation) -> Void)?, asked = Date.distantPast, asking = false, naming = false
    private let file = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("towns.json")

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        manager.pausesLocationUpdatesAutomatically = false
        allowed = manager.authorizationStatus
        if let d = try? Data(contentsOf: file), let n = try? JSONDecoder().decode([String: String].self, from: d) { names = n }
    }

    var works: Bool { on && (allowed == .authorizedAlways || allowed == .authorizedWhenInUse) }
    var refused: Bool { on && (allowed == .denied || allowed == .restricted) }

    // iOS asks twice: first while the app is open, then for a locked iPhone in a pocket
    private func ask() {
        if allowed == .notDetermined { asking = true; manager.requestWhenInUseAuthorization() } else if allowed == .authorizedWhenInUse { manager.requestAlwaysAuthorization() }
    }

    // One reading. Gives up quietly when iOS doesn't know.
    func here(_ done: @escaping (Double, Double) -> Void) {
        guard works else { return }
        if let l = manager.location, -l.timestamp.timeIntervalSinceNow < 180, l.horizontalAccuracy < 500 { done(Places.round(l.coordinate.latitude), Places.round(l.coordinate.longitude)); return }
        waiting = { done(Places.round($0.coordinate.latitude), Places.round($0.coordinate.longitude)) }
        manager.allowsBackgroundLocationUpdates = allowed == .authorizedAlways
        asked = Date()
        manager.startUpdatingLocation()
        let mine = asked
        Task { try? await Task.sleep(nanoseconds: 25_000_000_000); if self.asked == mine { self.stop() } }
    }
    private func stop() { waiting = nil; manager.stopUpdatingLocation(); manager.allowsBackgroundLocationUpdates = false }
    nonisolated static func round(_ x: Double) -> Double { (x * 1000).rounded() / 1000 }

    nonisolated func locationManager(_ m: CLLocationManager, didUpdateLocations all: [CLLocation]) {
        guard let l = all.last, l.horizontalAccuracy >= 0, l.horizontalAccuracy < 1000, -l.timestamp.timeIntervalSinceNow < 60 else { return }
        Task { @MainActor in let w = self.waiting; self.stop(); w?(l) }
    }
    nonisolated func locationManager(_ m: CLLocationManager, didFailWithError error: Error) {}
    nonisolated func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        let now = m.authorizationStatus
        Task { @MainActor in
            self.allowed = now
            if self.asking, now == .authorizedWhenInUse { self.asking = false; self.manager.requestAlwaysAuthorization() }
        }
    }

    // MARK: Names of towns

    nonisolated static func area(_ lat: Double, _ lon: Double) -> String { String(format: "%.2f,%.2f", lat, lon) }
    func name(_ s: Spot) -> String? { names[Places.area(s.lat, s.lon)] }
    // Asks Apple's maps, one after the other, because it only answers a few per minute
    func learn(_ spots: [Spot]) {
        guard !naming else { return }
        let new = spots.filter { name($0) == nil }.prefix(12)
        guard !new.isEmpty else { return }
        naming = true
        Task {
            for s in new where name(s) == nil {
                guard let p = try? await CLGeocoder().reverseGeocodeLocation(CLLocation(latitude: s.lat, longitude: s.lon)).first else { break }
                if let n = p.locality ?? p.subAdministrativeArea ?? p.administrativeArea ?? p.country { names[Places.area(s.lat, s.lon)] = n }
                try? await Task.sleep(nanoseconds: 700_000_000)
            }
            try? JSONEncoder().encode(names).write(to: file, options: .atomic)
            naming = false
        }
    }
    func forgetNames() { names = [:]; try? FileManager.default.removeItem(at: file) }
}

// A place where music was heard, about 300 meters across.
struct Spot: Identifiable, Hashable {
    var lat: Double, lon: Double
    var seconds = 0.0, plays = 0
    var top = "", topArtist = "", path = ""          // the song heard most there
    var id: String { "\(lat),\(lon)" }
    var place: CLLocationCoordinate2D { .init(latitude: lat, longitude: lon) }

    // Puts listens that are close together into one spot, the longest first
    static func all(_ listens: [Listen], apart: Double = 0.003) -> [Spot] {
        var cells: [String: (lat: Double, lon: Double, s: Double, n: Int, songs: [String: (Double, Listen)])] = [:]
        for l in listens {
            guard let a = l.lat, let o = l.lon else { continue }
            let wide = apart / max(0.2, cos(a * .pi / 180)), k = "\(Int((a / apart).rounded())),\(Int((o / wide).rounded()))"
            var c = cells[k] ?? (0, 0, 0, 0, [:])
            c.lat += a * l.seconds; c.lon += o * l.seconds; c.s += l.seconds; if l.counts { c.n += 1 }
            let old = c.songs[l.path]?.0 ?? 0; c.songs[l.path] = (old + l.seconds, l)
            cells[k] = c
        }
        return cells.values.filter { $0.s > 0 }.map { c in
            let best = c.songs.max { ($0.value.0, $1.key) < ($1.value.0, $0.key) }?.value.1
            return Spot(lat: c.lat / c.s, lon: c.lon / c.s, seconds: c.s, plays: c.n, top: best?.title ?? "", topArtist: best?.artist ?? "", path: best?.path ?? "")
        }.sorted { $0.seconds != $1.seconds ? $0.seconds > $1.seconds : $0.id < $1.id }
    }

    // The part of the map that shows them all, with some room around it
    static func region(_ spots: [Spot]) -> MKCoordinateRegion {
        guard let f = spots.first else { return MKCoordinateRegion(center: .init(latitude: 20, longitude: 0), span: .init(latitudeDelta: 120, longitudeDelta: 180)) }
        let lat = spots.map(\.lat), lon = spots.map(\.lon), a = lat.min() ?? f.lat, b = lat.max() ?? f.lat, c = lon.min() ?? f.lon, d = lon.max() ?? f.lon
        return MKCoordinateRegion(center: .init(latitude: (a + b) / 2, longitude: (c + d) / 2), span: .init(latitudeDelta: min(150, max(0.02, (b - a) * 1.5)), longitudeDelta: min(300, max(0.02, (d - c) * 1.5))))
    }
}

// A dark map with glowing dots: the longer you listened there, the bigger the dot.
struct SpotMap: View, Equatable {
    nonisolated static func == (a: SpotMap, b: SpotMap) -> Bool { a.spots == b.spots && a.shown == b.shown }
    let spots: [Spot]
    private let shown: Spot?                         // what was picked when this was made
    var color: Color = .accent
    @Binding var picked: Spot?
    @State private var region: MKCoordinateRegion

    init(_ s: [Spot], color: Color = .accent, picked: Binding<Spot?> = .constant(nil)) { spots = Array(s.prefix(150)); self.color = color; _picked = picked; shown = picked.wrappedValue; _region = State(initialValue: Spot.region(Array(s.prefix(150)))) }

    var body: some View {
        let most = max(1, spots.first?.seconds ?? 1)
        Map(coordinateRegion: $region, annotationItems: spots.reversed()) { s in
            MapAnnotation(coordinate: s.place) {
                let size = 12 + 30 * (s.seconds / most).squareRoot(), on = picked == s
                ZStack {
                    Circle().fill(color.opacity(0.28)).frame(width: size * 1.7, height: size * 1.7).blur(radius: 5)
                    Circle().fill(color.opacity(0.85)).frame(width: size, height: size).overlay(Circle().stroke(.white, lineWidth: on ? 3 : 1.2))
                }.frame(width: 60, height: 60).contentShape(Circle()).onTapGesture { withAnimation { picked = on ? nil : s } }
                    .accessibilityElement().accessibilityLabel("\(Places.shared.name(s) ?? "A place"): \(Stats.time(s.seconds))").accessibilityAddTraits(.isButton)
            }
        }.environment(\.colorScheme, .dark)
    }
}

// Everything about places on one page: the map, the towns, the switch.
struct PlacesPage: View {
    @ObservedObject private var places = Places.shared
    @ObservedObject private var history = History.shared
    @State private var picked: Spot?
    @State private var spots: [Spot] = []            // worked out once, not every time the screen is drawn
    @State private var forgetting = false
    var song: Song?                                  // only this one
    var listens: [Listen]?                           // for the self test

    private func find() -> [Spot] {
        let all = listens ?? history.all
        guard let song else { return Spot.all(all) }
        let path = Playlist.short(song.id)
        return Spot.all(all.filter { $0.path == path || ($0.title == song.title && $0.artist == song.artist) })
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if !spots.isEmpty {
                    SpotMap(spots, picked: $picked).equatable().id(spots.count).frame(height: 380).clipShape(RoundedRectangle(cornerRadius: 22))
                    if let p = picked ?? spots.first { card(p, picked == nil) }
                    if spots.count > 1 {
                        Text("Where you listen most").font(.title3.weight(.semibold)).padding(.top, 4)
                        ForEach(Array(towns(spots).prefix(8).enumerated()), id: \.offset) { i, t in
                            HStack(spacing: 12) { Text("\(i + 1)").font(.headline.monospacedDigit()).foregroundColor(.secondary).frame(width: 22); Text(t.0).lineLimit(1); Spacer(); Text(Stats.time(t.1)).font(.subheadline).foregroundColor(.secondary) }.padding(.vertical, 3)
                        }
                    }
                } else {
                    VStack(spacing: 10) {
                        Image(systemName: "map").font(.system(size: 44)).foregroundColor(.accent)
                        Text(!places.on ? "See where your songs were playing" : song == nil ? "No places yet" : "No places for this song yet").font(.title3.weight(.semibold))
                        Text(!places.on ? "Switch this on, and your year ends with a map of dots: the longer you listened somewhere, the bigger the dot." : "Listen to something for half a minute and the first dot shows up.").multilineTextAlignment(.center).foregroundColor(.secondary)
                    }.frame(maxWidth: .infinity).padding(.vertical, 34)
                }
                Toggle("Remember where I listen", isOn: $places.on).tint(.accent).font(.headline)
                if places.refused { note("Location is turned off for Simple Player. Turn it on in the Settings app under Privacy & Security > Location Services.", settings: true) }
                else if places.on && places.allowed == .authorizedWhenInUse { note("Right now this only works while the app is open. For music with the screen locked, set Location to \"Always\" in Settings.", settings: true) }
                Text("It's one reading per song, rounded to about 100 meters, and it stays on this iPhone in your listening history. The map and the names of towns come from Apple Maps, so those need internet.").font(.footnote).foregroundColor(.secondary)
                if history.listens.contains(where: { $0.lat != nil }) { Button("Forget all places", role: .destructive) { forgetting = true }.font(.subheadline) }
            }.padding(20)
        }
        .background(Color(0x17191D)).navigationTitle(song?.title ?? "Places").navigationBarTitleDisplayMode(song == nil ? .automatic : .inline)
        .onAppear { spots = find(); places.learn(spots) }.onChange(of: history.listens.count) { _ in spots = find(); places.learn(spots) }
        .confirmationDialog("Forget all places?", isPresented: $forgetting, titleVisibility: .visible) { Button("Forget places", role: .destructive) { picked = nil; history.forgetPlaces(); spots = find() } } message: { Text("What you listened to stays. Only where is removed, and that can't be undone.") }
    }

    private func towns(_ spots: [Spot]) -> [(String, Double)] {
        var t: [String: Double] = [:]
        for s in spots { t[places.name(s) ?? "Somewhere else", default: 0] += s.seconds }
        return t.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.map { ($0.key, $0.value) }
    }
    private func card(_ s: Spot, _ most: Bool) -> some View {
        HStack(spacing: 12) {
            if song == nil { Thumb(song: Player.shared.library[Playlist.music.path + "/" + s.path] ?? Song(url: Playlist.music.appendingPathComponent(s.path)), size: 52) } else { Image(systemName: "mappin.circle.fill").font(.system(size: 34)).foregroundColor(.accent) }
            VStack(alignment: .leading, spacing: 2) {
                Text((most ? "Most of all in " : "") + (places.name(s) ?? (most ? "one spot" : "This spot"))).font(.headline)
                Text(song == nil ? "\(Stats.time(s.seconds)), mostly \(s.top)" : "\(Stats.time(s.seconds)), \(s.plays) \(s.plays == 1 ? "play" : "plays")").font(.subheadline).foregroundColor(.secondary)
            }.lineLimit(1)
            Spacer(minLength: 0)
        }.padding(14).background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 16))
    }
    private func note(_ text: String, settings: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) { Text(text).font(.subheadline); Button("Open Settings") { if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) } }.font(.subheadline.weight(.semibold)) }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading).background(Color.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 14))
    }
}

extension Spot {
    // For Replay: about a kilometer wide
    static func wide(_ listens: [Listen], _ range: DateInterval) -> [Spot] { all(listens.filter { range.contains($0.start) }, apart: 0.012) }
}

// The map as a picture, because a real map can't be turned into one for sharing.
struct MapArt {
    static let size = CGSize(width: 334, height: 340)
    let picture: UIImage?
    let dots: [(at: UnitPoint, weight: Double)]

    // Never closer than about 40 kilometers across
    static func region(_ spots: [Spot]) -> MKCoordinateRegion {
        var r = Spot.region(spots)
        r.span = .init(latitudeDelta: max(0.36, r.span.latitudeDelta), longitudeDelta: max(0.36, r.span.longitudeDelta))
        return r
    }
    @MainActor static func make(_ spots: [Spot]) async -> MapArt {
        let few = Array(spots.prefix(80)), r = region(few), o = MKMapSnapshotter.Options(), most = max(1, few.first?.seconds ?? 1)
        o.region = r; o.size = size; o.scale = 3; o.pointOfInterestFilter = .excludingAll; o.traitCollection = UITraitCollection(userInterfaceStyle: .dark)
        let shooter = MKMapSnapshotter(options: o)
        // Without internet there's no map; the dots are still nice
        let shot = await withTaskGroup(of: MKMapSnapshotter.Snapshot?.self) { g -> MKMapSnapshotter.Snapshot? in
            g.addTask { try? await shooter.start() }
            g.addTask { try? await Task.sleep(nanoseconds: 6_000_000_000); return nil }
            let first = await g.next() ?? nil; if first == nil { shooter.cancel() }; g.cancelAll(); return first
        }
        return MapArt(picture: shot?.image, dots: few.map { s in
            let p = shot?.point(for: s.place) ?? CGPoint(x: size.width * (0.5 + (s.lon - r.center.longitude) / r.span.longitudeDelta), y: size.height * (0.5 - (s.lat - r.center.latitude) / r.span.latitudeDelta))
            return (UnitPoint(x: p.x / size.width, y: p.y / size.height), s.seconds / most)
        })
    }
}

struct MapPicture: View {
    let map: MapArt?, spots: [Spot], moving: Bool
    @State private var shown = false
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .topLeading) {
                Color.black.opacity(0.35)
                if let i = map?.picture { Image(uiImage: i).resizable().frame(width: g.size.width, height: g.size.height) }
                ForEach(Array((map?.dots ?? []).enumerated().reversed()), id: \.offset) { i, d in
                    let size = g.size.width / 334 * (9 + 26 * d.weight.squareRoot())
                    ZStack {
                        Circle().fill(Color.accent.opacity(0.35)).frame(width: size * 1.8, height: size * 1.8)
                        Circle().fill(Color.accent).frame(width: size, height: size).overlay(Circle().stroke(.white, lineWidth: 1.5))
                    }.scaleEffect(moving && !shown ? 0.01 : 1).animation(moving ? .spring(response: 0.5, dampingFraction: 0.55).delay(0.4 + Double(min(i, 25)) * 0.07) : nil, value: shown)
                        .position(x: g.size.width * d.at.x, y: g.size.height * d.at.y)
                }
            }
        }.aspectRatio(MapArt.size.width / MapArt.size.height, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 20)).overlay(RoundedRectangle(cornerRadius: 20).stroke(.white.opacity(0.18), lineWidth: 1))
            .onAppear { shown = true }.accessibilityElement(children: .ignore).accessibilityLabel("Map with \(spots.count) places")
    }
}
