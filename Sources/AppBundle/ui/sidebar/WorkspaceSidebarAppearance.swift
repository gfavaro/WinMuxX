import AppKit
import SwiftUI

/// SwiftUI supplies interpolated widths during expansion/collapse, including
/// Reduce Motion. This keeps the native material in step without a timer.
struct WorkspaceSidebarMaterialGeometry: NSViewRepresentable, Animatable {
    let configuration: WorkspaceSidebarConfiguration
    let wallpaperTone: WorkspaceSidebarWallpaperTone?
    let contentColorScheme: ColorScheme
    nonisolated var visibleWidth: CGFloat
    nonisolated var animatableData: CGFloat {
        get { visibleWidth }
        set { visibleWidth = newValue }
    }

    func makeNSView(context: Context) -> WorkspaceSidebarMaterialGeometryView {
        WorkspaceSidebarMaterialGeometryView()
    }

    func updateNSView(_ view: WorkspaceSidebarMaterialGeometryView, context: Context) {
        view.configuration = configuration
        view.visibleWidth = visibleWidth
        view.wallpaperTone = wallpaperTone
        view.contentColorScheme = contentColorScheme
        view.updateMaterial()
    }
}

final class WorkspaceSidebarMaterialGeometryView: NSView {
    var configuration = WorkspaceSidebarConfiguration.empty
    var visibleWidth: CGFloat = 0
    var wallpaperTone: WorkspaceSidebarWallpaperTone?
    var contentColorScheme: ColorScheme = .dark
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateMaterial()
    }

    func updateMaterial() {
        (window as? WorkspaceSidebarPanel)?.materialContainer.configure(
            configuration: configuration, visibleWidth: visibleWidth, wallpaperTone: wallpaperTone,
            contentColorScheme: contentColorScheme
        )
    }
}

struct WorkspaceSidebarLabel: View {
    @Environment(\.workspaceSidebarAppearance) private var appearance
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.workspaceSidebarPreviewAccessibility) private var previewAccessibility
    let text: String
    var size: CGFloat = 15
    var weight: NSFont.Weight = .regular
    var secondary = false
    var monospacedDigit = false
    var alignment: NSTextAlignment = .left
    var customColor: Color = .primary
    /// Search terms whose matches render bold (sidebar search highlighting).
    var highlightTerms: [String] = []
    /// While carried by a reorder drag, insist on intrinsic width: the
    /// transformed section can receive a shrunken proposal mid-drag and the
    /// label would otherwise truncate mid-word ("Workspac...").
    var isCarried = false

    var body: some View {
        if appearance == .system {
            WorkspaceSidebarNativeLabel(text: text, size: size, weight: weight,
                secondary: secondary && contrast != .increased && !previewAccessibility.increasedContrast,
                monospacedDigit: monospacedDigit, alignment: alignment, highlightTerms: highlightTerms,
                isCarried: isCarried)
                .allowsHitTesting(false)
        } else {
            Text(highlightedText)
                .font(.system(size: size, weight: weight == .bold ? .bold : weight == .semibold ? .semibold : .regular))
                .monospacedDigit()
                .foregroundStyle(customColor)
                .lineLimit(1)
                .truncationMode(.tail)
                .fixedSize(horizontal: isCarried, vertical: false)
        }
    }

    private var highlightedText: AttributedString {
        var result = AttributedString()
        for run in workspaceSidebarSearchHighlightRuns(text, terms: highlightTerms) {
            var attributed = AttributedString(run.text)
            if run.isHighlighted {
                attributed.font = .system(size: size, weight: .bold)
            }
            result += attributed
        }
        return result
    }
}

struct WorkspaceSidebarNativeLabel: NSViewRepresentable {
    let text: String
    let size: CGFloat
    let weight: NSFont.Weight
    var secondary = false
    var monospacedDigit = false
    var alignment: NSTextAlignment = .left
    var highlightTerms: [String] = []
    var isCarried = false

    func makeNSView(context: Context) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.isSelectable = false
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        configure(label)
        return label
    }

    func updateNSView(_ label: NSTextField, context: Context) { configure(label) }

    func configure(_ label: NSTextField) {
        // Default is low (resting long names truncate gracefully); while
        // carried, require the intrinsic width (see WorkspaceSidebarLabel).
        // The cell tail-truncates while carried even with frame headroom
        // (measured: 97pt frame, 92.6pt text, still ellipsized); clipping
        // draws the full string since it fits the frame.
        label.lineBreakMode = isCarried ? .byClipping : .byTruncatingTail
        let resistance: NSLayoutConstraint.Priority = isCarried ? .required : .defaultLow
        label.setContentCompressionResistancePriority(resistance, for: .horizontal)
        label.setContentHuggingPriority(resistance, for: .horizontal)
        let baseFont = monospacedDigit ? NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight) : NSFont.systemFont(ofSize: size, weight: weight)
        let color: NSColor = secondary ? .secondaryLabelColor : .labelColor
        label.font = baseFont
        label.textColor = color
        label.alignment = alignment
        let runs = workspaceSidebarSearchHighlightRuns(text, terms: highlightTerms)
        if runs.count == 1 && !runs[0].isHighlighted {
            label.stringValue = text
            return
        }
        let boldFont = monospacedDigit ? NSFont.monospacedDigitSystemFont(ofSize: size, weight: .bold) : NSFont.systemFont(ofSize: size, weight: .bold)
        let attributed = NSMutableAttributedString(string: text, attributes: [.font: baseFont, .foregroundColor: color])
        var location = 0
        for run in runs {
            let length = (run.text as NSString).length
            if run.isHighlighted {
                attributed.addAttribute(.font, value: boldFont, range: NSRange(location: location, length: length))
            }
            location += length
        }
        label.attributedStringValue = attributed
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSTextField, context: Context) -> CGSize? {
        let intrinsic = nsView.intrinsicContentSize
        // While carried, a shrunken mid-drag proposal must not shrink the
        // field (it truncates mid-word); always report intrinsic width.
        if isCarried { return intrinsic }
        return CGSize(width: min(proposal.width ?? intrinsic.width, intrinsic.width), height: intrinsic.height)
    }
}

/// Only deterministic developer previews set these; production uses system preferences.
struct WorkspaceSidebarPreviewAccessibility: Sendable {
    var reduceTransparency = false
    var increasedContrast = false
}

extension EnvironmentValues {
    @Entry var workspaceSidebarWallpaperSample: WorkspaceSidebarWallpaperSample? = nil
    @Entry var workspaceSidebarPreviewAccessibility = WorkspaceSidebarPreviewAccessibility()
    @Entry var workspaceSidebarAppearance: WorkspaceSidebarAppearance = .custom
}

/// Semantic colors shared by sidebar, overlay, and tab chrome descendants.
@propertyWrapper
struct SidebarColors: DynamicProperty {
    @Environment(\.workspaceSidebarAppearance) var appearance
    @Environment(\.colorSchemeContrast) var contrast
    @Environment(\.colorScheme) var colorScheme
    @Environment(\.workspaceSidebarPreviewAccessibility) var previewAccessibility

    var wrappedValue: WorkspaceSidebarPalette {
        // Also redraw AppKit-generated menu swatches when the system theme changes.
        _ = colorScheme
        return WorkspaceSidebarPalette(appearance: appearance, increasedContrast: contrast == .increased || previewAccessibility.increasedContrast, colorScheme: colorScheme)
    }
}

struct WorkspaceSidebarPalette {
    let appearance: WorkspaceSidebarAppearance
    var increasedContrast = false
    var colorScheme: ColorScheme = .dark

    var foreground: Color {
        appearance == .custom ? (colorScheme == .light ? .black : .white) : Color(nsColor: .labelColor)
    }
    var separator: Color {
        appearance == .system
            ? Color(nsColor: .separatorColor).opacity(increasedContrast ? 1 : 0.7)
            : foreground.opacity(GlassToken.separatorOpacity)
    }

    func text(opacity: Double) -> Color {
        guard opacity > 0 else { return .clear }
        return foreground.opacity(increasedContrast ? 1 : opacity)
    }
}

func workspaceSidebarOpaqueColor(dark: Bool) -> NSColor {
    let white: CGFloat = dark ? 32.0 / 255 : 218.0 / 255
    return NSColor(srgbRed: white, green: white, blue: white, alpha: 1)
}

enum WorkspaceSidebarSystemBackground {
    case opaque, clear, glass, frosted

    static func resolve(showBackground: Bool, reduceTransparency: Bool, expanded: Bool = false) -> Self {
        if reduceTransparency { return .opaque }
        if expanded { return .frosted }
        return showBackground ? .glass : .clear
    }
}

/// The expanded sidebar and the Background toggle share one translucent backing.
struct WorkspaceSidebarGlassSurface: View {
    var body: some View { WorkspaceSidebarNativeGlass() }
}

private struct WorkspaceSidebarNativeGlass: NSViewRepresentable {
    @Environment(\.colorScheme) private var colorScheme

    func makeNSView(context: Context) -> NSGlassEffectView {
        let view = NSGlassEffectView()
        configure(view)
        return view
    }

    func updateNSView(_ view: NSGlassEffectView, context: Context) {
        configure(view)
    }

    private func configure(_ view: NSGlassEffectView) {
        view.style = .regular
        // The outer sidebar shape owns rounding, including all four centered corners.
        view.cornerRadius = 0
        view.tintColor = nil
        view.appearance = NSAppearance(named: colorScheme == .dark ? .darkAqua : .aqua)
    }
}

/// A tint only: the panel already owns the single native blur surface.
struct WorkspaceSidebarFrostedVeil: View {
    var tint: WorkspaceSidebarFrostedTint = .automatic
    @Environment(\.workspaceSidebarWallpaperSample) private var wallpaperSample
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.workspaceSidebarPreviewAccessibility) private var previewAccessibility

    var body: some View {
        if !reduceTransparency && !previewAccessibility.reduceTransparency {
            LinearGradient(colors: tint.colors(colorScheme: colorScheme, wallpaperSample: wallpaperSample),
                startPoint: .topLeading, endPoint: .bottomTrailing)
                .opacity(workspaceSidebarFrostedVeilOpacity(tint: tint, hasWallpaperSample: wallpaperSample != nil))
                .allowsHitTesting(false)
        }
    }
}

func workspaceSidebarFrostedVeilOpacity(tint: WorkspaceSidebarFrostedTint, hasWallpaperSample: Bool) -> Double {
    tint == .automatic && !hasWallpaperSample ? 0.14 : 0.18
}

extension WorkspaceSidebarFrostedTint {
    var preferredColorScheme: ColorScheme? {
        switch self {
            case .automatic: nil
            case .white, .cyan, .pink, .ice: .light
            case .black, .indigo, .purple, .aurora: .dark
        }
    }

    func colors(colorScheme: ColorScheme, wallpaperSample: WorkspaceSidebarWallpaperSample? = nil) -> [Color] {
        if self == .automatic, let wallpaperSample { return [wallpaperSample.color] }
        return switch self {
            case .automatic: [colorScheme == .dark ? .black : .white]
            case .white: [.white]
            case .black: [.black]
            case .cyan: [.cyan]
            case .pink: [.pink]
            case .indigo: [.indigo]
            case .purple: [.purple]
            case .ice: [.white, .cyan, .pink]
            case .aurora: [.black, .indigo, .purple]
        }
    }
}

struct WorkspaceSidebarColorScheme: ViewModifier {
    let appearance: WorkspaceSidebarAppearance
    var solidColorScheme: ColorScheme = .dark
    var theme: AppAppearance = .system
    @Environment(\.colorScheme) var systemColorScheme

    func body(content: Content) -> some View {
        content.environment(\.colorScheme, appearance == .custom ? solidColorScheme : theme.colorScheme(system: systemColorScheme))
    }
}

/// Chooses the higher-contrast foreground for an opaque sidebar color.
func workspaceSidebarSolidColorScheme(_ color: Color) -> ColorScheme {
    guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return .dark }
    func linear(_ component: CGFloat) -> Double {
        let value = Double(component)
        return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
    }
    let luminance = 0.2126 * linear(rgb.redComponent) + 0.7152 * linear(rgb.greenComponent) + 0.0722 * linear(rgb.blueComponent)
    return luminance > 0.179 ? .light : .dark
}
