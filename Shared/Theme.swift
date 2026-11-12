import SwiftUI

/// Colors of the "black / white editorial" direction. Ink on paper, nothing else.
enum Palette {
    static let ink = Color(red: 10 / 255, green: 10 / 255, blue: 10 / 255)
    static let paper = Color(red: 250 / 255, green: 250 / 255, blue: 248 / 255)
    static let paper2 = Color(red: 241 / 255, green: 240 / 255, blue: 236 / 255)
    static let grey = Color(red: 138 / 255, green: 138 / 255, blue: 132 / 255)
    static let hairline = Color(red: 221 / 255, green: 220 / 255, blue: 214 / 255)
    static let ghost = Color(red: 227 / 255, green: 226 / 255, blue: 221 / 255)
}

/// System fonts only: the serif design resolves to New York / Songti TC, mono to SF Mono.
/// No font files are bundled, so the project builds without extra assets.
enum AFont {
    static func serif(_ size: CGFloat, _ weight: Font.Weight = .heavy) -> Font {
        .system(size: size, weight: weight, design: .serif)
    }
    static func mono(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
    static func sans(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .default)
    }
}
