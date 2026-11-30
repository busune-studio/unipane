import AppKit
import SwiftUI

// Themes colour Hub's own frame (sidebar, top and bottom strips, panels, content cards). Web pages and native apps keep
// their own colours; web pages still follow the theme's light/dark appearance through prefers-color-scheme.
struct HubTheme: Identifiable, Equatable {
    let id: String
    let name: String
    // nil follows the Appearance setting.
    let dark: Bool?
    // nil uses the translucent macOS sidebar material.
    let chrome: Color?
    let card: Color
    // Used when the accent colour setting is "System".
    let accent: Color?

    static let system = HubTheme(id: "system", name: "System", dark: nil, chrome: nil,
                                 card: Color(nsColor: .windowBackgroundColor), accent: nil)

    static let presets: [HubTheme] = [
        .system,
        HubTheme(id: "dim", name: "Dim", dark: true, chrome: Color(hex: 0x22272E), card: Color(hex: 0x2D333B), accent: Color(hex: 0x539BF5)),
        HubTheme(id: "midnight", name: "Midnight", dark: true, chrome: Color(hex: 0x0F172A), card: Color(hex: 0x1E293B), accent: Color(hex: 0x818CF8)),
        // Catppuccin Mocha: mantle for the frame, base for cards, mauve accent.
        HubTheme(id: "catppuccin", name: "Catppuccin", dark: true, chrome: Color(hex: 0x181825), card: Color(hex: 0x1E1E2E), accent: Color(hex: 0xCBA6F7)),
        HubTheme(id: "nordic", name: "Nordic", dark: true, chrome: Color(hex: 0x2E3440), card: Color(hex: 0x3B4252), accent: Color(hex: 0x88C0D0)),
        HubTheme(id: "mist", name: "Mist", dark: false, chrome: Color(hex: 0xE3E6EA), card: Color(hex: 0xF4F5F7), accent: Color(hex: 0x3B82F6)),
        HubTheme(id: "sand", name: "Sand", dark: false, chrome: Color(hex: 0xEAE2D4), card: Color(hex: 0xF7F2EA), accent: Color(hex: 0xB7791F)),
    ]

    // Built from one base colour: light or dark is decided by its brightness, cards sit a step away from the frame.
    static func custom(base: Color, accent: Color) -> HubTheme {
        let color = NSColor(base).usingColorSpace(.sRGB) ?? .gray
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
        color.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
        let dark = brightness < 0.55
        let card = Color(hue: hue, saturation: saturation * 0.9, brightness: dark ? min(1, brightness + 0.07) : min(1, brightness + 0.05))
        return HubTheme(id: "custom", name: "Custom", dark: dark, chrome: base, card: card, accent: accent)
    }

    static var current: HubTheme {
        let defaults = UserDefaults.standard
        return resolve(defaults.string(forKey: SettingsKey.theme) ?? "system",
                       base: defaults.integer(forKey: SettingsKey.customBase), accent: defaults.integer(forKey: SettingsKey.customAccent))
    }

    // Views pass their own @AppStorage values in: SwiftUI only refreshes a view for a setting its body actually reads.
    static func resolve(_ id: String, base: Int, accent: Int) -> HubTheme {
        if id == "custom" { return .custom(base: Color(hex: UInt32(base)), accent: Color(hex: UInt32(accent))) }
        return presets.first { $0.id == id } ?? .system
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }

    var hex: Int {
        let color = NSColor(self).usingColorSpace(.sRGB) ?? .gray
        return Int(color.redComponent * 255) << 16 | Int(color.greenComponent * 255) << 8 | Int(color.blueComponent * 255)
    }
}

// Reading the settings here (not passing a theme down) keeps every themed surface live when the theme changes.
struct ThemedCard: View {
    @AppStorage(SettingsKey.theme) private var theme = "system"
    @AppStorage(SettingsKey.customBase) private var customBase = 0x2B2F36
    @AppStorage(SettingsKey.customAccent) private var customAccent = 0x5B8DEF

    var body: some View { HubTheme.resolve(theme, base: customBase, accent: customAccent).card }
}

struct ThemedChrome: View {
    @AppStorage(SettingsKey.theme) private var theme = "system"
    @AppStorage(SettingsKey.customBase) private var customBase = 0x2B2F36
    @AppStorage(SettingsKey.customAccent) private var customAccent = 0x5B8DEF

    var body: some View {
        if let chrome = HubTheme.resolve(theme, base: customBase, accent: customAccent).chrome { chrome } else { VisualEffect() }
    }
}

enum IconStyle: String, CaseIterable {
    case color, monochrome, tinted

    var label: String {
        switch self {
        case .color: "Color"
        case .monochrome: "Monochrome"
        case .tinted: "Tinted"
        }
    }
}

// Monochrome icons get their colour back when selected or hovered; tinted ones are drawn in the accent colour.
struct IconStyling: ViewModifier {
    let active: Bool
    @AppStorage(SettingsKey.iconStyle) private var style = IconStyle.color.rawValue

    func body(content: Content) -> some View {
        switch IconStyle(rawValue: style) ?? .color {
        case .color:
            content
        case .monochrome:
            content
                .saturation(active ? 1 : 0)
                .opacity(active ? 1 : 0.75)
                .animation(.easeOut(duration: 0.2), value: active)
        case .tinted:
            content
                .saturation(0)
                .brightness(active ? 0.25 : 0.12)
                .tintedAccent()
        }
    }
}

private extension View {
    // colorMultiply reads the environment tint only through a concrete colour, so route the accent setting through here.
    func tintedAccent() -> some View { modifier(AccentMultiply()) }
}

private struct AccentMultiply: ViewModifier {
    @AppStorage(SettingsKey.accent) private var accent = AccentPalette.system.rawValue
    @AppStorage(SettingsKey.theme) private var theme = "system"
    @AppStorage(SettingsKey.customBase) private var customBase = 0x2B2F36
    @AppStorage(SettingsKey.customAccent) private var customAccent = 0x5B8DEF

    func body(content: Content) -> some View {
        let palette = AccentPalette(rawValue: accent) ?? .system
        let color = palette == .system ? (HubTheme.resolve(theme, base: customBase, accent: customAccent).accent ?? .accentColor) : palette.color
        return content.colorMultiply(color)
    }
}

struct ThemePicker: View {
    @AppStorage(SettingsKey.theme) private var theme = "system"
    @AppStorage(SettingsKey.customBase) private var customBase = 0x2B2F36
    @AppStorage(SettingsKey.customAccent) private var customAccent = 0x5B8DEF

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 12) {
                ForEach(HubTheme.presets + [.custom(base: Color(hex: UInt32(customBase)), accent: Color(hex: UInt32(customAccent)))]) { item in
                    Button { theme = item.id; SettingsKey.applyAppearance() } label: {
                        VStack(spacing: 5) {
                            preview(item)
                                .frame(height: 54)
                                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(theme == item.id ? Color.accentColor : .secondary.opacity(0.3),
                                                                                        lineWidth: theme == item.id ? 2 : 0.5))
                            Text(item.name).font(.system(size: 11, weight: theme == item.id ? .semibold : .regular))
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
            if theme == "custom" {
                HStack(spacing: 16) {
                    ColorPicker("Base", selection: Binding(get: { Color(hex: UInt32(customBase)) }, set: {
                        customBase = $0.hex
                        SettingsKey.applyAppearance()
                    }), supportsOpacity: false)
                    ColorPicker("Accent", selection: Binding(get: { Color(hex: UInt32(customAccent)) }, set: { customAccent = $0.hex }),
                                supportsOpacity: false)
                }
                .font(.system(size: 12))
            }
        }
    }

    // A tiny Hub: sidebar strip with app dots, a content card, and an accent bar.
    private func preview(_ item: HubTheme) -> some View {
        let isDark = item.dark ?? (NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)
        let chrome = item.chrome ?? (isDark ? Color(hex: 0x1E1E1E) : Color(hex: 0xE8E8E8))
        let accent = item.accent ?? .accentColor
        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 8).fill(chrome)
            HStack(spacing: 4) {
                VStack(spacing: 4) {
                    ForEach(0..<3, id: \.self) { index in
                        RoundedRectangle(cornerRadius: 2).fill(index == 1 ? accent : (isDark ? Color.white : Color.black).opacity(0.25))
                            .frame(width: 8, height: 8)
                    }
                }
                .padding(.leading, 5)
                VStack(alignment: .leading, spacing: 3) {
                    RoundedRectangle(cornerRadius: 4).fill(item.card)
                        .overlay(alignment: .topLeading) {
                            VStack(alignment: .leading, spacing: 3) {
                                Capsule().fill(accent).frame(width: 22, height: 3)
                                Capsule().fill((isDark ? Color.white : Color.black).opacity(0.25)).frame(width: 34, height: 3)
                                Capsule().fill((isDark ? Color.white : Color.black).opacity(0.25)).frame(width: 28, height: 3)
                            }
                            .padding(5)
                        }
                }
                .padding([.vertical, .trailing], 5)
            }
        }
    }
}
