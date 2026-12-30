import MapKit
import SwiftUI

/// Runs its argument once the full-screen street view has closed; on the page itself, at once.
typealias Leave = (@escaping () -> Void) -> Void

/// The page's answer with Apple's street-level photo (Look Around) on top, so both show without scrolling. A tap on the
/// photo opens it full-screen with the same answer and buttons under it. Where there's no photo, it's only the answer.
struct StreetPhotoCard<Answer: View, Actions: View>: View {
    let coordinate: CLLocationCoordinate2D?
    /// The street or place, named over the full-screen photo too.
    let title: String
    /// Under the full-screen photo, as photos can be years old.
    let note: String
    /// As tall as leaves the page's buttons clear of the bottom of a half-height sheet.
    var height = 120.0
    /// Given true when the photo is right above it.
    @ViewBuilder let answer: (_ isUnderPhoto: Bool) -> Answer
    @ViewBuilder let actions: (@escaping Leave) -> Actions
    @State private var photo = StreetPhoto()
    @State private var viewer = StreetViewer()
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
        Button { viewer.open(found.scene) } label: {
            Color.clear.frame(height: height)
                .overlay { Image(uiImage: found.image).resizable().scaledToFill() }
                .overlay(alignment: .bottomTrailing) {
                    Label("Look around", systemImage: "binoculars.fill")
                        .font(.footnote.bold()).foregroundStyle(.white).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(.black.opacity(0.65), in: .capsule).padding(8)
                }
                .background(StreetViewerSource(viewer: viewer, panel: AnyView(panel)))
                .clipShape(top).contentShape(top)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Street view of \(title)").accessibilityHint("Opens full screen")
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: Space.item) {
            Text(title).font(.title3.bold()).lineLimit(2).accessibilityAddTraits(.isHeader)
            answer(false)
            Text(note).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            actions { viewer.close(then: $0) }
        }
        .padding(Space.item)
        .background(Color(.systemBackground), in: .rect(cornerRadius: 28, style: .continuous))
        .padding(.horizontal, 8).padding(.bottom, 28)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)     // any larger and it would cover the photo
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

/// Opens Apple's own street view over everything. It's shown by UIKit because inside a SwiftUI page it's only a still:
/// you can't drag to look around.
@MainActor final class StreetViewer {
    fileprivate weak var source: UIView?
    fileprivate var panel = AnyView(EmptyView()) { didSet { host?.rootView = panel } }
    private weak var shown: MKLookAroundViewController?
    private weak var host: UIHostingController<AnyView>?

    func open(_ scene: MKLookAroundScene) {
        guard shown == nil, let source, var top = source.window?.rootViewController else { return }
        while let next = top.presentedViewController { top = next }
        let viewer = MKLookAroundViewController(scene: scene)
        viewer.modalPresentationStyle = .fullScreen
        if #available(iOS 18, *) {
            // Every drag looks around, so none may close it.
            let options = UIViewController.Transition.ZoomOptions()
            options.interactiveDismissShouldBegin = { _ in false }
            viewer.preferredTransition = .zoom(options: options) { [weak source] _ in source }
        }
        let host = UIHostingController(rootView: panel)
        host.view.backgroundColor = .clear
        host.safeAreaRegions = []
        host.sizingOptions = .intrinsicContentSize
        host.overrideUserInterfaceStyle = source.traitCollection.userInterfaceStyle     // Apple's view is always dark
        shown = viewer; self.host = host
        top.present(viewer, animated: true) { [weak viewer] in viewer.map { Self.add(host, to: $0) } }
    }

    /// Apple's caption, with the photo's date, moves up to sit above the panel.
    private static func add(_ host: UIHostingController<AnyView>, to viewer: UIViewController) {
        guard let view = viewer.view, let panel = host.view else { return }
        viewer.addChild(host)
        panel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(panel)
        NSLayoutConstraint.activate([
            panel.leadingAnchor.constraint(equalTo: view.leadingAnchor), panel.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            panel.bottomAnchor.constraint(equalTo: view.bottomAnchor)])
        host.didMove(toParent: viewer)
        view.layoutIfNeeded()
        viewer.additionalSafeAreaInsets.bottom = max(0, panel.bounds.height - view.safeAreaInsets.bottom)
        panel.alpha = 0
        UIView.animate(withDuration: 0.2) { panel.alpha = 1 }
    }

    func close(then act: @escaping () -> Void) {
        guard let shown else { return act() }
        guard !shown.isBeingDismissed else { return }     // a second tap while it closes
        shown.presentingViewController?.dismiss(animated: true, completion: act)
    }

    /// The page under it has gone, or moved on to another street. Asked of what's under it, so Apple's Legal page goes too.
    fileprivate func pageLeft() { shown?.presentingViewController?.dismiss(animated: false) }
}

/// Where the full-screen view grows from. Also keeps its panel up to date while it's open.
private struct StreetViewerSource: UIViewRepresentable {
    let viewer: StreetViewer
    let panel: AnyView
    func makeCoordinator() -> StreetViewer { viewer }
    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        viewer.source = view
        return view
    }
    func updateUIView(_ view: UIView, context: Context) { viewer.panel = panel }
    static func dismantleUIView(_ view: UIView, coordinator: StreetViewer) { coordinator.pageLeft() }
}

/// What the full-screen photo says under the answer. Its date is Apple's to show; these say what to trust instead.
enum StreetPhotoNote {
    static let street = "Photos can be old, so follow the sign when you get there."
    static func place(parking: String?) -> String {
        (parking.map { $0 + ". " } ?? "") + "Photos can be old, so check the signs when you get there."
    }
    static let station = "The photo can be old and show old prices."
}
