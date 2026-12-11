import SwiftUI

struct BriefingGlassSurface: ViewModifier {
    var radius: CGFloat = 20
    var dark = false
    @AppStorage("glassOpacity", store: UserDefaults(suiteName: WidgetSnapshot.group)) private var density = 0.55
    @AppStorage(AppearancePreset.key) private var appearance = AppearancePreset.custom
    @ViewBuilder func body(content: Content) -> some View {
        let shade = appearance.color(.black, white: Color(white: 0.82), black: Color(white: 0.19))
        if #available(macOS 26.0, *) {
            content.background(shade.opacity(dark ? 0.48 + density * 0.35 : 0), in: RoundedRectangle(cornerRadius: radius))
                .glassEffect(.clear.tint(shade.opacity(0.05 + density * 0.55)), in: .rect(cornerRadius: radius))
        } else {
            content.background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: radius))
                .background(shade.opacity(0.1 + density * 0.45), in: RoundedRectangle(cornerRadius: radius))
        }
    }
}
extension View {
    func briefingGlass(radius: CGFloat = 20, dark: Bool = false) -> some View { modifier(BriefingGlassSurface(radius: radius, dark: dark)) }
}
struct BriefingGlassStyle: ButtonStyle {
    var strongerOutline = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.padding(.horizontal, 10).padding(.vertical, 6)
            .background(.black.opacity(strongerOutline ? 0.045 : 0), in: Capsule())
            .briefingGlass(radius: 30)
            .overlay {
                if strongerOutline {
                    Capsule().strokeBorder(.black.opacity(0.13), lineWidth: 0.75).allowsHitTesting(false)
                }
            }
            .brightness(configuration.isPressed ? 0.08 : 0)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
            .animation(reduceMotion ? nil : .timingCurve(0.2, 0.75, 0.25, 1, duration: 0.12), value: configuration.isPressed)
            .opacity(enabled ? 1 : 0.45)
            .contentShape(Capsule())
    }
}

struct NaturePlate: View {
    let name: String
    private static let photos = Dictionary(uniqueKeysWithValues: ["Forest", "Mountains"].compactMap { name in
        Bundle.main.url(forResource: name, withExtension: "jpg").flatMap(NSImage.init(contentsOf:)).map { (name, $0) }
    })

    var body: some View {
        GeometryReader { bounds in
            if let image = Self.photos[name] {
                Image(nsImage: image).resizable().scaledToFill()
                    .frame(width: bounds.size.width, height: bounds.size.height)
            } else { Theme.surface }
        }.frame(width: 140, height: 145)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.line))
            .accessibilityHidden(true)
    }
}

struct WindowChrome: NSViewRepresentable {
    final class ChromeView: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            window.styleMask.insert(.fullSizeContentView)
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.titlebarSeparatorStyle = .none
            window.isMovableByWindowBackground = true
        }
    }
    func makeNSView(context: Context) -> NSView { ChromeView() }
    func updateNSView(_ view: NSView, context: Context) {}
}
