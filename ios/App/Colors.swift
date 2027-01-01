import SwiftUI

/// The colors of the inverter maker's app, shifted until neighbors also differ for colorblind people, in both modes.
extension Color {
    static let direct = adaptive(light: 0x86AB24, dark: 0x8AAD2F)
    static let discharging = adaptive(light: 0x1F5C9E, dark: 0x2F74BD)
    static let grid = adaptive(light: 0x868C8F, dark: 0xB4BABD)
    static let charging = adaptive(light: 0x5BBCF2, dark: 0x3F9FD6)
    static let fedIn = adaptive(light: 0xEBA523, dark: 0xD9982A)
    static let level = adaptive(light: 0xD6246B, dark: 0xEF5A94)
    static let oil = adaptive(light: 0xC2571A, dark: 0xD05A1E)
    static let rod = adaptive(light: 0x9A55C4, dark: 0xA15FD0)
    static let solarHeat = adaptive(light: 0xEBA523, dark: 0xB8981A)

    private static func adaptive(light: Int, dark: Int) -> Color {
        Color(UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(
                red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255, alpha: 1
            )
        })
    }
}
