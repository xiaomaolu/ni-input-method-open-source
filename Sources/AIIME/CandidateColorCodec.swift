import AppKit
import SwiftUI

enum CandidateColorCodec {
    static func nsColor(
        hex: String,
        fallback: @autoclosure () -> NSColor
    ) -> NSColor {
        let value = hex
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard value.count == 6, let rgb = UInt32(value, radix: 16) else {
            return fallback()
        }
        return NSColor(
            srgbRed: CGFloat((rgb >> 16) & 0xff) / 255,
            green: CGFloat((rgb >> 8) & 0xff) / 255,
            blue: CGFloat(rgb & 0xff) / 255,
            alpha: 1
        )
    }

    static func swiftUIColor(
        hex: String,
        fallback: @autoclosure () -> NSColor
    ) -> Color {
        Color(nsColor: nsColor(hex: hex, fallback: fallback()))
    }

    static func hex(from color: Color) -> String {
        hex(from: NSColor(color))
    }

    static func hex(from color: NSColor) -> String {
        guard let rgb = color.usingColorSpace(.sRGB) else {
            return CandidateColorDefaults.accentHex
        }
        let red = Int((min(max(rgb.redComponent, 0), 1) * 255).rounded())
        let green = Int((min(max(rgb.greenComponent, 0), 1) * 255).rounded())
        let blue = Int((min(max(rgb.blueComponent, 0), 1) * 255).rounded())
        return String(format: "#%02X%02X%02X", red, green, blue)
    }

    static func contrastingTextColor(for color: NSColor) -> NSColor {
        guard let rgb = color.usingColorSpace(.sRGB) else {
            return .labelColor
        }
        func linear(_ component: CGFloat) -> CGFloat {
            component <= 0.04045
                ? component / 12.92
                : pow((component + 0.055) / 1.055, 2.4)
        }
        let luminance = 0.2126 * linear(rgb.redComponent)
            + 0.7152 * linear(rgb.greenComponent)
            + 0.0722 * linear(rgb.blueComponent)
        return luminance > 0.179 ? .black : .white
    }

    static func glassTintAlpha(for opacity: CGFloat) -> CGFloat {
        let normalized = min(max((opacity - 0.55) / 0.45, 0), 1)
        return 0.08 + normalized * 0.22
    }

    static var diagnosticsPass: Bool {
        let decoded = nsColor(hex: "#123456", fallback: .clear)
        return hex(from: decoded) == "#123456"
            && contrastingTextColor(for: .white) == .black
            && contrastingTextColor(for: .black) == .white
            && glassTintAlpha(for: 0.55) < glassTintAlpha(for: 1)
    }
}
