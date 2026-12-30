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
    // 鍵の帯は、自前で出す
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

  /// 矢印。中のプログラムが頼んだ形（ふつうか、アプリ用か）で送る。
  func arrow(_ letter: String) {
    send("\u{1b}" + (view.getTerminal().applicationCursor ? "O" : "[") + letter)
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

/// 端末のペイン。PC の大きさのまま出し、はみ出す分は、指でずらす。押すと iPhone の鍵盤が出る。その上に、鍵盤にない鍵の帯。
struct TermView: View {
  let store: Store
  let size: TermSize

  /// 文を書いてから送る 1 行。出している時だけ。
  @State private var isComposing = false
  @State private var line = ""
  @FocusState private var isTyping: Bool

  /// 書いた 1 行を送り、Enter を押す。空なら、Enter だけ。
  private func submit() {
    store.screen.send(line + "\r")
    line = ""
    isTyping = true
  }

  var body: some View {
    VStack(spacing: 0) {
      ScrollView([.horizontal, .vertical]) {
        TermHost(screen: store.screen, size: size).id(size)
      }
      .background(Ink.ground)
      .onTapGesture {
        guard store.model.grant != .read else { return }
        isComposing = false
        _ = store.screen.view.becomeFirstResponder()
      }
      PaneDots(store: store)
      if isComposing { compose }
      bar.disabled(store.model.grant == .read).opacity(store.model.grant == .read ? 0.4 : 1)
    }
  }

  private var compose: some View {
    HStack(spacing: 6) {
      TextField("", text: $line, prompt: Text("書いてから、送る").foregroundStyle(Ink.dim))
        .focused($isTyping).textFieldStyle(.plain).autocorrectionDisabled()
        .textInputAutocapitalization(.never).submitLabel(.send)
        .onSubmit { submit() }
        .padding(.horizontal, 8).frame(minHeight: 40)
        .background(Ink.ground, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Ink.edge, lineWidth: 1))
      Button {
        submit()
      } label: {
        Text(line.isEmpty ? "⏎" : "送る").font(.bold14).foregroundStyle(Ink.ground)
          .padding(.horizontal, 12).frame(height: 40)
          .background(Ink.blue, in: RoundedRectangle(cornerRadius: 6))
      }
      .buttonStyle(.plain).accessibilityLabel(line.isEmpty ? "Enter を送る" : "書いた 1 行を送る")
    }
    .padding(.horizontal, 6).padding(.vertical, 4).background(Ink.board)
  }

  /// 鍵の帯。esc・⇥・ctrl・⌥・⌘｜← ↓ ↑ →｜書く・しまう。
  private var bar: some View {
    HStack(spacing: 4) {
      pill {
        key("esc", says: "escape") { store.screen.send("\u{1b}") }
        cap("⇥", isOn: false).contentShape(Rectangle())
          .onTapGesture { store.screen.send("\t") }
          .onLongPressGesture { store.screen.send("\u{1b}[Z") }
          .accessibilityAddTraits(.isButton).accessibilityLabel("tab。長く押すと shift と tab")
        hold("ctrl", .control, says: "control。次の 1 字に効きます")
        hold("⌥", .option, says: "option。次の 1 字に効きます")
        hold("⌘", .command, says: "command。次の 1 字に効きます")
      }
      pill {
        key("←", says: "左") { store.screen.arrow("D") }
        key("↓", says: "下") { store.screen.arrow("B") }
        key("↑", says: "上") { store.screen.arrow("A") }
        key("→", says: "右") { store.screen.arrow("C") }
      }
      pill {
        Button {
          isComposing.toggle()
          if isComposing {
            isTyping = true
          } else {
            _ = store.screen.view.becomeFirstResponder()
          }
        } label: {
          Image(systemName: "square.and.pencil").frame(width: 28, height: 40)
            .foregroundStyle(isComposing ? Ink.blue : Ink.text)
        }
        .buttonStyle(.plain).accessibilityLabel("文を書いてから送る")
        Button {
          if store.screen.view.isFirstResponder || isTyping {
            isTyping = false
            isComposing = false
            _ = store.screen.view.resignFirstResponder()
          } else {
            _ = store.screen.view.becomeFirstResponder()
          }
        } label: {
          Image(systemName: "keyboard.chevron.compact.down").frame(width: 28, height: 40)
        }
        .buttonStyle(.plain).accessibilityLabel("鍵盤を、出す・しまう")
      }
    }
    .frame(maxWidth: .infinity).padding(.horizontal, 6).padding(.vertical, 6)
    .background(Ink.board)
  }

  private func pill<Keys: View>(@ViewBuilder _ keys: () -> Keys) -> some View {
    HStack(spacing: 0) { keys() }.padding(.horizontal, 3).background(Ink.face, in: Capsule())
  }

  private func cap(_ text: String, isOn: Bool) -> some View {
    Text(text).font(.system(size: 14, weight: isOn ? .bold : .regular, design: .monospaced))
      .foregroundStyle(isOn ? Ink.floor : Ink.text)
      .frame(minWidth: 28, minHeight: 32).padding(.horizontal, isOn ? 2 : 0)
      .background(isOn ? Ink.blue : .clear, in: Capsule()).frame(height: 40)
  }

  private func key(_ text: String, says: String, _ act: @escaping () -> Void) -> some View {
    Button(action: act) { cap(text, isOn: false).contentShape(Rectangle()) }
      .buttonStyle(.plain).accessibilityLabel(says)
  }

  /// 押すと光り、次の 1 字に効く。もう 1 度押すと、外れる。
  private func hold(_ text: String, _ armed: Armed, says: String) -> some View {
    Button {
      store.armed = store.armed == armed ? .none : armed
    } label: {
      cap(text, isOn: store.armed == armed).contentShape(Rectangle())
    }
    .buttonStyle(.plain).accessibilityLabel(says)
  }
}
