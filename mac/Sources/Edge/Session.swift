import AppKit
import Foundation
import Network
import Observation
import SwiftTerm

/// 預かり役とのつながり。行の JSON で話す。
final class KeeperLink: @unchecked Sendable {
  private let connection: NWConnection
  private let queue = DispatchQueue(label: "divterm.keeper")
  private var rest = Data()
  private let onLine: @Sendable ([String: Any]) -> Void
  private let onEnd: @Sendable () -> Void

  init(
    socket: URL, onLine: @escaping @Sendable ([String: Any]) -> Void,
    onEnd: @escaping @Sendable () -> Void
  ) {
    connection = NWConnection(to: .unix(path: socket.path), using: .tcp)
    self.onLine = onLine
    self.onEnd = onEnd
  }

  func start() {
    connection.stateUpdateHandler = { [weak self] state in
      switch state {
      case .failed, .cancelled: self?.onEnd()
      // 口がまだない時は、待ち続けずに、終わりにする。つなぎ直すのは、呼んだ側
      case .waiting:
        self?.connection.cancel()
      default: break
      }
    }
    connection.start(queue: queue)
    read()
  }

  func stop() { connection.cancel() }

  func send(_ value: [String: Any]) {
    guard let data = try? JSONSerialization.data(withJSONObject: value) else { return }
    connection.send(content: data + Data("\n".utf8), completion: .contentProcessed { _ in })
  }

  private func read() {
    connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) {
      [weak self] data, _, isDone, error in
      guard let self else { return }
      if let data { self.took(data) }
      if isDone || error != nil {
        self.connection.cancel()
        self.onEnd()
      } else {
        self.read()
      }
    }
  }

  private func took(_ data: Data) {
    rest.append(data)
    while let end = rest.firstIndex(of: 0x0A) {
      let line = rest[rest.startIndex..<end]
      rest = Data(rest[rest.index(after: end)...])
      if let value = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] {
        onLine(value)
      }
    }
  }
}

/// 1 枚のペイン。端末の画面と、預かり役とのつながりを持つ。
@MainActor @Observable final class Session: NSObject, TerminalViewDelegate {
  @ObservationIgnored let name: PaneName
  @ObservationIgnored let view: ComposingTerminalView
  /// 中のプログラムに、最後に知らせた大きさ。
  @ObservationIgnored private var told: [Int] = []
  @ObservationIgnored private var wanted: [Int] = []
  private(set) var folder = Label(text: "")
  private(set) var program = Label(text: "")
  /// 受け取った出力の数。速さを測る時に使う。
  @ObservationIgnored private(set) var outs = 0
  @ObservationIgnored private var link: KeeperLink?
  @ObservationIgnored var onEnd: () -> Void = {}
  @ObservationIgnored var onLink: (String) -> Void = { _ in }

  init(name: PaneName, socket: URL) {
    self.name = name
    let font = Face.terminal(family: Face.family, size: 13)
    view = ComposingTerminalView(frame: NSRect(x: 0, y: 0, width: 640, height: 400), font: font)
    super.init()
    view.terminalDelegate = self
    // 背景は、後ろの板が塗る。端末は透かす
    view.nativeBackgroundColor = .clear
    // 部品は、始めに自分の層を黒く塗る。色を替えても、そのまま残る
    view.layer?.backgroundColor = .clear
    // 右の端のスクロールの棒は、別の色の帯になる。出さない（回して送るのは、そのまま効く）
    for bar in view.subviews where bar is NSScroller { bar.isHidden = true }
    view.nativeForegroundColor = NSColor(Ink.text)
    view.installColors(Ink.palette)
    let made = KeeperLink(
      socket: socket,
      onLine: { [weak self] value in Task { @MainActor in self?.took(value) } },
      onEnd: { [weak self] in Task { @MainActor in self?.onEnd() } })
    link = made
    made.start()
  }

  func close() { link?.send(["close": true]) }

  func type(_ text: String) { link?.send(["in": Data(text.utf8).base64EncodedString()]) }

  func stop() { link?.stop() }

  private func took(_ value: [String: Any]) {
    if let screen = value["screen"] as? [String: Any] {
      folder = Label(text: screen["folder"] as? String ?? "")
      program = Label(text: screen["name"] as? String ?? "")
      // 大きさを決めるのは、PC の窓
      tellSize()
    }
    if let out = value["out"] as? String, let data = Data(base64Encoded: out) {
      let all = [UInt8](data)
      view.feed(byteArray: all[...])
      // 端末の部品は、描くのを 16.7 ミリ秒遅らせる。待たずに、次の画面の更新で描かせる
      view.needsDisplay = true
      outs += 1
    }
  }

  /// 窓に置かれる前の大きさは、仮のもの。送ると、中のプログラムが 2 度描き直す。
  private func tellSize() {
    let terminal = view.getTerminal()
    settle([terminal.cols, terminal.rows])
  }

  /// 大きさは、落ち着いてから知らせる。タブを替える時や、窓を引いている間は、一瞬だけ小さな値になる。
  /// そのたびに知らせると、シェルが、その幅で行を描き直して崩れる。
  private func settle(_ size: [Int]) {
    wanted = size
    Task { @MainActor in
      try? await Task.sleep(for: .milliseconds(80))
      guard self.wanted == size, self.told != size, self.view.window != nil else { return }
      guard let cols = size.first, let rows = size.last, cols >= 10, rows >= 2 else { return }
      self.told = size
      self.link?.send(["size": size])
    }
  }

  nonisolated func send(source: TerminalView, data: ArraySlice<UInt8>) {
    let packed = Data(data).base64EncodedString()
    Task { @MainActor in self.link?.send(["in": packed]) }
  }

  nonisolated func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
    Task { @MainActor in self.settle([newCols, newRows]) }
  }

  nonisolated func setTerminalTitle(source: TerminalView, title: String) {}
  nonisolated func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
  nonisolated func scrolled(source: TerminalView, position: Double) {}
  nonisolated func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {
    Task { @MainActor in self.onLink(link) }
  }
  nonisolated func bell(source: TerminalView) {}
  nonisolated func clipboardCopy(source: TerminalView, content: Data) {
    let text = String(decoding: content, as: UTF8.self)
    Task { @MainActor in
      ComposingTerminalView.keep(text)
    }
  }
  nonisolated func iTermContent(source: TerminalView, content: ArraySlice<UInt8>) {}
  nonisolated func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
}
