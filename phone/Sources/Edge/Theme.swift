import SwiftUI

/// 色と字。`phone/DESIGN.md` の表のとおり。
enum Ink {
  static let ground = Color(hex: 0x1e1e2e)
  static let board = Color(hex: 0x181825)
  static let floor = Color(hex: 0x11111b)
  static let face = Color(hex: 0x313244)
  static let edge = Color(hex: 0x45475a)
  static let text = Color(hex: 0xcdd6f4)
  static let mid = Color(hex: 0xa6adc8)
  static let dim = Color(hex: 0x9399b2)
  static let tabName = Color(hex: 0xbac2de)
  static let blue = Color(hex: 0x89b4fa)
  static let peach = Color(hex: 0xfab387)
  static let mauve = Color(hex: 0xcba6f7)
  static let green = Color(hex: 0xa6e3a1)
  static let red = Color(hex: 0xf38ba8)
  static let yellow = Color(hex: 0xf9e2af)
}

extension Color {
  init(hex: UInt32) {
    self.init(
      red: Double((hex >> 16) & 0xff) / 255, green: Double((hex >> 8) & 0xff) / 255,
      blue: Double(hex & 0xff) / 255)
  }
}

extension Font {
  static let body14 = Font.system(size: 14, design: .monospaced)
  static let bold14 = Font.system(size: 14, weight: .bold, design: .monospaced)
  static let small12 = Font.system(size: 12, design: .monospaced)
}

extension Status {
  var mark: String {
    switch self {
    case .working: "●"
    case .approval, .plan: "!"
    case .question: "?"
    case .done: "✓"
    case .stopped: "■"
    case .failed: "✕"
    case .idle: ""
    }
  }

  var word: String {
    switch self {
    case .working: "作業中"
    case .approval: "承認待ち"
    case .plan: "計画の確認"
    case .question: "質問"
    case .done: "完了"
    case .stopped: "中断"
    case .failed: "失敗"
    case .idle: ""
    }
  }

  var color: Color {
    switch self {
    case .working: Ink.blue
    case .approval, .plan: Ink.peach
    case .question: Ink.mauve
    case .done: Ink.green
    case .stopped, .failed: Ink.red
    case .idle: Ink.mid
    }
  }

  var phrase: String { mark.isEmpty ? word : "\(mark) \(word)" }
}

/// 44 の四角いボタン。
struct SquareButton: View {
  let text: String
  var color = Ink.text
  var fill = Ink.face
  var border = Ink.edge
  var isOff = false
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Text(text).font(.bold14).foregroundStyle(color)
        .frame(width: 44, height: 44)
        .background(fill, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(border, lineWidth: 1))
    }
    .buttonStyle(.plain).disabled(isOff).opacity(isOff ? 0.4 : 1)
  }
}

struct Spinner: View {
  private static let frames = Array("⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏")

  var body: some View {
    TimelineView(.periodic(from: .now, by: 0.1)) { time in
      let at = Int(time.date.timeIntervalSinceReferenceDate * 10) % Self.frames.count
      Text(String(Self.frames[at])).foregroundStyle(Ink.yellow)
    }
  }
}
