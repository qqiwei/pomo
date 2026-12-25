import SwiftUI
import UniformTypeIdentifiers
import CoreText
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

private enum PomoFontSupport {
    static let chineseFontName = "LXGWWenKai-Medium"

    /// Registration returns false when the font was already registered, which
    /// still means it is usable. Only a missing bundled file should fall back.
    static let fontAvailable: Bool = {
        guard let url = Bundle.main.url(
            forResource: "LXGWWenKai-Medium", withExtension: "ttf"
        ) else { return false }
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        return true
    }()

    /// All digits use the same family as the Chinese UI so numerals never clash
    /// with adjacent WenKai text. English keeps the previous system treatment.
    static func numberFont(
        size: CGFloat,
        weight: Font.Weight,
        design: Font.Design,
        monospaced: Bool,
        chinese: Bool
    ) -> Font {
        if chinese && fontAvailable {
            return .custom(chineseFontName, size: size)
        }
        return monospaced
            ? .system(size: size, weight: weight, design: .monospaced)
            : .system(size: size, weight: weight, design: design)
    }
}

enum PomoFormat {
    private static let formatterLock = NSLock()
    private static let englishDayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "EEE, MMM d"
        return formatter
    }()
    private static let chineseDayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日 EEE"
        return formatter
    }()
    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()
    private static let englishShortDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = .current
        formatter.dateFormat = "MMM d"
        return formatter
    }()
    private static let chineseShortDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = .current
        formatter.dateFormat = "M月d日"
        return formatter
    }()

    private static func format(_ date: Date, with formatter: DateFormatter) -> String {
        formatterLock.lock()
        defer { formatterLock.unlock() }
        return formatter.string(from: date)
    }

    static func minutes(_ value: Double, language: AppLanguage = .english) -> String {
        let amount: String
        if abs(value - value.rounded()) < 1e-9 {
            amount = "\(Int(value.rounded()))"
        } else {
            amount = String(format: "%.1f", value)
        }
        return language.isChinese ? "\(amount) 分钟" : "\(amount)m"
    }

    /// Composes a duration where the number keeps the supplied system font while
    /// the Chinese unit "分钟" uses the app's Chinese font, so mixed digits/units
    /// stay visually consistent with the rest of the localized UI.
    static func minutesText(
        _ value: Double,
        language: AppLanguage,
        size: CGFloat,
        weight: Font.Weight = .regular,
        design: Font.Design = .default
    ) -> Text {
        let amount: String
        if abs(value - value.rounded()) < 1e-9 {
            amount = "\(Int(value.rounded()))"
        } else {
            amount = String(format: "%.1f", value)
        }
        let numberFont = PomoFontSupport.numberFont(
            size: size, weight: weight, design: design,
            monospaced: false, chinese: language.isChinese
        )
        if language.isChinese {
            return Text(amount).font(numberFont) + Text("分钟").font(numberFont)
        }
        return Text("\(amount)m").font(numberFont)
    }

    static func clock(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    static func dayTitle(_ date: Date, language: AppLanguage = .english) -> String {
        format(date, with: language.isChinese ? chineseDayFormatter : englishDayFormatter)
    }

    static func time(_ date: Date) -> String {
        format(date, with: timeFormatter)
    }

    static func shortDate(_ date: Date, language: AppLanguage = .english) -> String {
        format(date, with: language.isChinese ? chineseShortDateFormatter : englishShortDateFormatter)
    }

    static func hhmm(_ minutes: Double) -> String {
        let total = max(0, min(1439, Int(minutes.rounded())))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}

private enum PomoTheme {
    static let indigo = Color(red: 0.38, green: 0.36, blue: 0.96)
    static let violet = Color(red: 0.61, green: 0.36, blue: 0.98)
    static let teal = Color(red: 0.17, green: 0.79, blue: 0.72)
    static let rose = Color(red: 0.97, green: 0.31, blue: 0.43)
    static let amber = Color(red: 0.98, green: 0.63, blue: 0.22)

    static var accent: LinearGradient {
        LinearGradient(
            colors: [indigo, violet, teal],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    static var danger: LinearGradient {
        LinearGradient(
            colors: [rose, Color(red: 0.82, green: 0.16, blue: 0.34)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    static func surface(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.085, green: 0.095, blue: 0.15)
            : Color(red: 0.985, green: 0.985, blue: 1.0)
    }

    static func stateColor(_ state: String) -> Color {
        switch state {
        case "workday": return indigo
        case "weekend": return violet
        case "holiday": return amber
        default: return teal
        }
    }

    @ViewBuilder
    static func background(_ scheme: ColorScheme) -> some View {
        ZStack {
            (scheme == .dark ? Color(red: 0.035, green: 0.04, blue: 0.07) : Color(red: 0.96, green: 0.96, blue: 0.985))
                .ignoresSafeArea()
            RadialGradient(
                colors: [
                    indigo.opacity(scheme == .dark ? 0.28 : 0.18),
                    .clear
                ],
                center: .topLeading,
                startRadius: 0,
                endRadius: 500
            )
            .ignoresSafeArea()
            RadialGradient(
                colors: [
                    teal.opacity(scheme == .dark ? 0.18 : 0.12),
                    .clear
                ],
                center: .bottomTrailing,
                startRadius: 0,
                endRadius: 550
            )
            .ignoresSafeArea()
        }
    }
}

private struct PomoLanguageKey: EnvironmentKey {
    static let defaultValue: AppLanguage = .english
}

private extension EnvironmentValues {
    var pomoLanguage: AppLanguage {
        get { self[PomoLanguageKey.self] }
        set { self[PomoLanguageKey.self] = newValue }
    }
}

private func pomoStateName(_ state: String, _ language: AppLanguage) -> String {
    switch state {
    case "workday": return language.text("Workday", "工作日")
    case "holiday": return language.text("Holiday", "假期")
    case "vacation": return language.text("Vacation", "休假")
    default: return state
    }
}

private func pomoAppearanceName(_ mode: AppearanceMode, _ language: AppLanguage) -> String {
    switch mode {
    case .system: return language.text("System", "跟随系统")
    case .light: return language.text("Light", "浅色")
    case .dark: return language.text("Dark", "深色")
    }
}

private func pomoInterfaceSizeName(_ size: InterfaceSize, _ language: AppLanguage) -> String {
    switch size {
    case .small: return language.text("Small", "小")
    case .medium: return language.text("Medium", "中")
    case .large: return language.text("Large", "大")
    }
}

private func pomoTabName(_ tab: BackendTab, _ language: AppLanguage) -> String {
    switch tab {
    case .statistics: return language.text("Statistics", "统计")
    case .lookup: return language.text("Lookup", "查询")
    }
}

/// Digits keep their original design while the localized unit follows the
/// app font, so a label never mixes an untouched system font with WenKai.
private func pomoMinutesText(
    _ value: Double,
    language: AppLanguage,
    size: CGFloat,
    weight: Font.Weight = .bold,
    design: Font.Design = .rounded,
    monospaced: Bool = false
) -> Text {
    let formatted = PomoFormat.minutes(value, language: language)
    let unit = language.isChinese ? "分钟" : "m"
    let number = formatted.hasSuffix(unit)
        ? String(formatted.dropLast(unit.count)).trimmingCharacters(in: .whitespaces)
        : formatted
    let numberFont = PomoFontSupport.numberFont(
        size: size, weight: weight, design: design,
        monospaced: monospaced, chinese: language.isChinese
    )
    if language.isChinese {
        // Build one concatenated Text so the number and unit always share a single
        // line/center (no overlap in ZStacks, no unwanted stack wrapping or extra
        // HStack spacing in rows). No extra space: "分钟" already has its own
        // side bearing and a literal space reads too loose next to the digits.
        return Text(number).font(numberFont).monospacedDigit()
            + Text("分钟").font(numberFont)
    }
    return Text(number + "m").font(numberFont).monospacedDigit()
}

private struct PomoEmptyState: View {
    let title: String
    let systemImage: String
    let message: String

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: systemImage)
                .font(.system(size: 34, weight: .semibold))
                .foregroundStyle(.secondary.opacity(0.85))
                .padding(.bottom, 2)
            Text(title)
                .pomoFont(17, chinese: 18, weight: .semibold, design: .rounded)
            Text(message)
                .pomoFont(13, chinese: 14, weight: .regular)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
        .padding(.horizontal, 20)
        .accessibilityElement(children: .combine)
    }
}

private extension View {
    @ViewBuilder
    func pomoHideScrollEdgeEffects() -> some View {
        #if os(iOS)
        if #available(iOS 26.0, *) {
            self.scrollEdgeEffectHidden(true, for: .all)
        } else {
            self
        }
        #else
        self
        #endif
    }
}

private struct PomoFontModifier: ViewModifier {
    @Environment(\.pomoLanguage) private var language
    let size: CGFloat
    let chineseSize: CGFloat?
    let weight: Font.Weight
    let design: Font.Design

    private var resolvedSize: CGFloat {
        guard language.isChinese else { return size }
        if let chineseSize { return chineseSize }
        if size <= 9 { return size + 2 }
        if size <= 12 { return size + 1 }
        return size
    }

    func body(content: Content) -> some View {
        if language.isChinese && PomoFontSupport.fontAvailable {
            content.font(.custom(PomoFontSupport.chineseFontName, size: resolvedSize))
        } else {
            content.font(
                .system(
                    size: resolvedSize,
                    weight: weight,
                    design: language.isChinese ? .default : design
                )
            )
        }
    }
}

private struct PomoNumberFontModifier: ViewModifier {
    @Environment(\.pomoLanguage) private var language
    let size: CGFloat
    let weight: Font.Weight
    let design: Font.Design
    let monospaced: Bool

    func body(content: Content) -> some View {
        content.font(
            PomoFontSupport.numberFont(
                size: size,
                weight: weight,
                design: design,
                monospaced: monospaced,
                chinese: language.isChinese
            )
        )
    }
}

private struct PomoTrackingModifier: ViewModifier {
    @Environment(\.pomoLanguage) private var language
    let value: CGFloat

    func body(content: Content) -> some View {
        content.tracking(language.isChinese ? 0 : value)
    }
}

private extension View {
    func pomoLanguageEnvironment(_ language: AppLanguage) -> some View {
        self.environment(\.pomoLanguage, language)
    }

    /// Small English labels need extra breathing room in Chinese; CJK glyphs also
    /// read better with the default font instead of the rounded/monospaced designs.
    func pomoFont(
        _ size: CGFloat,
        chinese chineseSize: CGFloat? = nil,
        weight: Font.Weight = .regular,
        design: Font.Design = .default
    ) -> some View {
        modifier(PomoFontModifier(
            size: size,
            chineseSize: chineseSize,
            weight: weight,
            design: design
        ))
    }

    /// Numeric content (clock, counts, percentages, presets) shares one font
    /// across the app; in Chinese it is the same WenKai family as the labels.
    func pomoNumberFont(
        _ size: CGFloat,
        weight: Font.Weight = .regular,
        design: Font.Design = .default,
        monospaced: Bool = false
    ) -> some View {
        modifier(PomoNumberFontModifier(
            size: size,
            weight: weight,
            design: design,
            monospaced: monospaced
        ))
    }

    /// Letter spacing is an uppercase-Latin effect; Chinese text looks spaced out.
    func pomoTracking(_ value: CGFloat) -> some View {
        modifier(PomoTrackingModifier(value: value))
    }

    /// On macOS the app-wide appearance is driven by `NSApplication.shared.appearance`
    /// in `PomoViewModel.applyAppearance()`. Passing an optional `preferredColorScheme`
    /// here leaves the window stuck on the previous override when switching back to
    /// System, so only iOS uses the SwiftUI override.
    @ViewBuilder
    func pomoPreferredColorScheme(_ mode: AppearanceMode) -> some View {
        #if os(macOS)
        self
        #else
        self.preferredColorScheme(mode.colorScheme)
        #endif
    }
}

#if os(macOS)
private struct WindowSizeAccessor: NSViewRepresentable {
    let baseSize: CGSize
    let scale: CGFloat
    let pageKey: String
    let resizable: Bool

    final class Coordinator {
        weak var window: NSWindow?
        weak var view: NSView?
        var lastKey: String?
        var observer: NSObjectProtocol?
        var updateObserver: NSObjectProtocol?
        var exitObserver: NSObjectProtocol?
        var pendingFixedAfterExit = false
        var applying = false
        var target: NSSize = .zero
        var resizable = false
        var savedInsightsSize: NSSize?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    private final class PassthroughProbeView: NSView {
        var onWindowReady: (() -> Void)?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            onWindowReady?()
        }
    }

    func makeNSView(context: Context) -> NSView {
        let view = PassthroughProbeView()
        let coordinator = context.coordinator
        view.onWindowReady = { [weak view, weak coordinator] in
            guard let view, let coordinator else { return }
            DispatchQueue.main.async { attachAndApply(view, coordinator) }
        }
        DispatchQueue.main.async { attachAndApply(view, coordinator) }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        let key = "\(pageKey)@\(String(format: "%.3f", scale))@\(resizable)@\(baseSize.width)x\(baseSize.height)"
        guard context.coordinator.lastKey != key
                || context.coordinator.window !== nsView.window else { return }
        DispatchQueue.main.async { attachAndApply(nsView, context.coordinator) }
    }

    private func sanitize(window: NSWindow, _ coordinator: Coordinator) {
        guard !coordinator.applying, !coordinator.pendingFixedAfterExit else { return }
        coordinator.applying = true
        if window.styleMask.contains(.fullSizeContentView) {
            window.styleMask.remove(.fullSizeContentView)
        }
        if coordinator.resizable {
            if !window.styleMask.contains(.resizable) {
                window.styleMask.insert(.resizable)
            }
        } else if window.styleMask.contains(.resizable) {
            window.styleMask.remove(.resizable)
        }
        if !window.isMovable { window.isMovable = true }
        if window.titlebarAppearsTransparent { window.titlebarAppearsTransparent = false }
        if window.titlebarSeparatorStyle != .none { window.titlebarSeparatorStyle = .none }
        if window.titleVisibility != .hidden { window.titleVisibility = .hidden }
        coordinator.applying = false
    }

    private func attachAndApply(_ view: NSView, _ coordinator: Coordinator) {
        coordinator.view = view
        guard let window = view.window else { return }
        let key = "\(pageKey)@\(String(format: "%.3f", scale))@\(resizable)@\(baseSize.width)x\(baseSize.height)"
        let windowChanged = coordinator.window !== window
        let changed = coordinator.lastKey != key
        guard changed || windowChanged else { return }
        let target = NSSize(width: baseSize.width * scale, height: baseSize.height * scale)
        coordinator.target = target
        coordinator.resizable = resizable
        if windowChanged {
            coordinator.window = window
            if let observer = coordinator.observer {
                NotificationCenter.default.removeObserver(observer)
            }
            if let updateObserver = coordinator.updateObserver {
                NotificationCenter.default.removeObserver(updateObserver)
            }
            if let exitObserver = coordinator.exitObserver {
                NotificationCenter.default.removeObserver(exitObserver)
            }
            coordinator.observer = NotificationCenter.default.addObserver(
                forName: NSWindow.didResizeNotification,
                object: window,
                queue: .main
            ) { [weak coordinator] _ in
                guard let coordinator, let window = coordinator.window,
                      !coordinator.applying,
                      !coordinator.pendingFixedAfterExit else { return }
                let current = window.contentView?.bounds.size ?? window.frame.size
                if coordinator.resizable {
                    coordinator.savedInsightsSize = current
                    return
                }
                if abs(current.width - coordinator.target.width) > 0.5
                    || abs(current.height - coordinator.target.height) > 0.5 {
                    DispatchQueue.main.async { enforce(window, coordinator) }
                }
            }
            coordinator.updateObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didUpdateNotification,
                object: window,
                queue: .main
            ) { [weak coordinator] _ in
                guard let coordinator, let window = coordinator.window,
                      !coordinator.applying,
                      !coordinator.pendingFixedAfterExit else { return }
                if window.styleMask.contains(.fullSizeContentView)
                    || window.titleVisibility != .hidden
                    || window.titlebarSeparatorStyle != .none
                    || window.titlebarAppearsTransparent
                    || !window.isMovable {
                    DispatchQueue.main.async { sanitize(window: window, coordinator) }
                }
            }
            coordinator.exitObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didExitFullScreenNotification,
                object: window,
                queue: .main
            ) { [weak coordinator] _ in
                guard let coordinator, let window = coordinator.window,
                      coordinator.pendingFixedAfterExit else { return }
                coordinator.pendingFixedAfterExit = false
                DispatchQueue.main.async {
                    applyWindowLayout(window, coordinator, forceResize: true)
                }
            }
        }
        coordinator.lastKey = key
        if !resizable, window.styleMask.contains(.fullScreen) {
            coordinator.pendingFixedAfterExit = true
            DispatchQueue.main.async { [weak window] in
                guard let window, window.styleMask.contains(.fullScreen) else { return }
                window.toggleFullScreen(nil)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak coordinator] in
                guard let coordinator, let window = coordinator.window,
                      coordinator.pendingFixedAfterExit,
                      !window.styleMask.contains(.fullScreen) else { return }
                coordinator.pendingFixedAfterExit = false
                applyWindowLayout(window, coordinator, forceResize: true)
            }
            return
        }
        applyWindowLayout(window, coordinator, forceResize: changed || windowChanged)
    }

    private func applyWindowLayout(
        _ window: NSWindow, _ coordinator: Coordinator, forceResize: Bool
    ) {
        let target = coordinator.target
        let resizable = coordinator.resizable
        coordinator.applying = true
        window.styleMask.remove(.fullSizeContentView)
        window.titlebarAppearsTransparent = false
        window.titlebarSeparatorStyle = .none
        window.titleVisibility = .hidden
        window.isMovable = true
        window.isMovableByWindowBackground = false
        if resizable {
            window.styleMask.insert(.resizable)
            window.collectionBehavior.insert(.fullScreenPrimary)
            window.contentMinSize = target
            window.contentMaxSize = NSSize(width: 10000, height: 10000)
            window.standardWindowButton(.zoomButton)?.isEnabled = true
            if forceResize {
                let saved = coordinator.savedInsightsSize
                let restored: NSSize
                if let saved, saved.width >= target.width, saved.height >= target.height {
                    restored = saved
                } else {
                    restored = target
                }
                setWindowContentSize(window, restored)
            }
        } else {
            if window.styleMask.contains(.fullScreen) {
                coordinator.applying = false
                coordinator.pendingFixedAfterExit = true
                window.toggleFullScreen(nil)
                return
            }
            if window.isZoomed {
                window.zoom(nil)
            }
            window.styleMask.remove(.resizable)
            window.collectionBehavior.remove(.fullScreenPrimary)
            window.contentMinSize = target
            window.contentMaxSize = target
            window.standardWindowButton(.zoomButton)?.isEnabled = false
            if forceResize {
                setWindowContentSize(window, target)
            }
        }
        coordinator.applying = false
        DispatchQueue.main.async { [weak window] in
            guard let window else { return }
            window.titlebarSeparatorStyle = .none
        }
    }

    private func setWindowContentSize(_ window: NSWindow, _ target: NSSize) {
        let topLeft = NSPoint(x: window.frame.minX, y: window.frame.maxY)
        window.setContentSize(target)
        var frame = window.frame
        frame.origin.x = topLeft.x
        frame.origin.y = topLeft.y - frame.height
        window.setFrame(frame, display: true)
    }

    private func enforce(_ window: NSWindow, _ coordinator: Coordinator) {
        coordinator.applying = true
        window.styleMask.remove(.resizable)
        window.titlebarSeparatorStyle = .none
        window.contentMinSize = coordinator.target
        window.contentMaxSize = coordinator.target
        let current = window.contentView?.bounds.size ?? window.frame.size
        if abs(current.width - coordinator.target.width) > 0.5
            || abs(current.height - coordinator.target.height) > 0.5 {
            setWindowContentSize(window, coordinator.target)
        }
        coordinator.applying = false
    }
}

private extension View {
    func autoWindowSize(
        baseSize: CGSize, scale: CGFloat, pageKey: String, resizable: Bool
    ) -> some View {
        self.background(
            WindowSizeAccessor(
                baseSize: baseSize, scale: scale, pageKey: pageKey, resizable: resizable
            )
        )
    }
}
#else
private extension View {
    func autoWindowSize(
        baseSize: CGSize, scale: CGFloat, pageKey: String, resizable: Bool
    ) -> some View { self }
}
#endif

private struct GlassCard: ViewModifier {
    var padding: CGFloat = 16

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(
                .ultraThinMaterial,
                in: RoundedRectangle(cornerRadius: 22, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [.white.opacity(0.28), .white.opacity(0.04)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1
                    )
            )
            .shadow(color: .black.opacity(0.20), radius: 20, x: 0, y: 12)
    }
}

private extension View {
    func glassCard(padding: CGFloat = 16) -> some View {
        modifier(GlassCard(padding: padding))
    }
}

private struct IconBadge: View {
    let systemName: String
    let tint: Color

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: 30, height: 30)
            .background(tint.opacity(0.14), in: Circle())
    }
}

private struct SectionEyebrow: View {
    let text: String
    @Environment(\.pomoLanguage) private var language

    var body: some View {
        Text(language.isChinese ? text : text.uppercased())
            .pomoFont(10, chinese: 13, weight: .semibold, design: .rounded)
            .pomoTracking(1.6)
            .foregroundStyle(.secondary)
    }
}

private struct GlassSegmented<Item: Hashable>: View {
    let items: [Item]
    @Binding var selection: Item
    let label: (Item) -> String
    var focusedItem: Item? = nil
    var capturesFocus: ((Item) -> BackendFocus?)? = nil
    var labelFontSize: CGFloat? = nil
    var horizontalPadding: CGFloat? = nil
    var itemSpacing: CGFloat? = nil
    var liquidGlass: Bool = false
    @Namespace private var selectionNS
    @Environment(\.horizontalSizeClass) private var horizontalSize
    @Environment(\.pomoLanguage) private var language

    private var isPhone: Bool {
        #if os(iOS)
        return horizontalSize == .compact
        #else
        return false
        #endif
    }

    private var resolvedLabelFontSize: CGFloat {
        if language.isChinese { return max(labelFontSize ?? 13, 14) }
        return labelFontSize ?? (isPhone ? 14 : 13)
    }

    private var resolvedHorizontalPadding: CGFloat {
        language.isChinese ? max(horizontalPadding ?? 18, 14) : (horizontalPadding ?? 18)
    }

    private var resolvedItemSpacing: CGFloat {
        let fallback: CGFloat = isPhone ? 9 : 8
        return language.isChinese ? max(itemSpacing ?? fallback, 8) : (itemSpacing ?? fallback)
    }

    private var optionSwipeGesture: some Gesture {
        DragGesture(minimumDistance: 18, coordinateSpace: .global)
            .onEnded { value in
                #if os(iOS)
                guard isPhone, liquidGlass else { return }
                let screenWidth = UIScreen.main.bounds.width
                guard value.startLocation.x > 28,
                      value.startLocation.x < screenWidth - 28 else { return }
                guard abs(value.translation.width) > abs(value.translation.height),
                      abs(value.translation.width) > 34 else { return }
                guard let current = items.firstIndex(of: selection) else { return }
                let delta = value.translation.width > 0 ? 1 : -1
                let next = (current + delta + items.count) % items.count
                withAnimation(.spring(response: 0.36, dampingFraction: 0.78)) {
                    selection = items[next]
                }
                #endif
            }
    }

    @ViewBuilder
    private func liquidSelectionCapsule() -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            Capsule()
                .fill(PomoTheme.indigo.opacity(0.28))
                .glassEffect(
                    .regular.tint(PomoTheme.indigo.opacity(0.5)).interactive(),
                    in: Capsule()
                )
        } else {
            Capsule()
                .fill(PomoTheme.accent)
                .shadow(color: PomoTheme.indigo.opacity(0.35), radius: 8, y: 4)
        }
    }

    var body: some View {
        HStack(spacing: resolvedItemSpacing) {
            ForEach(items, id: \.self) { item in
                let focused = focusedItem == item
                Button {
                    withAnimation(.spring(response: 0.36, dampingFraction: 0.78)) {
                        selection = item
                    }
                } label: {
                    Text(label(item))
                        .pomoFont(resolvedLabelFontSize, weight: .semibold)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, resolvedHorizontalPadding)
                        .padding(.vertical, isPhone ? 14 : 9)
                        .foregroundStyle(
                            selection == item
                                ? Color.white
                                : Color.primary.opacity(liquidGlass ? 0.78 : 0.72)
                        )
                        .background {
                            if liquidGlass {
                                if selection == item {
                                    liquidSelectionCapsule()
                                        .matchedGeometryEffect(id: "liquidSelection", in: selectionNS)
                                }
                            } else if selection == item {
                                Capsule()
                                    .fill(PomoTheme.accent)
                                    .shadow(color: PomoTheme.indigo.opacity(0.35), radius: 8, y: 4)
                            } else {
                                Capsule().fill(.white.opacity(0.03))
                            }
                        }
                        .overlay {
                            if !liquidGlass {
                                Capsule().strokeBorder(
                                    focused
                                        ? PomoTheme.teal
                                        : (selection == item
                                            ? Color.white.opacity(0.18)
                                            : Color.primary.opacity(0.10)),
                                    lineWidth: focused ? 2 : 0.75
                                )
                            } else if focused {
                                Capsule().strokeBorder(PomoTheme.teal, lineWidth: 2)
                            }
                        }
                        .shadow(color: focused ? PomoTheme.teal.opacity(0.35) : .clear, radius: 5)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .modifier(BackendFocusFrameModifier(focus: capturesFocus?(item)))
            }
        }
        .padding(5)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay {
            if !liquidGlass {
                Capsule().strokeBorder(.white.opacity(0.12), lineWidth: 1)
            }
        }
        .simultaneousGesture(optionSwipeGesture)
    }
}

public struct PomoRootView: View {
    @ObservedObject var vm: PomoViewModel
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.horizontalSizeClass) private var horizontalSize

    public init(vm: PomoViewModel) {
        self.vm = vm
    }

    private var currentPageKey: String {
        if vm.showConfig { return "settings" }
        return vm.tab == .timer ? "timer" : "insights"
    }

    private var baseWindowSize: CGSize {
        vm.windowSize(for: currentPageKey)
    }

    @ViewBuilder
    private var pageContent: some View {
        if vm.hasConflicts {
            ConflictResolutionView(vm: vm)
        } else if vm.showConfig {
            ConfigView(vm: vm)
        } else {
            mainContent
        }
    }

    @ViewBuilder
    private var rootBody: some View {
        #if os(macOS)
        GeometryReader { geo in
            pageContent
                .frame(
                    width: max(1, geo.size.width / vm.uiScale),
                    height: max(1, geo.size.height / vm.uiScale),
                    alignment: .topLeading
                )
                .scaleEffect(vm.uiScale, anchor: .topLeading)
        }
        .autoWindowSize(
            baseSize: baseWindowSize,
            scale: vm.uiScale,
            pageKey: currentPageKey,
            resizable: currentPageKey == "insights"
        )
        #else
        ZStack {
            PomoTheme.background(colorScheme)
                .ignoresSafeArea()
            GeometryReader { geo in
                let scale = vm.uiScale
                Group {
                    #if os(iOS)
                    if horizontalSize == .compact && !vm.hasConflicts {
                        PomoIOSRootView(vm: vm)
                            .id(colorScheme)
                    } else {
                        pageContent
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    #else
                    pageContent
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    #endif
                }
                .frame(
                    width: max(1, geo.size.width / scale),
                    height: max(1, geo.size.height / scale),
                    alignment: .topLeading
                )
                .scaleEffect(scale, anchor: .topLeading)
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            }
        }
        #endif
    }

    public var body: some View {
        rootBody
            .pomoPreferredColorScheme(vm.appearanceMode)
            .overlay {
                if vm.firstRunStatePrompt {
                    FirstRunStatePromptView(vm: vm)
                        .transition(.opacity)
                }
            }
            .animation(.spring(response: 0.34, dampingFraction: 0.86), value: vm.firstRunStatePrompt)
            .alert(vm.language.text("Session finished", "计时结束"), isPresented: $vm.showCompletionAlert) {
                Button(vm.language.text("OK", "确定"), role: .cancel) {}
            } message: {
                Text(vm.language.text("Your timer has finished.", "本次计时已结束。"))
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    vm.applyAppearance()
                    vm.checkForConflicts()
                    vm.refreshAll()
                    vm.syncNow(showBanner: false)
                }
            }
            .pomoLanguageEnvironment(vm.language)
    }

    private var mainContent: some View {
        ZStack {
            PomoTheme.background(colorScheme)
            if vm.tab == .timer {
                TimerView(vm: vm)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(.opacity)
            } else {
                BackendView(vm: vm)
                    .transition(.opacity)
            }
        }
        .animation(.spring(response: 0.40, dampingFraction: 0.87), value: vm.tab)
    }
}


#if os(iOS)
// MARK: - Native iOS root

private enum IOSTab: Hashable {
    case timer
    case statistics
    case lookup
    case settings
}

private struct PomoIOSRootView: View {
    @ObservedObject var vm: PomoViewModel
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.pomoLanguage) private var language
    @State private var draftState = "vacation"
    @State private var draftAppearance: AppearanceMode = .system
    @State private var draftInterfaceSize: InterfaceSize = .medium
    @State private var showInsightsFilter = false
    @Namespace private var tabNS

    private var selection: IOSTab {
        if vm.showConfig { return .settings }
        if vm.tab == .timer { return .timer }
        return vm.backendTab == .statistics ? .statistics : .lookup
    }

    private var title: String {
        switch selection {
        case .timer: return language.text("Timer", "计时")
        case .statistics: return language.text("Focus distribution", "专注分布")
        case .lookup: return language.text("Sessions", "查询")
        case .settings: return language.text("Settings", "设置")
        }
    }

    private var eyebrow: String? {
        switch selection {
        case .timer: return nil
        case .statistics: return language.text("Statistics", "统计")
        case .lookup: return language.text("Lookup", "记录")
        case .settings: return language.text("Configuration", "配置")
        }
    }

    private var hasUnsavedChanges: Bool {
        draftState != vm.state
            || draftAppearance != vm.appearanceMode
            || draftInterfaceSize != vm.interfaceSize
    }

    private func apply(_ tab: IOSTab) {
        switch tab {
        case .timer:
            vm.showConfig = false
            vm.tab = .timer
            showInsightsFilter = false
        case .statistics:
            vm.showConfig = false
            vm.tab = .backend
            vm.backendTab = .statistics
            showInsightsFilter = false
        case .lookup:
            vm.showConfig = false
            vm.tab = .backend
            vm.backendTab = .lookup
            showInsightsFilter = false
        case .settings:
            vm.showConfig = true
            showInsightsFilter = false
        }
    }

    private func loadDrafts() {
        draftState = vm.state
        draftAppearance = vm.appearanceMode
        draftInterfaceSize = vm.interfaceSize
    }

    private func saveDrafts() {
        if draftState != vm.state { vm.setState(draftState) }
        if draftAppearance != vm.appearanceMode { vm.setAppearance(draftAppearance) }
        if draftInterfaceSize != vm.interfaceSize { vm.setInterfaceSize(draftInterfaceSize) }
    }

    private var saveButton: some View {
        Button {
            saveDrafts()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "square.and.arrow.down")
                    .font(.system(size: 13, weight: .semibold))
                Text(language.text("Save", "保存"))
                    .pomoFont(15, weight: .semibold)
            }
            .padding(.horizontal, 22)
            .frame(height: 44)
            .foregroundStyle(.white)
            .background(PomoTheme.accent, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private var queryOnEnterToggle: some View {
        let tab = vm.backendTab
        return HStack(spacing: 4) {
            Text(language.text("On enter", "进入页面时"))
                .pomoFont(11, weight: .semibold)
                .foregroundStyle(.secondary)
            Toggle(language.text("Query on enter", "进入页面时查询"), isOn: Binding(
                get: { vm.queryOnEnter(for: tab) },
                set: { vm.setQueryOnEnter($0, for: tab) }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .tint(PomoTheme.indigo)
            .accessibilityLabel(language.text("Query on enter", "进入页面时查询"))
        }
        .fixedSize()
    }

    private var tabs: [IOSTab] {
        [.timer, .statistics, .lookup, .settings]
    }

    private func tabIcon(_ tab: IOSTab) -> String {
        switch tab {
        case .timer: return "timer"
        case .statistics: return "chart.bar.fill"
        case .lookup: return "list.bullet.rectangle"
        case .settings: return "gearshape.fill"
        }
    }

    private func tabLabel(_ tab: IOSTab) -> String {
        switch tab {
        case .timer: return language.text("Timer", "计时")
        case .statistics: return language.text("Statistics", "统计")
        case .lookup: return language.text("Lookup", "查询")
        case .settings: return language.text("Settings", "设置")
        }
    }

    @ViewBuilder
    private var tabSelectionCapsule: some View {
        if #available(iOS 26.0, *) {
            Capsule()
                .fill(PomoTheme.indigo.opacity(0.16))
                .glassEffect(
                    .regular.tint(PomoTheme.indigo.opacity(0.40)).interactive(),
                    in: Capsule()
                )
        } else {
            Capsule()
                .fill(PomoTheme.accent)
                .shadow(color: PomoTheme.indigo.opacity(0.35), radius: 8, y: 4)
        }
    }

    private var selectedTabForeground: Color {
        if #available(iOS 26.0, *) { return PomoTheme.indigo }
        return .white
    }

    private func tabButton(_ tab: IOSTab) -> some View {
        let selected = selection == tab
        return Button {
            withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
                apply(tab)
            }
        } label: {
            VStack(spacing: 3) {
                Image(systemName: tabIcon(tab))
                    .font(.system(size: 18, weight: .semibold))
                Text(tabLabel(tab))
                    .pomoFont(10, weight: .semibold)
                    .lineLimit(1)
            }
            .foregroundStyle(selected ? selectedTabForeground : Color.primary.opacity(0.75))
            .frame(minWidth: language.width(78, 82))
            .frame(height: 48)
            .background {
                if selected {
                    tabSelectionCapsule
                        .matchedGeometryEffect(id: "iosTabSelection", in: tabNS)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tabLabel(tab))
    }

    private var iosTabBar: some View {
        HStack(spacing: 2) {
            ForEach(tabs, id: \.self) { tab in
                tabButton(tab)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.10), lineWidth: 1))
        .shadow(color: .black.opacity(0.25), radius: 16, y: 8)
        .padding(.bottom, 8)
    }

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                IOSPageHeader(eyebrow: eyebrow, title: title) {
                    if selection == .settings && hasUnsavedChanges {
                        saveButton
                    } else if selection == .statistics || selection == .lookup {
                        queryOnEnterToggle
                    }
                }
                Group {
                    switch selection {
                    case .timer:
                        IOSTimerView(vm: vm)
                    case .statistics, .lookup:
                        IOSInsightsView(
                            vm: vm,
                            tab: vm.backendTab,
                            showControls: $showInsightsFilter
                        )
                    case .settings:
                        IOSSettingsView(
                            vm: vm,
                            draftState: $draftState,
                            draftAppearance: $draftAppearance,
                            draftInterfaceSize: $draftInterfaceSize
                        )
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                iosTabBar
            }
        }
        .onAppear {
            loadDrafts()
            vm.applyAppearance()
        }
        .onChange(of: selection) { _, tab in
            if tab == .settings { loadDrafts() }
        }
        .onChange(of: vm.backendTab) { _, _ in
            showInsightsFilter = false
        }
    }
}

private struct IOSPageHeader<Trailing: View>: View {
    let eyebrow: String?
    let title: String
    let trailing: () -> Trailing
    @Environment(\.pomoLanguage) private var language

    init(
        eyebrow: String? = nil,
        title: String,
        @ViewBuilder trailing: @escaping () -> Trailing
    ) {
        self.eyebrow = eyebrow
        self.title = title
        self.trailing = trailing
    }

    private var titleLineHeight: CGFloat {
        let font: UIFont? = (language.isChinese && PomoFontSupport.fontAvailable)
            ? UIFont(name: PomoFontSupport.chineseFontName, size: 32)
            : nil
        return ceil((font ?? UIFont.systemFont(ofSize: 34, weight: .bold)).lineHeight)
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack(alignment: .bottom, spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    if let eyebrow {
                        SectionEyebrow(text: eyebrow)
                    } else {
                        SectionEyebrow(text: "A")
                            .opacity(0)
                            .accessibilityHidden(true)
                    }
                    Text(title)
                        .pomoFont(34, chinese: 32, weight: .bold, design: .rounded)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(minHeight: titleLineHeight, alignment: .leading)
                }
                Spacer(minLength: 8)
                trailing()
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
            Rectangle()
                .fill(Color.primary.opacity(0.22))
                .frame(height: 0.5)
        }
    }
}

private extension IOSPageHeader where Trailing == EmptyView {
    init(eyebrow: String? = nil, title: String) {
        self.init(eyebrow: eyebrow, title: title) { EmptyView() }
    }
}

private struct TimerPickerWidthKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

// MARK: - iOS Timer

private struct IOSTimerView: View {
    @ObservedObject var vm: PomoViewModel
    @ObservedObject private var clock: PomoClock
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.pomoLanguage) private var language
    @State private var editingKind: MetaKind?
    @State private var dragStartDuration: Double?
    @State private var pickerWidth: CGFloat = 338
    private let presets: [Double] = [15, 25, 45, 50, 90]

    init(vm: PomoViewModel) {
        self.vm = vm
        self._clock = ObservedObject(wrappedValue: vm.clock)
    }

    var body: some View {
        ZStack {
            GeometryReader { geo in
                let availableWidth = max(0, geo.size.width - 32)
                let rowWidth = min(
                    availableWidth,
                    max(pickerWidth, (pickerWidth + availableWidth) / 2)
                )
                let metaWidth = min(
                    availableWidth,
                    max(rowWidth, (rowWidth + availableWidth) / 2)
                )
                ScrollView {
                    VStack(spacing: 0) {
                        ringView
                        Spacer().frame(height: 80)
                        durationPicker
                            .fixedSize()
                            .background(
                                GeometryReader { proxy in
                                    Color.clear.preference(
                                        key: TimerPickerWidthKey.self,
                                        value: proxy.size.width
                                    )
                                }
                            )
                            .opacity(vm.active == nil ? 1 : 0)
                            .allowsHitTesting(vm.active == nil)
                            .accessibilityHidden(vm.active != nil)
                        Spacer().frame(height: 24)
                        actionRow
                            .frame(width: metaWidth > 0 ? metaWidth : nil)
                        Spacer().frame(height: 12)
                        metaRow
                            .frame(width: metaWidth > 0 ? metaWidth : nil)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 16)
                    .frame(minHeight: geo.size.height, alignment: .center)
                    .onPreferenceChange(TimerPickerWidthKey.self) { width in
                        if width > 0 { pickerWidth = width }
                    }
                }
                .scrollIndicators(.hidden)
                .pomoHideScrollEdgeEffects()
            }
        }
        .sheet(item: $editingKind) { kind in
            IOSMetaPickerSheet(vm: vm, kind: kind)
        }
    }

    private var ringProgress: Double {
        if let active = vm.active {
            return active.flow ? 1 : max(0.005, vm.progress)
        }
        return 1
    }

    private var ringView: some View {
        let ringSize: CGFloat = 268
        let ringWidth: CGFloat = 12
        return ZStack {
            Circle()
                .stroke(.white.opacity(0.08), lineWidth: ringWidth)
            Circle()
                .trim(from: 0, to: ringProgress)
                .stroke(
                    PomoTheme.accent,
                    style: StrokeStyle(lineWidth: ringWidth, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 0.3), value: ringProgress)
            if let active = vm.active {
                VStack(spacing: 4) {
                    Text(active.flow ? language.text("FLOW", "心流") : language.text("REMAINING", "剩余"))
                        .pomoFont(12, weight: .semibold)
                        .pomoTracking(1.8)
                        .foregroundStyle(.secondary)
                    Text(
                        active.flow
                            ? PomoFormat.clock(vm.elapsedSeconds)
                            : PomoFormat.clock(vm.remainingSeconds ?? 0)
                    )
                    .pomoNumberFont(46, weight: .bold, design: .rounded)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    Text(
                        active.flow
                            ? language.text("elapsed", "已计时")
                            : language.text("of \(PomoFormat.minutes(active.targetMinutes))", "共 \(PomoFormat.minutes(active.targetMinutes, language: .chinese))")
                    )
                    .pomoFont(13, weight: .medium)
                    .foregroundStyle(.secondary)
                }
            } else {
                Text(language.text("DURATION", "时长"))
                    .pomoFont(12, chinese: 15, weight: .semibold)
                    .pomoTracking(1.8)
                    .foregroundStyle(.secondary)
                    .offset(y: -ringSize * 0.18)
                pomoMinutesText(vm.selectedDuration, language: language, size: 46)
                    .contentTransition(.numericText())
            }
        }
        .frame(width: ringSize, height: ringSize)
        .contentShape(Circle())
        .simultaneousGesture(dialDrag)
    }

    private var dialDrag: some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { value in
                guard vm.active == nil else { return }
                let horizontal = value.translation.width
                let vertical = value.translation.height
                guard abs(vertical) > abs(horizontal) else { return }
                if dragStartDuration == nil {
                    dragStartDuration = vm.selectedDuration
                }
                let minutes = (dragStartDuration ?? vm.selectedDuration) - Double(vertical) / 6.0
                vm.setSelectedDuration(minutes)
            }
            .onEnded { _ in
                dragStartDuration = nil
            }
    }

    private var durationPicker: some View {
        ViewThatFits(in: .horizontal) {
            durationControlsRow(presets)
            durationControlsRow([25, 45, 50])
            durationControlsRow([25, 50])
        }
    }

    private func durationControlsRow(_ values: [Double]) -> some View {
        HStack(spacing: 8) {
            stepButton("minus") {
                vm.setSelectedDuration(vm.selectedDuration - 5)
            }
            ForEach(values, id: \.self) { preset in
                let selected = vm.selectedDuration == preset
                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                        vm.setSelectedDuration(preset)
                    }
                } label: {
                    Text("\(Int(preset))")
                        .pomoNumberFont(15, weight: .semibold, monospaced: true)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .foregroundStyle(
                            selected ? Color.white : Color.primary.opacity(0.72)
                        )
                        .background {
                            if selected {
                                Capsule().fill(PomoTheme.accent)
                            } else {
                                Capsule().fill(.white.opacity(0.04))
                            }
                        }
                        .overlay(
                            Capsule().strokeBorder(
                                selected
                                    ? Color.white.opacity(0.16)
                                    : Color.primary.opacity(0.10),
                                lineWidth: 0.75
                            )
                        )
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            stepButton("plus") {
                vm.setSelectedDuration(vm.selectedDuration + 5)
            }
        }
    }

    private func stepButton(_ systemName: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 16, weight: .bold))
                .frame(width: 40, height: 40)
                .background(.ultraThinMaterial, in: Circle())
                .overlay(
                    Circle().strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.75)
                )
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
    }

    private var actionRow: some View {
        HStack(spacing: 10) {
            if vm.isRunning {
                Button {
                    vm.stop(discard: false)
                } label: {
                    Label(language.text("Stop", "停止"), systemImage: "stop.fill")
                        .pomoFont(16, weight: .semibold)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 15)
                        .foregroundStyle(.white)
                        .background(PomoTheme.danger, in: Capsule())
                        .shadow(color: PomoTheme.rose.opacity(0.35), radius: 12, y: 6)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)

                Button {
                    vm.stop(discard: true)
                } label: {
                    Text(language.text("Discard", "放弃"))
                        .pomoFont(16, weight: .semibold)
                        .frame(width: language.width(136, 148))
                        .padding(.vertical, 15)
                        .background(.ultraThinMaterial, in: Capsule())
                        .overlay(
                            Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
                        )
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            } else {
                Button {
                    vm.start()
                } label: {
                    Label(language.text("Start", "开始"), systemImage: "play.fill")
                        .pomoFont(16, weight: .semibold)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 15)
                        .foregroundStyle(.white)
                        .background(PomoTheme.accent, in: Capsule())
                        .shadow(color: PomoTheme.indigo.opacity(0.40), radius: 14, y: 7)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)

                Button {
                    vm.startFlow()
                } label: {
                    Text(language.text("Flow", "心流"))
                        .pomoFont(16, weight: .semibold)
                        .frame(width: language.width(136, 148))
                        .padding(.vertical, 15)
                        .background(.ultraThinMaterial, in: Capsule())
                        .overlay(
                            Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
                        )
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var metaRow: some View {
        GeometryReader { geo in
            let spacing: CGFloat = 10
            let total = max(0, geo.size.width - spacing)
            HStack(spacing: spacing) {
                metaPill(kind: .tag, value: vm.displayTag, width: total * 0.44)
                metaPill(kind: .mark, value: vm.displayMark, width: total * 0.56)
            }
        }
        .frame(height: 46)
    }

    private func metaPill(kind: MetaKind, value: String?, width: CGFloat) -> some View {
        let hasValue = value?.isEmpty == false
        return Button {
            editingKind = kind
        } label: {
            HStack(spacing: 10) {
                Image(systemName: kind.icon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(PomoTheme.indigo)
                if let value, !value.isEmpty {
                    Text(value)
                        .pomoFont(14, weight: .semibold)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .foregroundStyle(Color.primary)
                } else {
                    Text(language.isChinese
                        ? (kind == .tag ? "标签" : "备注")
                        : (kind == .tag ? "TAG" : "MARK"))
                        .pomoFont(11, weight: .semibold)
                        .pomoTracking(0.8)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 2)
            }
            .padding(.horizontal, 14)
            .frame(width: width, height: 46)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(
                Capsule().strokeBorder(
                    hasValue ? PomoTheme.indigo.opacity(0.45) : Color.white.opacity(0.10),
                    lineWidth: 1
                )
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

private struct IOSMetaPickerSheet: View {
    @ObservedObject var vm: PomoViewModel
    let kind: MetaKind
    @Environment(\.dismiss) private var dismiss
    @Environment(\.pomoLanguage) private var language
    @State private var query = ""

    private var items: [String] {
        kind == .tag ? vm.tags.map(\.name) : vm.marks.map(\.name)
    }

    private var current: String? {
        kind == .tag ? vm.displayTag : vm.displayMark
    }

    private var trimmed: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var filtered: [String] {
        guard !trimmed.isEmpty else { return items }
        return items
            .compactMap { item -> (String, Int)? in
                guard let score = fuzzyMatch(trimmed, item) else { return nil }
                return (item, score)
            }
            .sorted { lhs, rhs in
                if lhs.1 == rhs.1 {
                    return lhs.0.localizedCaseInsensitiveCompare(rhs.0) == .orderedAscending
                }
                return lhs.1 > rhs.1
            }
            .map(\.0)
    }

    private var canCreate: Bool {
        !trimmed.isEmpty
            && trimmed.count <= PomoDatabase.maxCategoryLength
            && !items.contains { $0.caseInsensitiveCompare(trimmed) == .orderedSame }
    }

    private func select(_ value: String?) {
        if kind == .tag { vm.setTag(value) } else { vm.setMark(value) }
        dismiss()
    }

    var body: some View {
        NavigationStack {
            List {
                if current != nil {
                    Section {
                        Button(role: .destructive) {
                            select(nil)
                        } label: {
                            Label(
                                kind == .tag
                                    ? language.text("Clear tag", "清除标签")
                                    : language.text("Clear mark", "清除备注"),
                                systemImage: "xmark.circle"
                            )
                            .pomoFont(16)
                        }
                    }
                }
                if canCreate {
                    Section {
                        Button {
                            select(trimmed)
                        } label: {
                            Label(
                                language.text("Create \"\(trimmed)\"", "创建“\(trimmed)”"),
                                systemImage: "plus.circle.fill"
                            )
                            .pomoFont(16)
                        }
                    }
                }
                Section {
                    if filtered.isEmpty {
                        let emptyText: String = kind == .tag
                            ? language.text("No tags yet", "还没有标签")
                            : language.text("No marks yet", "还没有备注")
                        Text(items.isEmpty ? emptyText : language.text("No matches", "无匹配"))
                            .pomoFont(16)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(filtered, id: \.self) { item in
                            Button {
                                select(item)
                            } label: {
                                HStack {
                                    Text(item)
                                        .pomoFont(16)
                                        .foregroundStyle(Color.primary)
                                    Spacer()
                                    if item == current {
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(PomoTheme.indigo)
                                    }
                                }
                            }
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) {
                                    vm.deleteCatalogItem(
                                        kind: kind == .tag ? "tag" : "mark",
                                        value: item
                                    )
                                } label: {
                                    Label(language.text("Delete", "删除"), systemImage: "trash")
                                        .pomoFont(15)
                                }
                            }
                        }
                    }
                } header: {
                    Text(kind == .tag ? language.text("Tags", "标签") : language.text("Marks", "备注"))
                        .pomoFont(13, weight: .semibold)
                }
            }
            .searchable(
                text: $query,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: kind == .tag
                    ? language.text("Search or create a tag", "搜索或创建标签")
                    : language.text("Search or create a mark", "搜索或创建备注")
            )
            .navigationTitle(kind == .tag ? language.text("Tag", "标签") : language.text("Mark", "备注"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(language.text("Cancel", "取消")) { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

// MARK: - iOS Insights

private struct IOSInsightsView: View {
    @ObservedObject var vm: PomoViewModel
    let tab: BackendTab
    @Binding var showControls: Bool
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.pomoLanguage) private var language
    @State private var filterPicker: FilterKind?
    @State private var confirmDelete = false

    private var activeTab: BackendTab { tab }

    private var filterBinding: Binding<PomoFilter> {
        activeTab == .statistics ? $vm.daysFilter : $vm.lookupFilter
    }

    private var lookupTotalMinutes: Double {
        vm.lookupRows.reduce(0) { $0 + $1.minutes }
    }

    private var groupedLookupRows: [(day: Date, rows: [PomoRow])] {
        let calendar = Calendar.current
        let grouped = Dictionary(grouping: vm.lookupRows) { row in
            calendar.startOfDay(for: row.at)
        }
        return grouped
            .map { (day: $0.key, rows: $0.value) }
            .sorted { $0.day > $1.day }
    }

    var body: some View {
        ZStack(alignment: .top) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Color.clear.frame(height: 48)
                    if activeTab == .statistics {
                        statisticsContent
                    } else {
                        lookupContent
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 24)
            }
            .refreshable {
                vm.refreshBackend(activeTab)
            }
            .scrollIndicators(.hidden)
            .pomoHideScrollEdgeEffects()

            if showControls {
                Color.black.opacity(0.001)
                    .contentShape(Rectangle())
                    .onTapGesture { collapseControls() }
            }

            HStack(spacing: 0) {
                controlsPanel
                if !showControls {
                    Spacer(minLength: 0)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
        }
        .onAppear { syncVisibility() }
        .onChange(of: vm.tab) { _, _ in syncVisibility() }
        .onChange(of: vm.showConfig) { _, _ in syncVisibility() }
        .onChange(of: vm.backendTab) { _, _ in syncVisibility() }
        .sheet(item: $filterPicker) { kind in
            switch kind {
            case .tag, .mark:
                IOSFilterPickerSheet(vm: vm, kind: kind, filter: filterBinding)
            case .at:
                IOSDateRangeSheet(vm: vm, filter: filterBinding)
            }
        }
        .confirmationDialog(
            language.text(
                "Delete \(vm.selectedRowIDs.count) selected sessions?",
                "删除所选 \(vm.selectedRowIDs.count) 条记录？"
            ),
            isPresented: $confirmDelete,
            titleVisibility: .visible
        ) {
            Button(language.text("Delete", "删除"), role: .destructive) {
                vm.deleteSelectedRows()
            }
            Button(language.text("Cancel", "取消"), role: .cancel) {}
        } message: {
            Text(language.text(
                "This removes the selected rows and subtracts folded minutes from days.",
                "将删除所选记录，并从对应日期中扣除已折算时长。"
            ))
        }
    }

    private func collapseControls() {
        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
            showControls = false
        }
    }

    private func syncVisibility() {
        guard vm.tab == .backend, !vm.showConfig, vm.backendTab == activeTab else { return }
        vm.enterBackend(activeTab)
    }

    private func atText(_ filter: PomoFilter) -> String {
        if let start = filter.atStart, let end = filter.atEnd {
            return "\(PomoFormat.shortDate(start, language: language)) – \(PomoFormat.shortDate(end, language: language))"
        }
        if let days = filter.lastDays {
            if days == 1 { return language.text("1 day", "1 天") }
            return language.text("\(Int(days)) days", "\(Int(days)) 天")
        }
        return language.text("All time", "全部时间")
    }

    private var controlsSummary: String {
        let filter = filterBinding.wrappedValue
        var parts: [String] = []
        if let tag = filter.tag {
            parts.append(tag.isEmpty ? language.text("Untagged", "无标签") : "#\(tag)")
        }
        if let mark = filter.mark {
            parts.append(mark.isEmpty ? language.text("Unmarked", "无备注") : mark)
        }
        parts.append(atText(filter))
        if activeTab == .statistics {
            if vm.showCluster {
                parts.append(vm.cluster == .tag
                    ? language.text("By tag", "按标签")
                    : language.text("By mark", "按备注"))
            }
            if vm.showStateBreakdown {
                parts.append(language.text("State", "状态"))
            }
        }
        return parts.joined(separator: " · ")
    }

    private var filterPillsRow: some View {
        let filter = filterBinding.wrappedValue
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Button { filterPicker = .tag } label: {
                    FilterPill(
                        title: language.text("Tag", "标签"),
                        value: filter.tag == nil
                            ? language.text("All", "全部")
                            : (filter.tag?.isEmpty == true
                                ? language.text("Untagged", "无标签")
                                : filter.tag ?? language.text("All", "全部")),
                        icon: "tag.fill",
                        active: filter.tag != nil
                    )
                }
                .buttonStyle(.plain)
                Button { filterPicker = .mark } label: {
                    FilterPill(
                        title: language.text("Mark", "备注"),
                        value: filter.mark == nil
                            ? language.text("All", "全部")
                            : (filter.mark?.isEmpty == true
                                ? language.text("Unmarked", "无备注")
                                : filter.mark ?? language.text("All", "全部")),
                        icon: "text.alignleft",
                        active: filter.mark != nil
                    )
                }
                .buttonStyle(.plain)
                Button { filterPicker = .at } label: {
                    FilterPill(
                        title: language.text("At", "时间"),
                        value: atText(filter),
                        icon: "calendar",
                        active: filter.atStart != nil || filter.atEnd != nil
                    )
                }
                .buttonStyle(.plain)
            }
            .padding(.vertical, 2)
        }
    }

    private func capsuleToggle(
        title: String,
        icon: String,
        isOn: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .pomoFont(11, weight: .semibold)
                    .foregroundStyle(isOn ? Color.white.opacity(0.85) : PomoTheme.indigo)
                Text(title)
                    .pomoFont(12, weight: .semibold)
                    .foregroundStyle(isOn ? Color.white : Color.primary.opacity(0.86))
            }
            .padding(.horizontal, language.width(12, 16))
            .frame(height: 44)
            .background {
                if isOn {
                    Capsule().fill(PomoTheme.accent)
                } else {
                    Capsule().fill(.ultraThinMaterial)
                }
            }
            .overlay(
                Capsule().strokeBorder(
                    isOn ? Color.white.opacity(0.16) : Color.primary.opacity(0.10),
                    lineWidth: 0.75
                )
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var clusterGroup: some View {
        capsuleToggle(
            title: language.text("Cluster", "分组"),
            icon: vm.showCluster ? "checkmark.circle.fill" : "plus.circle",
            isOn: vm.showCluster
        ) {
            withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                vm.showCluster.toggle()
            }
        }
        if vm.showCluster {
            GlassSegmented(
                items: ClusterDimension.allCases,
                selection: Binding(
                    get: { vm.cluster },
                    set: { vm.setCluster($0) }
                ),
                label: { $0 == .tag ? language.text("Tag", "标签") : language.text("Mark", "备注") },
                labelFontSize: 12,
                liquidGlass: true
            )
        }
    }

    @ViewBuilder
    private var stateGroup: some View {
        capsuleToggle(
            title: language.text("State clustering", "按状态分组"),
            icon: vm.showStateBreakdown ? "checkmark.circle.fill" : "plus.circle",
            isOn: vm.showStateBreakdown
        ) {
            withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                vm.showStateBreakdown.toggle()
            }
        }
        if vm.showStateBreakdown {
            capsuleToggle(
                title: language.text("Split weekends", "周末单独显示"),
                icon: vm.splitWeekends ? "checkmark.circle.fill" : "circle",
                isOn: vm.splitWeekends
            ) {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                    vm.setSplitWeekends(!vm.splitWeekends)
                }
            }
        }
    }

    private var clusterControls: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                clusterGroup
                stateGroup
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    clusterGroup
                    Spacer(minLength: 0)
                }
                HStack(spacing: 8) {
                    stateGroup
                    Spacer(minLength: 0)
                }
            }
        }
    }

    private var controlsPanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
                    showControls.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: showControls ? "chevron.up" : "chevron.down")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text(language.text("Filter", "筛选"))
                        .pomoFont(13, chinese: 15, weight: .semibold)
                        .frame(minWidth: language.width(0, 44))
                    if !showControls {
                        Text(controlsSummary)
                            .pomoFont(11, weight: .medium)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .padding(.leading, 4)
                            .frame(maxWidth: language.width(190, 240), alignment: .leading)
                    }
                }
                .frame(maxWidth: showControls ? .infinity : nil, alignment: .leading)
                .padding(.horizontal, showControls ? 14 : 2)
                .frame(height: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(
                showControls
                    ? language.text("Hide filters", "隐藏筛选")
                    : language.text("Show filters", "显示筛选")
            )

            if showControls {
                VStack(alignment: .leading, spacing: 10) {
                    filterPillsRow
                    if activeTab == .statistics {
                        clusterControls
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 2)
                .padding(.bottom, 14)
                .transition(.opacity)
            }
        }
        .frame(maxWidth: showControls ? .infinity : nil, alignment: .leading)
        .fixedSize(horizontal: !showControls, vertical: false)
        .background {
            if showControls {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(.ultraThinMaterial)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: showControls ? 18 : 0, style: .continuous))
        .overlay {
            if showControls {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            }
        }
        .shadow(color: showControls ? .black.opacity(0.18) : .clear, radius: 16, y: 8)
    }

    @ViewBuilder
    private var statisticsContent: some View {
        if !vm.showCluster && !vm.showStateBreakdown {
            PomoEmptyState(
                title: language.text("No breakdown selected", "未选择分布"),
                systemImage: "chart.bar",
                message: language.text(
                    "Turn on Cluster or State clustering.",
                    "请开启“分组”或“按状态分组”。"
                )
            )
        } else if !vm.hasStatsQuery {
            PomoEmptyState(
                title: language.text("No statistics loaded", "尚未加载统计"),
                systemImage: "chart.bar",
                message: language.text("Pull down to refresh.", "下拉刷新。")
            )
        } else if vm.showStateBreakdown {
            if vm.stateRows.isEmpty {
                PomoEmptyState(
                    title: language.text("No finished sessions", "没有已完成记录"),
                    systemImage: "tray",
                    message: language.text(
                        "No finished sessions in this window.",
                        "当前范围内没有已完成记录。"
                    )
                )
            } else {
                ForEach(vm.stateRows) { row in
                    SummaryCard(row: row, isState: true)
                }
            }
        } else if vm.showCluster {
            if vm.clusterRows.isEmpty {
                PomoEmptyState(
                    title: language.text("No finished sessions", "没有已完成记录"),
                    systemImage: "tray",
                    message: language.text(
                        "No finished sessions in this window.",
                        "当前范围内没有已完成记录。"
                    )
                )
            } else {
                ForEach(vm.clusterRows) { row in
                    SummaryCard(row: row, isState: false)
                }
            }
        }
    }

    @ViewBuilder
    private var lookupContent: some View {
        if !vm.hasLookupQuery {
            PomoEmptyState(
                title: language.text("No sessions loaded", "尚未加载记录"),
                systemImage: "list.bullet.rectangle",
                message: language.text("Pull down to refresh.", "下拉刷新。")
            )
        } else if vm.lookupRows.isEmpty {
            PomoEmptyState(
                title: language.text("No matching sessions", "没有匹配的记录"),
                systemImage: "tray",
                message: language.text(
                    "Try widening the filter or date range.",
                    "尝试放宽筛选或时间范围。"
                )
            )
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Text(language.text(
                    "\(vm.lookupRows.count) sessions · \(PomoFormat.minutes(lookupTotalMinutes))",
                    "\(vm.lookupRows.count) 条记录 · \(PomoFormat.minutes(lookupTotalMinutes, language: .chinese))"
                ))
                    .pomoFont(12, weight: .semibold)
                    .foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    Button {
                        vm.toggleSelectAll()
                    } label: {
                        Label(
                            vm.allLookupSelected
                                ? language.text("Clear selection", "取消全选")
                                : language.text("Select all", "全选"),
                            systemImage: vm.allLookupSelected ? "xmark.circle" : "checkmark.circle"
                        )
                        .pomoFont(13, weight: .semibold)
                        .padding(.horizontal, 14)
                        .frame(height: 44)
                        .background(.ultraThinMaterial, in: Capsule())
                        .overlay(
                            Capsule().strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.75)
                        )
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    if !vm.selectedRowIDs.isEmpty {
                        Text(language.text(
                            "\(vm.selectedRowIDs.count) selected",
                            "已选 \(vm.selectedRowIDs.count) 项"
                        ))
                            .pomoFont(12, weight: .medium, design: .rounded)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .fixedSize()
                        Spacer(minLength: 0)
                        Button(role: .destructive) {
                            confirmDelete = true
                        } label: {
                            Label(
                                language.text(
                                    "Delete \(vm.selectedRowIDs.count)",
                                    "删除 \(vm.selectedRowIDs.count)"
                                ),
                                systemImage: "trash"
                            )
                                .pomoFont(13, weight: .semibold)
                                .padding(.horizontal, 14)
                                .frame(height: 44)
                                .foregroundStyle(.white)
                                .background(PomoTheme.rose, in: Capsule())
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    } else {
                        Spacer(minLength: 0)
                    }
                }
            }

            ForEach(groupedLookupRows, id: \.day) { group in
                VStack(alignment: .leading, spacing: 8) {
                    Text(PomoFormat.dayTitle(group.day, language: language))
                        .pomoFont(12, weight: .semibold)
                        .foregroundStyle(.secondary)
                        .padding(.leading, 4)
                    ForEach(group.rows) { row in
                        Button {
                            vm.toggleSelection(row.id)
                        } label: {
                            PomoRowCard(
                                row: row,
                                tint: PomoTheme.indigo,
                                selected: vm.selectedRowIDs.contains(row.id)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

private struct IOSFilterPickerSheet: View {
    @ObservedObject var vm: PomoViewModel
    let kind: FilterKind
    @Binding var filter: PomoFilter
    @Environment(\.dismiss) private var dismiss
    @Environment(\.pomoLanguage) private var language
    @State private var query = ""

    private var isTag: Bool { kind == .tag }

    private var items: [String] {
        isTag ? vm.tags.map(\.name) : vm.marks.map(\.name)
    }

    private var current: String? {
        isTag ? filter.tag : filter.mark
    }

    private var trimmed: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var filtered: [String] {
        guard !trimmed.isEmpty else { return items }
        return items
            .compactMap { item -> (String, Int)? in
                guard let score = fuzzyMatch(trimmed, item) else { return nil }
                return (item, score)
            }
            .sorted { lhs, rhs in
                if lhs.1 == rhs.1 {
                    return lhs.0.localizedCaseInsensitiveCompare(rhs.0) == .orderedAscending
                }
                return lhs.1 > rhs.1
            }
            .map(\.0)
    }

    private var canCreate: Bool {
        !trimmed.isEmpty
            && trimmed.count <= PomoDatabase.maxCategoryLength
            && !items.contains { $0.caseInsensitiveCompare(trimmed) == .orderedSame }
    }

    private func apply(_ value: String?) {
        if isTag { filter.tag = value } else { filter.mark = value }
        dismiss()
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        apply(nil)
                    } label: {
                        HStack {
                            Text(isTag
                                ? language.text("All tags", "全部标签")
                                : language.text("All marks", "全部备注"))
                                .pomoFont(16)
                                .foregroundStyle(Color.primary)
                            Spacer()
                            if current == nil {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(PomoTheme.indigo)
                            }
                        }
                    }
                    Button {
                        apply("")
                    } label: {
                        HStack {
                            Text(isTag
                                ? language.text("Untagged", "无标签")
                                : language.text("Unmarked", "无备注"))
                                .pomoFont(16)
                                .foregroundStyle(Color.primary)
                            Spacer()
                            if current == "" {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(PomoTheme.indigo)
                            }
                        }
                    }
                }
                if canCreate {
                    Section {
                        Button {
                            vm.ensureCatalog(kind: isTag ? "tag" : "mark", value: trimmed)
                            apply(trimmed)
                        } label: {
                            Label(
                                language.text("Create \"\(trimmed)\"", "创建“\(trimmed)”"),
                                systemImage: "plus.circle.fill"
                            )
                            .pomoFont(16)
                        }
                    }
                }
                Section {
                    if filtered.isEmpty {
                        let emptyText: String = isTag
                            ? language.text("No tags yet", "还没有标签")
                            : language.text("No marks yet", "还没有备注")
                        Text(items.isEmpty ? emptyText : language.text("No matches", "无匹配"))
                            .pomoFont(16)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(filtered, id: \.self) { item in
                            Button {
                                apply(item)
                            } label: {
                                HStack {
                                    Text(item)
                                        .pomoFont(16)
                                        .foregroundStyle(Color.primary)
                                    Spacer()
                                    if item == current {
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(PomoTheme.indigo)
                                    }
                                }
                            }
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) {
                                    vm.deleteCatalogItem(
                                        kind: isTag ? "tag" : "mark",
                                        value: item
                                    )
                                    if current == item { apply(nil) }
                                } label: {
                                    Label(language.text("Delete", "删除"), systemImage: "trash")
                                        .pomoFont(15)
                                }
                            }
                        }
                    }
                } header: {
                    Text(isTag ? language.text("Tags", "标签") : language.text("Marks", "备注"))
                        .pomoFont(13, weight: .semibold)
                }
            }
            .searchable(
                text: $query,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: isTag
                    ? language.text("Search or create a tag", "搜索或创建标签")
                    : language.text("Search or create a mark", "搜索或创建备注")
            )
            .navigationTitle(isTag
                ? language.text("Filter by tag", "按标签筛选")
                : language.text("Filter by mark", "按备注筛选"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(language.text("Cancel", "取消")) { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

private struct IOSDateRangeSheet: View {
    @ObservedObject var vm: PomoViewModel
    @Binding var filter: PomoFilter
    @Environment(\.dismiss) private var dismiss
    @Environment(\.pomoLanguage) private var language
    @State private var from: Date
    @State private var to: Date

    init(vm: PomoViewModel, filter: Binding<PomoFilter>) {
        self.vm = vm
        self._filter = filter
        let cal = Calendar.current
        let current = filter.wrappedValue
        if let start = current.atStart, let end = current.atEnd {
            _from = State(initialValue: start)
            _to = State(initialValue: end)
        } else {
            let days = max(1, Int(current.lastDays ?? 7))
            let end = Date()
            let start = cal.date(
                byAdding: .day,
                value: -(days - 1),
                to: cal.startOfDay(for: end)
            ) ?? cal.startOfDay(for: end)
            _from = State(initialValue: start)
            _to = State(initialValue: end)
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker(
                        language.text("From", "开始"),
                        selection: $from,
                        displayedComponents: [.date, .hourAndMinute]
                    )
                    DatePicker(
                        language.text("To", "结束"),
                        selection: $to,
                        displayedComponents: [.date, .hourAndMinute]
                    )
                } header: {
                    Text(language.text("Range", "范围"))
                        .pomoFont(13, weight: .semibold)
                } footer: {
                    Text(language.text(
                        "Inclusive range applied to the current filter.",
                        "包含起止时间，将应用于当前筛选。"
                    ))
                        .pomoFont(12)
                }
                Section {
                    Button {
                        var updated = filter
                        updated.atStart = nil
                        updated.atEnd = nil
                        updated.lastDays = nil
                        filter = updated
                        dismiss()
                    } label: {
                        Text(language.text("Reset (to all time)", "重置（全部时间）"))
                            .pomoFont(16)
                    }
                }
            }
            .navigationTitle(language.text("Date filter", "时间筛选"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(language.text("Cancel", "取消")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(language.text("Apply", "应用")) {
                        let start = min(from, to)
                        let end = max(from, to)
                        var updated = filter
                        updated.atStart = start
                        updated.atEnd = end.addingTimeInterval(59)
                        updated.lastDays = nil
                        vm.persistLookupDays(from: updated)
                        filter = updated
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }
}

// MARK: - iOS Settings

private struct IOSSettingsView: View {
    @ObservedObject var vm: PomoViewModel
    @Binding var draftState: String
    @Binding var draftAppearance: AppearanceMode
    @Binding var draftInterfaceSize: InterfaceSize
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.pomoLanguage) private var language
    @State private var showFolderPicker = false

    private var storageIcon: String {
        switch vm.storageInfo.kind {
        case .iCloud: return "icloud.fill"
        case .sharedFolder: return "folder.fill.badge.person.crop"
        case .customPath, .local: return "internaldrive"
        }
    }

    private var storageTitle: String {
        switch vm.storageInfo.kind {
        case .iCloud:
            return language.text("iCloud sync (append-only logs)", "iCloud 同步（追加日志）")
        case .sharedFolder:
            return language.text(
                "Sync folder (append-only logs)",
                "同步文件夹（追加日志）"
            )
        case .customPath:
            return language.text("Local database (custom path)", "本地数据库（自定义路径）")
        case .local:
            return language.text("Local database (not synced)", "本地数据库（未同步）")
        }
    }

    private var storageNote: String {
        switch vm.storageInfo.kind {
        case .iCloud:
            return language.text(
                "Append-only event logs sync through the iCloud container. Each device writes only its own folder; sessions, tags and daily summaries are rebuilt from events.",
                "通过 iCloud 容器同步追加式事件日志。每台设备只写自己的文件夹；记录、标签和每日汇总均由事件重算。"
            )
        case .sharedFolder:
            return language.text(
                "Append-only event logs sync through this shared folder. Each device writes only its own folder; conflicts are merged deterministically by HLC.",
                "通过该共享文件夹同步追加式事件日志。每台设备只写自己的文件夹；冲突按 HLC 确定性合并。"
            )
        case .local, .customPath:
            return language.text(
                "Local only. Choose the same iCloud Drive / Files folder on Mac and iPhone to exchange append-only event logs. Each device keeps its own local database.",
                "仅本地存储。请在 Mac 和 iPhone 上选择同一个 iCloud Drive /“文件”文件夹来交换追加式事件日志；每台设备保留自己的本地数据库。"
            )
        }
    }

    var body: some View {
        ZStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    stateCard
                    appearanceCard
                    interfaceSizeCard
                    languageCard
                    storageCard
                    sponsorCard
                    aboutCard
                }
                .padding(.horizontal, 10)
                .padding(.top, 12)
                .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
            .pomoHideScrollEdgeEffects()
        }
        .fileImporter(
            isPresented: $showFolderPicker,
            allowedContentTypes: [.folder],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let url = urls.first {
                vm.prepareSharedFolder(url)
            }
        }
        .sheet(isPresented: Binding(
            get: { vm.folderPlan != nil },
            set: { presented in
                if !presented, vm.folderPlan != nil {
                    vm.cancelFolderTransfer()
                }
            }
        )) {
            if let plan = vm.folderPlan {
                IOSFolderTransferSheet(
                    plan: plan,
                    onCancel: { vm.cancelFolderTransfer() },
                    onSelect: { action in
                        vm.applyFolderTransfer(action)
                    }
                )
            }
        }
    }

    private var storageTint: Color {
        switch vm.storageInfo.kind {
        case .iCloud, .sharedFolder: return PomoTheme.teal
        default: return .secondary
        }
    }

    private func appearanceBadge(_ mode: AppearanceMode) -> (icon: String, tint: Color) {
        switch mode {
        case .system: return ("circle.lefthalf.filled", PomoTheme.indigo)
        case .light: return ("sun.max.fill", PomoTheme.amber)
        case .dark: return ("moon.fill", PomoTheme.violet)
        }
    }

    private func interfaceBadge(_ size: InterfaceSize) -> (icon: String, tint: Color) {
        switch size {
        case .small: return ("textformat.size.smaller", PomoTheme.teal)
        case .medium: return ("textformat.size", PomoTheme.indigo)
        case .large: return ("textformat.size.larger", PomoTheme.violet)
        }
    }

    @ViewBuilder
    private func optionCard<Content: View>(
        _ title: String,
        systemImage: String,
        tint: Color,
        @ViewBuilder content: () -> Content
    ) -> some View {
        let control = content()
        let heading = HStack(spacing: 8) {
            IconBadge(systemName: systemImage, tint: tint)
            Text(language.isChinese ? title : title.uppercased())
                .pomoFont(9, chinese: 13, weight: .semibold, design: .rounded)
                .pomoTracking(1.2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .frame(maxWidth: language.isChinese ? 72 : nil, alignment: .leading)
            Spacer(minLength: 0)
        }
        HStack(spacing: 8) {
            heading
            control
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(padding: 14)
    }

    private func appearanceName(_ mode: AppearanceMode) -> String {
        switch mode {
        case .system: return language.text("System", "跟随系统")
        case .light: return language.text("Light", "浅色")
        case .dark: return language.text("Dark", "深色")
        }
    }

    private func interfaceSizeName(_ size: InterfaceSize) -> String {
        switch size {
        case .small: return language.text("Small", "小")
        case .medium: return language.text("Medium", "中")
        case .large: return language.text("Large", "大")
        }
    }

    private var stateCard: some View {
        optionCard(
            language.text("State", "状态"),
            systemImage: "circle.hexagongrid.fill",
            tint: PomoTheme.stateColor(draftState)
        ) {
            GlassSegmented(
                items: PomoDatabase.validStates,
                selection: $draftState,
                label: { pomoStateName($0, language) },
                labelFontSize: 12,
                horizontalPadding: 10,
                itemSpacing: 4,
                liquidGlass: true
            )
        }
    }

    private var appearanceCard: some View {
        let badge = appearanceBadge(draftAppearance)
        return optionCard(
            language.text("Appearance", "外观"),
            systemImage: badge.icon,
            tint: badge.tint
        ) {
            GlassSegmented(
                items: AppearanceMode.allCases,
                selection: $draftAppearance,
                label: { appearanceName($0) },
                labelFontSize: 12,
                horizontalPadding: 10,
                itemSpacing: 4,
                liquidGlass: true
            )
        }
    }

    private var interfaceSizeCard: some View {
        let badge = interfaceBadge(draftInterfaceSize)
        return optionCard(
            language.text("Interface size", "界面尺寸"),
            systemImage: badge.icon,
            tint: badge.tint
        ) {
            GlassSegmented(
                items: InterfaceSize.allCases,
                selection: $draftInterfaceSize,
                label: { interfaceSizeName($0) },
                labelFontSize: 12,
                horizontalPadding: 10,
                itemSpacing: 4,
                liquidGlass: true
            )
        }
    }

    private var languageCard: some View {
        optionCard(
            language.text("Language", "语言"),
            systemImage: "globe",
            tint: PomoTheme.teal
        ) {
            GlassSegmented(
                items: AppLanguage.allCases,
                selection: Binding(
                    get: { vm.language },
                    set: { vm.setLanguage($0) }
                ),
                label: { $0.rawValue },
                labelFontSize: 12,
                horizontalPadding: 10,
                itemSpacing: 4,
                liquidGlass: true
            )
        }
    }

    private var storageCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                IconBadge(systemName: storageIcon, tint: storageTint)
                VStack(alignment: .leading, spacing: 2) {
                    SectionEyebrow(text: language.text("Storage & sync", "存储与同步"))
                    Text(storageTitle)
                        .pomoFont(14, chinese: 16, weight: .semibold)
                    Text(vm.storageInfo.detail)
                        .pomoFont(9, design: .monospaced)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                }
                Spacer()
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    chooseFolderButton
                    if vm.storageInfo.kind == .sharedFolder || vm.storageInfo.kind == .customPath {
                        useDefaultButton
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    chooseFolderButton
                    if vm.storageInfo.kind == .sharedFolder || vm.storageInfo.kind == .customPath {
                        useDefaultButton
                    }
                }
            }
            Text(storageNote)
                .pomoFont(10, chinese: 12)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if !vm.syncStatus.isEmpty {
                Text(vm.syncStatus)
                    .pomoFont(10, chinese: 12, weight: .medium)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .glassCard(padding: 16)
    }

    private var chooseFolderButton: some View {
        Button {
            showFolderPicker = true
        } label: {
            Label(
                language.text("Choose iCloud Drive folder", "选择 iCloud Drive 文件夹"),
                systemImage: "folder.badge.plus"
            )
                .pomoFont(13, weight: .semibold)
                .padding(.horizontal, language.width(12, 16))
                .frame(height: language.width(44, 46))
                .foregroundStyle(.white)
                .background(PomoTheme.accent, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private var useDefaultButton: some View {
        Button {
            vm.resetToDefaultStorage()
        } label: {
            Text(language.text("Use default", "使用默认"))
                .pomoFont(13, weight: .semibold)
                .padding(.horizontal, language.width(12, 16))
                .frame(height: language.width(44, 46))
                .background(.ultraThinMaterial, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private var sponsorCard: some View {
        Link(destination: sponsorURL) {
            HStack(spacing: 10) {
                IconBadge(systemName: "heart.fill", tint: PomoTheme.rose)
                VStack(alignment: .leading, spacing: 2) {
                    SectionEyebrow(text: language.text("Support", "支持"))
                    Text(language.text("Sponsor Pomo", "赞助 Pomo"))
                        .pomoFont(14, weight: .semibold)
                }
                Spacer()
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .glassCard(padding: 14)
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var aboutCard: some View {
        HStack(spacing: 10) {
            IconBadge(systemName: "info.circle.fill", tint: PomoTheme.indigo)
            SectionEyebrow(text: language.text("About", "关于"))
            Spacer()
            Text("Pomo v\(PomoVersion.string)")
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(.secondary)
        }
        .glassCard(padding: 14)
    }
}

private struct IOSFolderTransferSheet: View {
    let plan: FolderTransferPlan
    let onCancel: () -> Void
    let onSelect: (FolderTransferAction) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.pomoLanguage) private var language

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(plan.targetURL.path)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                    if !plan.conflicts.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Label(
                                language.text("Merge blocked by conflicts", "存在冲突，无法合并"),
                                systemImage: "exclamationmark.triangle.fill"
                            )
                                .pomoFont(12, weight: .semibold)
                                .foregroundStyle(PomoTheme.amber)
                            ForEach(plan.conflicts.prefix(4), id: \.self) { conflict in
                                Text("• \(conflict)")
                                    .pomoFont(12)
                                    .foregroundStyle(.secondary)
                            }
                            if plan.conflicts.count > 4 {
                                Text(language.text(
                                    "… and \(plan.conflicts.count - 4) more",
                                    "… 另有 \(plan.conflicts.count - 4) 项"
                                ))
                                    .pomoFont(12)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                } header: {
                    Text(language.text("Target folder", "目标文件夹"))
                        .pomoFont(13, weight: .semibold)
                }
                Section {
                    Button {
                        onSelect(.merge)
                        dismiss()
                    } label: {
                        optionRow(
                            title: language.text("Merge into target", "合并到目标文件夹"),
                            detail: language.text(
                                "Combine sessions from both databases; delete the old source database.",
                                "合并两个数据库的记录，并删除原数据库。"
                            ),
                            enabled: plan.canMerge
                        )
                    }
                    .disabled(!plan.canMerge)
                    Button {
                        onSelect(.overwrite)
                        dismiss()
                    } label: {
                        optionRow(
                            title: language.text("Overwrite target", "覆盖目标文件夹"),
                            detail: language.text(
                                "Replace target data with current data; delete the old source database.",
                                "用当前数据替换目标数据，并删除原数据库。"
                            ),
                            enabled: true
                        )
                    }
                    Button {
                        onSelect(.keepTarget)
                        dismiss()
                    } label: {
                        optionRow(
                            title: language.text("Keep target unchanged", "保留目标文件夹不变"),
                            detail: language.text(
                                "Use target data as-is; keep the old source database file.",
                                "直接使用目标数据，保留原数据库文件。"
                            ),
                            enabled: true
                        )
                    }
                } header: {
                    Text(language.text("Choose action", "选择操作"))
                        .pomoFont(13, weight: .semibold)
                }
            }
            .navigationTitle(language.text("Switch storage", "切换存储"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(language.text("Cancel", "取消")) { onCancel() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func optionRow(title: String, detail: String, enabled: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .pomoFont(15, weight: .semibold)
                .foregroundStyle(Color.primary)
            Text(detail)
                .pomoFont(12)
                .foregroundStyle(.secondary)
        }
        .opacity(enabled ? 1 : 0.45)
    }
}

#endif

// MARK: - Timer

private enum MetaKind: String, Identifiable {
    case tag
    case mark

    var id: String { rawValue }
    var title: String { self == .tag ? "Tag" : "Mark" }
    var icon: String { self == .tag ? "tag.fill" : "text.alignleft" }

    @MainActor
    func items(_ vm: PomoViewModel) -> [CatalogItem] {
        self == .tag ? vm.tags : vm.marks
    }
}

private enum TimerControl: Hashable {
    case stepDown
    case preset(Double)
    case stepUp
    case primary
    case secondary
    case tag
    case mark
    case insights
    case settings
}

private struct TimerContentHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

private struct TimerView: View {
    @ObservedObject var vm: PomoViewModel
    @ObservedObject private var clock: PomoClock
    @Environment(\.horizontalSizeClass) private var horizontalSize
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.pomoLanguage) private var language
    @State private var editingKind: MetaKind?
    @State private var dragStartDuration: Double?
    @State private var selectedControl: TimerControl = .primary
    @FocusState private var timerFocused: Bool
    private let durationPresets: [Double] = [15, 25, 45, 50, 90]

    init(vm: PomoViewModel) {
        self.vm = vm
        self._clock = ObservedObject(wrappedValue: vm.clock)
    }

    private var isPhone: Bool {
        #if os(iOS)
        return horizontalSize == .compact
        #else
        return false
        #endif
    }

    var body: some View {
        Group {
            if isPhone {
                VStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Pomo")
                            .pomoFont(22, weight: .semibold, design: .rounded)
                            .foregroundStyle(.secondary)
                        Text(language.text("Timer", "计时"))
                            .pomoFont(50, weight: .bold, design: .rounded)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .padding(.bottom, 10)
                    timerHero
                        .frame(maxWidth: .infinity)
                    actionButtons
                        .frame(maxWidth: .infinity)
                        .padding(.top, 14)
                    tagMarkRow
                        .frame(maxWidth: .infinity)
                        .padding(.top, 14)
                        .padding(.bottom, 6)
                }
                .padding(.horizontal, 14)
            } else {
                VStack(spacing: 14) {
                    timerHero
                        .frame(maxWidth: 326)
                    actionButtons
                        .frame(maxWidth: 326)
                    tagMarkRow
                        .frame(maxWidth: 326)
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 22)
                .padding(.vertical, 12)
                .background(
                    GeometryReader { proxy in
                        Color.clear.preference(
                            key: TimerContentHeightKey.self,
                            value: proxy.size.height
                        )
                    }
                )
                .onPreferenceChange(TimerContentHeightKey.self) { height in
                    vm.setTimerContentHeight(height)
                }
            }
        }
        .overlay { metaPickerOverlay }
        .animation(.spring(response: 0.34, dampingFraction: 0.86), value: editingKind)
        .focusable()
        .focusEffectDisabled()
        .focused($timerFocused)
        .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow, .return, .escape]) { press in
            if editingKind != nil {
                if press.key == .escape {
                    editingKind = nil
                    return .handled
                }
                return .ignored
            }
            switch press.key {
            case .upArrow:
                moveSelection(dx: 0, dy: -1)
            case .downArrow:
                moveSelection(dx: 0, dy: 1)
            case .leftArrow:
                moveSelection(dx: -1, dy: 0)
            case .rightArrow:
                moveSelection(dx: 1, dy: 0)
            case .return:
                activateSelection()
            default:
                break
            }
            return .handled
        }
        .onAppear {
            DispatchQueue.main.async { timerFocused = true }
        }
        .onChange(of: editingKind) { _, value in
            if value == nil {
                DispatchQueue.main.async { timerFocused = true }
            }
        }
    }

    private var controlRows: [[TimerControl]] {
        var rows: [[TimerControl]] = []
        if vm.active == nil {
            var durationRow: [TimerControl] = [.stepDown]
            durationRow.append(contentsOf: durationPresets.map { .preset($0) })
            durationRow.append(.stepUp)
            rows.append(durationRow)
        }
        rows.append([.primary, .secondary])
        if isPhone {
            rows.append([.tag, .mark])
        } else {
            rows.append([.tag, .mark, .insights, .settings])
        }
        return rows
    }

    private func moveSelection(dx: Int, dy: Int) {
        let rows = controlRows
        guard !rows.isEmpty else { return }
        if let rowIndex = rows.firstIndex(where: { $0.contains(selectedControl) }),
           let columnIndex = rows[rowIndex].firstIndex(of: selectedControl) {
            if dy != 0 {
                let nextRow = (rowIndex + dy + rows.count) % rows.count
                let nextColumn = min(columnIndex, rows[nextRow].count - 1)
                selectedControl = rows[nextRow][nextColumn]
            } else if dx != 0 {
                let count = rows[rowIndex].count
                let nextColumn = (columnIndex + dx + count) % count
                selectedControl = rows[rowIndex][nextColumn]
            }
        } else if rows.contains(where: { $0.contains(.primary) }) {
            selectedControl = .primary
        } else {
            selectedControl = rows[0][0]
        }
    }

    private func activateSelection() {
        switch selectedControl {
        case .stepDown:
            vm.setSelectedDuration(vm.selectedDuration - 5)
        case .preset(let value):
            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                vm.setSelectedDuration(value)
            }
        case .stepUp:
            vm.setSelectedDuration(vm.selectedDuration + 5)
        case .primary:
            if vm.isRunning { vm.stop(discard: false) } else { vm.start() }
        case .secondary:
            if vm.isRunning { vm.stop(discard: true) } else { vm.startFlow() }
        case .tag:
            editingKind = .tag
        case .mark:
            editingKind = .mark
        case .insights:
            vm.tab = .backend
        case .settings:
            vm.showConfig = true
        }
    }

    @ViewBuilder
    private var metaPickerOverlay: some View {
        if let kind = editingKind {
            let names = kind == .tag ? vm.tags.map(\.name) : vm.marks.map(\.name)
            let current = kind == .tag ? vm.displayTag : vm.displayMark
            let specials = metaSpecials(kind: kind, current: current)
            ZStack {
                Color.black.opacity(0.36)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { editingKind = nil }
                FuzzyPickerModal(
                    title: kind == .tag
                        ? language.text("Choose tag", "选择标签")
                        : language.text("Choose mark", "选择备注"),
                    prompt: kind == .tag
                        ? language.text("Type to filter or create a tag", "输入以筛选或创建标签")
                        : language.text("Type to filter or create a mark", "输入以筛选或创建备注"),
                    items: names,
                    selected: current,
                    allowCreate: true,
                    specials: specials,
                    onSelect: { selection in
                        switch selection {
                        case .value(let value), .created(let value):
                            if kind == .tag { vm.setTag(value) } else { vm.setMark(value) }
                        case .special:
                            if kind == .tag { vm.setTag(nil) } else { vm.setMark(nil) }
                        }
                        editingKind = nil
                    },
                    onDelete: { value in
                        vm.deleteCatalogItem(kind: kind == .tag ? "tag" : "mark", value: value)
                    },
                    onCancel: { editingKind = nil }
                )
                .frame(maxWidth: 300, maxHeight: 350)
                .padding(isPhone ? 16 : 20)
                .transition(.scale(scale: 0.96).combined(with: .opacity))
            }
            .transition(.opacity)
        }
    }

    private func metaSpecials(kind: MetaKind, current: String?) -> [FuzzySpecial] {
        guard current != nil else { return [] }
        return [
            FuzzySpecial(
                id: "clear",
                title: kind == .tag
                    ? language.text("Clear tag", "清除标签")
                    : language.text("Clear mark", "清除备注"),
                subtitle: kind == .tag
                    ? language.text("Remove tag", "移除标签")
                    : language.text("Remove mark", "移除备注"),
                icon: "xmark.circle"
            )
        ]
    }

    private var timerHero: some View {
        let ringSize: CGFloat = isPhone ? 232 : 208
        let ringWidth: CGFloat = isPhone ? 11 : 9
        return VStack(spacing: isPhone ? 16 : 26) {
            ZStack {
                ZStack {
                    Circle()
                        .stroke(.white.opacity(0.09), lineWidth: ringWidth)
                    Circle()
                        .trim(from: 0, to: ringProgress)
                        .stroke(
                            PomoTheme.accent,
                            style: StrokeStyle(lineWidth: ringWidth, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                }

                if let active = vm.active {
                    VStack(spacing: 6) {
                        Text(active.flow ? language.text("FLOW", "心流") : language.text("REMAINING", "剩余"))
                            .pomoFont(isPhone ? 12 : 11, weight: .semibold)
                            .pomoTracking(1.8)
                            .foregroundStyle(.secondary)
                        if active.flow {
                            Text(PomoFormat.clock(vm.elapsedSeconds))
                                .pomoNumberFont(isPhone ? 46 : 40, weight: .bold, design: .rounded)
                                .monospacedDigit()
                            Text(language.text("elapsed", "已计时"))
                                .pomoFont(isPhone ? 14 : 12, weight: .medium)
                                .foregroundStyle(.secondary)
                        } else {
                            Text(PomoFormat.clock(vm.remainingSeconds ?? 0))
                                .pomoNumberFont(isPhone ? 46 : 40, weight: .bold, design: .rounded)
                                .monospacedDigit()
                            Text(language.text(
                                "of \(PomoFormat.minutes(active.targetMinutes))",
                                "共 \(PomoFormat.minutes(active.targetMinutes, language: .chinese))"
                            ))
                                .pomoFont(isPhone ? 14 : 12, weight: .medium)
                                .foregroundStyle(.secondary)
                        }
                    }
                } else {
                    Text(language.text("DURATION", "时长"))
                        .pomoFont(isPhone ? 12 : 11, chinese: 15, weight: .semibold)
                        .pomoTracking(1.8)
                        .foregroundStyle(.secondary)
                        .offset(y: -ringSize * 0.19)
                    pomoMinutesText(vm.selectedDuration, language: language, size: isPhone ? 46 : 40)
                }
            }
            .frame(width: ringSize, height: ringSize)
            .contentShape(Circle())
            .simultaneousGesture(
                DragGesture(minimumDistance: 4)
                    .onChanged { value in
                        guard vm.active == nil else { return }
                        let horizontal = value.translation.width
                        let vertical = value.translation.height
                        guard abs(vertical) > abs(horizontal) else { return }
                        if dragStartDuration == nil {
                            dragStartDuration = vm.selectedDuration
                        }
                        let minutes = (dragStartDuration ?? vm.selectedDuration) - Double(vertical) / 6.0
                        vm.setSelectedDuration(minutes)
                    }
                    .onEnded { _ in
                        dragStartDuration = nil
                    }
            )

            durationControls
                .opacity(vm.active == nil ? 1 : 0)
                .allowsHitTesting(vm.active == nil)
                .accessibilityHidden(vm.active != nil)
        }
        .padding(.horizontal, 16)
        .padding(.top, isPhone ? 10 : 44)
        .padding(.bottom, isPhone ? 10 : 30)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(PomoTheme.surface(colorScheme).opacity(0.72))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [.white.opacity(0.26), .white.opacity(0.04)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
        )
        .shadow(color: .black.opacity(0.16), radius: 12, x: 0, y: 8)
    }

    private var ringProgress: Double {
        if let active = vm.active {
            return active.flow ? 1 : max(0.005, vm.progress)
        }
        return 1
    }

    private var durationControls: some View {
        ViewThatFits(in: .horizontal) {
            durationControlsRow(durationPresets)
            durationControlsRow([25, 45, 50])
            durationControlsRow([25, 50])
        }
    }

    private func durationControlsRow(_ presets: [Double]) -> some View {
        HStack(spacing: isPhone ? 8 : 5) {
            stepButton(
                systemName: "minus",
                selected: !isPhone && selectedControl == .stepDown
            ) {
                selectedControl = .stepDown
                vm.setSelectedDuration(vm.selectedDuration - 5)
            }
            ForEach(presets, id: \.self) { preset in
                let control = TimerControl.preset(preset)
                let keyboardSelected = !isPhone && selectedControl == control
                Button {
                    selectedControl = control
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                        vm.setSelectedDuration(preset)
                    }
                } label: {
                    Text("\(Int(preset))")
                        .pomoNumberFont(isPhone ? 15 : 13, weight: .semibold, monospaced: true)
                        .padding(.horizontal, isPhone ? 12 : 9)
                        .padding(.vertical, isPhone ? 10 : 6)
                        .foregroundStyle(
                            vm.selectedDuration == preset
                                ? Color.white : Color.primary.opacity(0.72)
                        )
                        .background {
                            if vm.selectedDuration == preset {
                                Capsule().fill(PomoTheme.accent)
                            } else {
                                Capsule().fill(.white.opacity(0.04))
                            }
                        }
                        .overlay(
                            Capsule().strokeBorder(
                                keyboardSelected
                                    ? PomoTheme.teal
                                    : (vm.selectedDuration == preset
                                        ? Color.white.opacity(0.16)
                                        : Color.primary.opacity(0.10)),
                                lineWidth: keyboardSelected ? 2 : 0.75
                            )
                        )
                        .shadow(
                            color: keyboardSelected ? PomoTheme.teal.opacity(0.45) : .clear,
                            radius: 6
                        )
                }
                .buttonStyle(.plain)
            }
            stepButton(
                systemName: "plus",
                selected: !isPhone && selectedControl == .stepUp
            ) {
                selectedControl = .stepUp
                vm.setSelectedDuration(vm.selectedDuration + 5)
            }
        }
    }

    private func stepButton(
        systemName: String, selected: Bool, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: isPhone ? 16 : 13, weight: .bold))
                .frame(width: isPhone ? 40 : 30, height: isPhone ? 40 : 30)
                .background(.ultraThinMaterial, in: Circle())
                .overlay(
                    Circle().strokeBorder(
                        selected ? PomoTheme.teal : Color.primary.opacity(0.10),
                        lineWidth: selected ? 2 : 0.75
                    )
                )
                .shadow(color: selected ? PomoTheme.teal.opacity(0.45) : .clear, radius: 6)
        }
        .buttonStyle(.plain)
    }

    private var actionButtons: some View {
        let primarySelected = !isPhone && selectedControl == .primary
        let secondarySelected = !isPhone && selectedControl == .secondary
        return HStack(spacing: 10) {
            if vm.isRunning {
                Button {
                    selectedControl = .primary
                    vm.stop(discard: false)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "stop.fill")
                        Text(language.text("Stop", "停止"))
                    }
                    .pomoFont(isPhone ? 16 : 13, weight: .semibold)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, isPhone ? 15 : 10)
                    .foregroundStyle(.white)
                    .background(PomoTheme.danger, in: Capsule())
                    .overlay(
                        Capsule().strokeBorder(
                            primarySelected ? PomoTheme.teal : Color.clear,
                            lineWidth: 2
                        )
                    )
                    .shadow(color: PomoTheme.rose.opacity(0.35), radius: 12, y: 6)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)

                Button {
                    selectedControl = .secondary
                    vm.stop(discard: true)
                } label: {
                    Text(language.text("Discard", "放弃"))
                        .pomoFont(isPhone ? 16 : 13, weight: .semibold)
                        .frame(width: language.width(isPhone ? 112 : 104, isPhone ? 132 : 124))
                        .padding(.vertical, isPhone ? 15 : 10)
                        .background(.ultraThinMaterial, in: Capsule())
                        .overlay(
                            Capsule().strokeBorder(
                                secondarySelected ? PomoTheme.teal : Color.white.opacity(0.12),
                                lineWidth: secondarySelected ? 2 : 1
                            )
                        )
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            } else {
                Button {
                    selectedControl = .primary
                    vm.start()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "play.fill")
                        Text(language.text("Start", "开始"))
                    }
                    .pomoFont(isPhone ? 16 : 13, weight: .semibold)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, isPhone ? 15 : 10)
                    .foregroundStyle(.white)
                    .background(PomoTheme.accent, in: Capsule())
                    .overlay(
                        Capsule().strokeBorder(
                            primarySelected ? PomoTheme.teal : Color.clear,
                            lineWidth: 2
                        )
                    )
                    .shadow(color: PomoTheme.indigo.opacity(0.40), radius: 14, y: 7)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)

                Button {
                    selectedControl = .secondary
                    vm.startFlow()
                } label: {
                    Text(language.text("Flow", "心流"))
                        .pomoFont(isPhone ? 16 : 13, weight: .semibold)
                        .frame(width: language.width(isPhone ? 112 : 104, isPhone ? 132 : 124))
                        .padding(.vertical, isPhone ? 15 : 10)
                        .background(.ultraThinMaterial, in: Capsule())
                        .overlay(
                            Capsule().strokeBorder(
                                secondarySelected ? PomoTheme.teal : Color.white.opacity(0.12),
                                lineWidth: secondarySelected ? 2 : 1
                            )
                        )
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func iconButton(
        icon: String,
        label: String,
        control: TimerControl,
        action: @escaping () -> Void
    ) -> some View {
        let selected = !isPhone && selectedControl == control
        return Button {
            selectedControl = control
            action()
        } label: {
            Image(systemName: icon)
                .font(.system(size: isPhone ? 16 : 13, weight: .semibold))
                .frame(width: isPhone ? 50 : 36, height: isPhone ? 50 : 36)
                .foregroundStyle(Color.primary.opacity(0.78))
                .background(.ultraThinMaterial, in: Circle())
                .overlay(
                    Circle().strokeBorder(
                        selected ? PomoTheme.teal : Color.primary.opacity(0.10),
                        lineWidth: selected ? 2 : 0.75
                    )
                )
                .shadow(color: selected ? PomoTheme.teal.opacity(0.45) : .clear, radius: 6)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private var tagMarkRow: some View {
        HStack(spacing: isPhone ? 8 : 9) {
            metaPill(kind: .tag, value: vm.displayTag)
                .frame(width: language.width(isPhone ? 136 : 78, isPhone ? 148 : 92))
            metaPill(kind: .mark, value: vm.displayMark)
            if !isPhone {
                iconButton(
                    icon: "chart.bar.xaxis",
                    label: language.text("Insights", "统计"),
                    control: .insights
                ) {
                    vm.tab = .backend
                }
                iconButton(
                    icon: "gearshape.fill",
                    label: language.text("Settings", "设置"),
                    control: .settings
                ) {
                    vm.showConfig = true
                }
            }
        }
    }

    private func metaPill(kind: MetaKind, value: String?) -> some View {
        let control: TimerControl = kind == .tag ? .tag : .mark
        let selected = !isPhone && selectedControl == control
        let hasValue = value?.isEmpty == false
        return Button {
            selectedControl = control
            editingKind = kind
        } label: {
            HStack(spacing: isPhone ? 10 : 10) {
                Image(systemName: kind.icon)
                    .font(.system(size: isPhone ? 12 : 10, weight: .semibold))
                    .foregroundStyle(PomoTheme.indigo)
                if let value, !value.isEmpty {
                    Text(value)
                        .pomoFont(isPhone ? 14 : 12, weight: .semibold)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .foregroundStyle(Color.primary)
                } else {
                    Text(language.isChinese
                        ? (kind == .tag ? "标签" : "备注")
                        : (kind == .tag ? "TAG" : "MARK"))
                        .pomoFont(isPhone ? 11 : 10, weight: .semibold)
                        .pomoTracking(0.8)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 2)
            }
            .padding(.horizontal, isPhone ? 14 : 11)
            .frame(maxWidth: .infinity)
            .frame(height: isPhone ? 46 : 34)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(
                Capsule().strokeBorder(
                    selected ? PomoTheme.teal : (hasValue ? PomoTheme.indigo.opacity(0.45) : Color.white.opacity(0.10)),
                    lineWidth: selected ? 2 : 1
                )
            )
            .shadow(color: selected ? PomoTheme.teal.opacity(0.45) : .clear, radius: 6)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Backend

private enum BackendFocus: Hashable {
    case statisticsTab
    case lookupTab
    case refresh
    case filter(FilterKind)
    case cluster(ClusterDimension)
    case clusterToggle
    case splitWeekends
    case stateBreakdown
    case selectAll
    case deleteSelected
}

private enum BackendDirection {
    case up, down, left, right
}

private struct BackendFocusFrameKey: PreferenceKey {
    static var defaultValue: [BackendFocus: CGRect] = [:]

    static func reduce(
        value: inout [BackendFocus: CGRect], nextValue: () -> [BackendFocus: CGRect]
    ) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

private struct BackendPullOffsetKey: PreferenceKey {
    static var defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

#if os(macOS)
/// Reliably detects the user pulling down at the top of the Insights scroll
/// view. macOS rubber-banding is often a layer-level effect that does not move
/// the SwiftUI layout or reliably change clip bounds, so we watch the app's
/// scroll-wheel events while the pointer is over this scroll view instead.
private struct ScrollPullObserver: NSViewRepresentable {
    let onPull: (CGFloat) -> Void

    final class Coordinator {
        var onPull: (CGFloat) -> Void = { _ in }
        weak var scrollView: NSScrollView?
        var monitor: Any?
        var pull: CGFloat = 0
        var resetWork: DispatchWorkItem?
    }

    final class ProbeView: NSView {
        var onAttach: (() -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            DispatchQueue.main.async { [weak self] in self?.onAttach?() }
        }

        override func viewDidMoveToSuperview() {
            super.viewDidMoveToSuperview()
            DispatchQueue.main.async { [weak self] in self?.onAttach?() }
        }
    }

    func makeCoordinator() -> Coordinator {
        let coordinator = Coordinator()
        coordinator.monitor = NSEvent.addLocalMonitorForEvents(
            matching: .scrollWheel
        ) { [weak coordinator] event in
            if let coordinator {
                Self.handle(event, coordinator)
            }
            return event
        }
        return coordinator
    }

    func makeNSView(context: Context) -> NSView {
        let view = ProbeView()
        let coordinator = context.coordinator
        coordinator.onPull = onPull
        view.onAttach = { [weak view, weak coordinator] in
            guard let view, let coordinator else { return }
            coordinator.scrollView = view.enclosingScrollView
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.onPull = onPull
        let coordinator = context.coordinator
        DispatchQueue.main.async { [weak nsView, weak coordinator] in
            guard let nsView, let coordinator else { return }
            coordinator.scrollView = nsView.enclosingScrollView
        }
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        if let monitor = coordinator.monitor {
            NSEvent.removeMonitor(monitor)
            coordinator.monitor = nil
        }
        coordinator.resetWork?.cancel()
        coordinator.resetWork = nil
    }

    private static func handle(_ event: NSEvent, _ coordinator: Coordinator) {
        guard let scrollView = coordinator.scrollView,
              let window = scrollView.window,
              event.window === window else { return }
        let point = scrollView.convert(event.locationInWindow, from: nil)
        guard scrollView.bounds.contains(point) else {
            reset(coordinator)
            return
        }
        guard event.momentumPhase.isEmpty else {
            reset(coordinator)
            return
        }
        let dx = event.scrollingDeltaX
        let dy = event.scrollingDeltaY
        guard abs(dy) > abs(dx), abs(dy) > 0.01 else { return }
        let scale: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 12
        let step = abs(dy) * scale
        guard isAtTop(scrollView) else {
            reset(coordinator)
            return
        }
        // Let the scroll view process this event first. If it stayed pinned at
        // the top, the gesture was an elastic pull beyond the top edge (the
        // sign differs with "natural scrolling"); if it moved into content,
        // this is ordinary upward scrolling and should not refresh.
        DispatchQueue.main.async { [weak coordinator, weak scrollView] in
            guard let coordinator, let scrollView,
                  coordinator.scrollView === scrollView else { return }
            guard isAtTop(scrollView) else {
                reset(coordinator)
                return
            }
            coordinator.pull = min(140, coordinator.pull + step)
            coordinator.onPull(coordinator.pull)
            scheduleReset(coordinator)
        }
    }

    private static func isAtTop(_ scrollView: NSScrollView) -> Bool {
        let clip = scrollView.contentView
        if clip.isFlipped {
            return clip.bounds.origin.y <= 0.5
        }
        let docHeight = clip.documentView?.frame.height ?? 0
        let maxOrigin = max(0, docHeight - clip.bounds.height)
        return clip.bounds.origin.y >= maxOrigin - 0.5
    }

    private static func scheduleReset(_ coordinator: Coordinator) {
        coordinator.resetWork?.cancel()
        let work = DispatchWorkItem { [weak coordinator] in
            guard let coordinator else { return }
            coordinator.pull = 0
            coordinator.onPull(0)
        }
        coordinator.resetWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22, execute: work)
    }

    private static func reset(_ coordinator: Coordinator) {
        coordinator.resetWork?.cancel()
        coordinator.resetWork = nil
        guard coordinator.pull != 0 else { return }
        coordinator.pull = 0
        coordinator.onPull(0)
    }
}
#endif

private extension View {
    @ViewBuilder
    func backendPullObserver(_ handler: @escaping (CGFloat) -> Void) -> some View {
        #if os(macOS)
        self.background(ScrollPullObserver(onPull: handler))
        #else
        self.background(
            GeometryReader { proxy in
                Color.clear.preference(
                    key: BackendPullOffsetKey.self,
                    value: proxy.frame(in: .named("backendScroll")).minY
                )
            }
        )
        .onPreferenceChange(BackendPullOffsetKey.self) { value in
            handler(value)
        }
        #endif
    }
}

private struct BackendFocusFrameModifier: ViewModifier {
    let focus: BackendFocus?

    func body(content: Content) -> some View {
        if let focus {
            content.background(
                GeometryReader { proxy in
                    Color.clear.preference(
                        key: BackendFocusFrameKey.self,
                        value: [focus: proxy.frame(in: .named("backendFocus"))]
                    )
                }
            )
        } else {
            content
        }
    }
}

private extension View {
    func captureBackendFocus(_ focus: BackendFocus) -> some View {
        modifier(BackendFocusFrameModifier(focus: focus))
    }
}

private struct BackendView: View {
    @ObservedObject var vm: PomoViewModel
    var fixedTab: BackendTab? = nil
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.horizontalSizeClass) private var horizontalSize
    @Environment(\.pomoLanguage) private var language
    @State private var confirmDelete = false
    @State private var filterPicker: FilterKind?
    @State private var focusedControl: BackendFocus?
    @State private var focusFrames: [BackendFocus: CGRect] = [:]
    @State private var activeVisibleTab: BackendTab?
    @State private var pullDistance: CGFloat = 0
    @State private var pullTriggered = false
    @FocusState private var pageFocused: Bool

    private var isWide: Bool {
        #if os(macOS)
        return true
        #else
        return horizontalSize == .regular
        #endif
    }

    private var isPhone: Bool {
        #if os(iOS)
        return horizontalSize == .compact
        #else
        return false
        #endif
    }

    private var activeTab: BackendTab {
        fixedTab ?? vm.backendTab
    }

    private var focusOrder: [BackendFocus] {
        var items: [BackendFocus] = [.statisticsTab, .lookupTab, .refresh]
        switch activeTab {
        case .statistics:
            items += [
                .filter(.tag), .filter(.mark), .filter(.at),
            ]
            if vm.showCluster {
                items += [.cluster(.tag), .cluster(.mark)]
            }
            items.append(.clusterToggle)
            if vm.showStateBreakdown {
                items.append(.splitWeekends)
            }
            items.append(.stateBreakdown)
        case .lookup:
            items += [.filter(.tag), .filter(.mark), .filter(.at)]
            if !vm.lookupRows.isEmpty {
                items.append(.selectAll)
            }
            if !vm.selectedRowIDs.isEmpty {
                items.append(.deleteSelected)
            }
        }
        return items
    }

    private var currentFocused: BackendFocus {
        let order = focusOrder
        if let focusedControl, order.contains(focusedControl) {
            return focusedControl
        }
        return activeTab == .statistics ? .statisticsTab : .lookupTab
    }

    private var focusedFilter: FilterKind? {
        if case .filter(let kind) = currentFocused { return kind }
        return nil
    }

    private var focusedCluster: ClusterDimension? {
        if case .cluster(let dimension) = currentFocused { return dimension }
        return nil
    }

    private func isLeftColumn(_ focus: BackendFocus) -> Bool {
        focus == .statisticsTab || focus == .lookupTab
    }

    private func switchTab(_ tab: BackendTab) {
        withAnimation(.spring(response: 0.32, dampingFraction: 0.84)) {
            vm.backendTab = tab
        }
        focusedControl = tab == .statistics ? .statisticsTab : .lookupTab
    }

    private func moveFocus(_ direction: BackendDirection) {
        let order = focusOrder
        guard !order.isEmpty else { return }
        let current = currentFocused
        let rightOrder = order.filter { !isLeftColumn($0) }

        if isLeftColumn(current) {
            if isWide {
                switch direction {
                case .up, .down:
                    switchTab(vm.backendTab == .statistics ? .lookup : .statistics)
                case .right:
                    focusedControl = rightOrder.contains(.filter(.tag)) ? .filter(.tag) : rightOrder.first
                case .left:
                    break
                }
            } else {
                switch direction {
                case .left, .right:
                    switchTab(vm.backendTab == .statistics ? .lookup : .statistics)
                case .up:
                    focusedControl = rightOrder.contains(.filter(.tag)) ? .filter(.tag) : rightOrder.first
                case .down:
                    break
                }
            }
            return
        }

        guard let currentFrame = focusFrames[current] else {
            let index = order.firstIndex(of: current) ?? 0
            switch direction {
            case .left, .up:
                focusedControl = order[(index - 1 + order.count) % order.count]
            case .right, .down:
                focusedControl = order[(index + 1) % order.count]
            }
            return
        }

        func sameRow(_ frame: CGRect) -> Bool {
            let overlap = min(currentFrame.maxY, frame.maxY) - max(currentFrame.minY, frame.minY)
            return overlap > min(currentFrame.height, frame.height) * 0.5
        }

        switch direction {
        case .left:
            var best: BackendFocus?
            var bestDistance = CGFloat.greatestFiniteMagnitude
            for candidate in rightOrder where candidate != current {
                guard let frame = focusFrames[candidate], sameRow(frame) else { continue }
                let dx = frame.midX - currentFrame.midX
                guard dx < -1 else { continue }
                if abs(dx) < bestDistance {
                    bestDistance = abs(dx)
                    best = candidate
                }
            }
            if let best {
                focusedControl = best
            } else if isWide {
                focusedControl = vm.backendTab == .statistics ? .statisticsTab : .lookupTab
            }
        case .right:
            var best: BackendFocus?
            var bestDistance = CGFloat.greatestFiniteMagnitude
            for candidate in rightOrder where candidate != current {
                guard let frame = focusFrames[candidate], sameRow(frame) else { continue }
                let dx = frame.midX - currentFrame.midX
                guard dx > 1 else { continue }
                if abs(dx) < bestDistance {
                    bestDistance = abs(dx)
                    best = candidate
                }
            }
            if let best { focusedControl = best }
        case .up, .down:
            let vertical: [(BackendFocus, CGRect)] = rightOrder.compactMap { candidate in
                guard candidate != current, let frame = focusFrames[candidate] else { return nil }
                let dy = frame.midY - currentFrame.midY
                if direction == .up { return dy < -1 ? (candidate, frame) : nil }
                return dy > 1 ? (candidate, frame) : nil
            }
            guard !vertical.isEmpty else { return }
            let minGap = vertical.map { abs($0.1.midY - currentFrame.midY) }.min() ?? 0
            let nearestRow = vertical.filter { abs(abs($0.1.midY - currentFrame.midY) - minGap) <= 12 }
            let best = nearestRow.min {
                abs($0.1.midX - currentFrame.midX) < abs($1.1.midX - currentFrame.midX)
            }
            if let best { focusedControl = best.0 }
        }
    }

    private func activateFocused() {
        switch currentFocused {
        case .statisticsTab:
            withAnimation(.spring(response: 0.32, dampingFraction: 0.84)) {
                vm.backendTab = .statistics
            }
        case .lookupTab:
            withAnimation(.spring(response: 0.32, dampingFraction: 0.84)) {
                vm.backendTab = .lookup
            }
        case .refresh:
            vm.refreshBackend(activeTab)
        case .filter(let kind):
            filterPicker = kind
        case .cluster(let dimension):
            vm.setCluster(dimension)
        case .clusterToggle:
            withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                vm.showCluster.toggle()
            }
        case .splitWeekends:
            vm.setSplitWeekends(!vm.splitWeekends)
        case .stateBreakdown:
            withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                vm.showStateBreakdown.toggle()
            }
        case .selectAll:
            vm.toggleSelectAll()
        case .deleteSelected:
            confirmDelete = true
        }
    }

    var body: some View {
        Group {
            if isWide {
                HStack(spacing: 0) {
                    sidebar
                        .frame(width: 210, alignment: .topLeading)
                        .padding(.horizontal, 18)
                        .padding(.top, 16)
                        .padding(.bottom, 16)
                    Divider().opacity(0.28)
                    VStack(spacing: 0) {
                        wideHeader
                        bannerArea
                        ScrollView {
                            VStack(alignment: .leading, spacing: 14) {
                                wideContentSections
                            }
                            .padding(.horizontal, 26)
                            .padding(.top, 14)
                            .padding(.bottom, 18)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .backendPullObserver { value in
                                handlePullOffset(value)
                            }
                        }
                        .coordinateSpace(name: "backendScroll")
                        .scrollBounceBehavior(.always, axes: .vertical)
                        .overlay(alignment: .top) {
                            pullToRefreshIndicator
                        }
                        .id(activeTab)
                    }
                    .frame(maxWidth: .infinity)
                }
            } else if fixedTab != nil {
                VStack(spacing: 0) {
                    bannerArea
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            contentSections
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 4)
                        .padding(.bottom, 20)
                    }
                    .refreshable {
                        vm.refreshBackend(activeTab)
                    }
                }
            } else {
                VStack(spacing: 0) {
                    if isPhone {
                        compactHeader
                    }
                    bannerArea
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            contentSections
                        }
                        .padding(.horizontal, isPhone ? 16 : 20)
                        .padding(.top, isPhone ? 4 : 14)
                        .padding(.bottom, 14)
                    }
                    compactBottomBar
                }
            }
        }
        .coordinateSpace(name: "backendFocus")
        .onPreferenceChange(BackendFocusFrameKey.self) { frames in
            focusFrames = frames
        }
        .background(PomoTheme.background(colorScheme).opacity(0.001))
        .overlay {
            if let kind = filterPicker {
                filterPickerOverlay(kind)
            }
        }
        .confirmationDialog(
            language.text(
                "Delete \(vm.selectedRowIDs.count) selected sessions?",
                "删除所选 \(vm.selectedRowIDs.count) 条记录？"
            ),
            isPresented: $confirmDelete,
            titleVisibility: .visible
        ) {
            Button(language.text("Delete", "删除"), role: .destructive) {
                vm.deleteSelectedRows()
            }
            Button(language.text("Cancel", "取消"), role: .cancel) {}
        } message: {
            Text(language.text(
                "This removes the selected rows and subtracts folded minutes from days.",
                "将删除所选记录，并从对应日期中扣除已折算时长。"
            ))
        }
        .focusable()
        .focusEffectDisabled()
        .focused($pageFocused)
        .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow, .return, .escape]) { press in
            guard filterPicker == nil else { return .ignored }
            switch press.key {
            case .upArrow:
                moveFocus(.up)
            case .downArrow:
                moveFocus(.down)
            case .leftArrow:
                moveFocus(.left)
            case .rightArrow:
                moveFocus(.right)
            case .return:
                activateFocused()
            case .escape:
                vm.goToTimer()
            default:
                break
            }
            return .handled
        }
        .onAppear {
            updateBackendVisibility()
            if focusedControl == nil {
                focusedControl = vm.backendTab == .statistics ? .statisticsTab : .lookupTab
            }
            DispatchQueue.main.async { pageFocused = true }
        }
        .onDisappear {
            activeVisibleTab = nil
        }
        .onChange(of: filterPicker) { _, value in
            if value == nil {
                DispatchQueue.main.async { pageFocused = true }
            }
        }
        .onChange(of: vm.backendTab) { _, _ in
            pullDistance = 0
            pullTriggered = false
            updateBackendVisibility()
            if filterPicker == nil {
                DispatchQueue.main.async { pageFocused = true }
            }
        }
        .onChange(of: vm.tab) { _, _ in
            updateBackendVisibility()
        }
        .onChange(of: vm.showConfig) { _, _ in
            updateBackendVisibility()
        }
    }

    private func updateBackendVisibility() {
        let visible: BackendTab? = (
            vm.tab == .backend && !vm.showConfig && vm.backendTab == activeTab
        ) ? activeTab : nil
        if let visible {
            guard activeVisibleTab != visible else { return }
            activeVisibleTab = visible
            vm.enterBackend(visible)
        } else if activeVisibleTab != nil {
            activeVisibleTab = nil
        }
    }

    private var wideHeader: some View {
        VStack(spacing: 10) {
            HStack(alignment: .bottom, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    SectionEyebrow(text: activeTab == .statistics
                        ? language.text("Statistics", "统计")
                        : language.text("Lookup", "记录"))
                    Text(activeTab == .statistics
                        ? language.text("Focus distribution", "专注分布")
                        : language.text("Sessions", "查询"))
                        .pomoFont(24, weight: .bold, design: .rounded)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                refreshControls
            }
            Divider().opacity(0.25)
        }
        .padding(.horizontal, 26)
        .padding(.top, 16)
        .padding(.bottom, 8)
    }

    @ViewBuilder
    private var wideContentSections: some View {
        switch activeTab {
        case .statistics: statisticsBody
        case .lookup: lookupBody
        }
    }

    private var pullToRefreshIndicator: some View {
        let visible = pullDistance > 4 || pullTriggered
        return HStack(spacing: 6) {
            if pullTriggered {
                ProgressView()
                    .controlSize(.small)
                Text(language.text("Refreshing…", "正在刷新…"))
            } else {
                Image(systemName: "arrow.clockwise")
                    .rotationEffect(.degrees(min(360, pullDistance * 4.5)))
                Text(language.text("Pull down to refresh", "下拉刷新"))
            }
        }
        .pomoFont(11, weight: .semibold)
        .padding(.horizontal, 12)
        .frame(height: 28)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.75))
        .shadow(color: .black.opacity(0.12), radius: 6, y: 3)
        .opacity(visible ? 1 : 0)
        .offset(y: visible ? 8 : -18)
        .animation(.easeOut(duration: 0.16), value: visible)
        .animation(.easeOut(duration: 0.16), value: pullTriggered)
        .allowsHitTesting(false)
    }

    private func handlePullOffset(_ value: CGFloat) {
        let distance = max(0, value)
        if distance <= 1 {
            pullDistance = 0
            pullTriggered = false
            return
        }
        pullDistance = distance
        if distance >= 80, !pullTriggered {
            pullTriggered = true
            vm.refreshBackend(activeTab)
        }
    }

    private var backButton: some View {
        Button {
            vm.goToTimer()
        } label: {
            Label(language.text("Timer", "计时"), systemImage: "chevron.left")
                .pomoFont(11, weight: .semibold)
                .padding(.horizontal, 11)
                .frame(height: 32)
                .background(.ultraThinMaterial, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(language.text("Back to Timer", "返回计时"))
    }

    private var compactHeader: some View {
        HStack(alignment: .bottom, spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                SectionEyebrow(text: language.text("Insights", "统计"))
                Text(pomoTabName(vm.backendTab, language))
                    .pomoFont(34, weight: .bold, design: .rounded)
                if vm.backendTab == .lookup && !vm.lookupRows.isEmpty {
                    Text(language.text(
                        "\(vm.lookupRows.count) rows · \(PomoFormat.minutes(lookupTotalMinutes))",
                        "\(vm.lookupRows.count) 条 · \(PomoFormat.minutes(lookupTotalMinutes, language: .chinese))"
                    ))
                        .pomoFont(11, weight: .semibold)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 4)
            refreshControls
        }
        .padding(.horizontal, 18)
        .padding(.top, 4)
        .padding(.bottom, 6)
    }

    private func compactTabButton(_ tab: BackendTab) -> some View {
        let selected = vm.backendTab == tab
        let focused = currentFocused == (tab == .statistics ? .statisticsTab : .lookupTab)
        return Button {
            withAnimation(.spring(response: 0.32, dampingFraction: 0.84)) {
                vm.backendTab = tab
            }
            focusedControl = tab == .statistics ? .statisticsTab : .lookupTab
        } label: {
            HStack(spacing: 5) {
                Image(systemName: sidebarIcon(tab))
                    .font(.system(size: 11, weight: .semibold))
                Text(pomoTabName(tab, language))
                    .pomoFont(14, weight: .semibold)
            }
            .padding(.horizontal, 14)
            .frame(height: 44)
            .foregroundStyle(selected ? Color.white : Color.primary.opacity(0.78))
            .background {
                if selected {
                    Capsule().fill(PomoTheme.accent)
                } else {
                    Capsule().fill(.white.opacity(0.03))
                }
            }
            .overlay(
                Capsule().strokeBorder(
                    focused
                        ? PomoTheme.teal
                        : (selected ? Color.white.opacity(0.16) : Color.primary.opacity(0.10)),
                    lineWidth: focused ? 2 : 0.75
                )
            )
            .shadow(color: focused ? PomoTheme.teal.opacity(0.35) : .clear, radius: 5)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .captureBackendFocus(tab == .statistics ? .statisticsTab : .lookupTab)
    }

    private var compactBottomBar: some View {
        HStack(spacing: 10) {
            Button {
                vm.goToTimer()
            } label: {
                Label(language.text("Timer", "计时"), systemImage: "chevron.left")
                    .pomoFont(14, weight: .semibold)
                    .padding(.horizontal, 14)
                    .frame(height: 44)
                    .foregroundStyle(Color.primary.opacity(0.82))
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 1))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            Spacer(minLength: 2)
            HStack(spacing: 8) {
                ForEach(BackendTab.allCases) { tab in
                    compactTabButton(tab)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 6)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 14) {
            backButton
            SectionEyebrow(text: language.text("Insights", "统计"))
                .padding(.top, 2)
            VStack(spacing: 6) {
                ForEach(BackendTab.allCases) { tab in
                    sidebarButton(tab)
                }
            }
            Spacer(minLength: 8)
        }
    }

    private func sidebarButton(_ tab: BackendTab) -> some View {
        let selected = vm.backendTab == tab
        let focused = currentFocused == (tab == .statistics ? .statisticsTab : .lookupTab)
        return Button {
            withAnimation(.spring(response: 0.32, dampingFraction: 0.84)) {
                vm.backendTab = tab
            }
            focusedControl = tab == .statistics ? .statisticsTab : .lookupTab
        } label: {
            HStack(spacing: 10) {
                Image(systemName: sidebarIcon(tab))
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 18)
                Text(pomoTabName(tab, language))
                    .pomoFont(13, weight: .semibold)
                Spacer()
            }
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity)
            .frame(height: 40)
            .foregroundStyle(selected ? Color.white : Color.primary.opacity(0.76))
            .background {
                if selected {
                    Capsule().fill(PomoTheme.accent)
                } else {
                    Capsule().fill(.white.opacity(0.03))
                }
            }
            .overlay(
                Capsule().strokeBorder(
                    focused
                        ? PomoTheme.teal
                        : (selected ? Color.white.opacity(0.16) : Color.primary.opacity(0.10)),
                    lineWidth: focused ? 2 : 0.75
                )
            )
            .shadow(color: focused ? PomoTheme.teal.opacity(0.35) : .clear, radius: 5)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .captureBackendFocus(tab == .statistics ? .statisticsTab : .lookupTab)
    }

    private func sidebarIcon(_ tab: BackendTab) -> String {
        switch tab {
        case .statistics: return "chart.bar.fill"
        case .lookup: return "list.bullet.rectangle"
        }
    }

    @ViewBuilder
    private var bannerArea: some View {
        if let banner = vm.banner {
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .foregroundStyle(PomoTheme.teal)
                Text(banner)
                    .pomoFont(12, weight: .medium)
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    vm.banner = nil
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.ultraThinMaterial, in: Capsule())
            .padding(.horizontal, 20)
            .padding(.top, 8)
        }
        if let error = vm.errorMessage {
            Text(error)
                .pomoFont(11)
                .foregroundStyle(PomoTheme.rose)
                .padding(.horizontal, 20)
                .padding(.top, 6)
        }
    }

    @ViewBuilder
    private var contentSections: some View {
        switch activeTab {
        case .statistics: statsContent
        case .lookup: lookupContent
        }
    }

    @ViewBuilder
    private func filterPickerOverlay(_ kind: FilterKind) -> some View {
        let binding: Binding<PomoFilter> = activeTab == .statistics
            ? $vm.daysFilter : $vm.lookupFilter
        ZStack {
            Color.black.opacity(0.36)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { filterPicker = nil }
            switch kind {
            case .tag:
                FuzzyPickerModal(
                    title: language.text("Filter by tag", "按标签筛选"),
                    prompt: language.text("Type to filter or create a tag", "输入以筛选或创建标签"),
                    items: vm.tags.map(\.name),
                    selected: binding.wrappedValue.tag,
                    allowCreate: true,
                    specials: [
                        FuzzySpecial(
                            id: "all",
                            title: language.text("All tags", "全部标签"),
                            subtitle: language.text("No tag filter", "不按标签筛选"),
                            icon: "circle.dashed"
                        ),
                        FuzzySpecial(
                            id: "untagged",
                            title: language.text("Untagged", "无标签"),
                            subtitle: language.text("tag IS NULL", "无标签记录"),
                            icon: "minus.circle"
                        ),
                    ],
                    onSelect: { selection in
                        var updated = binding.wrappedValue
                        switch selection {
                        case .special(let id):
                            updated.tag = id == "all" ? nil : ""
                        case .value(let value):
                            updated.tag = value
                        case .created(let value):
                            vm.ensureCatalog(kind: "tag", value: value)
                            updated.tag = value
                        }
                        binding.wrappedValue = updated
                        filterPicker = nil
                    },
                    onDelete: { value in
                        vm.deleteCatalogItem(kind: "tag", value: value)
                        var updated = binding.wrappedValue
                        if updated.tag == value { updated.tag = nil }
                        binding.wrappedValue = updated
                        filterPicker = nil
                    },
                    onCancel: { filterPicker = nil }
                )
                .frame(maxWidth: 380, maxHeight: 470)
                .padding(24)
            case .mark:
                FuzzyPickerModal(
                    title: language.text("Filter by mark", "按备注筛选"),
                    prompt: language.text("Type to filter or create a mark", "输入以筛选或创建备注"),
                    items: vm.marks.map(\.name),
                    selected: binding.wrappedValue.mark,
                    allowCreate: true,
                    specials: [
                        FuzzySpecial(
                            id: "all",
                            title: language.text("All marks", "全部备注"),
                            subtitle: language.text("No mark filter", "不按备注筛选"),
                            icon: "circle.dashed"
                        ),
                        FuzzySpecial(
                            id: "unmarked",
                            title: language.text("Unmarked", "无备注"),
                            subtitle: language.text("mark IS NULL", "无备注记录"),
                            icon: "minus.circle"
                        ),
                    ],
                    onSelect: { selection in
                        var updated = binding.wrappedValue
                        switch selection {
                        case .special(let id):
                            updated.mark = id == "all" ? nil : ""
                        case .value(let value):
                            updated.mark = value
                        case .created(let value):
                            vm.ensureCatalog(kind: "mark", value: value)
                            updated.mark = value
                        }
                        binding.wrappedValue = updated
                        filterPicker = nil
                    },
                    onDelete: { value in
                        vm.deleteCatalogItem(kind: "mark", value: value)
                        var updated = binding.wrappedValue
                        if updated.mark == value { updated.mark = nil }
                        binding.wrappedValue = updated
                        filterPicker = nil
                    },
                    onCancel: { filterPicker = nil }
                )
                .frame(maxWidth: 380, maxHeight: 470)
                .padding(24)
            case .at:
                CalendarRangePickerModal(
                    initial: binding.wrappedValue,
                    onApply: { updated in
                        vm.persistLookupDays(from: updated)
                        binding.wrappedValue = updated
                        filterPicker = nil
                    },
                    onAllTime: {
                        var updated = binding.wrappedValue
                        updated.atStart = nil
                        updated.atEnd = nil
                        updated.lastDays = nil
                        binding.wrappedValue = updated
                        filterPicker = nil
                    },
                    onCancel: { filterPicker = nil }
                )
                .padding(24)
            }
        }
    }

    private var refreshControls: some View {
        HStack(spacing: isPhone ? 6 : 8) {
            queryOnEnterToggle()
            refreshButton()
        }
    }

    private func queryOnEnterToggle() -> some View {
        let binding = Binding<Bool>(
            get: { vm.queryOnEnter(for: activeTab) },
            set: { value in vm.setQueryOnEnter(value, for: activeTab) }
        )
        return HStack(spacing: 4) {
            Text(isPhone
                ? language.text("Auto", "自动")
                : language.text("On enter", "进入页面时"))
                .pomoFont(isPhone ? 10.5 : 11, weight: .semibold)
                .foregroundStyle(Color.primary.opacity(0.72))
            Toggle(language.text("Query on enter", "进入页面时查询"), isOn: binding)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
                .tint(PomoTheme.indigo)
                .scaleEffect(isPhone ? 0.75 : 0.8)
                .frame(width: 30, height: 17)
                .accessibilityLabel(language.text("Query on enter", "进入页面时查询"))
        }
        .fixedSize()
        .help(language.text(
            "Run the query automatically when entering a page",
            "进入页面后自动刷新数据"
        ))
    }

    private func refreshButton() -> some View {
        let focused = currentFocused == .refresh
        let needsRefresh = activeTab == .statistics
            ? vm.statsRefreshNeeded
            : vm.lookupRefreshNeeded
        return Button {
            focusedControl = .refresh
            vm.refreshBackend(activeTab)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: isPhone ? 12 : 10, weight: .bold))
                Text(language.text("Refresh", "刷新"))
                    .pomoFont(isPhone ? 13 : 11, weight: .semibold)
            }
            .padding(.horizontal, isPhone ? 15 : 12)
            .frame(height: isPhone ? 40 : 32)
            .foregroundStyle(needsRefresh ? Color.white : Color.primary.opacity(0.78))
            .background {
                if needsRefresh {
                    Capsule().fill(PomoTheme.accent)
                } else {
                    Capsule().fill(.ultraThinMaterial)
                }
            }
            .overlay(
                Capsule().strokeBorder(
                    focused
                        ? PomoTheme.teal
                        : (needsRefresh ? Color.white.opacity(0.18) : Color.primary.opacity(0.10)),
                    lineWidth: focused ? 2 : 0.75
                )
            )
            .shadow(color: focused ? PomoTheme.teal.opacity(0.35) : .clear, radius: 5)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .captureBackendFocus(.refresh)
        .help(language.text(
            "Run the current filter and clustering settings",
            "按当前筛选和分组设置查询"
        ))
        .accessibilityLabel(language.text("Refresh statistics and lookup", "刷新统计和记录"))
    }

    @ViewBuilder
    private var statsContent: some View {
        statisticsView
    }

    @ViewBuilder
    private var lookupContent: some View {
        lookupView
    }

    private var statisticsFilterSection: some View {
        HStack(spacing: 8) {
            SectionEyebrow(text: language.text("Filter", "筛选"))
                .fixedSize(horizontal: true, vertical: false)
            FilterControls(vm: vm, filter: $vm.daysFilter, onOpen: { filterPicker = $0 }, inline: true)
        }
    }

    private var statisticsClusterSection: some View {
        HStack(spacing: 8) {
            SectionEyebrow(text: language.text("Cluster", "分组"))
                .fixedSize(horizontal: true, vertical: false)
            if vm.showCluster {
                GlassSegmented(
                    items: ClusterDimension.allCases,
                    selection: Binding(
                        get: { vm.cluster },
                        set: { dim in
                            vm.setCluster(dim)
                            focusedControl = .cluster(dim)
                        }
                    ),
                    label: {
                        $0 == .tag
                            ? language.text("Tag", "标签")
                            : language.text("Mark", "备注")
                    },
                    focusedItem: focusedCluster,
                    capturesFocus: { .cluster($0) },
                    labelFontSize: isPhone ? 12 : 11
                )
            }
            let clusterFocused = currentFocused == .clusterToggle
            Button {
                focusedControl = .clusterToggle
                withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                    vm.showCluster.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: vm.showCluster
                        ? "checkmark.circle.fill" : "plus.circle")
                    Text(vm.showCluster
                        ? language.text("Shown", "已显示")
                        : language.text("Add cluster", "添加分组"))
                }
                .pomoFont(isPhone ? 12 : 11, weight: .semibold)
                .padding(.horizontal, 10)
                .frame(height: isPhone ? 38 : 30)
                .foregroundStyle(
                    vm.showCluster ? Color.white : Color.primary.opacity(0.72)
                )
                .background {
                    if vm.showCluster {
                        Capsule().fill(PomoTheme.accent)
                    } else {
                        Capsule().fill(.ultraThinMaterial)
                    }
                }
                .overlay(
                    Capsule().strokeBorder(
                        clusterFocused
                            ? PomoTheme.teal
                            : (vm.showCluster ? Color.white.opacity(0.16) : Color.primary.opacity(0.10)),
                        lineWidth: clusterFocused ? 2 : 0.75
                    )
                )
                .shadow(color: clusterFocused ? PomoTheme.teal.opacity(0.35) : .clear, radius: 5)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .captureBackendFocus(.clusterToggle)
        }
    }

    private var stateClusteringSection: some View {
        HStack(spacing: 8) {
            SectionEyebrow(text: language.text("State clustering", "按状态分组"))
                .fixedSize(horizontal: true, vertical: false)
            if vm.showStateBreakdown {
                let splitFocused = currentFocused == .splitWeekends
                Button {
                    focusedControl = .splitWeekends
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                        vm.setSplitWeekends(!vm.splitWeekends)
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: vm.splitWeekends
                            ? "checkmark.circle.fill" : "circle")
                        Text(language.text("Split weekends", "周末单独显示"))
                    }
                    .pomoFont(isPhone ? 12 : 10, weight: .semibold)
                    .padding(.horizontal, 10)
                    .frame(height: isPhone ? 38 : 30)
                    .foregroundStyle(
                        vm.splitWeekends ? Color.white : Color.primary.opacity(0.72)
                    )
                    .background {
                        if vm.splitWeekends {
                            Capsule().fill(PomoTheme.accent)
                        } else {
                            Capsule().fill(.ultraThinMaterial)
                        }
                    }
                    .overlay(
                        Capsule().strokeBorder(
                            splitFocused
                                ? PomoTheme.teal
                                : (vm.splitWeekends ? Color.white.opacity(0.16) : Color.primary.opacity(0.10)),
                            lineWidth: splitFocused ? 2 : 0.75
                        )
                    )
                    .shadow(color: splitFocused ? PomoTheme.teal.opacity(0.35) : .clear, radius: 5)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .captureBackendFocus(.splitWeekends)
            }
            let breakdownFocused = currentFocused == .stateBreakdown
            Button {
                focusedControl = .stateBreakdown
                withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                    vm.showStateBreakdown.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: vm.showStateBreakdown
                        ? "checkmark.circle.fill" : "plus.circle")
                    Text(vm.showStateBreakdown
                        ? language.text("Shown", "已显示")
                        : language.text("Add state breakdown", "添加状态分布"))
                }
                .pomoFont(isPhone ? 12 : 11, weight: .semibold)
                .padding(.horizontal, 10)
                .frame(height: isPhone ? 38 : 30)
                .foregroundStyle(
                    vm.showStateBreakdown ? Color.white : Color.primary.opacity(0.72)
                )
                .background {
                    if vm.showStateBreakdown {
                        Capsule().fill(PomoTheme.accent)
                    } else {
                        Capsule().fill(.ultraThinMaterial)
                    }
                }
                .overlay(
                    Capsule().strokeBorder(
                        breakdownFocused
                            ? PomoTheme.teal
                            : (vm.showStateBreakdown ? Color.white.opacity(0.16) : Color.primary.opacity(0.10)),
                        lineWidth: breakdownFocused ? 2 : 0.75
                    )
                )
                .shadow(color: breakdownFocused ? PomoTheme.teal.opacity(0.35) : .clear, radius: 5)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .captureBackendFocus(.stateBreakdown)
        }
    }

    private var statisticsView: some View {
        VStack(alignment: .leading, spacing: 12) {
            statisticsHeader
            Divider().opacity(0.25)
            statisticsBody
        }
    }

    private var statisticsHeader: some View {
        HStack(alignment: .bottom, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                SectionEyebrow(text: language.text("Statistics", "统计"))
                Text(language.text("Focus distribution", "专注分布"))
                    .pomoFont(isPhone ? 34 : 24, weight: .bold, design: .rounded)
            }
            Spacer(minLength: 4)
            refreshControls
        }
    }

    private var statisticsBody: some View {
        VStack(alignment: .leading, spacing: 12) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    SectionEyebrow(text: language.text("Filter", "筛选"))
                        .fixedSize(horizontal: true, vertical: false)
                    FilterControls(
                        vm: vm, filter: $vm.daysFilter,
                        onOpen: { focusedControl = .filter($0); filterPicker = $0 },
                        focused: focusedFilter, inline: true
                    )
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        SectionEyebrow(text: language.text("Filter", "筛选"))
                            .fixedSize(horizontal: true, vertical: false)
                        FilterControls(
                            vm: vm, filter: $vm.daysFilter,
                            onOpen: { focusedControl = .filter($0); filterPicker = $0 },
                            focused: focusedFilter, inline: true
                        )
                    }
                }
            }

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) {
                    statisticsClusterSection
                    stateClusteringSection
                }
                VStack(alignment: .leading, spacing: 10) {
                    statisticsClusterSection
                    stateClusteringSection
                }
            }

            if !vm.showStateBreakdown && !vm.showCluster {
                emptyState(language.text(
                    "No distribution shown. Add Cluster or State clustering.",
                    "暂无分布，请添加“分组”或“按状态分组”。"
                ))
            } else if !vm.hasStatsQuery {
                emptyState(language.text(
                    "Press Refresh to load statistics.",
                    "点击刷新以加载统计。"
                ))
            } else if vm.showStateBreakdown {
                if vm.stateRows.isEmpty {
                    emptyState(language.text(
                        "No finished sessions in this window.",
                        "当前范围内没有已完成记录。"
                    ))
                } else {
                    ForEach(vm.stateRows) { row in
                        SummaryCard(row: row, isState: true)
                    }
                }
            } else if vm.showCluster {
                if vm.clusterRows.isEmpty {
                    emptyState(language.text(
                        "No finished sessions in this window.",
                        "当前范围内没有已完成记录。"
                    ))
                } else {
                    ForEach(vm.clusterRows) { row in
                        SummaryCard(row: row, isState: false)
                    }
                }
            }
        }
    }

    private var lookupTotalMinutes: Double {
        vm.lookupRows.reduce(0) { $0 + $1.minutes }
    }

    private var groupedLookupRows: [(day: Date, rows: [PomoRow])] {
        let calendar = Calendar.current
        let grouped = Dictionary(grouping: vm.lookupRows) { row in
            calendar.startOfDay(for: row.at)
        }
        return grouped
            .map { (day: $0.key, rows: $0.value) }
            .sorted { $0.day > $1.day }
    }

    private var lookupView: some View {
        VStack(alignment: .leading, spacing: 12) {
            lookupHeader
            Divider().opacity(0.25)
            lookupBody
        }
    }

    private var lookupHeader: some View {
        HStack(alignment: .bottom, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                SectionEyebrow(text: language.text("Lookup", "记录"))
                Text(language.text("Sessions", "查询"))
                    .pomoFont(isPhone ? 34 : 24, weight: .bold, design: .rounded)
            }
            Spacer(minLength: 4)
            refreshControls
        }
    }

    private var lookupBody: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                SectionEyebrow(text: language.text("Filter", "筛选"))
                    .fixedSize(horizontal: true, vertical: false)
                if isWide {
                    FilterControls(
                        vm: vm, filter: $vm.lookupFilter,
                        onOpen: { focusedControl = .filter($0); filterPicker = $0 },
                        focused: focusedFilter, inline: true
                    )
                } else {
                    FilterControls(
                        vm: vm, filter: $vm.lookupFilter,
                        onOpen: { focusedControl = .filter($0); filterPicker = $0 },
                        focused: focusedFilter
                    )
                }
            }

            if !vm.lookupRows.isEmpty {
                ViewThatFits(in: .horizontal) {
                    lookupSelectionRow(includeDuration: true)
                    lookupSelectionRow(includeDuration: false)
                }
            }

            if !vm.hasLookupQuery {
                emptyState(language.text(
                    "Press Refresh to load sessions.",
                    "点击刷新以加载记录。"
                ))
            } else if vm.lookupRows.isEmpty {
                emptyState(language.text(
                    "No matching pomos rows.",
                    "没有匹配的记录。"
                ))
            } else {
                ForEach(groupedLookupRows, id: \.day) { group in
                    VStack(alignment: .leading, spacing: 7) {
                        Text(PomoFormat.dayTitle(group.day, language: language))
                            .pomoFont(11, weight: .semibold)
                            .foregroundStyle(.secondary)
                            .padding(.leading, 4)
                        ForEach(group.rows) { row in
                            Button {
                                vm.toggleSelection(row.id)
                            } label: {
                                PomoRowCard(
                                    row: row,
                                    tint: PomoTheme.indigo,
                                    selected: vm.selectedRowIDs.contains(row.id)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    private func lookupSelectionRow(includeDuration: Bool) -> some View {
        let rowsText: String
        if vm.selectedRowIDs.isEmpty {
            rowsText = language.text(
                "\(vm.lookupRows.count) rows",
                "\(vm.lookupRows.count) 条"
            )
        } else {
            rowsText = language.text(
                "\(vm.selectedRowIDs.count) selected/\(vm.lookupRows.count) rows",
                "已选 \(vm.selectedRowIDs.count)/\(vm.lookupRows.count) 条"
            )
        }
        let summaryText = includeDuration
            ? "\(rowsText) · \(PomoFormat.minutes(lookupTotalMinutes, language: language))"
            : rowsText
        return HStack(spacing: 8) {
            SectionEyebrow(text: language.text("Selection", "选择"))
                .fixedSize(horizontal: true, vertical: false)
            let selectFocused = currentFocused == .selectAll
            Button {
                focusedControl = .selectAll
                vm.toggleSelectAll()
            } label: {
                Label(
                    vm.allLookupSelected
                        ? language.text("Clear selection", "取消全选")
                        : language.text("Select all", "全选"),
                    systemImage: vm.allLookupSelected ? "xmark.circle" : "checkmark.circle"
                )
                .pomoFont(isPhone ? 13 : 11, weight: .semibold)
                .padding(.horizontal, 12)
                .frame(height: isPhone ? 40 : 32)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(
                    Capsule().strokeBorder(
                        selectFocused ? PomoTheme.teal : Color.primary.opacity(0.10),
                        lineWidth: selectFocused ? 2 : 0.75
                    )
                )
                .shadow(color: selectFocused ? PomoTheme.teal.opacity(0.35) : .clear, radius: 5)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .captureBackendFocus(.selectAll)
            .fixedSize(horizontal: true, vertical: false)
            Text(summaryText)
                .pomoFont(isPhone ? 12 : 10, weight: .medium)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
            Spacer(minLength: 0)
            if !vm.selectedRowIDs.isEmpty {
                let deleteFocused = currentFocused == .deleteSelected
                Button(role: .destructive) {
                    focusedControl = .deleteSelected
                    confirmDelete = true
                } label: {
                    Label(
                        language.text(
                            "Delete \(vm.selectedRowIDs.count)",
                            "删除 \(vm.selectedRowIDs.count)"
                        ),
                        systemImage: "trash.fill"
                    )
                        .pomoFont(isPhone ? 13 : 11, weight: .semibold)
                        .padding(.horizontal, 12)
                        .frame(height: isPhone ? 40 : 32)
                        .foregroundStyle(.white)
                        .background(PomoTheme.danger, in: Capsule())
                        .overlay(
                            Capsule().strokeBorder(
                                deleteFocused ? PomoTheme.teal : Color.clear,
                                lineWidth: 2
                            )
                        )
                        .shadow(color: deleteFocused ? PomoTheme.teal.opacity(0.35) : .clear, radius: 5)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .captureBackendFocus(.deleteSelected)
                .fixedSize(horizontal: true, vertical: false)
            }
        }
    }

    private func emptyState(_ text: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "tray")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(text)
                .pomoFont(13, chinese: 14, weight: .medium)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(padding: 16)
    }
}

// MARK: - Settings page

private let sponsorURL = URL(string: "https://ifdian.net/order/create?plan_id=c6f22c14f15811f1b2d5525400c8052f")!

private enum SettingsItem: Int, CaseIterable {
    case state, appearance, interfaceSize, language, storage, sponsor, about
}

private struct ConfigView: View {
    @ObservedObject var vm: PomoViewModel
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.horizontalSizeClass) private var horizontalSize
    @Environment(\.openURL) private var openURL
    @Environment(\.pomoLanguage) private var language
    @State private var showFolderPicker = false
    @State private var draftState = "vacation"
    @State private var draftAppearance: AppearanceMode = .system
    @State private var draftInterfaceSize: InterfaceSize = .medium
    @State private var selectedSetting: SettingsItem = .state
    @State private var showsKeyboardSelection = false
    @FocusState private var settingsFocused: Bool

    private var isPhone: Bool {
        #if os(iOS)
        return horizontalSize == .compact
        #else
        return false
        #endif
    }

    /// No Divider here: the native title bar already draws its own lower edge on
    /// macOS, and a second hairline plus the first card's border reads as a
    /// double border right below the title bar.
    private var wideSettingsHeader: some View {
        HStack(alignment: .center, spacing: 12) {
            Button {
                vm.closeConfig()
            } label: {
                Label(language.text("Timer", "计时"), systemImage: "chevron.left")
                    .pomoFont(11, weight: .semibold)
                    .padding(.horizontal, 11)
                    .frame(height: 32)
                    .background(.ultraThinMaterial, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(language.text("Back to Timer", "返回计时"))
            Spacer(minLength: 8)
            if hasUnsavedChanges {
                saveButton(phone: false)
            }
            VStack(alignment: .trailing, spacing: 1) {
                SectionEyebrow(text: language.text("Configuration", "配置"))
                Text(language.text("Settings", "设置"))
                    .pomoFont(26, weight: .bold, design: .rounded)
            }
            .multilineTextAlignment(.trailing)
        }
        .padding(.horizontal, 26)
        .padding(.top, 16)
        .padding(.bottom, 8)
    }

    var body: some View {
        ZStack {
            PomoTheme.background(colorScheme)
            if isPhone {
                VStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 10) {
                        VStack(alignment: .leading, spacing: 1) {
                            SectionEyebrow(text: language.text("Configuration", "配置"))
                            Text(language.text("Settings", "设置"))
                                .pomoFont(34, chinese: 32, weight: .bold, design: .rounded)
                        }
                        Divider().opacity(0.25)
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 4)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            stateCard
                            appearanceCard
                            interfaceSizeCard
                            languageCard
                            storageCard
                            sponsorCard
                            aboutCard
                            if hasUnsavedChanges {
                                Color.clear.frame(height: 8)
                                HStack {
                                    Spacer()
                                    saveButton(phone: true)
                                }
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 12)
                        .padding(.bottom, 20)
                        .frame(maxWidth: 720, alignment: .leading)
                    }
                    .frame(maxWidth: .infinity)
                }
            } else {
                VStack(spacing: 0) {
                    wideSettingsHeader
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            stateCard
                            appearanceCard
                            interfaceSizeCard
                            languageCard
                            storageCard
                            sponsorCard
                            aboutCard
                        }
                        .padding(.horizontal, 26)
                        .padding(.top, 25)
                        .padding(.bottom, 20)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .frame(maxWidth: .infinity)
            }

            if let plan = vm.folderPlan {
                ZStack {
                    Color.black.opacity(0.36)
                        .ignoresSafeArea()
                        .contentShape(Rectangle())
                        .onTapGesture { vm.cancelFolderTransfer() }
                    folderTransferCard(plan)
                        .padding(24)
                        .transition(.scale(scale: 0.96).combined(with: .opacity))
                }
                .transition(.opacity)
            }
        }
        .animation(.spring(response: 0.34, dampingFraction: 0.86), value: vm.folderPlan?.id)
        .fileImporter(
            isPresented: $showFolderPicker,
            allowedContentTypes: [.folder],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let url = urls.first {
                vm.prepareSharedFolder(url)
            }
        }
        .focusable()
        .focusEffectDisabled()
        .focused($settingsFocused)
        .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow, .return, .escape]) { press in
            if vm.folderPlan != nil {
                if press.key == .escape { vm.cancelFolderTransfer() }
                return .handled
            }
            switch press.key {
            case .upArrow:
                moveSetting(by: -1)
            case .downArrow:
                moveSetting(by: 1)
            case .leftArrow:
                adjustSetting(by: -1)
            case .rightArrow:
                adjustSetting(by: 1)
            case .return:
                if selectedSetting == .sponsor {
                    openURL(sponsorURL)
                } else {
                    saveDrafts()
                }
            case .escape:
                vm.closeConfig()
            default:
                break
            }
            return .handled
        }
        .onAppear {
            loadDrafts()
            DispatchQueue.main.async { settingsFocused = true }
        }
        .onChange(of: vm.folderPlan?.id) { _, _ in
            if vm.folderPlan == nil {
                DispatchQueue.main.async { settingsFocused = true }
            }
        }
        .onChange(of: draftState) { _, _ in
            DispatchQueue.main.async { settingsFocused = true }
        }
        .onChange(of: draftAppearance) { _, _ in
            DispatchQueue.main.async { settingsFocused = true }
        }
        .onChange(of: draftInterfaceSize) { _, _ in
            DispatchQueue.main.async { settingsFocused = true }
        }
        .onChange(of: vm.language) { _, _ in
            DispatchQueue.main.async { settingsFocused = true }
        }
    }

    private func saveButton(phone: Bool) -> some View {
        Button {
            saveDrafts()
            DispatchQueue.main.async { settingsFocused = true }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "square.and.arrow.down")
                    .font(.system(size: phone ? 13 : 11, weight: .semibold))
                Text(language.text("Save", "保存"))
                    .pomoFont(phone ? 15 : 12, weight: .semibold)
            }
            .padding(.horizontal, phone ? 22 : 16)
            .frame(height: phone ? 44 : 34)
            .foregroundStyle(.white)
            .background(PomoTheme.accent, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func loadDrafts() {
        draftState = vm.state
        draftAppearance = vm.appearanceMode
        draftInterfaceSize = vm.interfaceSize
        showsKeyboardSelection = false
    }

    private var hasUnsavedChanges: Bool {
        draftState != vm.state
            || draftAppearance != vm.appearanceMode
            || draftInterfaceSize != vm.interfaceSize
    }

    private func saveDrafts() {
        if draftState != vm.state { vm.setState(draftState) }
        if draftAppearance != vm.appearanceMode { vm.setAppearance(draftAppearance) }
        if draftInterfaceSize != vm.interfaceSize { vm.setInterfaceSize(draftInterfaceSize) }
    }

    private func moveSetting(by delta: Int) {
        let items = SettingsItem.allCases
        let current = items.firstIndex(of: selectedSetting) ?? 0
        let next = (current + delta + items.count) % items.count
        selectedSetting = items[next]
        showsKeyboardSelection = true
    }

    private func adjustSetting(by delta: Int) {
        adjustSettingItem(selectedSetting, by: delta)
        showsKeyboardSelection = true
    }

    private func adjustSettingItem(_ item: SettingsItem, by delta: Int) {
        switch item {
        case .state:
            let items = PomoDatabase.validStates
            let current = items.firstIndex(of: draftState) ?? 0
            draftState = items[(current + delta + items.count) % items.count]
        case .appearance:
            let items = AppearanceMode.allCases
            let current = items.firstIndex(of: draftAppearance) ?? 0
            draftAppearance = items[(current + delta + items.count) % items.count]
        case .interfaceSize:
            let items = InterfaceSize.allCases
            let current = items.firstIndex(of: draftInterfaceSize) ?? 0
            draftInterfaceSize = items[(current + delta + items.count) % items.count]
        case .language:
            let items = AppLanguage.allCases
            let current = items.firstIndex(of: vm.language) ?? 0
            vm.setLanguage(items[(current + delta + items.count) % items.count])
        case .storage, .sponsor, .about:
            break
        }
    }


    /// Only draw the selection ring once the user actually uses keyboard
    /// navigation. Otherwise the very first card paints a bright indigo line
    /// right below the title bar, which reads as a second border.
    private func cardBorder(_ item: SettingsItem) -> some View {
        RoundedRectangle(cornerRadius: 22, style: .continuous)
            .strokeBorder(
                !isPhone && showsKeyboardSelection && selectedSetting == item
                    ? PomoTheme.indigo.opacity(0.9)
                    : Color.clear,
                lineWidth: 2
            )
    }

    private func stateBadge(_ state: String) -> some View {
        IconBadge(systemName: "circle.hexagongrid.fill", tint: PomoTheme.stateColor(state))
    }

    private func appearanceBadge(_ mode: AppearanceMode) -> some View {
        switch mode {
        case .system:
            return IconBadge(systemName: "circle.lefthalf.filled", tint: PomoTheme.indigo)
        case .light:
            return IconBadge(systemName: "sun.max.fill", tint: PomoTheme.amber)
        case .dark:
            return IconBadge(systemName: "moon.fill", tint: PomoTheme.violet)
        }
    }

    private func interfaceBadge(_ size: InterfaceSize) -> some View {
        switch size {
        case .small:
            return IconBadge(systemName: "textformat.size.smaller", tint: PomoTheme.teal)
        case .medium:
            return IconBadge(systemName: "textformat.size", tint: PomoTheme.indigo)
        case .large:
            return IconBadge(systemName: "textformat.size.larger", tint: PomoTheme.violet)
        }
    }

    private var interfaceSizeCard: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                interfaceBadge(draftInterfaceSize)
                VStack(alignment: .leading, spacing: 2) {
                    SectionEyebrow(text: language.text("Interface size", "界面尺寸"))
                    Text(language.text("Fonts, controls and pages", "字体、控件与页面"))
                        .pomoFont(10)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                GlassSegmented(
                    items: InterfaceSize.allCases,
                    selection: Binding(
                        get: { draftInterfaceSize },
                        set: { draftInterfaceSize = $0 }
                    ),
                    label: { pomoInterfaceSizeName($0, language) },
                    liquidGlass: isPhone
                )
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    interfaceBadge(draftInterfaceSize)
                    VStack(alignment: .leading, spacing: 2) {
                        SectionEyebrow(text: language.text("Interface size", "界面尺寸"))
                        Text(language.text("Fonts, controls and pages", "字体、控件与页面"))
                            .pomoFont(10)
                            .foregroundStyle(.secondary)
                    }
                }
                GlassSegmented(
                    items: InterfaceSize.allCases,
                    selection: Binding(
                        get: { draftInterfaceSize },
                        set: { draftInterfaceSize = $0 }
                    ),
                    label: { pomoInterfaceSizeName($0, language) },
                    liquidGlass: isPhone
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(padding: 14)
        .overlay(cardBorder(.interfaceSize))
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .simultaneousGesture(TapGesture().onEnded { selectedSetting = .interfaceSize })
    }

    private var appearanceCard: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                appearanceBadge(draftAppearance)
                VStack(alignment: .leading, spacing: 2) {
                    SectionEyebrow(text: language.text("Appearance", "外观"))
                    Text(language.text("System, light or dark mode", "跟随系统、浅色或深色"))
                        .pomoFont(10)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                GlassSegmented(
                    items: AppearanceMode.allCases,
                    selection: Binding(
                        get: { draftAppearance },
                        set: { draftAppearance = $0 }
                    ),
                    label: { pomoAppearanceName($0, language) },
                    liquidGlass: isPhone
                )
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    appearanceBadge(draftAppearance)
                    VStack(alignment: .leading, spacing: 2) {
                        SectionEyebrow(text: language.text("Appearance", "外观"))
                        Text(language.text("System, light or dark mode", "跟随系统、浅色或深色"))
                            .pomoFont(10)
                            .foregroundStyle(.secondary)
                    }
                }
                GlassSegmented(
                    items: AppearanceMode.allCases,
                    selection: Binding(
                        get: { draftAppearance },
                        set: { draftAppearance = $0 }
                    ),
                    label: { pomoAppearanceName($0, language) },
                    liquidGlass: isPhone
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(padding: 14)
        .overlay(cardBorder(.appearance))
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .simultaneousGesture(TapGesture().onEnded { selectedSetting = .appearance })
    }

    private var stateCard: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                stateBadge(draftState)
                VStack(alignment: .leading, spacing: 2) {
                    SectionEyebrow(text: language.text("State", "状态"))
                    Text(language.text("Workdays, holidays and vacation", "工作日、假期与休假"))
                        .pomoFont(10)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                GlassSegmented(
                    items: PomoDatabase.validStates,
                    selection: Binding(
                        get: { draftState },
                        set: { draftState = $0 }
                    ),
                    label: { pomoStateName($0, language) },
                    liquidGlass: isPhone
                )
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    stateBadge(draftState)
                    VStack(alignment: .leading, spacing: 2) {
                        SectionEyebrow(text: language.text("State", "状态"))
                        Text(language.text("Workdays, holidays and vacation", "工作日、假期与休假"))
                            .pomoFont(10)
                            .foregroundStyle(.secondary)
                    }
                }
                GlassSegmented(
                    items: PomoDatabase.validStates,
                    selection: Binding(
                        get: { draftState },
                        set: { draftState = $0 }
                    ),
                    label: { pomoStateName($0, language) },
                    liquidGlass: isPhone
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(padding: 14)
        .overlay(cardBorder(.state))
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .simultaneousGesture(TapGesture().onEnded { selectedSetting = .state })
    }

    private var languageCard: some View {
        HStack(spacing: 12) {
            IconBadge(systemName: "globe", tint: PomoTheme.teal)
            SectionEyebrow(text: language.text("Language", "语言"))
                .fixedSize(horizontal: true, vertical: false)
            Spacer(minLength: 4)
            GlassSegmented(
                items: AppLanguage.allCases,
                selection: Binding(
                    get: { vm.language },
                    set: { vm.setLanguage($0) }
                ),
                label: { $0.rawValue },
                liquidGlass: isPhone
            )
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(padding: 14)
        .overlay(cardBorder(.language))
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .simultaneousGesture(TapGesture().onEnded { selectedSetting = .language })
    }

    private var storageCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                IconBadge(systemName: storageIcon, tint: storageTint)
                VStack(alignment: .leading, spacing: 2) {
                    SectionEyebrow(text: language.text("Storage & sync", "存储与同步"))
                    Text(storageTitle)
                        .pomoFont(14, chinese: 16, weight: .semibold)
                    Text(vm.storageInfo.detail)
                        .pomoFont(9, design: .monospaced)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                }
                Spacer()
            }
            HStack(spacing: 8) {
                Button {
                    showFolderPicker = true
                } label: {
                    Label(
                        language.text("Choose iCloud Drive folder", "选择 iCloud Drive 文件夹"),
                        systemImage: "folder.badge.plus"
                    )
                        .pomoFont(11, weight: .semibold)
                        .padding(.horizontal, 12)
                        .frame(height: 34)
                        .foregroundStyle(.white)
                        .background(PomoTheme.accent, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                if vm.storageInfo.kind == .sharedFolder || vm.storageInfo.kind == .customPath {
                    Button {
                        vm.resetToDefaultStorage()
                    } label: {
                        Text(language.text("Use default", "使用默认"))
                            .pomoFont(11, weight: .semibold)
                            .padding(.horizontal, 12)
                            .frame(height: 34)
                            .background(.ultraThinMaterial, in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            Text(storageNote)
                .pomoFont(10, chinese: 12)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if !vm.syncStatus.isEmpty {
                Text(vm.syncStatus)
                    .pomoFont(10, chinese: 12, weight: .medium)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .glassCard(padding: 16)
        .overlay(cardBorder(.storage))
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .simultaneousGesture(TapGesture().onEnded { selectedSetting = .storage })
    }

    private func folderTransferCard(_ plan: FolderTransferPlan) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    SectionEyebrow(text: language.text("Switch storage", "切换存储"))
                    Text(plan.targetExists
                        ? language.text("Folder already contains pomo.db", "文件夹中已有 pomo.db")
                        : language.text("Empty target folder", "目标文件夹为空"))
                        .pomoFont(19, weight: .bold, design: .rounded)
                }
                Spacer()
                Button {
                    vm.cancelFolderTransfer()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .frame(width: 28, height: 28)
                        .background(.white.opacity(0.08), in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
            }
            Text(language.text("From: \(plan.sourceURL.path)", "从：\(plan.sourceURL.path)"))
                .pomoFont(9, chinese: 11, design: .monospaced)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            Text(language.text("To: \(plan.targetURL.path)", "到：\(plan.targetURL.path)"))
                .pomoFont(9, chinese: 11, design: .monospaced)
                .foregroundStyle(.secondary)
                .lineLimit(2)

            if !plan.conflicts.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Label(
                        language.text("Merge blocked by conflicts", "存在冲突，无法合并"),
                        systemImage: "exclamationmark.triangle.fill"
                    )
                        .pomoFont(11, weight: .semibold)
                        .foregroundStyle(PomoTheme.amber)
                    ForEach(plan.conflicts.prefix(4), id: \.self) { conflict in
                        Text("• \(conflict)")
                            .pomoFont(10)
                            .foregroundStyle(.secondary)
                    }
                    if plan.conflicts.count > 4 {
                        Text(language.text(
                            "… and \(plan.conflicts.count - 4) more",
                            "… 另有 \(plan.conflicts.count - 4) 项"
                        ))
                            .pomoFont(10)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(PomoTheme.amber.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
            }

            transferOption(
                action: .merge,
                title: language.text("Merge into target (default)", "合并到目标文件夹（默认）"),
                detail: plan.targetExists
                    ? language.text(
                        "Combine sessions from both databases; delete the old source database.",
                        "合并两个数据库的记录，并删除原数据库。"
                    )
                    : language.text(
                        "No database in target yet: move current database there and delete the old file.",
                        "目标文件夹中还没有数据库：将当前数据库移过去并删除原文件。"
                    ),
                enabled: plan.canMerge,
                tint: PomoTheme.indigo
            )
            transferOption(
                action: .overwrite,
                title: language.text("Overwrite target", "覆盖目标文件夹"),
                detail: language.text(
                    "Replace target data with current data; delete the old source database.",
                    "用当前数据替换目标数据，并删除原数据库。"
                ),
                enabled: true,
                tint: PomoTheme.rose
            )
            transferOption(
                action: .keepTarget,
                title: language.text("Keep target unchanged", "保留目标文件夹不变"),
                detail: plan.targetExists
                    ? language.text(
                        "Use target data as-is; keep the old source database file.",
                        "直接使用目标数据，保留原数据库文件。"
                    )
                    : language.text(
                        "Use a new empty database in target; keep the old source database file.",
                        "在目标文件夹中使用新的空数据库，保留原数据库文件。"
                    ),
                enabled: true,
                tint: PomoTheme.teal
            )
            Text(language.text("Tap outside to cancel.", "点击空白处取消。"))
                .pomoFont(10, weight: .medium, design: .rounded)
                .foregroundStyle(.secondary)
        }
        .padding(18)
        .frame(maxWidth: 440)
        .background(PomoTheme.surface(colorScheme), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(.white.opacity(0.14), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.35), radius: 30, y: 16)
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .onTapGesture {}
    }

    private func transferOption(
        action: FolderTransferAction,
        title: String,
        detail: String,
        enabled: Bool,
        tint: Color
    ) -> some View {
        Button {
            if enabled { vm.applyFolderTransfer(action) }
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: enabled ? "circle.inset.filled" : "nosign")
                    .foregroundStyle(enabled ? tint : Color.secondary.opacity(0.5))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .pomoFont(13, weight: .semibold)
                    Text(detail)
                        .pomoFont(10)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                enabled ? tint.opacity(0.12) : Color.gray.opacity(0.08),
                in: Capsule()
            )
            .contentShape(Capsule())
            .opacity(enabled ? 1 : 0.52)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    private var storageIcon: String {
        switch vm.storageInfo.kind {
        case .iCloud: return "icloud.fill"
        case .sharedFolder: return "folder.fill.badge.person.crop"
        case .customPath: return "internaldrive"
        case .local: return "internaldrive"
        }
    }

    private var storageTint: Color {
        switch vm.storageInfo.kind {
        case .iCloud, .sharedFolder: return PomoTheme.teal
        default: return .secondary
        }
    }

    private var storageTitle: String {
        switch vm.storageInfo.kind {
        case .iCloud:
            return language.text("iCloud sync (append-only logs)", "iCloud 同步（追加日志）")
        case .sharedFolder:
            return language.text(
                "Sync folder (append-only logs)",
                "同步文件夹（追加日志）"
            )
        case .customPath:
            return language.text("Local database (custom path)", "本地数据库（自定义路径）")
        case .local:
            return language.text("Local database (not synced)", "本地数据库（未同步）")
        }
    }

    private var storageNote: String {
        switch vm.storageInfo.kind {
        case .iCloud:
            return language.text(
                "Append-only event logs sync through the iCloud container. Each device writes only its own folder; sessions, tags and daily summaries are rebuilt from events.",
                "通过 iCloud 容器同步追加式事件日志。每台设备只写自己的文件夹；记录、标签和每日汇总均由事件重算。"
            )
        case .sharedFolder:
            return language.text(
                "Append-only event logs sync through this shared folder. Each device writes only its own folder; conflicts are merged deterministically by HLC.",
                "通过该共享文件夹同步追加式事件日志。每台设备只写自己的文件夹；冲突按 HLC 确定性合并。"
            )
        case .local, .customPath:
            return language.text(
                "Local only. Choose the same iCloud Drive / Files folder on Mac and iPhone to exchange append-only event logs. Each device keeps its own local database.",
                "仅本地存储。请在 Mac 和 iPhone 上选择同一个 iCloud Drive /“文件”文件夹来交换追加式事件日志；每台设备保留自己的本地数据库。"
            )
        }
    }

    private var sponsorCard: some View {
        Button {
            selectedSetting = .sponsor
            openURL(sponsorURL)
        } label: {
            HStack(spacing: 10) {
                IconBadge(systemName: "heart.fill", tint: PomoTheme.rose)
                VStack(alignment: .leading, spacing: 2) {
                    SectionEyebrow(text: language.text("Support", "支持"))
                    Text(language.text("Sponsor Pomo", "赞助 Pomo"))
                        .pomoFont(13, weight: .semibold)
                }
                Spacer()
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .glassCard(padding: 14)
            .overlay(cardBorder(.sponsor))
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var aboutCard: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                SectionEyebrow(text: language.text("About", "关于"))
                Text("Pomo")
                    .pomoFont(13, weight: .semibold)
            }
            Spacer()
            Text("v\(PomoVersion.string)")
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(.secondary)
        }
        .glassCard(padding: 14)
        .overlay(cardBorder(.about))
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .simultaneousGesture(TapGesture().onEnded { selectedSetting = .about })
    }
}

private enum FilterKind: String, Identifiable {
    case tag, mark, at
    var id: String { rawValue }
}

private struct FuzzySpecial: Identifiable {
    let id: String
    let title: String
    let subtitle: String?
    let icon: String
}

private enum FuzzySelection {
    case value(String)
    case created(String)
    case special(String)
}

private func fuzzyMatch(_ query: String, _ text: String) -> Int? {
    let q = Array(query.lowercased())
    let t = Array(text.lowercased())
    if q.isEmpty { return 0 }
    var qi = 0
    var score = 0
    var last = -2
    for (index, character) in t.enumerated() {
        if qi < q.count && character == q[qi] {
            score += index == last + 1 ? 14 : 4
            if index == 0 { score += 8 }
            if t[index] == q[qi] && text.lowercased().prefix(index).isEmpty { score += 10 }
            last = index
            qi += 1
        }
    }
    guard qi == q.count else { return nil }
    return score + max(0, 40 - text.count)
}

private struct FilterControls: View {
    @ObservedObject var vm: PomoViewModel
    @Binding var filter: PomoFilter
    let onOpen: (FilterKind) -> Void
    var focused: FilterKind? = nil
    var inline: Bool = false
    @Environment(\.pomoLanguage) private var language

    private var pills: some View {
        HStack(spacing: 8) {
            Button { onOpen(.tag) } label: {
                FilterPill(
                    title: language.text("Tag", "标签"), value: tagText, icon: "tag.fill",
                    active: filter.tag != nil, focused: focused == .tag
                )
            }
            .buttonStyle(.plain)
            .captureBackendFocus(.filter(.tag))
            Button { onOpen(.mark) } label: {
                FilterPill(
                    title: language.text("Mark", "备注"), value: markText, icon: "text.alignleft",
                    active: filter.mark != nil, focused: focused == .mark
                )
            }
            .buttonStyle(.plain)
            .captureBackendFocus(.filter(.mark))
            Button { onOpen(.at) } label: {
                FilterPill(
                    title: language.text("At", "时间"), value: atText, icon: "calendar",
                    active: filter.atStart != nil || filter.atEnd != nil, focused: focused == .at
                )
            }
            .buttonStyle(.plain)
            .captureBackendFocus(.filter(.at))
        }
        .padding(.vertical, 1)
    }

    var body: some View {
        if inline {
            pills
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                pills
            }
        }
    }

    private var tagText: String {
        guard let tag = filter.tag else { return language.text("All", "全部") }
        return tag.isEmpty ? language.text("Untagged", "无标签") : tag
    }

    private var markText: String {
        guard let mark = filter.mark else { return language.text("All", "全部") }
        return mark.isEmpty ? language.text("Unmarked", "无备注") : mark
    }

    private var atText: String {
        if let start = filter.atStart, let end = filter.atEnd {
            return "\(PomoFormat.shortDate(start, language: language)) – \(PomoFormat.shortDate(end, language: language))"
        }
        if let days = filter.lastDays {
            if days == 1 { return language.text("1 day", "1 天") }
            return language.text("\(Int(days)) days", "\(Int(days)) 天")
        }
        return language.text("All time", "全部时间")
    }
}

private struct FilterPill: View {
    let title: String
    let value: String
    let icon: String
    let active: Bool
    var focused: Bool = false
    @Environment(\.horizontalSizeClass) private var horizontalSize
    @Environment(\.pomoLanguage) private var language

    private var isPhone: Bool {
        #if os(iOS)
        return horizontalSize == .compact
        #else
        return false
        #endif
    }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .pomoFont(isPhone ? 11 : 9, weight: .semibold)
                .foregroundStyle(active ? Color.white.opacity(0.85) : PomoTheme.indigo)
            Text(title)
                .pomoFont(isPhone ? 11 : 10, weight: .semibold)
                .foregroundStyle(active ? Color.white.opacity(0.68) : Color.secondary)
            Text(value)
                .pomoFont(isPhone ? 12 : 11, weight: .semibold)
                .foregroundStyle(active ? Color.white : Color.primary.opacity(0.86))
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .padding(.horizontal, language.width(isPhone ? 12 : 10, isPhone ? 15 : 13))
        .frame(height: language.width(isPhone ? 44 : 32, isPhone ? 46 : 34))
        .background {
            if active {
                Capsule().fill(PomoTheme.accent)
            } else {
                Capsule().fill(.ultraThinMaterial)
            }
        }
        .overlay(
            Capsule().strokeBorder(
                focused
                    ? PomoTheme.teal
                    : (active ? Color.white.opacity(0.16) : Color.primary.opacity(0.10)),
                lineWidth: focused ? 2 : 0.75
            )
        )
        .shadow(color: focused ? PomoTheme.teal.opacity(0.35) : .clear, radius: 5)
        .fixedSize(horizontal: true, vertical: false)
        .contentShape(Capsule())
    }
}

#if os(macOS)
private struct BackspaceKeyMonitor: NSViewRepresentable {
    let onBackspace: () -> Bool

    final class Coordinator {
        var onBackspace: () -> Bool = { false }
        weak var view: NSView?
        var monitor: Any?

        func removeMonitor() {
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        context.coordinator.view = view
        context.coordinator.onBackspace = onBackspace
        context.coordinator.monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak coordinator = context.coordinator] event in
            guard let coordinator, let window = coordinator.view?.window,
                  event.window === window else { return event }
            if event.keyCode == 51 || event.keyCode == 117 {
                if coordinator.onBackspace() { return nil }
            }
            return event
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.view = nsView
        context.coordinator.onBackspace = onBackspace
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.removeMonitor()
    }
}
#endif

private struct BackspaceMonitorModifier: ViewModifier {
    let onBackspace: () -> Bool

    func body(content: Content) -> some View {
        #if os(macOS)
        content.background(BackspaceKeyMonitor(onBackspace: onBackspace))
        #else
        content
        #endif
    }
}

private struct CapsuleFlowLayout: Layout {
    var spacing: CGFloat = 7
    var lineSpacing: CGFloat = 7

    func sizeThatFits(
        proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > maxWidth {
                x = 0
                y += rowHeight + lineSpacing
                rowHeight = 0
            }
            x += size.width + spacing
            widest = max(widest, x - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: widest, height: y + rowHeight)
    }

    func placeSubviews(
        in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + lineSpacing
                rowHeight = 0
            }
            view.place(
                at: CGPoint(x: x, y: y),
                anchor: .topLeading,
                proposal: ProposedViewSize(size)
            )
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

private struct CapsuleFramePreferenceKey: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]

    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

private enum PickDirection {
    case up, down, left, right
}

private struct FuzzyPickerModal: View {
    let title: String
    let prompt: String
    let items: [String]
    let selected: String?
    let allowCreate: Bool
    let specials: [FuzzySpecial]
    let onSelect: (FuzzySelection) -> Void
    let onDelete: ((String) -> Void)?
    let onCancel: () -> Void
    let listMaxHeight: CGFloat

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.pomoLanguage) private var language
    @State private var query = ""
    @State private var highlighted = 0
    @State private var deleteConfirmID: String?
    @State private var rowFrames: [String: CGRect] = [:]
    @FocusState private var focused: Bool

    init(
        title: String, prompt: String, items: [String], selected: String?,
        allowCreate: Bool, specials: [FuzzySpecial],
        onSelect: @escaping (FuzzySelection) -> Void,
        onDelete: ((String) -> Void)? = nil,
        onCancel: @escaping () -> Void,
        listMaxHeight: CGFloat = 190
    ) {
        self.title = title
        self.prompt = prompt
        self.items = items
        self.selected = selected
        self.allowCreate = allowCreate
        self.specials = specials
        self.onSelect = onSelect
        self.onDelete = onDelete
        self.onCancel = onCancel
        self.listMaxHeight = listMaxHeight
    }

    private struct Row: Identifiable {
        enum Kind {
            case special(FuzzySpecial)
            case value(String)
            case create(String)
        }
        let id: String
        let title: String
        let subtitle: String?
        let kind: Kind
    }

    private var rows: [Row] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var result: [Row] = []
        for special in specials {
            if trimmed.isEmpty || fuzzyMatch(trimmed, special.title + " " + special.id) != nil {
                result.append(
                    Row(
                        id: "s-\(special.id)", title: special.title,
                        subtitle: special.subtitle,
                        kind: .special(special)
                    )
                )
            }
        }
        let matches: [(String, Int)] = items.compactMap { item in
            if trimmed.isEmpty { return (item, 0) }
            guard let score = fuzzyMatch(trimmed, item) else { return nil }
            return (item, score)
        }.sorted { lhs, rhs in
            if lhs.1 == rhs.1 { return lhs.0.localizedCaseInsensitiveCompare(rhs.0) == .orderedAscending }
            return lhs.1 > rhs.1
        }
        for (item, _) in matches {
            result.append(
                Row(
                    id: "v-\(item)", title: item,
                    subtitle: item == selected ? language.text("current", "当前") : nil,
                    kind: .value(item)
                )
            )
        }
        if allowCreate, !trimmed.isEmpty, trimmed.count <= PomoDatabase.maxCategoryLength,
           !items.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            result.append(
                Row(
                    id: "c-\(trimmed)", title: "＋ \(trimmed)",
                    subtitle: language.text("create", "创建"),
                    kind: .create(trimmed)
                )
            )
        }
        return result
    }

    private var safeHighlight: Int {
        guard !rows.isEmpty else { return 0 }
        return min(max(0, highlighted), rows.count - 1)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    SectionEyebrow(text: language.text("Quick pick", "快速选择"))
                    Text(title)
                        .pomoFont(19, weight: .bold, design: .rounded)
                }
                Spacer()
                Button(action: onCancel) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .frame(width: 28, height: 28)
                        .background(.white.opacity(0.08), in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
            }

            ScrollViewReader { proxy in
                ScrollView {
                    CapsuleFlowLayout(spacing: 7, lineSpacing: 7) {
                        ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                            let isHighlighted = index == safeHighlight
                            let isDeleting = deleteConfirmID == row.id
                            Button {
                                choose(row)
                            } label: {
                                VStack(spacing: 1) {
                                    Text(row.title)
                                        .pomoFont(12, weight: .semibold)
                                        .lineLimit(1)
                                    if let subtitle = isDeleting
                                        ? language.text("Press ⌫ again", "再按一次 ⌫") : row.subtitle
                                    {
                                        Text(subtitle)
                                            .pomoFont(8, weight: .medium)
                                            .opacity(0.8)
                                            .lineLimit(1)
                                    }
                                }
                                .padding(.horizontal, 12)
                                .frame(height: isDeleting || row.subtitle != nil ? 40 : 34)
                                .foregroundStyle(
                                    isHighlighted || isDeleting ? Color.white : Color.primary
                                )
                                .background {
                                    if isDeleting {
                                        Capsule().fill(PomoTheme.danger)
                                    } else if isHighlighted {
                                        Capsule().fill(PomoTheme.accent)
                                    } else if case .create = row.kind {
                                        Capsule().fill(PomoTheme.teal.opacity(0.14))
                                    } else {
                                        Capsule().fill(.white.opacity(0.06))
                                    }
                                }
                                .overlay {
                                    if isDeleting {
                                        Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 1)
                                    } else if isHighlighted {
                                        Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 1)
                                    } else if case .create = row.kind {
                                        Capsule().strokeBorder(PomoTheme.teal.opacity(0.45), lineWidth: 0.75)
                                    } else {
                                        Capsule().strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.75)
                                    }
                                }
                                .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .id(row.id)
                            .background(
                                GeometryReader { proxy in
                                    Color.clear.preference(
                                        key: CapsuleFramePreferenceKey.self,
                                        value: [row.id: proxy.frame(in: .named("fuzzyCapsules"))]
                                    )
                                }
                            )
                        }
                    }
                    .coordinateSpace(name: "fuzzyCapsules")
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .onPreferenceChange(CapsuleFramePreferenceKey.self) { frames in
                    rowFrames = frames
                }
                .onChange(of: safeHighlight) { _, index in
                    guard index < rows.count else { return }
                    withAnimation(.easeInOut(duration: 0.15)) {
                        proxy.scrollTo(rows[index].id, anchor: .center)
                    }
                }
            }
            .padding(.top, 4)
            .frame(minHeight: 90, maxHeight: listMaxHeight)

            TextField(prompt, text: $query)
                .textFieldStyle(.plain)
                .pomoFont(13)
                .padding(.horizontal, 12)
                .frame(height: 36)
                .background(
                    .white.opacity(0.07),
                    in: RoundedRectangle(cornerRadius: 18, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(PomoTheme.indigo.opacity(0.45), lineWidth: 1)
                )
                .focused($focused)
                .onSubmit { chooseCurrent() }
                .onKeyPress(.upArrow) {
                    navigate(.up)
                    return .handled
                }
                .onKeyPress(.downArrow) {
                    navigate(.down)
                    return .handled
                }
                .onKeyPress(.leftArrow) {
                    navigate(.left)
                    return .handled
                }
                .onKeyPress(.rightArrow) {
                    navigate(.right)
                    return .handled
                }
                .onKeyPress(.delete) {
                    if !query.isEmpty { return .ignored }
                    return deleteCurrent() ? .handled : .ignored
                }
                .onKeyPress(.escape) {
                    onCancel()
                    return .handled
                }
        }
        .padding(20)
        .background(PomoTheme.surface(colorScheme), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(.white.opacity(0.14), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.35), radius: 30, y: 16)
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .onTapGesture { focused = true }
        .onKeyPress(.escape) {
            onCancel()
            return .handled
        }
        .modifier(BackspaceMonitorModifier(onBackspace: handleBackspace))
        .onChange(of: query) { _, newValue in
            if newValue.count > PomoDatabase.maxCategoryLength {
                query = String(newValue.prefix(PomoDatabase.maxCategoryLength))
                return
            }
            highlighted = 0
            deleteConfirmID = nil
        }
        .onChange(of: items) { _, _ in
            if highlighted >= rows.count { highlighted = max(0, rows.count - 1) }
            if let id = deleteConfirmID, !rows.contains(where: { $0.id == id }) {
                deleteConfirmID = nil
            }
        }
        .onAppear {
            DispatchQueue.main.async { focused = true }
        }
        .task { focused = true }
    }

    private func moveHighlight(by delta: Int) {
        guard !rows.isEmpty else { return }
        deleteConfirmID = nil
        highlighted = min(max(0, safeHighlight + delta), rows.count - 1)
    }

    private func navigate(_ direction: PickDirection) {
        guard !rows.isEmpty else { return }
        let currentID = rows[safeHighlight].id
        guard let current = rowFrames[currentID] else {
            switch direction {
            case .left, .up:
                moveHighlight(by: -1)
            case .right, .down:
                moveHighlight(by: 1)
            }
            return
        }
        var bestIndex: Int?
        var bestScore = CGFloat.greatestFiniteMagnitude
        for (index, row) in rows.enumerated() where index != safeHighlight {
            guard let frame = rowFrames[row.id] else { continue }
            let dx = frame.midX - current.midX
            let dy = frame.midY - current.midY
            let score: CGFloat
            switch direction {
            case .left:
                guard dx < -1 else { continue }
                score = abs(dx) + abs(dy) * 10
            case .right:
                guard dx > 1 else { continue }
                score = abs(dx) + abs(dy) * 10
            case .up:
                guard dy < -1 else { continue }
                score = abs(dy) * 10 + abs(dx)
            case .down:
                guard dy > 1 else { continue }
                score = abs(dy) * 10 + abs(dx)
            }
            if score < bestScore {
                bestScore = score
                bestIndex = index
            }
        }
        if let bestIndex {
            deleteConfirmID = nil
            highlighted = bestIndex
        }
    }

    private func handleBackspace() -> Bool {
        guard query.isEmpty else { return false }
        return deleteCurrent()
    }

    @discardableResult
    private func deleteCurrent() -> Bool {
        guard !rows.isEmpty, let onDelete else { return false }
        let row = rows[safeHighlight]
        guard case .value(let value) = row.kind else { return false }
        if deleteConfirmID == row.id {
            deleteConfirmID = nil
            onDelete(value)
        } else {
            deleteConfirmID = row.id
        }
        return true
    }

    private func chooseCurrent() {
        guard !rows.isEmpty else { return }
        choose(rows[safeHighlight])
    }

    private func choose(_ row: Row) {
        deleteConfirmID = nil
        switch row.kind {
        case .special(let special):
            onSelect(.special(special.id))
        case .value(let value):
            onSelect(.value(value))
        case .create(let value):
            onSelect(.created(value))
        }
    }
}

private struct TimeSlider: View {
    let title: String
    @Binding var minutes: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .pomoFont(10, weight: .semibold)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(PomoFormat.hhmm(minutes))
                    .pomoNumberFont(11, weight: .semibold, monospaced: true)
            }
            GeometryReader { geo in
                let width = max(1, geo.size.width)
                let thumb: CGFloat = 20
                let usable = max(1, width - thumb)
                let ratio = min(1, max(0, minutes / 1439.0))
                let knobX = usable * ratio
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(.white.opacity(0.12))
                        .frame(height: 8)
                    Capsule()
                        .fill(PomoTheme.accent)
                        .frame(width: min(width, knobX + thumb / 2), height: 8)
                    Circle()
                        .fill(.white)
                        .frame(width: thumb, height: thumb)
                        .overlay(Circle().strokeBorder(PomoTheme.indigo.opacity(0.55), lineWidth: 1))
                        .shadow(color: .black.opacity(0.25), radius: 4, y: 2)
                        .offset(x: knobX)
                }
                .frame(height: thumb)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            let location = value.location.x - thumb / 2
                            let newRatio = min(1, max(0, location / usable))
                            minutes = (newRatio * 1439.0).rounded()
                        }
                )
            }
            .frame(height: 22)
        }
    }
}

private struct CalendarRangePickerModal: View {
    let initial: PomoFilter
    let onApply: (PomoFilter) -> Void
    let onAllTime: () -> Void
    let onCancel: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.pomoLanguage) private var language
    @State private var monthStart: Date
    @State private var startDay: Date?
    @State private var endDay: Date?
    @State private var startMinutes: Double
    @State private var endMinutes: Double
    @State private var editingMonthYear = false
    @State private var monthQuery = ""
    @FocusState private var monthFieldFocused: Bool
    @FocusState private var calendarFocused: Bool

    private let calendar = Calendar.current
    private var monthNames: [String] {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: language == .chinese ? "zh_CN" : "en_US_POSIX")
        return formatter.monthSymbols ?? []
    }

    init(
        initial: PomoFilter,
        onApply: @escaping (PomoFilter) -> Void,
        onAllTime: @escaping () -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.initial = initial
        self.onApply = onApply
        self.onAllTime = onAllTime
        self.onCancel = onCancel
        let cal = Calendar.current
        var start: Date?
        var end: Date?
        var startMin = 0.0
        var endMin = 1439.0
        if let s = initial.atStart, let e = initial.atEnd {
            start = cal.startOfDay(for: s)
            end = cal.startOfDay(for: e)
            startMin = Double(cal.component(.hour, from: s) * 60 + cal.component(.minute, from: s))
            endMin = Double(cal.component(.hour, from: e) * 60 + cal.component(.minute, from: e))
        } else if let days = initial.lastDays {
            let today = cal.startOfDay(for: Date())
            end = today
            start = cal.date(byAdding: .day, value: -max(0, Int(days) - 1), to: today)
        }
        _startDay = State(initialValue: start)
        _endDay = State(initialValue: end)
        _startMinutes = State(initialValue: startMin)
        _endMinutes = State(initialValue: endMin)
        let base = start ?? Date()
        let comps = cal.dateComponents([.year, .month], from: base)
        _monthStart = State(initialValue: cal.date(from: comps) ?? base)
    }

    private var daysInGrid: [Date?] {
        guard let interval = calendar.dateInterval(of: .month, for: monthStart) else { return [] }
        let first = interval.start
        let weekday = calendar.component(.weekday, from: first)
        let leading = (weekday - calendar.firstWeekday + 7) % 7
        let range = calendar.range(of: .day, in: .month, for: first) ?? 1..<1
        var result: [Date?] = Array(repeating: nil, count: leading)
        for day in range {
            if let date = calendar.date(byAdding: .day, value: day - 1, to: first) {
                result.append(calendar.startOfDay(for: date))
            }
        }
        while result.count % 7 != 0 { result.append(nil) }
        return result
    }

    private var weekdaySymbols: [String] {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: language == .chinese ? "zh_CN" : "en_US_POSIX")
        let symbols = formatter.veryShortWeekdaySymbols ?? calendar.veryShortWeekdaySymbols
        let shift = max(0, calendar.firstWeekday - 1)
        return Array(symbols[shift...]) + Array(symbols[..<shift])
    }

    private var monthTitle: String {
        let formatter = DateFormatter()
        if language == .chinese {
            formatter.locale = Locale(identifier: "zh_CN")
            formatter.dateFormat = "yyyy年M月"
        } else {
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "MMMM yyyy"
        }
        return formatter.string(from: monthStart)
    }

    private var normalizedRange: (Date, Date)? {
        guard let startDay, let endDay else { return nil }
        return startDay <= endDay ? (startDay, endDay) : (endDay, startDay)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    SectionEyebrow(text: language.text("Date filter", "时间筛选"))
                    Text(language.text("Choose date range", "选择时间范围"))
                        .pomoFont(19, weight: .bold, design: .rounded)
                }
                Spacer()
                Button(action: onCancel) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .frame(width: 28, height: 28)
                        .background(.white.opacity(0.08), in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
            }

            HStack {
                Button {
                    moveMonth(-1)
                } label: {
                    Image(systemName: "chevron.left")
                        .frame(width: 28, height: 28)
                        .background(.white.opacity(0.07), in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                Spacer()
                Button {
                    editingMonthYear.toggle()
                    if editingMonthYear {
                        monthQuery = ""
                        DispatchQueue.main.async { monthFieldFocused = true }
                    } else {
                        monthFieldFocused = false
                        calendarFocused = true
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text(monthTitle)
                            .pomoFont(14, weight: .semibold)
                        Image(systemName: "pencil")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .background(.white.opacity(0.07), in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                Spacer()
                Button {
                    moveMonth(1)
                } label: {
                    Image(systemName: "chevron.right")
                        .frame(width: 28, height: 28)
                        .background(.white.opacity(0.07), in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
            }

            if editingMonthYear {
                VStack(alignment: .leading, spacing: 6) {
                    TextField(
                        language.text(
                            "Type month or year (e.g. mar 2027, 2026-12)",
                            "输入月份或年份（如 2027-03、2026-12）"
                        ),
                        text: $monthQuery
                    )
                        .textFieldStyle(.plain)
                        .pomoFont(12)
                        .padding(.horizontal, 11)
                        .frame(height: 34)
                        .background(.white.opacity(0.07), in: Capsule())
                        .focused($monthFieldFocused)
                        .onSubmit { applyFirstMonthSuggestion() }
                        .onKeyPress(.escape) {
                            onCancel()
                            return .handled
                        }
                    if !monthSuggestions.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(Array(monthSuggestions.enumerated()), id: \.element) { index, date in
                                    Button {
                                        monthStart = date
                                        editingMonthYear = false
                                        monthQuery = ""
                                    } label: {
                                        Text(suggestionTitle(date))
                                            .pomoFont(11, weight: .semibold)
                                            .padding(.horizontal, 11)
                                            .frame(height: 30)
                                            .foregroundStyle(.white)
                                            .background(
                                                index == 0 ? AnyShapeStyle(PomoTheme.accent) : AnyShapeStyle(.white.opacity(0.08)),
                                                in: Capsule()
                                            )
                                            .contentShape(Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
                .padding(10)
                .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 14))
            }

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 4) {
                ForEach(weekdaySymbols, id: \.self) { symbol in
                    Text(symbol)
                        .pomoFont(9, weight: .semibold)
                        .foregroundStyle(.secondary)
                        .frame(height: 22)
                }
                ForEach(Array(daysInGrid.enumerated()), id: \.offset) { _, day in
                    if let day {
                        dayCell(day)
                    } else {
                        Color.clear.frame(height: 34)
                    }
                }
            }

            if let (start, end) = normalizedRange {
                Text("\(PomoFormat.shortDate(start, language: language)) \(PomoFormat.hhmm(startMinutes)) → \(PomoFormat.shortDate(end, language: language)) \(PomoFormat.hhmm(endMinutes))")
                    .pomoFont(11, weight: .semibold, design: .rounded)
                    .foregroundStyle(.secondary)
            } else if startDay != nil {
                Text(language.text("Pick the end date", "请选择结束日期"))
                    .pomoFont(11, weight: .medium, design: .rounded)
                    .foregroundStyle(.secondary)
            } else {
                Text(language.text("Tap two dates to select a range", "点击两个日期以选择范围"))
                    .pomoFont(11, weight: .medium, design: .rounded)
                    .foregroundStyle(.secondary)
            }

            TimeSlider(
                title: language.text("Start time", "开始时间"),
                minutes: $startMinutes
            )
            TimeSlider(
                title: language.text("End time", "结束时间"),
                minutes: $endMinutes
            )

            HStack(spacing: 8) {
                Button {
                    onAllTime()
                } label: {
                    Text(language.text("Reset (to all time)", "重置（全部时间）"))
                        .pomoFont(11, weight: .semibold)
                        .padding(.horizontal, 12)
                        .frame(height: 34)
                        .background(.ultraThinMaterial, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                Spacer()
                Button {
                    applyRange()
                } label: {
                    Text(language.text("Apply range", "应用范围"))
                        .pomoFont(12, weight: .semibold)
                        .padding(.horizontal, 18)
                        .frame(height: 34)
                        .foregroundStyle(.white)
                        .background(PomoTheme.accent, in: Capsule())
                        .opacity(endDay == nil ? 0.4 : 1)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(endDay == nil)
            }
        }
        .padding(18)
        .frame(maxWidth: 390)
        .background(PomoTheme.surface(colorScheme), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(.white.opacity(0.14), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.35), radius: 30, y: 16)
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .onTapGesture {}
        .focusable()
        .focused($calendarFocused)
        .onKeyPress(keys: [.leftArrow, .rightArrow, .return, .escape]) { press in
            if press.key == .escape {
                onCancel()
                return .handled
            }
            if editingMonthYear { return .ignored }
            handleKey(press.key)
            return .handled
        }
        .onAppear {
            DispatchQueue.main.async { calendarFocused = true }
        }
    }

    private func extractYear(_ text: String) -> Int? {
        let tokens = text.split(whereSeparator: { !$0.isNumber })
        for token in tokens where token.count == 4 {
            if let year = Int(token), year >= 1970, year <= 2100 { return year }
        }
        return nil
    }

    private var monthSuggestions: [Date] {
        let query = monthQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let currentYear = calendar.component(.year, from: monthStart)
        let years = extractYear(query).map { [$0] } ?? [currentYear]
        var scored: [(Date, Int)] = []
        for year in years {
            for (index, name) in monthNames.enumerated() {
                var comps = DateComponents()
                comps.year = year
                comps.month = index + 1
                comps.day = 1
                guard let date = calendar.date(from: comps) else { continue }
                let title = "\(name) \(year)"
                let numeric = String(format: "%04d-%02d", year, index + 1)
                if query.isEmpty {
                    scored.append((date, 0))
                } else if let score = fuzzyMatch(query, title) ?? fuzzyMatch(query, numeric) {
                    scored.append((date, score))
                }
            }
        }
        return scored.sorted { lhs, rhs in
            if lhs.1 == rhs.1 { return lhs.0 < rhs.0 }
            return lhs.1 > rhs.1
        }.prefix(10).map(\.0)
    }

    private func suggestionTitle(_ date: Date) -> String {
        let formatter = DateFormatter()
        if language == .chinese {
            formatter.locale = Locale(identifier: "zh_CN")
            formatter.dateFormat = "yyyy年M月"
        } else {
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "MMM yyyy"
        }
        return formatter.string(from: date)
    }

    private func applyFirstMonthSuggestion() {
        guard let first = monthSuggestions.first else { return }
        monthStart = first
        editingMonthYear = false
        monthQuery = ""
    }

    private func moveMonth(_ delta: Int) {
        monthStart = calendar.date(byAdding: .month, value: delta, to: monthStart) ?? monthStart
    }

    private func handleKey(_ key: KeyEquivalent) {
        switch key {
        case .leftArrow:
            if !editingMonthYear { moveMonth(-1) }
        case .rightArrow:
            if !editingMonthYear { moveMonth(1) }
        case .return:
            if editingMonthYear {
                applyFirstMonthSuggestion()
            } else if endDay != nil {
                applyRange()
            }
        default:
            break
        }
    }

    private func dayCell(_ day: Date) -> some View {
        let inRange: Bool = {
            guard let (start, end) = normalizedRange else { return false }
            return day >= start && day <= end
        }()
        let isStart = startDay.map { calendar.isDate($0, inSameDayAs: day) } ?? false
        let isEnd = endDay.map { calendar.isDate($0, inSameDayAs: day) } ?? false
        let isToday = calendar.isDateInToday(day)
        return Button {
            pick(day)
        } label: {
                Text("\(calendar.component(.day, from: day))")
                    .pomoNumberFont(11, weight: isStart || isEnd ? .bold : .medium)
                .foregroundStyle(isStart || isEnd ? Color.white : Color.primary)
                .frame(width: 34, height: 34)
                .background {
                    if isStart || isEnd {
                        Circle().fill(PomoTheme.accent)
                    } else if inRange {
                        Circle().fill(PomoTheme.indigo.opacity(0.22))
                    } else {
                        Circle().fill(Color.clear)
                    }
                }
                .overlay(
                    Circle().strokeBorder(
                        isToday && !(isStart || isEnd) ? PomoTheme.indigo.opacity(0.6) : Color.clear,
                        lineWidth: 1
                    )
                )
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
    }

    private func pick(_ day: Date) {
        if startDay == nil || endDay != nil {
            startDay = day
            endDay = nil
        } else {
            let first = startDay ?? day
            if day < first {
                startDay = day
                endDay = first
            } else {
                endDay = day
            }
            startMinutes = 0
            endMinutes = 1439
        }
    }

    private func applyRange() {
        guard let startDay, let endDay else { return }
        let first = min(startDay, endDay)
        let last = max(startDay, endDay)
        var startMin = startMinutes
        var endMin = endMinutes
        if calendar.isDate(first, inSameDayAs: last) && endMin < startMin {
            swap(&startMin, &endMin)
        }
        let start = first.addingTimeInterval(startMin * 60)
        let end = last.addingTimeInterval(endMin * 60 + 59)
        var updated = initial
        updated.atStart = start
        updated.atEnd = end
        updated.lastDays = nil
        onApply(updated)
    }
}

private struct SummaryCard: View {
    let row: DaySummaryRow
    let isState: Bool
    @Environment(\.pomoLanguage) private var language

    private var tint: Color {
        isState ? PomoTheme.stateColor(row.key) : PomoTheme.indigo
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        if isState {
                            Circle()
                                .fill(tint)
                                .frame(width: 7, height: 7)
                        }
                        Text(isState ? PomoStateLabel(row.key, language) : row.key)
                            .pomoFont(15, weight: .semibold)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    Text(language.text(
                        "\(row.count) sessions · \(PomoFormat.minutes(row.averageMinutes)) avg",
                        "\(row.count) 次 · 平均 \(PomoFormat.minutes(row.averageMinutes, language: .chinese))"
                    ))
                        .pomoFont(10)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                pomoMinutesText(row.totalMinutes, language: language, size: 16, design: .monospaced, monospaced: true)
                Text(String(format: "%.1f%%", row.share * 100))
                    .pomoNumberFont(10, weight: .medium, monospaced: true)
                    .foregroundStyle(.secondary)
                    .frame(width: 44, alignment: .trailing)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.08))
                    Capsule()
                        .fill(isState ? AnyShapeStyle(tint) : AnyShapeStyle(PomoTheme.accent))
                        .frame(width: max(2, geo.size.width * row.share))
                }
            }
            .frame(height: 5)
        }
        .glassCard(padding: 14)
    }
}

private struct PomoRowCard: View {
    let row: PomoRow
    var tint: Color = PomoTheme.indigo
    var selected: Bool = false
    @Environment(\.pomoLanguage) private var language

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(selected ? tint : Color.secondary.opacity(0.65))
            Text(PomoFormat.time(row.at))
                .pomoNumberFont(13, weight: .semibold, monospaced: true)
                .lineLimit(1)
            pomoMinutesText(row.minutes, language: language, size: 13, design: .monospaced, monospaced: true)
                .lineLimit(1)
            if let tag = row.tag, !tag.isEmpty {
                badge("#\(tag)", color: tint)
            } else {
                badge(language.text("#untagged", "无标签"), color: Color.secondary)
            }
            if let mark = row.mark, !mark.isEmpty {
                badge(mark, color: PomoTheme.teal)
            } else {
                badge(language.text("no mark", "无备注"), color: Color.secondary)
            }
            Spacer(minLength: 0)
            Image(systemName: row.daysDone ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.secondary)
                .help(row.daysDone
                    ? language.text("folded into days", "已折算到每日统计")
                    : language.text("pending fold", "待折算到每日统计"))
                .accessibilityLabel(row.daysDone
                    ? language.text("folded", "已折算")
                    : language.text("pending", "待折算"))
        }
        .glassCard(padding: 13)
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(
                    selected ? tint.opacity(0.75) : Color.clear,
                    lineWidth: 1.5
                )
        )
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func badge(_ text: String, color: Color) -> some View {
        Text(text)
            .pomoFont(9, weight: .medium)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .foregroundStyle(color)
            .background(color.opacity(0.12), in: Capsule())
    }
}

private func PomoStateLabel(_ state: String, _ language: AppLanguage = .english) -> String {
    switch state {
    case "workday": return language.text("workday (work day)", "工作日")
    case "holiday": return language.text("holiday (public holiday)", "法定假日")
    case "vacation": return language.text("vacation", "休假")
    default: return state
    }
}

private struct FirstRunStatePromptView: View {
    @ObservedObject var vm: PomoViewModel
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.pomoLanguage) private var language
    @FocusState private var promptFocused: Bool

    var body: some View {
        ZStack {
            Color.black.opacity(0.36)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { vm.cancelFirstRunState() }

            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        SectionEyebrow(text: language.text("First session", "首次使用"))
                        Text(language.text("Choose your state", "选择当前状态"))
                            .pomoFont(20, weight: .bold, design: .rounded)
                    }
                    Spacer()
                    Button {
                        vm.cancelFirstRunState()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .bold))
                            .frame(width: 28, height: 28)
                            .background(.white.opacity(0.08), in: Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                }
                Text(language.text(
                    "Your states table is empty. Pick a state for this first pomo (default: vacation). Workday automatically covers weekends in breakdowns.",
                    "还没有状态记录。请为本次计时选择状态（默认：休假）；统计中的“工作日”会自动包含周末。"
                ))
                    .pomoFont(11)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                CapsuleFlowLayout(spacing: 8, lineSpacing: 8) {
                    ForEach(PomoDatabase.validStates, id: \.self) { value in
                        let selected = vm.firstRunSelectedState == value
                        Button {
                            vm.firstRunSelectedState = value
                        } label: {
                            HStack(spacing: 8) {
                                Circle()
                                    .fill(selected ? Color.white : PomoTheme.stateColor(value))
                                    .frame(width: 8, height: 8)
                                Text(pomoStateName(value, language))
                                    .pomoFont(13, weight: .semibold)
                                if value == "vacation" {
                                    Text(language.text("default", "默认"))
                                        .pomoFont(8, weight: .semibold)
                                        .foregroundStyle(selected ? Color.white.opacity(0.75) : Color.secondary)
                                }
                                if selected {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.system(size: 11, weight: .semibold))
                                }
                            }
                            .padding(.horizontal, 14)
                            .frame(height: 38)
                            .foregroundStyle(selected ? Color.white : Color.primary)
                            .background {
                                if selected {
                                    Capsule().fill(PomoTheme.accent)
                                } else {
                                    Capsule().fill(.white.opacity(0.06))
                                }
                            }
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }

                HStack(spacing: 8) {
                    Spacer()
                    Button {
                        vm.cancelFirstRunState()
                    } label: {
                        Text(language.text("Cancel", "取消"))
                            .pomoFont(12, weight: .semibold)
                            .padding(.horizontal, 16)
                            .frame(height: 36)
                            .background(.ultraThinMaterial, in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    Button {
                        vm.confirmFirstRunState()
                    } label: {
                        Text(language.text(
                            "Start with \(vm.firstRunSelectedState)",
                            "以 \(pomoStateName(vm.firstRunSelectedState, language)) 开始"
                        ))
                            .pomoFont(12, weight: .semibold)
                            .padding(.horizontal, 18)
                            .frame(height: 36)
                            .foregroundStyle(.white)
                            .background(PomoTheme.accent, in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.top, 2)
            }
            .padding(18)
            .frame(maxWidth: 360)
            .background(PomoTheme.surface(colorScheme), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(.white.opacity(0.14), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.35), radius: 30, y: 16)
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .onTapGesture {}
            .padding(24)
            .focusable()
            .focusEffectDisabled()
            .focused($promptFocused)
            .onKeyPress(keys: [.upArrow, .downArrow, .return, .escape]) { press in
                let states = PomoDatabase.validStates
                switch press.key {
                case .upArrow, .downArrow:
                    let current = states.firstIndex(of: vm.firstRunSelectedState) ?? states.count - 1
                    let delta = press.key == .upArrow ? -1 : 1
                    vm.firstRunSelectedState = states[(current + delta + states.count) % states.count]
                case .return:
                    vm.confirmFirstRunState()
                case .escape:
                    vm.cancelFirstRunState()
                default:
                    break
                }
                return .handled
            }
            .onAppear {
                DispatchQueue.main.async { promptFocused = true }
            }
        }
    }
}

// MARK: - macOS menu bar

#if os(macOS)
public struct PomoMenuBarLabel: View {
    @ObservedObject var vm: PomoViewModel
    @ObservedObject private var clock: PomoClock

    public init(vm: PomoViewModel) {
        self.vm = vm
        self._clock = ObservedObject(wrappedValue: vm.clock)
    }

    public var body: some View {
        HStack(spacing: 4) {
            Image(systemName: vm.isRunning ? "timer" : "timer.circle")
            if let active = vm.active, active.flow {
                Text(vm.language.text("Flow", "心流"))
                    .pomoFont(13, weight: .regular, design: .monospaced)
                Text(PomoFormat.clock(vm.elapsedSeconds))
                    .pomoNumberFont(13, weight: .regular, monospaced: true)
                    .monospacedDigit()
            } else {
                Text(vm.menuBarTitle)
                    .pomoNumberFont(13, weight: .regular, monospaced: true)
                    .monospacedDigit()
            }
        }
        .lineLimit(1)
        .frame(width: 88, alignment: .leading)
        .pomoLanguageEnvironment(vm.language)
    }
}

public struct PomoMenuBarView: View {
    @ObservedObject var vm: PomoViewModel
    @ObservedObject private var clock: PomoClock
    @Environment(\.openWindow) private var openWindow
    @Environment(\.colorScheme) private var colorScheme

    public init(vm: PomoViewModel) {
        self.vm = vm
        self._clock = ObservedObject(wrappedValue: vm.clock)
    }

    private func openMainWindow() {
        openWindow(id: "main")
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    public var body: some View {
        ZStack {
            PomoTheme.background(colorScheme)
                .contentShape(Rectangle())
                .onTapGesture { openMainWindow() }

            VStack(alignment: .leading, spacing: 6) {
                timerAndPrimaryRow
                secondaryRow
                if let banner = vm.banner {
                    Text(banner)
                        .pomoFont(9, weight: .medium, design: .rounded)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .contentShape(Rectangle())
                        .onTapGesture { openMainWindow() }
                }
            }
            .padding(10)
        }
        .frame(width: 264)
        .pomoPreferredColorScheme(vm.appearanceMode)
        .pomoLanguageEnvironment(vm.language)
    }

    private var timerAndPrimaryRow: some View {
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 0) {
                if let active = vm.active {
                    Text(active.flow
                        ? vm.language.text("FLOW", "心流")
                        : vm.language.text("REMAINING", "剩余"))
                        .pomoFont(7, weight: .semibold, design: .rounded)
                        .tracking(1.1)
                        .foregroundStyle(.secondary)
                    Text(active.flow ? PomoFormat.clock(vm.elapsedSeconds) : PomoFormat.clock(vm.remainingSeconds ?? 0))
                        .pomoNumberFont(21, weight: .bold, design: .rounded)
                        .monospacedDigit()
                        .lineLimit(1)
                } else {
                    Text(vm.language.text("DURATION", "时长"))
                        .pomoFont(7, weight: .semibold, design: .rounded)
                        .tracking(1.1)
                        .foregroundStyle(.secondary)
                    pomoMinutesText(vm.selectedDuration, language: vm.language, size: 21)
                        .lineLimit(1)
                }
            }
            .padding(.leading, 2)
            .padding(.top, 2)
            .contentShape(Rectangle())
            .onTapGesture { openMainWindow() }

            if vm.isRunning {
                capsuleButton(
                    title: vm.language.text("Stop", "停止"), icon: "stop.fill", width: nil,
                    foreground: .white, background: AnyShapeStyle(PomoTheme.danger),
                    shadow: PomoTheme.rose.opacity(0.30),
                    outline: Color.white.opacity(0.34)
                ) { vm.stop(discard: false) }
                capsuleButton(
                    title: vm.language.text("Discard", "放弃"),
                    icon: nil,
                    width: 62
                ) {
                    vm.stop(discard: true)
                }
            } else {
                capsuleButton(
                    title: vm.language.text("Start", "开始"), icon: "play.fill", width: nil,
                    foreground: .white, background: AnyShapeStyle(PomoTheme.accent),
                    shadow: PomoTheme.indigo.opacity(0.32),
                    outline: Color.white.opacity(0.34)
                ) { vm.start() }
                capsuleButton(
                    title: vm.language.text("Flow", "心流"),
                    icon: nil,
                    width: 56
                ) {
                    vm.startFlow()
                }
            }
        }
    }

    private var secondaryRow: some View {
        HStack(spacing: 5) {
            metaMenu(
                icon: "tag.fill",
                title: vm.displayTag ?? vm.language.text("Tag", "标签"),
                isSet: vm.displayTag != nil,
                items: vm.tags.map(\.name),
                clearTitle: vm.language.text("Clear tag", "清除标签"),
                onClear: { vm.setTag(nil) },
                onPick: { vm.setTag($0) }
            )
            .frame(width: 82)
            metaMenu(
                icon: "text.alignleft",
                title: vm.displayMark ?? vm.language.text("Mark", "备注"),
                isSet: vm.displayMark != nil,
                items: vm.marks.map(\.name),
                clearTitle: vm.language.text("Clear mark", "清除备注"),
                onClear: { vm.setMark(nil) },
                onPick: { vm.setMark($0) }
            )
        }
    }

    private func capsuleButton(
        title: String,
        icon: String?,
        width: CGFloat? = nil,
        foreground: Color = .primary,
        background: AnyShapeStyle = AnyShapeStyle(.ultraThinMaterial),
        shadow: Color = .clear,
        outline: Color = Color.primary.opacity(0.26),
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 9, weight: .bold))
                }
                Text(title)
                    .pomoFont(11, weight: .semibold, design: .rounded)
                    .lineLimit(1)
            }
            .frame(maxWidth: width == nil ? .infinity : nil)
            .frame(width: width)
            .frame(height: 27)
            .foregroundStyle(foreground)
            .background(background, in: Capsule())
            .overlay(Capsule().strokeBorder(outline, lineWidth: 1))
            .shadow(color: shadow, radius: shadow == .clear ? 0 : 4, y: shadow == .clear ? 0 : 2)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .frame(maxWidth: width == nil ? .infinity : nil)
    }

    private func metaMenu(
        icon: String,
        title: String,
        isSet: Bool,
        items: [String],
        clearTitle: String,
        onClear: @escaping () -> Void,
        onPick: @escaping (String) -> Void
    ) -> some View {
        ZStack {
            Capsule().fill(.ultraThinMaterial)
            Capsule().strokeBorder(
                isSet ? PomoTheme.indigo.opacity(0.55) : Color.primary.opacity(0.26),
                lineWidth: 1
            )
            Menu {
                Button(clearTitle, action: onClear)
                Divider()
                ForEach(items, id: \.self) { item in
                    Button(item) { onPick(item) }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: icon)
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(PomoTheme.indigo)
                    Text(title)
                        .pomoFont(11, weight: .semibold, design: .rounded)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .foregroundStyle(isSet ? Color.primary : Color.secondary)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Capsule())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(height: 27)
            .padding(.horizontal, 0)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 27)
        .contentShape(Capsule())
    }
}
#endif

// MARK: - Conflict resolution

private struct ConflictResolutionView: View {
    @ObservedObject var vm: PomoViewModel
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.pomoLanguage) private var language

    private func conflictTitle(_ option: ConflictOption) -> String {
        if option.isCurrent {
            return language.text("This device (current file)", "此设备（当前文件）")
        }
        if language == .chinese, option.id.hasPrefix("conflict-") {
            let device = option.title.replacingOccurrences(of: " version", with: "")
            return "\(device) 版本"
        }
        return option.title
    }

    private func conflictDetail(_ option: ConflictOption) -> String {
        guard language == .chinese else { return option.detail }
        return option.detail
            .replacingOccurrences(of: "Modified ", with: "修改于 ")
            .replacingOccurrences(of: "unknown", with: "未知")
            .replacingOccurrences(of: " bytes", with: " 字节")
    }

    var body: some View {
        ZStack {
            PomoTheme.background(colorScheme)
            VStack(spacing: 16) {
                ZStack {
                    Circle()
                        .fill(PomoTheme.amber.opacity(0.16))
                        .frame(width: 76, height: 76)
                    Image(systemName: "exclamationmark.icloud.fill")
                        .font(.system(size: 34))
                        .foregroundStyle(PomoTheme.amber)
                }
                Text(language.text("iCloud data conflict", "iCloud 数据冲突"))
                    .pomoFont(24, weight: .bold, design: .rounded)
                Text(language.text(
                    "Choose one version to keep. Every other version is discarded on this device and in iCloud. This is a manual decision — nothing is merged.",
                    "请选择一个要保留的版本。其他版本会在此设备和 iCloud 中删除，内容不会合并，请确认后再选择。"
                ))
                    .pomoFont(12)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: 360)

                ScrollView {
                    VStack(spacing: 10) {
                        ForEach(vm.conflictOptions) { option in
                            Button {
                                vm.resolveConflict(option)
                            } label: {
                                HStack(spacing: 12) {
                                    IconBadge(
                                        systemName: option.isCurrent ? "iphone" : "icloud.and.arrow.down",
                                        tint: option.isCurrent ? PomoTheme.teal : PomoTheme.indigo
                                    )
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(conflictTitle(option))
                                            .pomoFont(14, weight: .semibold)
                                        Text(conflictDetail(option))
                                            .pomoFont(10)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Text(language.text("Keep", "保留"))
                                        .pomoFont(11, weight: .semibold)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(PomoTheme.accent, in: Capsule())
                                        .foregroundStyle(.white)
                                }
                                .glassCard(padding: 13)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                if let error = vm.errorMessage {
                    Text(error)
                        .pomoFont(11)
                        .foregroundStyle(PomoTheme.rose)
                }
            }
            .padding(24)
            .frame(maxWidth: 460)
        }
    }
}
