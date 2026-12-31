import SwiftTerm
import SwiftUI

/// 色と字。`phone/DESIGN.md` の表と同じ。
enum Ink {
  static let ground = SwiftUI.Color(hex: 0x1e1e2e)
  static let board = SwiftUI.Color(hex: 0x181825)
  static let floor = SwiftUI.Color(hex: 0x11111b)
  static let face = SwiftUI.Color(hex: 0x313244)
  static let edge = SwiftUI.Color(hex: 0x45475a)
  static let text = SwiftUI.Color(hex: 0xcdd6f4)
  static let mid = SwiftUI.Color(hex: 0xa6adc8)
  static let dim = SwiftUI.Color(hex: 0x9399b2)
  static let blue = SwiftUI.Color(hex: 0x89b4fa)
  static let peach = SwiftUI.Color(hex: 0xfab387)
  static let green = SwiftUI.Color(hex: 0xa6e3a1)
  static let red = SwiftUI.Color(hex: 0xf38ba8)

  /// 端末の 16 色（Catppuccin Mocha）。
  static let palette: [SwiftTerm.Color] = [
    0x45475a, 0xf38ba8, 0xa6e3a1, 0xf9e2af, 0x89b4fa, 0xf5c2e7, 0x94e2d5, 0xbac2de,
    0x585b70, 0xf38ba8, 0xa6e3a1, 0xf9e2af, 0x89b4fa, 0xf5c2e7, 0x94e2d5, 0xa6adc8,
  ].map { (hex: UInt32) in
    let part = { (shift: UInt32) in UInt16((hex >> shift) & 0xff) * 257 }
    return SwiftTerm.Color(red: part(16), green: part(8), blue: part(0))
  }
}

extension SwiftUI.Color {
  init(hex: UInt32) {
    self.init(
      red: Double((hex >> 16) & 0xff) / 255, green: Double((hex >> 8) & 0xff) / 255,
      blue: Double(hex & 0xff) / 255)
  }
}

/// 字。Ghostty と同じ JetBrains Mono と、記号の Symbols Nerd Font を、アプリの中に持つ。Mac には足さない。
enum Face {
  static let family = "JetBrains Mono"
  static let symbols = "Symbols Nerd Font"

  /// アプリの中の字を、このアプリだけで使えるようにする。起動の時に 1 度。
  static func register() {
    let found = Bundle.main.urls(forResourcesWithExtension: "ttf", subdirectory: nil) ?? []
    for file in found { CTFontManagerRegisterFontsForURL(file as CFURL, .process, nil) }
  }

  /// 端末の字。名前の字がなければ、JetBrains Mono。足りない記号は、Symbols Nerd Font から取る。
  static func terminal(family: String, size: CGFloat) -> NSFont {
    let base =
      NSFont(name: family, size: size) ?? NSFont(name: Face.family, size: size)
      ?? NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
    let extra = NSFontDescriptor(fontAttributes: [.family: symbols])
    let described = base.fontDescriptor.addingAttributes([.cascadeList: [extra]])
    return NSFont(descriptor: described, size: size) ?? base
  }
}

extension Font {
  static let body13 = Font.custom(Face.family, fixedSize: 13)
  static let bold13 = Font.custom(Face.family, fixedSize: 13).weight(.bold)
  static let small11 = Font.custom(Face.family, fixedSize: 11)
}
