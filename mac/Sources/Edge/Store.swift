import AppKit
import Foundation
import Observation

/// 終わりの知らせが、どのつながりのものかを見分けるための入れ物。
@MainActor private final class LinkBox {
  weak var link: KeeperLink?
}

/// 状態を持つ、ただ 1 つの所。出来事を `reduce` に渡し、頼まれたことをする。
@MainActor @Observable final class Store {
  private(set) var desk = Desk.start
  private(set) var sessions: [PaneName: Session] = [:]
  private(set) var trouble = ""
  private(set) var board = Board.empty
  private var host: KeeperLink?
  private var count = 0

  /// 試す時は、別の置き場にできる。
  private static let home =
    ProcessInfo.processInfo.environment["DIVTERM_NEXT_HOME"].map { URL(fileURLWithPath: $0) }
    ?? FileManager.default.homeDirectoryForCurrentUser
  private static let state = home.appendingPathComponent(".local/state/divterm-next")
  private static let saved = state.appendingPathComponent("desk.json")
  /// 版の名前のない道。`mac/install` が置く。
  private static let cli = home.appendingPathComponent(".local/share/divterm-next/bin/divterm-next")

  private static func socket(_ name: PaneName) -> URL {
    state.appendingPathComponent("panes/\(name.text).sock")
  }

  /// 今、中のプログラムが動いている端末の名前。
  private static func alive() -> Set<String> {
    let process = Process()
    let pipe = Pipe()
    process.executableURL = cli
    process.arguments = ["list"]
    process.environment = ProcessInfo.processInfo.environment.merging(["HOME": home.path]) { $1 }
    process.standardOutput = pipe
    guard (try? process.run()) != nil else { return [] }
    let said = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return Set(String(decoding: said, as: UTF8.self).split(separator: "\n").map(String.init))
  }

  /// 前の並びを読み、まだ動いているペインにつなぎ直す。
  func start() {
    let read = try? JSONDecoder().decode(Desk.self, from: Data(contentsOf: Self.saved))
    desk = read ?? Desk.start
    let alive = Self.alive()
    for name in desk.panes {
      let record = Self.state.appendingPathComponent("panes/\(name.text).json")
      if alive.contains(name.text) {
        attach(name)
      } else if FileManager.default.fileExists(atPath: record.path) {
        // Mac を再起動した後。控えから、同じフォルダ・同じ会話で起こし直す
        spawn(name)
      } else {
        handle(.ended(name))
      }
    }
    if let focus = desk.tab?.focus { focusSoon(focus) }
    listen()
    // 押したペインを、打つ先にする
    NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
      let hit = event.window?.contentView?.hitTest(event.locationInWindow)
      let found = self?.sessions.first { _, session in hit?.isDescendant(of: session.view) == true }
      if let found { self?.handle(.focused(found.key)) }
      return event
    }
  }

  #if DEBUG
    /// 画面を触らずに確かめる口。`DIVTERM_NEXT_SHOT` に、絵を置く道を渡す。
    func rehearse() async {
      guard let shot = ProcessInfo.processInfo.environment["DIVTERM_NEXT_SHOT"] else { return }
      let steps: [(PaneName) -> DeskEvent] = [
        { .newTab($0) }, { .split(.side, $0) }, { .split(.stack, $0) }, { .newTab($0) },
      ]
      // 前の並びが戻っていれば、足さない
      for step in desk.panes.isEmpty ? steps : [] {
        if let name = fresh() { handle(step(name)) }
        try? await Task.sleep(for: .seconds(1.5))
      }
      if desk.panes.count == 4, desk.tab?.tree.leaves.count == 1 { handle(.stepTab(.previous)) }
      for (name, session) in sessions.sorted(by: { $0.key.text < $1.key.text }) {
        session.type("echo \(name.text); ls -G /\n")
      }
      try? await Task.sleep(for: .seconds(4))
      guard let view = NSApp.windows.first?.contentView,
        let image = view.bitmapImageRepForCachingDisplay(in: view.bounds)
      else { return }
      view.cacheDisplay(in: view.bounds, to: image)
      try? image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: shot))
    }
  #endif

  func handle(_ event: DeskEvent) {
    let (next, effects) = reduce(desk, event)
    desk = next
    try? JSONEncoder().encode(next).write(to: Self.saved, options: .atomic)
    for effect in effects {
      switch effect {
      case .spawn(let name): spawn(name)
      case .close(let name): sessions[name]?.close()
      case .focus(let name): focusSoon(name)
      }
    }
  }

  /// サーバーから、`claude` の様子と使用量を聞く。切れたら、つなぎ直す。
  private func listen() {
    let socket = Self.state.appendingPathComponent("host.sock")
    let box = LinkBox()
    let made = KeeperLink(
      socket: socket,
      onLine: { [weak self] value in
        let heard = Self.heard(value)
        Task { @MainActor in
          guard let self else { return }
          self.board = heard(self.board)
        }
      },
      onEnd: { [weak self] in
        Task { @MainActor in
          // 古いつながりの終わりで、今のつながりを切らない
          guard let self, self.host === box.link else { return }
          self.host = nil
          try? await Task.sleep(for: .seconds(2))
          if self.host == nil { self.listen() }
        }
      })
    box.link = made
    host = made
    made.start()
    made.send(["desk": true])
  }

  private nonisolated static func work(_ word: String?) -> Work {
    switch word {
    case "working": .working
    case "approval", "question", "plan": .waiting
    case "done": .done
    case "stopped": .stopped
    case "failed": .failed
    default: .idle
    }
  }

  /// 1 行を、最下部と一覧の書き換えに訳す。
  private nonisolated static func heard(_ value: [String: Any]) -> @Sendable (Board) -> Board {
    if let rows = value["panes"] as? [[String: Any]] {
      let pairs = rows.compactMap { row -> (PaneName, Work)? in
        guard let name = (row["inside"] as? String).flatMap(PaneName.init(text:)) else {
          return nil
        }
        return (name, work(row["status"] as? String))
      }
      let works = Dictionary(pairs) { first, _ in first }
      return { $0.with(works: works) }
    }
    if let usage = value["usage"] as? [String: Any] {
      let used = { (key: String) -> String in
        let part = (usage[key] as? [String: Any])?["used"] as? NSNumber
        return part.map { "\($0.intValue)%" } ?? "—"
      }
      let text = "C \(used("five_hour"))·\(used("seven_day"))"
      return { $0.with(usage: Label(text: text)) }
    }
    if let vitals = value["host"] as? [String: Any] {
      let number = { (key: String) in (vitals[key] as? NSNumber)?.intValue ?? 0 }
      let used = number("memUsed")
      let text = "CPU \(number("cpu"))%  MEM \(used / 10).\(used % 10)/\(number("memTotal") / 10)G"
      return { $0.with(vitals: Label(text: text)) }
    }
    if let phones = (value["phones"] as? NSNumber)?.intValue {
      return { $0.with(phones: Label(text: "iPhone \(phones)")) }
    }
    return { $0 }
  }

  /// まだ使っていない、ペインの名前。
  func fresh() -> PaneName? {
    count += 1
    let seconds = Int(Date().timeIntervalSince1970)
    return PaneName(text: "m\(String(seconds, radix: 36))-\(count)")
  }

  private func attach(_ name: PaneName) {
    let session = Session(name: name, socket: Self.socket(name))
    session.onEnd = { [weak self] in self?.ended(name) }
    sessions[name] = session
  }

  private func ended(_ name: PaneName) {
    sessions[name]?.stop()
    sessions[name] = nil
    handle(.ended(name))
  }

  private func spawn(_ name: PaneName) {
    let cli = Self.cli
    let home = Self.home
    Task.detached {
      let process = Process()
      process.executableURL = cli
      process.arguments = ["spawn", name.text, "80", "24"]
      process.currentDirectoryURL = home
      process.environment = ProcessInfo.processInfo.environment.merging(
        ["HOME": home.path]) { $1 }
      let failed: String
      do {
        try process.run()
        process.waitUntilExit()
        failed = process.terminationStatus == 0 ? "" : "端末を始められません"
      } catch {
        failed = "divterm-next がありません。mac/install を走らせてください"
      }
      await MainActor.run {
        self.trouble = failed
        if failed.isEmpty {
          self.attach(name)
          self.focusSoon(name)
        } else {
          self.handle(.ended(name))
        }
      }
    }
  }

  /// 画面に置かれてからでないと、打つ先にできない。
  private func focusSoon(_ name: PaneName) {
    Task { @MainActor in
      try? await Task.sleep(for: .milliseconds(50))
      guard let view = self.sessions[name]?.view, let window = view.window else { return }
      window.makeFirstResponder(view)
    }
  }
}
