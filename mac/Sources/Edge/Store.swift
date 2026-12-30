import AppKit
import Foundation
import Observation

/// 状態を持つ、ただ 1 つの所。出来事を `reduce` に渡し、頼まれたことをする。
@MainActor @Observable final class Store {
  private(set) var desk = Desk.start
  private(set) var sessions: [PaneName: Session] = [:]
  private(set) var trouble = ""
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

  /// 前の並びを読み、まだ動いているペインにつなぎ直す。
  func start() {
    let read = try? JSONDecoder().decode(Desk.self, from: Data(contentsOf: Self.saved))
    desk = read ?? Desk.start
    for name in desk.panes {
      if FileManager.default.fileExists(atPath: Self.socket(name).path) {
        attach(name)
      } else {
        handle(.ended(name))
      }
    }
    if let focus = desk.tab?.focus { focusSoon(focus) }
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
