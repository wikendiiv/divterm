import AppKit
import SwiftTerm

/// 日本語の変換中の字を、カーソルの所に出す端末の画面。
/// 元の部品は、変換中の字を受け取っても何も出さない。確定した字だけが、中のプログラムに届く。
final class ComposingTerminalView: TerminalView {
  private var marked = ""
  private let overlay = NSTextField(labelWithString: "")

  var isComposing: Bool { !marked.isEmpty }

  private func show() {
    guard isComposing else {
      overlay.removeFromSuperview()
      return
    }
    overlay.attributedStringValue = NSAttributedString(
      string: marked,
      attributes: [
        .font: font, .foregroundColor: nativeForegroundColor,
        .underlineStyle: NSUnderlineStyle.single.rawValue,
      ])
    overlay.drawsBackground = true
    overlay.backgroundColor = nativeBackgroundColor
    overlay.sizeToFit()
    // 右の端を越える時は、左へ寄せる
    let caret = caretFrame
    let left = max(min(caret.minX, bounds.width - overlay.frame.width), 0)
    overlay.setFrameOrigin(NSPoint(x: left, y: caret.minY))
    if overlay.superview == nil { addSubview(overlay) }
  }

  override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
    marked = (string as? String) ?? (string as? NSAttributedString)?.string ?? ""
    show()
  }

  override func unmarkText() {
    marked = ""
    show()
  }

  override func hasMarkedText() -> Bool { isComposing }

  override func markedRange() -> NSRange {
    isComposing
      ? NSRange(location: 0, length: marked.utf16.count) : NSRange(location: NSNotFound, length: 0)
  }

  /// 写しを置く所。試す時だけ、持ち主のクリップボードに触らないよう、名前を付けた別の置き場に替える。
  static let board: NSPasteboard = {
    #if DEBUG
      if let name = ProcessInfo.processInfo.environment["DIVTERM_NEXT_BOARD"] {
        return NSPasteboard(name: NSPasteboard.Name(name))
      }
    #endif
    return NSPasteboard.general
  }()

  static func keep(_ text: String) {
    board.clearContents()
    board.setString(text, forType: .string)
  }

  override func copy(_ sender: Any) {
    if let text = getSelection() { Self.keep(text) }
  }

  override func paste(_ sender: Any) {
    guard let text = Self.board.string(forType: .string), !text.isEmpty else { return }
    let isBracketed = getTerminal().bracketedPasteMode
    if isBracketed { send(txt: "\u{1b}[200~") }
    send(txt: text)
    if isBracketed { send(txt: "\u{1b}[201~") }
  }

  override func insertText(_ string: Any, replacementRange: NSRange) {
    marked = ""
    show()
    super.insertText(string, replacementRange: replacementRange)
  }
}
