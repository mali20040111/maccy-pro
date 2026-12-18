import AppKit
import Defaults
import Foundation
import os
import SwiftData
import Testing
@testable import Maccy

@MainActor
struct ReliabilityAndPrivacyTests {
  private struct SimulatedClearFailure: Error {}

  @Test("AutomaticPaste aborts if the target app/window changes before Cmd+V")
  func automaticPasteAbortsOnTargetSwitch() async {
    var generation = 1
    var targetCurrent = true
    var copied: [String] = []
    var sent: [String] = []

    await AutomaticPaste.run(
      items: ["one", "two"],
      initialGeneration: generation,
      currentGeneration: { generation },
      isTargetCurrent: { targetCurrent },
      copy: { item in
        copied.append(item)
        generation += 1
        return generation
      },
      send: {
        sent.append(copied.last ?? "")
      },
      ingestionDelay: { _ in 320 },
      sleep: { ms in
        if ms == 120 && copied.count == 2 {
          targetCurrent = false
        }
      }
    )

    #expect(copied == ["one", "two"])
    #expect(sent == ["one"])
  }

  @Test("AutomaticPaste aborts if an external clipboard write occurs mid-paste")
  func automaticPasteAbortsOnExternalPasteboardChange() async {
    var generation = 10
    var copied: [String] = []
    var sentCount = 0

    await AutomaticPaste.run(
      items: ["secret"],
      initialGeneration: generation,
      currentGeneration: { generation },
      isTargetCurrent: { true },
      copy: { item in
        copied.append(item)
        generation += 1
        return generation
      },
      send: { sentCount += 1 },
      ingestionDelay: { _ in 320 },
      sleep: { ms in
        if ms == 120 {
          generation += 1 // Simulate another app overwriting the clipboard
        }
      }
    )

    #expect(copied == ["secret"])
    #expect(sentCount == 0)
  }

  @Test("AutomaticPaste waits for target activation before copying and pasting")
  func automaticPasteActivatesAndWaitsForTarget() async {
    var activated = false
    var frontmostChecks = 0
    var sentCount = 0
    var generation = 1

    await AutomaticPaste.run(
      items: ["hello"],
      initialGeneration: generation,
      currentGeneration: { generation },
      isTargetCurrent: { activated && frontmostChecks >= 2 },
      isTargetFrontmost: {
        frontmostChecks += 1
        return frontmostChecks >= 2
      },
      activateTarget: { activated = true },
      copy: { _ in
        generation += 1
        return generation
      },
      send: { sentCount += 1 },
      ingestionDelay: { _ in 320 },
      sleep: { _ in }
    )

    #expect(activated)
    #expect(frontmostChecks == 2)
    #expect(sentCount == 1)
  }

  @Test("ClipboardIngestion preserves FIFO order across async TIFF encoding and plain text")
  func clipboardIngestionPreservesOrder() async throws {
    let image = try #require(NSImage(named: "StatusBarMenuImage"))
    let tiff = try #require(image.tiffRepresentation)
    let ingestion = ClipboardIngestion()

    var deliveredGenerations: [Int] = []
    let first = ClipboardCapture(
      flavors: [.init(type: NSPasteboard.PasteboardType.tiff.rawValue, data: tiff, sourceIndex: 0)],
      generation: 1,
      application: "com.example.capture",
      observedAt: .now,
      allowPNG: true
    )
    let second = ClipboardCapture(
      flavors: [.init(type: NSPasteboard.PasteboardType.string.rawValue, data: Data("plain".utf8), sourceIndex: 0)],
      generation: 2,
      application: "com.example.capture",
      observedAt: .now,
      allowPNG: true
    )

    await withCheckedContinuation { continuation in
      ingestion.submit(first) { snap in
        deliveredGenerations.append(snap.generation)
      }
      ingestion.submit(second) { snap in
        deliveredGenerations.append(snap.generation)
        continuation.resume()
      }
    }

    #expect(deliveredGenerations == [1, 2])
  }

  @Test("A slow TIFF conversion never withholds subsequent captures, duplicates them, or revives a cleared copy")
  func burstCaptureFallback() async {
    let calls = OSAllocatedUnfairLock(initialState: 0)
    let ingestion = ClipboardIngestion { capture in
      calls.withLock { $0 += 1 }
      return capture.normalized()
    }
    var delivered: [Int] = []
    var types: [String] = []
    func submit(_ id: Int, tiff: Bool) {
      let type = tiff ? NSPasteboard.PasteboardType.tiff : .string
      ingestion.submit(ClipboardCapture(
        flavors: [.init(type: type.rawValue, data: Data([UInt8(id)]), sourceIndex: 0)],
        generation: id, application: nil, observedAt: .now, allowPNG: true
      )) {
        delivered.append($0.generation)
        types.append($0.flavors[0].type)
      }
    }

    // No suspension between submits: the main actor cannot have delivered the encoding completion.
    submit(0, tiff: true)
    for id in 1...12 { submit(id, tiff: id.isMultiple(of: 2)) }
    #expect(delivered == Array(0...12))
    #expect(types.first == NSPasteboard.PasteboardType.tiff.rawValue)
    await ingestion.encodingTask?.value
    #expect(delivered == Array(0...12))

    submit(13, tiff: true)
    ingestion.discardPending()
    submit(14, tiff: false)
    await ingestion.encodingTask?.value
    #expect(delivered == Array(0...12) + [14])
    #expect(calls.withLock { $0 } == 0) // Superseded before scheduling, no off-main compression work.
    submit(15, tiff: true)
    await ingestion.encodingTask?.value
    #expect(calls.withLock { $0 } == 1) // A lone image still uses storage-saving normalization.
    #expect(delivered == Array(0...12) + [14, 15])
  }

  @Test("File URL selection order survives unordered SwiftData relationship")
  func fileURLOrderPreserved() {
    let names = ["B.txt", "A.txt", "C.txt"]
    let contents = names.enumerated().map { idx, name in
      HistoryItemContent(
        type: NSPasteboard.PasteboardType.fileURL.rawValue,
        value: URL(fileURLWithPath: "/tmp/\(name)").dataRepresentation,
        pasteboardIndex: idx
      )
    }
    let item = HistoryItem(contents: contents.reversed())
    #expect(item.fileURLs.map(\.lastPathComponent) == names)

    let reordered = HistoryItem(contents: [
      HistoryItemContent(
        type: NSPasteboard.PasteboardType.fileURL.rawValue,
        value: URL(fileURLWithPath: "/tmp/A.txt").dataRepresentation,
        pasteboardIndex: 0
      ),
      HistoryItemContent(
        type: NSPasteboard.PasteboardType.fileURL.rawValue,
        value: URL(fileURLWithPath: "/tmp/B.txt").dataRepresentation,
        pasteboardIndex: 1
      ),
      HistoryItemContent(
        type: NSPasteboard.PasteboardType.fileURL.rawValue,
        value: URL(fileURLWithPath: "/tmp/C.txt").dataRepresentation,
        pasteboardIndex: 2
      )
    ])
    #expect(!item.supersedes(reordered))
  }

  @Test("ExternalPreviewFiles enforces private permissions, failed-handoff cleanup, and removeAll")
  func externalPreviewFilesPrivacyAndCleanup() async throws {
    let root = URL.temporaryDirectory.appendingPathComponent("MaccyPreviewTest-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }

    let store = ExternalPreviewFiles(directory: root)
    let first = try await store.write(Data([0x89, 0x50, 0x4E, 0x47]), fileExtension: "png")
    let dirAttrs = try FileManager.default.attributesOfItem(atPath: root.path)
    let fileAttrs = try FileManager.default.attributesOfItem(atPath: first.path)
    #expect(((dirAttrs[.posixPermissions] as? NSNumber)?.intValue ?? 0) & 0o077 == 0)
    #expect(((fileAttrs[.posixPermissions] as? NSNumber)?.intValue ?? 0) & 0o077 == 0)

    await store.finishHandoff(first, opened: false)
    #expect(!FileManager.default.fileExists(atPath: first.path))

    let second = try await store.write(Data([0x89, 0x50, 0x4E, 0x47]), fileExtension: "png")
    await store.finishHandoff(second, opened: true)
    #expect(FileManager.default.fileExists(atPath: second.path))

    await store.removeAll()
    #expect(!FileManager.default.fileExists(atPath: second.path))
  }

  @Test("Explicit clear retires in-flight preview files after handoff, but not subsequent previews")
  func clearDuringExternalHandoff() async throws {
    let root = URL.temporaryDirectory.appendingPathComponent("MaccyHandoff-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = ExternalPreviewFiles(directory: root)
    let old = try await store.write(Data([1]), fileExtension: "png")
    await store.removeAll()
    #expect(FileManager.default.fileExists(atPath: old.path))
    let fresh = try await store.write(Data([2]), fileExtension: "png")
    await store.finishHandoff(old, opened: true)
    await store.finishHandoff(fresh, opened: true)
    #expect(!FileManager.default.fileExists(atPath: old.path))
    #expect(FileManager.default.fileExists(atPath: fresh.path))
  }

  @Test("Preview gestures stay ordered across clearing; exit purges even if the viewer never calls back")
  func clearAndTerminatePreviewRequests() async throws {
    let root = URL.temporaryDirectory.appendingPathComponent("MaccyQuit-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = ExternalPreviewFiles(directory: root)
    let requests = ExternalPreviewRequests(files: store)
    var opened: [URL] = []
    let stale = requests.open(Data([1]), fileExtension: "png") { opened.append($0); return true }
    requests.clear()
    let fresh = requests.open(Data([2]), fileExtension: "png") { opened.append($0); return true }
    let staleResult = try await stale.value
    let freshResult = try await fresh.value
    #expect(staleResult == nil)
    #expect(freshResult == true)
    #expect(opened.count == 1)
    let freshURL = try #require(opened.first)
    let pending = try await store.write(Data([3]), fileExtension: "png")
    let unrelated = root.appendingPathComponent("keep.txt")
    try Data([4]).write(to: unrelated)
    await requests.clear(terminating: true).value
    #expect(!FileManager.default.fileExists(atPath: freshURL.path))
    #expect(!FileManager.default.fileExists(atPath: pending.path))
    #expect(FileManager.default.fileExists(atPath: unrelated.path))
    let late = try await requests.open(Data([5]), fileExtension: "png") { opened.append($0); return true }.value
    #expect(late == nil)
    #expect(opened.count == 1)
  }

  @Test("Notifier hides clipboard text unless explicitly enabled")
  func notificationPrivacy() {
    let secret = "super-secret-token"
    #expect(Notifier.notificationBody(for: secret, showClipboardContent: false) != secret)
    #expect(Notifier.notificationBody(for: secret, showClipboardContent: true) == secret)
  }

  @Test("PopupPosition clamps restored and window origins inside screen visible frame")
  func popupPositionClamped() {
    let frame = NSRect(x: 0, y: 0, width: 1440, height: 900)
    let size = NSSize(width: 880, height: 560)
    let restored = PopupPosition.restoredOrigin(
      size: size,
      relativePosition: NSPoint(x: 1.8, y: -0.5),
      in: frame
    )
    #expect(restored.x >= frame.minX)
    #expect(restored.x + size.width <= frame.maxX)
    #expect(restored.y >= frame.minY)
    #expect(restored.y + size.height <= frame.maxY)
  }

  @Test("LargeTextView remains selectable in read-only preview mode")
  func largeTextViewSelectableInPreview() throws {
    let scrollView = LargeTextView.makeScrollView(text: "preview text", isEditable: false)
    let textView = try #require(scrollView.documentView as? NSTextView)
    #expect(!textView.isEditable)
    #expect(textView.isSelectable)
    #expect(!textView.allowsUndo)
  }

  @Test("PreviewTextStatistics skips word count for CJK and skips oversized payloads")
  func previewTextStatistics() {
    let cjk = SizedString("你好世界")
    let cjkStats = PreviewTextStatistics(cjk)
    #expect(cjkStats?.characters == 4)
    #expect(cjkStats?.spaceSeparatedWords == nil)

    let latin = SizedString("hello world")
    let latinStats = PreviewTextStatistics(latin)
    #expect(latinStats?.characters == 11)
    #expect(latinStats?.spaceSeparatedWords == 2)

    let huge = SizedString(String(repeating: "a", count: 70_000), maxParagraphBytes: 100_000)
    #expect(PreviewTextStatistics(huge) == nil)
  }

  @Test("Search highlight shifts window to show matches past 500 characters")
  func highlightPast500Characters() throws {
    let savedHighlight = Defaults[.highlightMatch]
    defer { Defaults[.highlightMatch] = savedHighlight }
    Defaults[.highlightMatch] = .bold

    let prefix = String(repeating: "a", count: 600)
    let full = prefix + "NEEDLE" + " tail"
    let item = HistoryItem(contents: [
      HistoryItemContent(type: NSPasteboard.PasteboardType.string.rawValue, value: Data(full.utf8))
    ])
    item.title = full
    let decorator = HistoryItemDecorator(item)

    let range = try #require(full.range(of: "NEEDLE"))
    decorator.highlight("NEEDLE", [range])

    let attributed = try #require(decorator.attributedTitle)
    let rendered = String(attributed.characters)
    #expect(rendered.hasPrefix("…"))
    let needleRange = try #require(attributed.range(of: "NEEDLE"))
    #expect(attributed[needleRange].font == .bold(.body)())
  }
}

extension SharedStateTests {
  @MainActor
  final class TransactionalClearTests {
    private struct SimulatedClearFailure: Error {}

    @Test("Failed clear keeps in-memory history intact")
    func failedClearPreservesMemoryState() throws {
      let history = History.shared
      try history.clearAll()
      let item = HistoryItem(contents: [
        HistoryItemContent(type: NSPasteboard.PasteboardType.string.rawValue, value: Data("keep-me".utf8))
      ])
      item.title = "keep-me"
      let added = history.add(item)

      #expect(throws: SimulatedClearFailure.self) {
        try history.clear(includePinned: false) { _ in
          throw SimulatedClearFailure()
        }
      }
      #expect(history.items.contains(added))
      try history.clearAll()
    }
  }
}
