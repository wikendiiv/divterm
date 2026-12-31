import SwiftUI

@main struct DivTermNextApp: App {
  @State private var store = Store()

  init() { Face.register() }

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
    // タイトルバーは出さない。中身を、窓の上の端まで広げる（Ghostty の `macos-titlebar-style = tabs` と同じ形）
    .windowStyle(.hiddenTitleBar)
    // キーは、設定の割り当て（`Keymap`）で受ける。メニューは、押して使う分だけ
    .commands {
      CommandGroup(replacing: .newItem) {
        Button("新しいタブ") { store.perform(.newTab) }
        Button("右に分ける") { store.perform(.splitRight) }
        Button("下に分ける") { store.perform(.splitDown) }
        Button("ペインを閉じる") { store.perform(.closePane) }
        Divider()
        Button("新しい Space") { store.perform(.newSpace) }
        Button("横の一覧を出す・しまう") { store.perform(.toggleSidebar) }
        Button("設定を読み直す") { store.perform(.reloadConfig) }
      }
    }
  }
}
