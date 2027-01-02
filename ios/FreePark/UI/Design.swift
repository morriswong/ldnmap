import CoreLocation
import SwiftUI

/// The app's few building blocks. Every page is made of these, so they all look and work alike.
///
/// Rules: text styles only, never fixed sizes. Yellow is for the one main action on a page. Status colours (Palette)
/// only ever mean a parking or price status. Everything else is the system's own colours and materials.
enum Space {
    static let edge = 20.0      // page margins
    static let section = 24.0   // between groups
    static let item = 12.0      // inside a group
    static let radius = 16.0    // cards and buttons
}

/// Every page's scrolling, as in Apple Maps: below full height a drag moves the sheet, never the content. The content
/// scrolls once the sheet is all the way up, under a header that stays put, and is back at its top when it comes down.
struct SheetScroll<Content: View, Header: View>: View {
    @ViewBuilder let content: Content
    @ViewBuilder let header: Header
    @Environment(\.sheetIsFull) private var isFull
    @State private var shown = 1.0
    @Namespace private var top

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: Space.section) { content }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Space.edge).padding(.bottom, Space.section)
                    .id(top)
                    .opacity(shown).accessibilityHidden(shown == 0)
            }
            .safeAreaInset(edge: .top, spacing: 0) { header.background(isFull ? Color.sheet : .clear) }
            // Outside the header, so this is the whole sheet's height, as `peekPoints` is.
            .onGeometryChange(for: Double.self) { SheetFade.opacity(at: $0.size.height) } action: { shown = $0 }
            .onChange(of: isFull) { _, isFull in if !isFull { withAnimation(.snappy) { scroll.scrollTo(top, anchor: .top) } } }
        }
    }
}

/// At its lowest the sheet is only its header, so what's below fades out on the way down, and is gone a little before it.
enum SheetFade {
    static func opacity(at height: Double, peek: Double = SheetHeight.peekPoints) -> Double { min(1, max(0, (height - peek - 10) / 70)) }
}

private struct SheetIsFullKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var sheetIsFull: Bool { get { self[SheetIsFullKey.self] } set { self[SheetIsFullKey.self] = newValue } }
}

/// A new page fades in. Only the new one: a bay's or a place's page is blank the moment it closes, so there's nothing
/// to fade out. Nothing moves, so it's the same with Reduce Motion. It starts again when the page has a new `id`.
struct FadeIn: ViewModifier {
    var after = 0.0
    @State private var isShown = false
    func body(content: Content) -> some View {
        content.opacity(isShown ? 1 : 0).onAppear { withAnimation(.easeOut(duration: 0.18).delay(after)) { isShown = true } }
    }
}

/// A page of the sheet: title and close button that stay put, content that scrolls. At the largest text sizes the subtitle
/// scrolls too, or it would leave no room for the rest.
struct SheetPage<Content: View>: View {
    let title: String
    var subtitle: String?
    let close: () -> Void
    @ViewBuilder let content: Content
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        SheetScroll {
            if typeSize.isAccessibilitySize { subtitleText }
            content
        } header: {
            HStack(alignment: .top, spacing: Space.item) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.title2.bold()).lineLimit(2).accessibilityAddTraits(.isHeader)
                    if !typeSize.isAccessibilitySize { subtitleText }
                }
                Spacer(minLength: 0)
                CloseButton(action: close)
            }
            .padding(.horizontal, Space.edge).padding(.top, 22).padding(.bottom, Space.item)
        }
    }

    @ViewBuilder private var subtitleText: some View {
        if let subtitle { Text(subtitle).font(.subheadline).foregroundStyle(.secondary) }
    }
}

struct CloseButton: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark").font(.footnote.bold()).foregroundStyle(.secondary)
                .frame(width: 30, height: 30).background(Circle().fill(Color(.tertiarySystemFill)))
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain).padding(.top, -7).padding(.trailing, -7)
        .accessibilityLabel("Close")
    }
}

/// For a page that takes over the sheet and the map, rather than a card over them. It looks like `CloseButton`, on the other side.
struct BackButton: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: "chevron.left").font(.subheadline.bold()).foregroundStyle(.secondary)
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)     // or it outgrows its circle
                .frame(width: 30, height: 30).background(Circle().fill(Color(.tertiarySystemFill)))
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain).padding(.top, -7).padding(.leading, -7)
        .accessibilityLabel("Back")
    }
}

/// `.main`: the page's one yellow button. `.quiet`: any other action beside or below it.
struct ActionStyle: ButtonStyle {
    enum Role { case main, quiet }
    let role: Role
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.isBesideAnother) private var isBeside

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(role == .main ? .headline : .subheadline.weight(.semibold))
            .foregroundStyle(role == .main ? AnyShapeStyle(.black) : AnyShapeStyle(.primary))
            .multilineTextAlignment(.center)
            .lineLimit(isBeside ? 1 : nil).minimumScaleFactor(isBeside ? 0.8 : 1)
            .padding(.horizontal, isBeside ? 8 : Space.item)
            .frame(maxWidth: .infinity, minHeight: role == .main || isBeside ? 50 : 46)
            .background(RoundedRectangle(cornerRadius: Space.radius, style: .continuous)
                .fill(role == .main ? Color(UIColor.brandYellow) : Color(.tertiarySystemFill)))
            .opacity(configuration.isPressed ? 0.7 : isEnabled ? 1 : 0.5)
    }
}
extension ButtonStyle where Self == ActionStyle {
    static var main: ActionStyle { ActionStyle(role: .main) }
    static var quiet: ActionStyle { ActionStyle(role: .quiet) }
}

/// A page's two actions side by side, or one above the other when the text is large.
struct ActionPair<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.dynamicTypeSize) private var typeSize
    var body: some View {
        let isBeside = typeSize < .xxLarge
        let layout = isBeside ? AnyLayout(HStackLayout(spacing: 10)) : AnyLayout(VStackLayout(spacing: Space.item))
        layout { content }.environment(\.isBesideAnother, isBeside)
    }
}
private struct IsBesideAnotherKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var isBesideAnother: Bool { get { self[IsBesideAnotherKey.self] } set { self[IsBesideAnotherKey.self] = newValue } }
}

/// Rows that belong together, on one grouped card with dividers between them.
struct RowGroup<Content: View>: View {
    var title: String?
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title { Text(title).font(.headline).accessibilityAddTraits(.isHeader) }
            VStack(spacing: 0) { _VariadicView.Tree(Divided()) { content } }
                .background(RoundedRectangle(cornerRadius: Space.radius, style: .continuous).fill(Color.card))
        }
    }
    private struct Divided: _VariadicView.MultiViewRoot {
        func body(children: _VariadicView.Children) -> some View {
            ForEach(children) { child in
                child.padding(.horizontal, 14).padding(.vertical, 10).frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                if child.id != children.last?.id { Divider().padding(.leading, 14) }
            }
        }
    }
}

extension View {
    /// For the label of a button that fills a row: all of the row takes the tap, not only its words.
    func fillsRow() -> some View { frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle().inset(by: -10)) }
    /// For the label of a small button or link. Around the button itself, it would only add space.
    func tapTarget() -> some View { frame(minWidth: 44, minHeight: 44).contentShape(Rectangle()) }
}

extension Color {
    /// The sheet, and the solid cards on it.
    static let sheet = Color(.systemGroupedBackground), card = Color(.secondarySystemGroupedBackground)
    /// Words and pictures that lead somewhere. The system's blue is too pale to read easily in light mode.
    static let action = Color(UIColor.themed(0x1d4ed8, 0x60a5fa))
    /// Words about something that can't wait. Darker than the map's red, to be read on a grey row.
    static let urgent = Color(UIColor.themed(0xb91c1c, 0xf87171))
}

/// The answer to a page's question, in the colour the map uses.
struct StatusCard: View {
    let status: ParkingStatus
    let title: String
    var detail: String?
    /// Tapping it opens more, so it gets the arrow that says so.
    var opens = false
    /// A photo sits right on top of it, so its top corners are square.
    var isUnderPhoto = false
    var padding = 14.0
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: status.symbolName).font(.title.weight(.semibold)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.title3.bold())
                if let detail { Text(detail).font(.subheadline.weight(.medium)) }
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            if opens { Image(systemName: "chevron.right").font(.footnote.bold()).accessibilityHidden(true) }
        }
        .foregroundStyle(Color(UIColor.onStatus))
        .padding(.horizontal, 16).padding(.vertical, padding)
        .background(Color(status.uiColor), in: .cardUnder(photo: isUnderPhoto))
        .accessibilityElement(children: .combine)
    }
}

extension Shape where Self == UnevenRoundedRectangle {
    static func cardUnder(photo: Bool) -> UnevenRoundedRectangle {
        let r = Space.radius, top = photo ? 0 : r
        return .rect(topLeadingRadius: top, bottomLeadingRadius: r, bottomTrailingRadius: r, topTrailingRadius: top, style: .continuous)
    }
}

/// Directions in CanPark, with a small arrow beside it for the driver's other map apps, which opens the chosen one at once.
struct DirectionsButton: View {
    let coordinate: CLLocationCoordinate2D
    var role = ActionStyle.Role.main
    let action: () -> Void
    @Environment(\.isBesideAnother) private var isBeside

    var body: some View {
        HStack(spacing: 0) {
            Button(action: action) {
                HStack(spacing: isBeside ? 5 : 8) {
                    Image(systemName: "arrow.triangle.turn.up.right.diamond.fill").accessibilityHidden(true)
                    Text("Directions").lineLimit(1).minimumScaleFactor(0.8)
                }
                .padding(.leading, isBeside ? 6 : 44)       // as wide as the arrow, so the words stay in the middle
                .frame(maxWidth: .infinity, minHeight: 50).contentShape(Rectangle())
            }
            Rectangle().fill(ink.opacity(0.18)).frame(width: 1, height: 26)
            Menu {
                Section("Open directions in") {
                    ForEach(DriveApp.offered(DriveApp.installed), id: \.rawValue) { app in
                        Button(app.label) {
                            UserDefaults.standard.set(app.rawValue, forKey: DriveApp.key)
                            UIApplication.shared.open(app.url(to: coordinate))
                        }
                    }
                }
            } label: {
                Image(systemName: "chevron.down").font(.footnote.bold()).frame(width: 44, height: 50).contentShape(Rectangle())
            }
            .menuOrder(.fixed)      // the same order when it opens upwards
            .accessibilityLabel("Directions in another app")
        }
        .buttonStyle(.plain)
        .font(role == .main ? .headline : .subheadline.weight(.semibold))
        .foregroundStyle(ink)
        .background(RoundedRectangle(cornerRadius: Space.radius, style: .continuous)
            .fill(role == .main ? Color(UIColor.brandYellow) : Color(.tertiarySystemFill)))
    }

    private var ink: Color { role == .main ? .black : .primary }
}

/// The way to the list of places to park around somewhere, worded the same wherever it's offered.
struct ParkNearButton: View {
    let action: () -> Void
    var body: some View { Button(action: action) { Label("Park near here", systemImage: "parkingsign") }.buttonStyle(.main) }
}

extension DriveApp {
    @MainActor static var installed: [DriveApp] { installed { URL(string: $0).map(UIApplication.shared.canOpenURL) ?? false } }
}

struct SettingsButton: View {
    var body: some View {
        Button("Open Settings") { URL(string: UIApplication.openSettingsURLString).map { UIApplication.shared.open($0) } }.buttonStyle(.quiet)
    }
}
