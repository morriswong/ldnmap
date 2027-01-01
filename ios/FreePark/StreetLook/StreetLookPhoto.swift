import MapKit
import SwiftUI

/// Apple's street view over the top half of the screen. It can only be turned when it's shown full screen, and is a still
/// picture inside a page, so it's shown full screen in a window of its own that is half as tall.
struct StreetLookPhoto: UIViewRepresentable {
    let look: StreetLook

    func makeCoordinator() -> Coordinator { Coordinator(look: look) }
    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        return view
    }
    func updateUIView(_ view: UIView, context: Context) {
        let isOpen = look.isOpen, scene = look.scene, photo = look.photo
        context.coordinator.update(isOpen: isOpen, scene: scene, photo: photo, over: view.window)
    }
    static func dismantleUIView(_ view: UIView, coordinator: Coordinator) { coordinator.close(isAnimated: false) }

    @MainActor final class Coordinator: NSObject, @preconcurrency MKLookAroundViewControllerDelegate {
        private let look: StreetLook
        private var window: UIWindow?
        private weak var viewer: MKLookAroundViewController?
        private var cover: StreetLookCover?

        init(look: StreetLook) { self.look = look }

        func update(isOpen: Bool, scene: MKLookAroundScene?, photo: StreetLook.Photo, over main: UIWindow?) {
            guard isOpen else { close(); return }
            guard let window = window ?? open(over: main) else { return }
            cover?.show(photo)
            guard let scene, viewer?.scene !== scene else { return }
            if let viewer { viewer.scene = scene; return }
            let new = MKLookAroundViewController(scene: scene)
            new.delegate = self
            new.isNavigationEnabled = false     // a step in the photo would leave the map behind, and Apple doesn't say where to
            new.pointOfInterestFilter = .excludingAll
            new.modalPresentationStyle = .fullScreen
            viewer = new
            window.rootViewController?.present(new, animated: false) { [weak self, weak window] in
                if let cover = self?.cover { window?.bringSubviewToFront(cover) }
            }
        }

        private func open(over main: UIWindow?) -> UIWindow? {
            guard let main, let place = main.windowScene else { return nil }
            let new = UIWindow(windowScene: place)
            new.frame = CGRect(x: 0, y: 0, width: main.bounds.width, height: (main.bounds.height * StreetLook.photoShare).rounded())
            new.clipsToBounds = true
            new.layer.cornerRadius = Space.radius
            new.layer.cornerCurve = .continuous
            new.layer.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
            let under = StreetLookBackdrop()
            under.close = { [weak self] in self?.look.close() }
            new.rootViewController = under
            let cover = StreetLookCover(frame: new.bounds)
            cover.button.addAction(UIAction { [weak self] _ in self?.look.close() }, for: .touchUpInside)
            new.addSubview(cover)
            self.cover = cover
            new.alpha = 0
            new.isHidden = false     // never the key window: the map and the sheet keep that
            new.bringSubviewToFront(cover)     // being shown put the root's view over it
            UIView.animate(withDuration: 0.25) { new.alpha = 1 }
            window = new
            return new
        }

        func close(isAnimated: Bool = true) {
            guard let old = window else { return }
            window = nil; cover = nil
            UIView.animate(withDuration: isAnimated ? 0.25 : 0) { old.alpha = 0 } completion: { _ in
                old.isHidden = true
                old.rootViewController?.dismiss(animated: false)
                old.rootViewController = nil
            }
        }

        func lookAroundViewControllerDidUpdateScene(_ viewController: MKLookAroundViewController) { look.photoArrived() }
    }
}

/// What's under Apple's view. Showing again means its close button was used.
private final class StreetLookBackdrop: UIViewController {
    var close: () -> Void = {}
    private var hasShown = false

    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(white: 0.13, alpha: 1)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if hasShown { close() }
        hasShown = true
    }
}

/// Dims a photo that's no longer, or not yet, of the spot on the map, with a close button that isn't dimmed, just where
/// Apple's is. Other touches go through it.
private final class StreetLookCover: UIView {
    private let spinner = UIActivityIndicatorView(style: .large), label = UILabel()
    private var shown: StreetLook.Photo?
    let button = UIButton()

    override init(frame: CGRect) {
        super.init(frame: frame)
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        spinner.color = .white
        label.textColor = .white
        label.textAlignment = .center
        label.numberOfLines = 0
        label.font = .preferredFont(forTextStyle: .headline)
        label.adjustsFontForContentSizeCategory = true
        label.maximumContentSizeCategory = .accessibilityLarge
        for view in [spinner, label] as [UIView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
            NSLayoutConstraint.activate([view.centerXAnchor.constraint(equalTo: centerXAnchor), view.centerYAnchor.constraint(equalTo: centerYAnchor, constant: 20)])
        }
        var look = UIButton.Configuration.filled()
        look.image = UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold))
        look.baseBackgroundColor = UIColor(white: 0.35, alpha: 1); look.baseForegroundColor = .white
        look.cornerStyle = .capsule
        button.configuration = look
        button.accessibilityLabel = "Close"
        button.translatesAutoresizingMaskIntoConstraints = false
        addSubview(button)
        NSLayoutConstraint.activate([
            button.topAnchor.constraint(equalTo: safeAreaLayoutGuide.topAnchor, constant: 12),
            button.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            button.widthAnchor.constraint(equalToConstant: 48), button.heightAnchor.constraint(equalToConstant: 48)])
        label.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -80).isActive = true
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self ? nil : hit
    }

    func show(_ photo: StreetLook.Photo) {
        guard photo != shown else { return }
        shown = photo
        let words: String? = switch photo {
        case .missing: "No street photo here"
        case .failed: "The photo didn’t load. Move the map to try again."
        default: nil
        }
        label.text = words
        button.isHidden = photo == .shown     // Apple's own is there
        photo == .loading ? spinner.startAnimating() : spinner.stopAnimating()
        if let words { UIAccessibility.post(notification: .announcement, argument: words) }
        UIView.animate(withDuration: 0.2, delay: 0, options: .beginFromCurrentState) {
            self.backgroundColor = UIColor(white: 0, alpha: photo == .shown ? 0 : photo == .loading ? 0.45 : 0.8)
        }
    }
}
