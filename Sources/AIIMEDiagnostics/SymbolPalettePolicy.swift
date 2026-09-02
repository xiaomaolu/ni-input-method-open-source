import Foundation

public struct SymbolPaletteEntry: Sendable, Equatable {
    public let symbol: String
    public let name: String

    public init(symbol: String, name: String) {
        self.symbol = symbol
        self.name = name
    }
}

/// Pure symbol-palette data and key policy. The input-method controller owns
/// presentation, while this type keeps shortcut validation and paging
/// deterministic and testable without InputMethodKit.
public enum SymbolPalettePolicy {
    public static let defaultTrigger = "#"

    /// Deliberately excludes letters, numbers and frequently typed sentence
    /// punctuation. A persisted value outside this list must never steal a
    /// normal typing key.
    public static let allowedTriggers = ["#", "`", "^", "|", "\\", "~"]

    public static let entries: [SymbolPaletteEntry] = [
        SymbolPaletteEntry(symbol: "#", name: "井号"),
        SymbolPaletteEntry(symbol: "@", name: "艾特"),
        SymbolPaletteEntry(symbol: "&", name: "与号"),
        SymbolPaletteEntry(symbol: "%", name: "百分号"),
        SymbolPaletteEntry(symbol: "✓", name: "对勾"),
        SymbolPaletteEntry(symbol: "✕", name: "叉号"),
        SymbolPaletteEntry(symbol: "→", name: "右箭头"),
        SymbolPaletteEntry(symbol: "←", name: "左箭头"),
        SymbolPaletteEntry(symbol: "★", name: "实心星"),
        SymbolPaletteEntry(symbol: "☆", name: "空心星"),
        SymbolPaletteEntry(symbol: "●", name: "实心圆"),
        SymbolPaletteEntry(symbol: "○", name: "空心圆"),
        SymbolPaletteEntry(symbol: "◆", name: "实心菱形"),
        SymbolPaletteEntry(symbol: "◇", name: "空心菱形"),
        SymbolPaletteEntry(symbol: "↑", name: "上箭头"),
        SymbolPaletteEntry(symbol: "↓", name: "下箭头"),
        SymbolPaletteEntry(symbol: "↔", name: "双向箭头"),
        SymbolPaletteEntry(symbol: "⇒", name: "推出"),
        SymbolPaletteEntry(symbol: "±", name: "正负号"),
        SymbolPaletteEntry(symbol: "×", name: "乘号"),
        SymbolPaletteEntry(symbol: "÷", name: "除号"),
        SymbolPaletteEntry(symbol: "≠", name: "不等于"),
        SymbolPaletteEntry(symbol: "≈", name: "约等于"),
        SymbolPaletteEntry(symbol: "≤", name: "小于等于"),
        SymbolPaletteEntry(symbol: "≥", name: "大于等于"),
        SymbolPaletteEntry(symbol: "∞", name: "无穷"),
        SymbolPaletteEntry(symbol: "℃", name: "摄氏度"),
        SymbolPaletteEntry(symbol: "℉", name: "华氏度"),
        SymbolPaletteEntry(symbol: "©", name: "版权"),
        SymbolPaletteEntry(symbol: "®", name: "注册商标"),
        SymbolPaletteEntry(symbol: "™", name: "商标"),
        SymbolPaletteEntry(symbol: "§", name: "章节号"),
        SymbolPaletteEntry(symbol: "¶", name: "段落号"),
        SymbolPaletteEntry(symbol: "…", name: "省略号"),
        SymbolPaletteEntry(symbol: "—", name: "破折号"),
        SymbolPaletteEntry(symbol: "·", name: "间隔号"),
        SymbolPaletteEntry(symbol: "•", name: "项目符号"),
        SymbolPaletteEntry(symbol: "「", name: "左直角引号"),
        SymbolPaletteEntry(symbol: "」", name: "右直角引号"),
        SymbolPaletteEntry(symbol: "『", name: "左双直角引号"),
        SymbolPaletteEntry(symbol: "』", name: "右双直角引号"),
        SymbolPaletteEntry(symbol: "【", name: "左方头括号"),
        SymbolPaletteEntry(symbol: "】", name: "右方头括号"),
        SymbolPaletteEntry(symbol: "《", name: "左书名号"),
        SymbolPaletteEntry(symbol: "》", name: "右书名号"),
    ]

    public static func isAllowedTrigger(_ value: String) -> Bool {
        allowedTriggers.contains(value)
    }

    public static func matchesTrigger(
        _ trigger: String,
        rimeKey: Int,
        shift: Bool
    ) -> Bool {
        guard
            isAllowedTrigger(trigger),
            let scalar = UnicodeScalar(rimeKey),
            scalar.isASCII
        else {
            return false
        }
        let direct = String(Character(String(scalar)))
        if direct == trigger {
            return true
        }
        guard shift else { return false }
        let shifted: [UnicodeScalar: String] = [
            "3": "#",
            "6": "^",
            "\\": "|",
            "`": "~",
        ]
        return shifted[scalar] == trigger
    }

    public static func pageCount(pageSize: Int) -> Int {
        let size = max(pageSize, 1)
        return max(1, (entries.count + size - 1) / size)
    }

    public static func entries(
        pageIndex: Int,
        pageSize: Int
    ) -> [SymbolPaletteEntry] {
        let size = max(pageSize, 1)
        let pageCount = pageCount(pageSize: size)
        let page = min(max(pageIndex, 0), pageCount - 1)
        let start = page * size
        let end = min(start + size, entries.count)
        return Array(entries[start..<end])
    }
}
