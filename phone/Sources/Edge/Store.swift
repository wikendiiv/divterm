import Foundation
import Observation
import Security

/// 状態を持つ、ただ 1 つの所。来たものを `reduce` に渡し、頼まれたことを送る。
@MainActor @Observable final class Store {
  private(set) var model = Model.start
  private var net: Net?
  let screen = TermScreen()

  func start() {
    #if DEBUG
      // シミュレーターで、画面を触らずに確かめるための口
      let given = ProcessInfo.processInfo.environment
      screen.onKeys = { [weak self] bytes in self?.key(bytes) }
      if let link = given["DIVTERM_PAIR"], pair(link: link) {
        if let show = given["DIVTERM_SHOW"] { Task { await self.show(show) } }
        return
      }
    #endif
    screen.onKeys = { [weak self] bytes in self?.key(bytes) }
    if let pairing = Keys.load() { connect(pairing) }
  }

  #if DEBUG
    private func show(_ what: String) async {
      try? await Task.sleep(for: .seconds(1.5))
      for word in what.split(separator: ",") {
        if let at = Int(word), model.panes.indices.contains(at) {
          handle(.opened(model.panes[at].id))
        } else if word == "drawer" {
          handle(.toggledDrawer)
        } else if word == "attention" {
          handle(.pickedRail(.attention))
        }
      }
    }
  #endif

  /// QR か、貼った文から、つなぐ相手を決める。読めなければ false。
  func pair(link: String) -> Bool {
    guard let pairing = Pairing(link: link) else { return false }
    Keys.save(pairing)
    connect(pairing)
    return true
  }

  func unpair() {
    Keys.clear()
    net?.stop()
    net = nil
    model = Model.start
  }

  /// 画面を閉じたら、つながりを切る。Mac は、iPhone が離れたと分かり、通知に切り替える。
  func rest() {
    guard net != nil else { return }
    net?.stop()
    net = nil
    model = model.with(link: .connecting)
  }

  /// 画面に戻ったら、見ていたペインのまま、つなぎ直す。
  func wake() {
    guard net == nil, model.link != .unpaired, let pairing = Keys.load() else { return }
    connect(pairing, from: model.with(link: .connecting))
  }

  /// 新しい端末を頼んだ時に、もうあったペイン。頼んでいなければ nil。
  private var known: Set<PaneID>?

  /// 今見ている端末を閉じる。
  func closePane() {
    guard model.grant != .read, case .pane(let pane) = model.current else { return }
    net?.send(Wire.close(pane))
  }

  /// 新しい端末を頼む。できたら、そこへ移る。
  func open(isSpace: Bool) {
    guard model.grant != .read else { return }
    known = Set(model.panes.map(\.id))
    let near: PaneID? = if case .pane(let pane) = model.current { pane } else { nil }
    net?.send(Wire.open(near: near, isSpace: isSpace))
  }

  func handle(_ event: Event) {
    let (next, effects) = reduce(model, event)
    model = next
    // 頼んだ端末が一覧に出たら、そこを開く
    if case .panes(let panes) = event, let before = known,
      let made = panes.first(where: { !before.contains($0.id) })
    {
      known = nil
      handle(.opened(made.id))
      handle(.closedDrawer)
      return
    }
    for effect in effects {
      switch effect {
      case .watch(let pane): net?.send(Wire.watch(pane))
      case .draw(let draw): screen.draw(draw)
      }
    }
  }

  func send(_ line: String) {
    net?.send(line)
  }

  /// 今見ている端末に打つ。見るだけの時は、送らない。
  func key(_ bytes: Bytes) {
    guard model.grant != .read, case .pane(let pane) = model.current else { return }
    net?.send(Wire.key(pane, bytes))
  }

  private func connect(_ pairing: Pairing, from kept: Model = Model.start.with(link: .connecting)) {
    net?.stop()
    model = kept
    let made = Net(
      pairing: pairing,
      onLine: { [weak self] line in
        Task { @MainActor in
          for event in Wire.events(line) { self?.handle(event) }
        }
      },
      onState: { [weak self] state in
        Task { @MainActor in self?.handle(.linked(state)) }
      })
    net = made
    made.start()
  }
}

/// 合言葉は、キーチェーンに置く。
private enum Keys {
  private static let query: [String: Any] = [
    kSecClass as String: kSecClassGenericPassword,
    kSecAttrService as String: "io.github.wikendiiv.divterm.phone",
    kSecAttrAccount as String: "pairing",
  ]

  static func load() -> Pairing? {
    var found: CFTypeRef?
    let asked = query.merging([kSecReturnData as String: true]) { $1 }
    guard SecItemCopyMatching(asked as CFDictionary, &found) == errSecSuccess,
      let data = found as? Data
    else { return nil }
    return Pairing(link: String(decoding: data, as: UTF8.self))
  }

  static func save(_ pairing: Pairing) {
    clear()
    let item = query.merging([
      kSecValueData as String: Data(pairing.link.utf8),
      kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
    ]) { $1 }
    SecItemAdd(item as CFDictionary, nil)
  }

  static func clear() {
    SecItemDelete(query as CFDictionary)
  }
}
