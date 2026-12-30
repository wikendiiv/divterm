import SwiftUI

#if os(iOS)
  @main struct DivTermApp: App {
    @State private var store = Store()

    var body: some Scene {
      WindowGroup {
        RootView(store: store)
          .preferredColorScheme(.dark)
          .onOpenURL { _ = store.pair(link: $0.absoluteString) }
          .task { store.start() }
      }
    }
  }
#endif
