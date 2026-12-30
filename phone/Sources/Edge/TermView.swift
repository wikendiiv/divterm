import SwiftTerm
import SwiftUI
import UIKit

/// 端末の画面。1 つだけ持ち、見るペインを替えるたびに、消して流し直す。
@MainActor final class TermScreen: NSObject, TerminalViewDelegate {
  let view: TerminalView
  var onKeys: (Bytes) -> Void = { _ in }

  override init() {
    let font = UIFont.monospacedSystemFont(ofSize: 11, weight: .regular)
    view = TerminalView(frame: CGRect(x: 0, y: 0, width: 400, height: 300), font: font)
    super.init()
    view.terminalDelegate = self
    view.nativeBackgroundColor = UIColor(Ink.ground)
    view.nativeForegroundColor = UIColor(Ink.text)
    view.backgroundColor = UIColor(Ink.ground)
    view.installColors(Self.palette)
    // 鍵の並びは、自前の帯で出す
    view.inputAccessoryView = nil
    view.isScrollEnabled = false
  }

  /// Catppuccin Mocha の 16 色。
  private static let palette: [SwiftTerm.Color] = [
    0x45475a, 0xf38ba8, 0xa6e3a1, 0xf9e2af, 0x89b4fa, 0xf5c2e7, 0x94e2d5, 0xbac2de,
    0x585b70, 0xf38ba8, 0xa6e3a1, 0xf9e2af, 0x89b4fa, 0xf5c2e7, 0x94e2d5, 0xa6adc8,
  ].map { (hex: UInt32) in
    let part = { (shift: UInt32) in UInt16((hex >> shift) & 0xff) * 257 }
    return SwiftTerm.Color(red: part(16), green: part(8), blue: part(0))
  }

  /// PC の桁と行を、そのまま入れる大きさ。
  var fit: CGSize {
    let frame = view.getOptimalFrameSize()
    return CGSize(width: frame.width + 0.5, height: frame.height + 0.5)
  }

  func draw(_ draw: Draw) {
    switch draw {
    case .fresh(let size, let bytes):
      view.resize(cols: size.cols, rows: size.rows)
      // 前のペインの画面を消す
      view.feed(text: "\u{1b}c")
      feed(bytes)
    case .more(let bytes):
      feed(bytes)
    case .sized(let size):
      view.resize(cols: size.cols, rows: size.rows)
    }
  }

  private func feed(_ bytes: Bytes) {
    let all = [UInt8](bytes.data)
    view.feed(byteArray: all[...])
  }

  func send(_ text: String) {
    onKeys(Bytes(data: Data(text.utf8)))
  }

  nonisolated func send(source: TerminalView, data: ArraySlice<UInt8>) {
    let bytes = Bytes(data: Data(data))
    Task { @MainActor in self.onKeys(bytes) }
  }

  // PC の大きさのまま見せるので、こちらの都合では変えない
  nonisolated func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {}
  nonisolated func setTerminalTitle(source: TerminalView, title: String) {}
  nonisolated func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
  nonisolated func scrolled(source: TerminalView, position: Double) {}
  nonisolated func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {}
  nonisolated func bell(source: TerminalView) {}
  nonisolated func clipboardCopy(source: TerminalView, content: Data) {}
  nonisolated func iTermContent(source: TerminalView, content: ArraySlice<UInt8>) {}
  nonisolated func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
}

private struct TermHost: UIViewRepresentable {
  let screen: TermScreen
  let size: TermSize

  func makeUIView(context: Context) -> TerminalView { screen.view }

  func updateUIView(_ view: TerminalView, context: Context) {}

  func sizeThatFits(_ proposal: ProposedViewSize, uiView: TerminalView, context: Context) -> CGSize?
  {
    screen.fit
  }
}

/// 端末のペイン。PC の大きさのまま出し、はみ出す分は、指でずらす。下に、ソフトの鍵盤にない鍵を並べる。
struct TermView: View {
  let store: Store
  let size: TermSize

  private static let keys: [(String, String)] = [
    ("esc", "\u{1b}"), ("tab", "\t"), ("^C", "\u{03}"), ("^Q", "\u{11}"), ("←", "\u{1b}[D"),
    ("↓", "\u{1b}[B"), ("↑", "\u{1b}[A"), ("→", "\u{1b}[C"), ("PgUp", "\u{1b}[5~"),
    ("PgDn", "\u{1b}[6~"),
  ]

  @State private var isClosing = false

  var body: some View {
    VStack(spacing: 0) {
      ScrollView([.horizontal, .vertical]) {
        TermHost(screen: store.screen, size: size).id(size)
      }
      .background(Ink.ground)
      .onTapGesture { _ = store.screen.view.becomeFirstResponder() }
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 4) {
          Button("閉じる") { isClosing = true }
            .font(.small12).foregroundStyle(Ink.red)
            .frame(minWidth: 48, minHeight: 34)
            .background(Ink.face, in: RoundedRectangle(cornerRadius: 4))
            .accessibilityLabel("この端末を閉じる")
          ForEach(Self.keys, id: \.0) { key in
            Button(key.0) { store.screen.send(key.1) }
              .font(.small12).foregroundStyle(Ink.text)
              .frame(minWidth: 40, minHeight: 34)
              .background(Ink.face, in: RoundedRectangle(cornerRadius: 4))
          }
          Button("⌨") { _ = store.screen.view.resignFirstResponder() }
            .frame(minWidth: 40, minHeight: 34).foregroundStyle(Ink.mid)
            .accessibilityLabel("鍵盤をしまう")
        }
        .padding(.horizontal, 6)
      }
      .frame(height: 42).background(Ink.board)
      .disabled(store.model.grant == .read)
      .confirmationDialog(
        "この端末を閉じますか。中で動いているものも終わります。", isPresented: $isClosing, titleVisibility: .visible
      ) {
        Button("閉じる", role: .destructive) { store.closePane() }
        Button("やめる", role: .cancel) {}
      }
    }
  }
}
