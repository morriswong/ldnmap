import MapKit
import SwiftUI

/// The page's answer with Apple's street-level photo (Look Around) on top, so both show without scrolling. A tap on the
/// photo opens street view with the map under it (StreetLook). Where there's no photo, it's only the answer.
struct StreetPhotoCard<Answer: View>: View {
    let look: StreetLook
    let coordinate: CLLocationCoordinate2D?
    let title: String
    /// As tall as leaves the page's buttons clear of the bottom of a half-height sheet.
    var height = 120.0
    /// Given true when the photo is right above it.
    @ViewBuilder let answer: (_ isUnderPhoto: Bool) -> Answer
    @State private var photo = StreetPhoto()
    @State private var width = 0.0
    @State private var tries = 0

    private struct Request: Equatable { let key: String?; let size: CGSize; let tries: Int }

    var body: some View {
        let state = photo.state(for: coordinate)
        VStack(alignment: .leading, spacing: 0) {
            switch state {
            case .loading: Color(.secondarySystemBackground).frame(height: height).overlay { ProgressView() }.clipShape(top)
            case .found(let found): picture(found)
            case .none, .missing, .failed: EmptyView()
            }
            answer(state == .loading || state.isFound)
            if state == .failed {
                Button { tries += 1 } label: {
                    Text("Street view didn't load. \(Text("Try again").foregroundStyle(Color.action))").font(.footnote).foregroundStyle(.secondary).tapTarget()
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: Double.self) { $0.size.width } action: { width = $0 }
        // A new place cancels the old request, so a late photo can't show for the wrong street.
        .task(id: Request(key: coordinate.map(StreetPhoto.key), size: CGSize(width: width, height: height), tries: tries)) {
            guard let coordinate, width > 0 else { return }
            await photo.load(at: coordinate, size: CGSize(width: width, height: height))
        }
    }

    private var top: UnevenRoundedRectangle { .rect(topLeadingRadius: Space.radius, topTrailingRadius: Space.radius, style: .continuous) }

    private func picture(_ found: StreetPhoto.Found) -> some View {
        Button { if let coordinate { look.open(at: coordinate) } } label: {
            Color.clear.frame(height: height)
                .overlay { Image(uiImage: found.image).resizable().scaledToFill() }
                .overlay(alignment: .bottomTrailing) {
                    Label("Look around", systemImage: "binoculars.fill")
                        .font(.footnote.bold()).foregroundStyle(.white).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(.black.opacity(0.65), in: .capsule).padding(8)
                }
                .clipShape(top).contentShape(top)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Street view of \(title)").accessibilityHint("Opens with the map under it")
    }
}

/// The photo for one place at a time: an answer for a place that's no longer asked about is dropped.
@MainActor @Observable final class StreetPhoto {
    struct Found { let scene: MKLookAroundScene; let image: UIImage }
    enum State: Equatable {
        case none, loading, found(Found), missing, failed
        var isFound: Bool { if case .found = self { true } else { false } }
        static func == (a: State, b: State) -> Bool {
            switch (a, b) {
            case (.none, .none), (.loading, .loading), (.missing, .missing), (.failed, .failed): true
            case let (.found(a), .found(b)): a.image === b.image
            default: false
            }
        }
    }
    /// Under 100, Apple leaves its Maps mark off the photo.
    static func height(above answer: ShortAnswer, isPlace: Bool = false) -> Double { (answer.isLong ? 112 : 132) - (isPlace ? 14 : 0) }
    static func key(_ c: CLLocationCoordinate2D) -> String { "\(c.latitude),\(c.longitude)" }

    private var asked: String?
    private var answer = State.loading

    /// Nothing for no place; loading for a place not asked about yet, never the last one's photo.
    func state(for c: CLLocationCoordinate2D?) -> State {
        guard let c else { return .none }
        return asked == Self.key(c) ? answer : .loading
    }

    func load(at c: CLLocationCoordinate2D, size: CGSize, from fetch: (CLLocationCoordinate2D, CGSize) async throws -> Found? = StreetPhoto.apple) async {
        asked = Self.key(c)
        answer = .loading
        do {
            let found = try await fetch(c, size)
            if !Task.isCancelled { answer = found.map(State.found) ?? .missing }
        } catch {
            if !Task.isCancelled { answer = .failed }
        }
    }

    static func apple(_ c: CLLocationCoordinate2D, _ size: CGSize) async throws -> Found? {
        guard let scene = try await MKLookAroundSceneRequest(coordinate: c).scene else { return nil }
        let options = MKLookAroundSnapshotter.Options()
        options.size = size
        return Found(scene: scene, image: try await MKLookAroundSnapshotter(scene: scene, options: options).snapshot.image)
    }
}
