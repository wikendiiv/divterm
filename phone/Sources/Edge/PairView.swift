import SwiftUI

/// 始めに 1 度だけ。Mac に出した QR を、iPhone のカメラで読むと、ここを通らずにつながる。
struct PairView: View {
  let store: Store
  @State private var link = ""
  @State private var isWrong = false

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("DivTerm").font(.system(size: 22, weight: .bold, design: .monospaced))
      Text("Mac とつなぎます。").foregroundStyle(Ink.mid)
      VStack(alignment: .leading, spacing: 6) {
        Text("1. Mac と iPhone の Tailscale を入にする")
        Text("2. Mac のターミナルで")
        Text("$ divterm-next pair").padding(.horizontal, 8).padding(.vertical, 6)
          .frame(maxWidth: .infinity, alignment: .leading)
          .background(Ink.floor, in: RoundedRectangle(cornerRadius: 4))
        Text("3. 出た QR を、iPhone のカメラで読む")
      }
      Text("読めない時は、QR の下の行を貼ります。").font(.small12).foregroundStyle(Ink.dim)
      TextField(
        "", text: $link, prompt: Text("divterm://…").foregroundStyle(Ink.dim), axis: .vertical
      )
      .lineLimit(1...4).textFieldStyle(.plain).autocorrectionDisabled()
      #if os(iOS)
        .textInputAutocapitalization(.never)
      #endif
      .padding(.horizontal, 8).padding(.vertical, 11)
      .background(Ink.board, in: RoundedRectangle(cornerRadius: 6))
      .overlay(RoundedRectangle(cornerRadius: 6).stroke(Ink.edge, lineWidth: 1))
      if isWrong { Text("この行は読めません").foregroundStyle(Ink.red) }
      Button {
        isWrong = !store.pair(link: link)
      } label: {
        Text("つなぐ").font(.bold14).foregroundStyle(Ink.ground)
          .frame(maxWidth: .infinity, minHeight: 44)
          .background(Ink.blue, in: RoundedRectangle(cornerRadius: 6))
      }
      .buttonStyle(.plain)
    }
    .padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
  }
}
