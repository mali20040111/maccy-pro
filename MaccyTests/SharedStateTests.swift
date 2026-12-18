import Testing

@Suite(.serialized)
enum SharedStateTests {}

import AppKit
import Defaults
@testable import Maccy

extension SharedStateTests {
  @MainActor
  struct ReviewedPastePaths {
    private func make(_ text: String) -> HistoryItemDecorator {
      let item = HistoryItem(contents: [.init(type: NSPasteboard.PasteboardType.string.rawValue, value: Data(text.utf8))])
      item.title = text
      Storage.shared.context.insert(item)
      return HistoryItemDecorator(item)
    }

    @Test("Cmd-Return stages a manual queue with either paste default; rapid presses do not consume unstaged entries",
          arguments: [true, false])
    func manualQueue(pasteByDefault: Bool) async throws {
      let state = AppState.shared
      let history = state.history
      let saved = Defaults[.pasteByDefault]
      defer {
        Defaults[.pasteByDefault] = saved
        state.navigator.selection = .init()
        history.interruptPasteStack()
      }
      Defaults[.pasteByDefault] = pasteByDefault
      let items = ["manual-first", "manual-second", "manual-third"].map(make)
      state.navigator.selection = Selection(items: items)
      state.select(flags: .command)
      let board = Clipboard.shared.pasteboard
      #expect(history.pasteStack?.items == items)
      #expect(board.string(forType: .string) == "manual-first")
      history.handlePasteStack()
      history.handlePasteStack() // A second physical paste before item #2 is staged.
      #expect(history.pasteStack?.items == Array(items.dropFirst()))
      for _ in 0..<100 where history.pasteStack?.isStagingNext == true {
        try await Task.sleep(for: .milliseconds(10))
      }
      #expect(board.string(forType: .string) == "manual-second")
      history.handlePasteStack()
      // Another writer owns this pasteboard before the delayed staging takes place.
      board.clearContents()
      board.setString("someone-else", forType: .string)
      for _ in 0..<100 where history.pasteStack != nil {
        try await Task.sleep(for: .milliseconds(10))
      }
      #expect(history.pasteStack == nil)
      #expect(board.string(forType: .string) == "someone-else")
    }

    @Test("Cancelled, stale clipboard or unrelated foreground abort even before activation")
    func abortBeforeActivation() async {
      for cause in ["cancel", "clipboard", "frontmost"] {
        var effects: [String] = []
        let task = Task { @MainActor in
          await AutomaticPaste.run(
            items: [1], initialGeneration: 1, currentGeneration: { cause == "clipboard" ? 2 : 1 },
            isTargetCurrent: { true }, mayActivateTarget: { cause != "frontmost" },
            activateTarget: { effects.append("activate") }, copy: { _ in effects.append("copy"); return 1 },
            send: { effects.append("send") }, ingestionDelay: { _ in 320 }, sleep: { _ in }
          )
        }
        if cause == "cancel" { task.cancel() }
        await task.value
        #expect(effects.isEmpty)
      }
    }

    @Test("Captured window cannot downgrade to an app-only validation after AX failure")
    func windowUnavailable() {
      let one = AXUIElementCreateApplication(101)
      let two = AXUIElementCreateApplication(202)
      #expect(PasteDestination.matchesWindow(one, current: { one }))
      #expect(!PasteDestination.matchesWindow(one, current: { two }))
      #expect(!PasteDestination.matchesWindow(one, current: { nil }))
      var read = false
      #expect(PasteDestination.matchesWindow(nil, current: { read = true; return nil }))
      #expect(!read)
    }

    @Test("Late picker events cannot recapture the new foreground or stage the selected item after dismissal")
    func dismissedPicker() async {
      let history = AppState.shared.history
      let board = Clipboard.shared.pasteboard
      let item = make("late")
      #expect(AppState.shared.appDelegate?.panel?.isPresented != true)
      let generation = board.changeCount
      history.paste(item)
      var ran = false
      AppState.shared.popup.afterPickerEvent { ran = true }
      await Task.yield()
      #expect(!ran)
      #expect(board.changeCount == generation)
    }

    @Test("Moving one changed history key matches stable full sorting across all tie positions")
    func singleRowSortParity() {
      struct Row: Equatable { let id: Int; var key: Int }
      let original = (0..<140).map { Row(id: $0, key: (140 - $0) / 4) }
      for origin in original.indices {
        for newKey in [-1, 0, 1, 12, 25, 36] {
          var rows = original
          rows[origin].key = newKey
          let oracle = rows.sorted { $0.key > $1.key }
          let dst = stableDestination(in: rows, at: origin) { $0.key > $1.key }
          let changed = rows.remove(at: origin)
          rows.insert(changed, at: dst)
          #expect(rows == oracle)
        }
      }
    }

    @Test("Queue preserves its formatting setting after the first manual paste")
    func queueFormattingSnapshot() {
      let saved = Defaults[.removeFormattingByDefault]
      defer { Defaults[.removeFormattingByDefault] = saved }
      for initial in [true, false] {
        Defaults[.removeFormattingByDefault] = initial
        let stack = PasteStack(items: [], modifierFlags: [])
        Defaults[.removeFormattingByDefault] = !initial
        #expect(stack.removeFormatting == initial)
      }
    }

    @Test("Every key event is addressed to the captured process, never rebroadcast globally")
    func targetPID() {
      var pids = [pid_t](), codes = [Int64](), types = [CGEventType](), command = [Bool]()
      Clipboard.dispatchPaste(to: 4321, vCode: 9) { event, pid in
        pids.append(pid)
        codes.append(event.getIntegerValueField(.keyboardEventKeycode))
        types.append(event.type)
        command.append(event.flags.contains(.maskCommand))
      }
      #expect(pids == [4321, 4321, 4321, 4321])
      #expect(codes == [55, 9, 9, 55])
      #expect(types.count == 4)
      #expect(command == [true, true, true, false])
    }

    @Test("Manual queue never advances over an external copy made before the paste key")
    func changedBeforeManualKey() {
      let history = AppState.shared.history
      history.startPasteStack(items: [make("first"), make("second")], flags: [])
      let board = Clipboard.shared.pasteboard
      board.clearContents()
      board.setString("new copy", forType: .string)
      history.handlePasteStack()
      #expect(history.pasteStack == nil)
      #expect(board.string(forType: .string) == "new copy")
    }

    @Test("Height changes retain OCR; deleting the decorator cancels the same recognition")
    func thumbnailHeightPreservesOCR() async throws {
      func imageItem() -> HistoryItem {
        HistoryItem(contents: [.init(type: NSPasteboard.PasteboardType.png.rawValue, value: Data([1, 2]))])
      }
      let kept = imageItem(), removed = imageItem()
      let keep = HistoryItemDecorator(kept), discard = HistoryItemDecorator(removed)
      let recognizer: @Sendable (Data?, URL?) async -> String? = { _, _ in "searchable words" }
      _ = kept.generateTitle(recognize: recognizer)
      _ = removed.generateTitle(recognize: recognizer)
      keep.releaseThumbnailImageCache()
      discard.cleanupImages()
      for _ in 0..<100 where kept.title.isEmpty {
        try await Task.sleep(for: .milliseconds(5))
      }
      #expect(kept.title == "searchable words")
      #expect(removed.title.isEmpty)
    }

    @Test("Thumbnail invalidation retains full-size preview identity and pending full-size rendering")
    func onlyThumbnailVariesWithHeight() async {
      let item = make("synthetic")
      let preview = NSImage(size: .init(width: 80, height: 48))
      item.thumbnailImage = NSImage(size: .init(width: 20, height: 12))
      item.previewImage = preview
      let neverRender: Task<Void, Error> = Task { try await Task.sleep(for: .seconds(30)) }
      item.previewImageGenerationTask = neverRender
      defer { neverRender.cancel() }
      item.releaseThumbnailImageCache()
      #expect(item.thumbnailImage == nil)
      #expect(item.previewImage === preview)
      #expect(!neverRender.isCancelled)
      item.cleanupImages()
      #expect(neverRender.isCancelled)
      #expect(item.previewImage == nil)
    }
  }
}
