import Foundation
import Network

/// Mac との 1 本のつながり。切れたら、間を空けてつなぎ直す。
final class Net: @unchecked Sendable {
  private let queue = DispatchQueue(label: "divterm.net")
  private let pairing: Pairing
  private let onLine: @Sendable (String) -> Void
  private let onState: @Sendable (LinkState) -> Void
  private var connection: NWConnection?
  private var pending = Data()
  private var wait = 1.0
  private var isStopped = false

  private static let longestWait = 5.0
  private static let longestLine = 8 << 20

  init(
    pairing: Pairing, onLine: @escaping @Sendable (String) -> Void,
    onState: @escaping @Sendable (LinkState) -> Void
  ) {
    self.pairing = pairing
    self.onLine = onLine
    self.onState = onState
  }

  func start() {
    queue.async { self.connect() }
  }

  func stop() {
    queue.async {
      self.isStopped = true
      self.connection?.cancel()
    }
  }

  func send(_ line: String) {
    queue.async {
      self.connection?.send(
        content: Data((line + "\n").utf8), completion: .contentProcessed { _ in })
    }
  }

  private func connect() {
    guard !isStopped, let port = NWEndpoint.Port(rawValue: pairing.port) else { return }
    let options = NWProtocolTCP.Options()
    options.noDelay = true
    options.enableKeepalive = true
    options.keepaliveIdle = 20
    let made = NWConnection(
      host: NWEndpoint.Host(pairing.host), port: port, using: NWParameters(tls: nil, tcp: options))
    connection = made
    pending = Data()
    made.stateUpdateHandler = { [weak self] state in
      guard let self, self.connection === made else { return }
      #if DEBUG
        print("net: \(state)")
      #endif
      switch state {
      case .ready:
        self.wait = 1.0
        self.send(Wire.hello(self.pairing))
        self.receive(made)
      case .failed, .waiting, .cancelled:
        self.lost(made)
      default:
        break
      }
    }
    made.start(queue: queue)
  }

  private func lost(_ old: NWConnection) {
    guard connection === old else { return }
    connection = nil
    old.cancel()
    onState(.offline)
    guard !isStopped else { return }
    queue.asyncAfter(deadline: .now() + wait) { self.connect() }
    wait = min(wait * 2, Self.longestWait)
  }

  private func receive(_ from: NWConnection) {
    from.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) {
      [weak self] data, _, isDone, error in
      guard let self, self.connection === from else { return }
      if let data { self.take(data) }
      if isDone || error != nil || self.pending.count > Self.longestLine {
        self.lost(from)
      } else {
        self.receive(from)
      }
    }
  }

  private func take(_ data: Data) {
    pending.append(data)
    while let end = pending.firstIndex(of: 0x0A) {
      let line = String(decoding: pending[pending.startIndex..<end], as: UTF8.self)
      pending = Data(pending[pending.index(after: end)...])
      onLine(line)
    }
  }
}
