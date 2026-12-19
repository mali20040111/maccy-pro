import AppKit

/// Immutable pasteboard snapshot that can safely leave the main actor for
/// off-main-thread TIFF->PNG compression without touching NSPasteboardItem or SwiftData.
nonisolated struct ClipboardCapture: Sendable {
  struct Flavor: Sendable {
    let type: String
    let data: Data?
    let sourceIndex: Int
    var convertedTIFFSource: Data?
  }

  var flavors: [Flavor]
  let generation: Int
  let application: String?
  let observedAt: Date
  let allowPNG: Bool

  var needsEncoding: Bool {
    allowPNG && flavors.contains { $0.type == NSPasteboard.PasteboardType.tiff.rawValue && $0.data != nil }
  }

  func normalized() -> Self {
    guard !Task.isCancelled, needsEncoding else { return self }
    var output = self
    output.flavors = flavors.map { flavor in
      guard !Task.isCancelled, flavor.type == NSPasteboard.PasteboardType.tiff.rawValue,
            let bytes = flavor.data,
            let png = autoreleasepool(invoking: { NSImage.pngData(from: bytes) }),
            png.count < bytes.count, !Task.isCancelled else {
        return flavor
      }
      return Flavor(type: NSPasteboard.PasteboardType.png.rawValue, data: png, sourceIndex: flavor.sourceIndex,
                    convertedTIFFSource: TIFFSourceIdentity.make(bytes))
    }
    return output
  }
}

/// Re-encoding is an optional storage optimization, never a condition for observing the pasteboard.
/// At most one conversion is in flight. Under pressure, publish the already captured TIFF as-is
/// before the newer sample; do not stall polling, build a queue of large buffers, or reorder items.
@MainActor
final class ClipboardIngestion {
  typealias Completion = @MainActor (ClipboardCapture) -> Void
  typealias Encoder = @Sendable (ClipboardCapture) -> ClipboardCapture
  private let encode: Encoder
  private var worker: Task<ClipboardCapture, Never>?
  private(set) var encodingTask: Task<Void, Never>?
  private var pending: (snapshot: ClipboardCapture, deliver: Completion)?

  init(encode: @escaping Encoder = { $0.normalized() }) {
    self.encode = encode
  }

  func submit(_ snapshot: ClipboardCapture, completion: @escaping Completion) {
    if encodingTask != nil {
      if let previous = pending {
        discardPending()
        previous.deliver(previous.snapshot)
      }
      completion(snapshot)
      return
    }
    guard snapshot.needsEncoding else {
      completion(snapshot)
      return
    }
    pending = (snapshot, completion)
    encodingTask = Task {
      // A same-turn burst can supersede this work before its first instruction. Do not
      // start ImageIO in that case. Already-running ImageIO calls are not interruptible.
      guard pending != nil else {
        encodingTask = nil
        return
      }
      let worker = Task.detached(priority: .utility) { [encode] in
        Task.isCancelled ? snapshot : encode(snapshot)
      }
      self.worker = worker
      let result = await worker.value
      self.worker = nil
      // The original may already have been delivered, or invalidated by a history clear.
      let deliver = pending?.deliver
      pending = nil
      encodingTask = nil
      deliver?(result)
    }
  }

  func discardPending() {
    pending = nil
    worker?.cancel()
  }
}
