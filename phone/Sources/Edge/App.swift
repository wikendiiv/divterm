import SwiftUI

#if os(iOS)
  @main struct DivTermApp: App {
    @State private var store = Store()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
      WindowGroup {
        RootView(store: store)
          .preferredColorScheme(.dark)
          .onOpenURL { _ = store.pair(link: $0.absoluteString) }
          .task { store.start() }
          .onChange(of: phase) { _, now in
            if now == .background { store.rest() }
            if now == .active { store.wake() }
          }
      }
    }
  }
#endif
