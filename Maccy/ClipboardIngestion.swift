import AppKit

/// Immutable pasteboard snapshot that can safely leave the main actor for
/// off-main-thread TIFF->PNG compression without touching NSPasteboardItem or SwiftData.
nonisolated struct ClipboardCapture: Sendable {
  struct Flavor: Sendable {
    let type: String
    let data: Data?
    let sourceIndex: Int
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
    guard needsEncoding else { return self }
    var output = self
    output.flavors = flavors.map { flavor in
      guard flavor.type == NSPasteboard.PasteboardType.tiff.rawValue,
            let bytes = flavor.data,
            let png = autoreleasepool(invoking: { NSImage.pngData(from: bytes) }),
            png.count < bytes.count else {
        return flavor
      }
      return Flavor(type: NSPasteboard.PasteboardType.png.rawValue, data: png, sourceIndex: flavor.sourceIndex)
    }
    return output
  }
}

/// Serializes clipboard ingestion so off-main-thread TIFF encoding never blocks UI
/// and never reorders rapidly copied items.
@MainActor
final class ClipboardIngestion {
  typealias Completion = @MainActor (ClipboardCapture) -> Void

  private var epoch: UInt = 0
  private var pending: [(ClipboardCapture, Completion)] = []
  private var encoding = false

  // Backpressure before sampling a new generation rather than dropping or reordering captured ones.
  var canPoll: Bool { pending.count < 3 }

  func submit(_ snapshot: ClipboardCapture, completion: @escaping Completion) {
    if encoding {
      pending.append((snapshot, completion))
    } else {
      start(snapshot, completion: completion)
    }
  }

  func discardPending() {
    epoch &+= 1
    pending.removeAll()
  }

  private func start(_ snapshot: ClipboardCapture, completion: @escaping Completion) {
    guard snapshot.needsEncoding else {
      completion(snapshot)
      return
    }
    encoding = true
    let started = epoch
    Task {
      let result = await Task.detached(priority: .utility) { snapshot.normalized() }.value
      if started == epoch {
        completion(result)
      }
      encoding = false
      while !encoding && !pending.isEmpty {
        let (next, deliver) = pending.removeFirst()
        start(next, completion: deliver)
      }
    }
  }
}
