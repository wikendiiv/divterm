import SwiftUI

@main struct DivTermNextApp: App {
  @State private var store = Store()

  var body: some Scene {
    WindowGroup("DivTerm Next") {
      DeskView(store: store)
        .preferredColorScheme(.dark)
        .frame(minWidth: 700, minHeight: 400)
        .task {
          store.start()
          #if DEBUG
            await store.rehearse()
          #endif
        }
    }
    .commands {
      CommandGroup(replacing: .newItem) {
        Button("新しいタブ") { open { .newTab($0) } }.keyboardShortcut("t")
        Button("右に分ける") { open { .split(.side, $0) } }.keyboardShortcut("d")
        Button("下に分ける") { open { .split(.stack, $0) } }
          .keyboardShortcut("d", modifiers: [.command, .shift])
        Button("ペインを閉じる") { store.handle(.close) }.keyboardShortcut("w")
        Divider()
        Button("次のペイン") { store.handle(.stepPane(.next)) }.keyboardShortcut("]")
        Button("前のペイン") { store.handle(.stepPane(.previous)) }.keyboardShortcut("[")
        Button("次のタブ") { store.handle(.stepTab(.next)) }
          .keyboardShortcut("]", modifiers: [.command, .shift])
        Button("前のタブ") { store.handle(.stepTab(.previous)) }
          .keyboardShortcut("[", modifiers: [.command, .shift])
        Button("新しい Space") { store.handle(.newSpace) }
          .keyboardShortcut("n", modifiers: [.command, .shift])
      }
    }
  }

  private func open(_ event: (PaneName) -> DeskEvent) {
    if let name = store.fresh() { store.handle(event(name)) }
  }
}
