// swiftlint:disable file_length
import AppKit.NSRunningApplication
import Defaults
import Foundation
import Logging
import Observation
import Sauce
import Settings
import SwiftData

enum HistoryFilter: String, CaseIterable, Identifiable {
  case all
  case images
  case text
  case links
  case files
  case colors

  var id: Self { self }

  var title: String {
    switch self {
    case .all: return String(localized: "All Types")
    case .images: return String(localized: "Images")
    case .text: return String(localized: "Text")
    case .links: return String(localized: "Links")
    case .files: return String(localized: "Files")
    case .colors: return String(localized: "Colors")
    }
  }

  var systemImage: String {
    switch self {
    case .all: return "square.grid.2x2"
    case .images: return "photo"
    case .text: return "doc.text"
    case .links: return "link"
    case .files: return "doc"
    case .colors: return "paintpalette"
    }
  }
}

@Observable
class History: ItemsContainer { // swiftlint:disable:this type_body_length
  static let shared = History()
  let logger = Logger(label: "org.p0deje.Maccy")

  var pasteStack: PasteStack?
  @ObservationIgnored private var sequentialPasteTask: Task<Void, Never>?
  @ObservationIgnored private var sequentialPasteIDs = Set<PersistentIdentifier>()
  @ObservationIgnored private var suppressFilterSideEffects = false
  var hasNewExternalCopy: Bool = true

  var activeFilter: HistoryFilter = .all {
    didSet(previousFilter) {
      guard activeFilter != previousFilter, !suppressFilterSideEffects else { return }
      updateSearchResults()
      AppState.shared.navigator.select(item: firstUnpinnedItem ?? firstPinnedItem)
    }
  }

  var isFiltering: Bool {
    !searchQuery.isEmpty || activeFilter != .all
  }

  var totalCount: Int {
    allPinnedItems.count + allUnpinnedItems.count
  }

  var hasPinnedItems: Bool {
    !allPinnedItems.isEmpty
  }

  var items: ConcatenatedCollection<HistoryItemDecorator> {
    switch Defaults[.pinTo] {
    case .top:
      ConcatenatedCollection(pinnedItems, unpinnedItems)
    case .bottom:
      ConcatenatedCollection(unpinnedItems, pinnedItems)
    }
  }
  var pinnedItems: [HistoryItemDecorator] {
    isFiltering ? filteredPinnedItems : allPinnedItems
  }
  var unpinnedItems: [HistoryItemDecorator] {
    isFiltering ? filteredUnpinnedItems : allUnpinnedItems
  }
  var availablePins: [String] { pinManager.availablePins }

  var firstPinnedItem: HistoryItemDecorator? { pinnedItems.first }
  var firstUnpinnedItem: HistoryItemDecorator? { unpinnedItems.first }

  var searchQuery: String = "" {
    didSet(previousSearchQuery) {
      guard searchQuery != previousSearchQuery, !suppressFilterSideEffects else { return }
      if searchQuery.isEmpty {
        throttler.cancel()
        updateSearchResults()
        AppState.shared.navigator.select(item: firstUnpinnedItem ?? firstPinnedItem)
        return
      }
      throttler.throttle { [self] in
        updateSearchResults()
        AppState.shared.navigator.highlightFirst()
      }
    }
  }

  var pressedShortcutItem: HistoryItemDecorator? {
    guard let event = NSApp.currentEvent else {
      return nil
    }

    let modifierFlags = event.modifierFlags
      .intersection(.deviceIndependentFlagsMask)
      .subtracting(.capsLock)

    guard HistoryItemAction(modifierFlags) != .unknown else {
      return nil
    }

    let key = Sauce.shared.key(for: Int(event.keyCode))
    return items.first { $0.shortcuts.contains(where: { $0.key == key }) }
  }

  private let search = Search()
  private let sorter = Sorter()
  private let throttler = Throttler(minimumDelay: 0.03)
  private let pinManager = PinManager()
  private var allPinnedItems: [HistoryItemDecorator] { pinManager.pinnedItems }
  private var allUnpinnedItems: [HistoryItemDecorator] = []
  private var allStoredItems: ConcatenatedCollection<HistoryItemDecorator> {
    ConcatenatedCollection(allPinnedItems, allUnpinnedItems)
  }
  private var filteredPinnedItems: [HistoryItemDecorator] = []
  private var filteredUnpinnedItems: [HistoryItemDecorator] = []

  @ObservationIgnored
  private var sessionLog = ChangeCountIndex<HistoryItem>()

#if DEBUG
  static let isRunningUnitTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
#endif

  init() {
    #if DEBUG
    guard !Self.isRunningUnitTests else { return }
    #endif

    Task {
      for await _ in Defaults.updates(.pasteByDefault, initial: false) {
        updateShortcuts()
      }
    }

    Task {
      for await _ in Defaults.updates(.sortBy, initial: false) {
        try? await load()
      }
    }

    Task {
      for await _ in Defaults.updates(.pinTo, initial: false) {
        try? await load()
      }
    }

    Task {
      for await _ in Defaults.updates(.showSpecialSymbols, initial: false) {
        updateTitlesForSpecialSymbols()
      }
    }

    Task {
      for await _ in Defaults.updates(.imageMaxHeight, initial: false) {
        for item in allStoredItems {
          item.releaseThumbnailImageCache()
        }
      }
    }

    Task {
      for await size in Defaults.updates(.size, initial: false) {
        limitHistorySize(to: size)
      }
    }
  }

  @MainActor
  func load() async throws {
    let descriptor = FetchDescriptor<HistoryItem>()
    let results = try Storage.shared.context.fetch(descriptor)
    let decorators = sorter.sort(results).map { HistoryItemDecorator($0) }
    pinManager.load(from: decorators)
    allUnpinnedItems = decorators.filter(\.isUnpinned)
    limitHistorySize(to: Defaults[.size])

    updateShortcuts()
    if let editing = AppState.shared.editingItem {
      if let refreshed = firstStoredItem(where: { $0.item.persistentModelID == editing.item.persistentModelID }) {
        AppState.shared.replaceEditingItem(with: refreshed)
      } else {
        AppState.shared.finishEditing()
      }
    }
    AppState.shared.navigator.restoreSelectionAfterReload()
  }

  @MainActor
  private func limitHistorySize(to maxSize: Int) {
    let limit = max(0, maxSize)
    guard allUnpinnedItems.count > limit else { return }

    let excess = Array(allUnpinnedItems[limit...])
    allUnpinnedItems.removeSubrange(limit...)
    let excessIDs = Set(excess.map(\.id))
    let excessItems = Set(excess.map(\.item.persistentModelID))
    invalidatePendingPastes(removing: excessItems)
    let state = AppState.shared
    let navigator = state.navigator
    let removedEditing = state.editingItem.map { excessItems.contains($0.item.persistentModelID) } ?? false
    let kept = navigator.selection.items.filter { !excessItems.contains($0.item.persistentModelID) }
    let prunedSelection = kept.count != navigator.selection.count
    let removedLead = navigator.leadHistoryItem.map { excessItems.contains($0.item.persistentModelID) } ?? false
    // Snapshot every reference while its model still has a valid persistence ID.
    sessionLog.remove { excessItems.contains($0.persistentModelID) }

    for item in excess {
      cleanup(item)
      deleteFromStorage(item.item)
    }
    Storage.shared.context.processPendingChanges()
    try? Storage.shared.context.save()

    filteredUnpinnedItems.removeAll { excessIDs.contains($0.id) }
    if removedEditing { state.finishEditing() }
    updateUnpinnedShortcuts()
    if removedLead {
      navigator.select(item: kept.last ?? firstUnpinnedItem ?? firstPinnedItem)
    }
    if prunedSelection && (!kept.isEmpty || !removedLead) {
      navigator.selection = Selection(items: kept)
    }
  }

  @MainActor
  func insertIntoStorage(_ item: HistoryItem) throws {
    Storage.shared.context.insert(item)
    Storage.shared.context.processPendingChanges()
    try? Storage.shared.context.save()
  }

  @discardableResult
  @MainActor
  func add(_ item: HistoryItem, changeCount: Int = Clipboard.shared.changeCount) -> HistoryItemDecorator {
    if #available(macOS 15.0, *) {
      try? History.shared.insertIntoStorage(item)
    } else {
      // On macOS 14 the history item needs to be inserted into storage directly after creating it.
      // It was already inserted after creation in Clipboard.swift
    }

    var replacedDecorator: HistoryItemDecorator?
    var replacedEditing = false
    var replacedPasteStack: (stack: PasteStack, indices: [Int])?
    if let existingHistoryItem = findSimilarItem(item) {
      let existingID = existingHistoryItem.persistentModelID
      let modifiedReplacement = isModified(item) != nil
      if modifiedReplacement {
        invalidatePendingPastes(removing: [existingID])
      } else {
        if !sequentialPasteIDs.isDisjoint(with: [existingID]) { cancelSequentialPaste() }
        if let stack = pasteStack {
          let indices = stack.items.indices.filter { stack.items[$0].item.persistentModelID == existingID }
          if !indices.isEmpty {
            replacedPasteStack = (stack, indices)
          }
        }
      }
      replacedEditing = AppState.shared.editingItem?.item.persistentModelID == existingID
      if !modifiedReplacement, item.fileURLContents.isEmpty {
        transferContents(from: existingHistoryItem, to: item)
      }
      item.firstCopiedAt = existingHistoryItem.firstCopiedAt
      item.numberOfCopies += existingHistoryItem.numberOfCopies
      item.pin = existingHistoryItem.pin
      item.title = existingHistoryItem.title
      if !item.fromMaccy {
        item.application = existingHistoryItem.application
      }
      sessionLog.replace(existingHistoryItem, with: item)
      if let existingDecorator = firstStoredItem(where: { $0.item == existingHistoryItem }) {
        cleanup(existingDecorator)
        allUnpinnedItems.removeAll { $0 == existingDecorator }
        replacedDecorator = existingDecorator
      }
      deleteFromStorage(existingHistoryItem)
    } else {
      Task {
        Notifier.notify(body: item.title, sound: .write)
      }
    }

    // Remove exceeding items. Do this after the item is added to avoid removing something
    // if a duplicate was found as then the size already stayed the same.
    limitHistorySize(to: item.pin == nil ? Defaults[.size] - 1 : Defaults[.size])

    sessionLog.record(item, for: changeCount)

    let itemDecorator: HistoryItemDecorator
    if let pin = item.pin {
      itemDecorator = HistoryItemDecorator(item, shortcuts: KeyShortcut.create(character: pin))
      if let replacedDecorator {
        pinManager.replace(replacedDecorator, with: itemDecorator)
      } else {
        pinManager.add(itemDecorator)
      }
    } else {
      itemDecorator = HistoryItemDecorator(item)
      insertUnpinned(itemDecorator)
    }

    if let (stack, indices) = replacedPasteStack, pasteStack === stack {
      for index in indices where index < stack.items.count {
        stack.items[index] = itemDecorator
      }
    }
    if replacedEditing {
      AppState.shared.replaceEditingItem(with: itemDecorator)
    }
    if let replacedDecorator {
      AppState.shared.navigator.replaceHistoryReference(replacedDecorator, with: itemDecorator)
    }
    if !item.fromMaccy {
      hasNewExternalCopy = true
    }

    if !isFiltering {
      updateUnpinnedShortcuts()
    } else {
      updateSearchResults()
      AppState.shared.navigator.pruneHiddenSelection()
    }
    if AppState.shared.navigator.leadHistoryItem == nil,
       AppState.shared.footer.selectedItem == nil,
       let first = firstUnpinnedItem ?? firstPinnedItem {
      AppState.shared.navigator.select(item: first)
    }
    return itemDecorator
  }

  @MainActor
  func recordReuse(of item: HistoryItem) {
    item.lastCopiedAt = Date.now
    item.numberOfCopies += 1
    try? Storage.shared.context.save()

    // Under Time of First Copy (default), keep exact position with zero reordering.
    let sortBy = Defaults[.sortBy]
    guard sortBy != .firstCopiedAt,
          let index = allUnpinnedItems.firstIndex(where: { $0.item === item }) else { return }
    let destination = stableDestination(in: allUnpinnedItems, at: index) {
      sorter.isBefore($0.item, $1.item, sortBy)
    }
    guard index != destination else { return }
    let moved = allUnpinnedItems.remove(at: index)
    allUnpinnedItems.insert(moved, at: destination)
    if isFiltering {
      updateSearchResults()
    } else {
      updateUnpinnedShortcuts()
    }
  }

  /// An independent copy takes over from both automatic paste and the visible manual queue.
  /// Queue staging deliberately bypasses this action so its own publications keep the queue alive.
  @MainActor
  private func cancelPastesForIndependentCopy() {
    cancelSequentialPaste()
    interruptPasteStack()
  }

  @MainActor
  func copyOnly(_ item: HistoryItemDecorator?) {
    guard let item else { return }
    cancelPastesForIndependentCopy()
    AppState.shared.popup.close()
    Clipboard.shared.copy(item.item)
    Task {
      searchQuery = ""
    }
  }

  @MainActor
  func paste(_ item: HistoryItemDecorator?, removeFormatting: Bool = false) {
    guard let item else { return }
    beginAutomaticPaste([item], removeFormatting: removeFormatting)
  }

  @MainActor
  func copySelectedItems(_ selectedItems: [HistoryItemDecorator]) {
    guard !selectedItems.isEmpty else { return }
    if selectedItems.count == 1 {
      copyOnly(selectedItems.first)
      return
    }
    cancelPastesForIndependentCopy()

    let allTextOnly = selectedItems.allSatisfy { !$0.hasImage && !$0.hasFileURLs }
    if allTextOnly {
      let merged = selectedItems
        .map { $0.previewText.isTruncated ? $0.item.previewableText : $0.previewText.string }
        .joined(separator: "\n")
      AppState.shared.popup.close()
      Clipboard.shared.copyInMaccy(merged)
      Task {
        searchQuery = ""
      }
    } else {
      // Load items into PasteStack without auto-pasting #1 so the user can press ⌘V sequentially.
      PasteStack.initializeIfNeeded()
      let stack = PasteStack(items: selectedItems, modifierFlags: [])
      pasteStack = stack
      AppState.shared.popup.close()
      if let first = selectedItems.first {
        Clipboard.shared.copy(first.item, removeFormatting: stack.removeFormatting, synchronizeFocus: false)
        stack.stagedGeneration = Clipboard.shared.changeCount
      }
      Task {
        searchQuery = ""
      }
    }
  }

  @MainActor
  func pasteAllSequentially(items selectedItems: [HistoryItemDecorator]) {
    beginAutomaticPaste(selectedItems, removeFormatting: Defaults[.removeFormattingByDefault])
  }

  enum PasteOrigin {
    case picker, intent
  }

  @MainActor
  private func beginAutomaticPaste(
    _ items: [HistoryItemDecorator], removeFormatting: Bool, origin: PasteOrigin = .picker
  ) {
    guard let first = items.first else { return }
    let panel = AppState.shared.appDelegate?.panel
    guard origin == .intent || panel?.isPresented == true else { return }
    cancelSequentialPaste()
    pasteStack = nil
    // Only an explicitly invoked headless intent may capture a new frontmost target.
    let destination = origin == .intent ? PasteDestination.capture() : panel?.pasteDestination
    let clipboard = Clipboard.shared
    let initialGeneration = clipboard.pasteboard.changeCount
    AppState.shared.popup.close()
    searchQuery = ""

    guard Accessibility.isAllowed else {
      clipboard.copy(first.item, removeFormatting: removeFormatting, synchronizeFocus: false)
      Accessibility.openSettings()
      return
    }

    guard let destination else {
      // Leave the first item on the pasteboard for manual paste instead of blindly sending ⌘V.
      clipboard.copy(first.item, removeFormatting: removeFormatting, synchronizeFocus: false)
      return
    }

    let fence = PasteFocusFence(destination)
    sequentialPasteIDs = Set(items.map(\.item.persistentModelID))
    sequentialPasteTask = Task { @MainActor in
      defer {
        fence.stop()
        // A canceled run may finish after a newer one has already started.
        if !Task.isCancelled {
          sequentialPasteTask = nil
          sequentialPasteIDs.removeAll()
        }
      }
      await AutomaticPaste.run(
        items: items,
        initialGeneration: initialGeneration,
        currentGeneration: { clipboard.pasteboard.changeCount },
        isTargetCurrent: { !fence.invalidated && destination.isCurrent },
        isTargetFrontmost: { !fence.invalidated && destination.isFrontmost },
        mayActivateTarget: { !fence.invalidated && destination.mayRestoreFocus },
        activateTarget: { destination.restoreFocusIfNeeded() },
        copy: { item in
          clipboard.copy(item.item, removeFormatting: removeFormatting, synchronizeFocus: false)
          return clipboard.changeCount
        },
        send: { clipboard.sendPaste(to: destination) },
        ingestionDelay: { $0.hasImage ? 450 : 320 }
      )
    }
  }

  func cycleFilter() {
    let allCases = HistoryFilter.allCases
    guard let currentIndex = allCases.firstIndex(of: activeFilter) else {
      activeFilter = .all
      return
    }
    let nextIndex = (currentIndex + 1) % allCases.count
    activeFilter = allCases[nextIndex]
  }

  @MainActor
  @discardableResult
  func clear(
    includePinned: Bool = false,
    terminating: Bool = false,
    saveDeletions: (ModelContext) throws -> Void = { try $0.save() }
  ) throws -> Task<Void, Never> {
    // Commit prior pending edits first, then perform deletion on mainContext with rollback on failure
    // so mainContext never holds stale cross-context invalidated models and memory stays in sync with SQLite.
    let context = Storage.shared.context
    if context.hasChanges {
      try context.save()
    }

    do {
      let items = try context.fetch(includePinned
        ? FetchDescriptor<HistoryItem>()
        : FetchDescriptor<HistoryItem>(predicate: #Predicate { $0.pin == nil }))
      let orphans = try context.fetch(
        FetchDescriptor<HistoryItemContent>(predicate: #Predicate { $0.item == nil })
      )
      orphans.forEach(context.delete)
      items.forEach(deleteFromStorage)
      context.processPendingChanges()
      try saveDeletions(context)
    } catch {
      context.rollback()
      logger.error("Could not clear clipboard history")
      throw error
    }

    allUnpinnedItems.forEach(cleanup)
    allUnpinnedItems.removeAll()
    numberedItems.removeAll()
    filteredUnpinnedItems.removeAll()
    if includePinned {
      allPinnedItems.forEach(cleanup)
      filteredPinnedItems.removeAll()
      pinManager.removeAll()
      sessionLog.removeAll()
    } else {
      let kept = Set(allPinnedItems.map { ObjectIdentifier($0.item) })
      sessionLog.remove { !kept.contains(ObjectIdentifier($0)) }
    }
    let previewCleanup = ExternalPreviewRequests.shared.clear(terminating: terminating)
    finishClearingHistory()
    return previewCleanup
  }

  @MainActor
  func clearAll() throws {
    try clear(includePinned: true)
  }

  private func cancelSequentialPaste() {
    sequentialPasteTask?.cancel()
    sequentialPasteTask = nil
    sequentialPasteIDs.removeAll()
  }

  private func manualQueueContains(_ ids: Set<PersistentIdentifier>) -> Bool {
    pasteStack?.items.contains { ids.contains($0.item.persistentModelID) } == true
  }

  private func invalidatePendingPastes(removing ids: Set<PersistentIdentifier>) {
    if !sequentialPasteIDs.isDisjoint(with: ids) { cancelSequentialPaste() }
    if manualQueueContains(ids) { interruptPasteStack() }
  }

  // Clearing changes the list in place. Never open or dismiss a panel from this path.
  private func finishClearingHistory() {
    cancelSequentialPaste()
    interruptPasteStack()
    Clipboard.shared.clear()

    let state = AppState.shared
    state.cancelPendingClearHistory()
    if let editingItem = state.editingItem,
       !allStoredItems.contains(where: { $0.id == editingItem.id }) {
      state.finishEditing()
    }
    state.navigator.isManualMultiSelect = false
    state.navigator.hoverSelectionWhileKeyboardNavigating = nil
    throttler.cancel()
    suppressFilterSideEffects = true
    searchQuery = ""
    activeFilter = .all
    suppressFilterSideEffects = false
    updateSearchResults()
    state.navigator.select(item: firstPinnedItem)
  }

  @MainActor
  func delete(_ item: HistoryItemDecorator?) {
    guard let item else { return }
    do {
      try deleteBatch([item])
    } catch {
      logger.error("Could not delete selected clipboard history")
    }
  }

  /// Commit one user deletion before mutating the visible list, pins, paste queues or OCR work.
  /// Save unrelated pending edits separately so rollback affects only this operation.
  @MainActor
  func deleteBatch(
    _ selection: [HistoryItemDecorator],
    saveDeletions: (ModelContext) throws -> Void = { try $0.save() }
  ) throws {
    // Decorator UUIDs belong to one presentation. A reload can rebuild every row
    // while a queue, menu, or editor still holds a decorator from the prior load.
    let recordIDs = Set(selection.map(\.item.persistentModelID))
    guard !recordIDs.isEmpty else { return }
    let targets = allStoredItems.filter { recordIDs.contains($0.item.persistentModelID) }
    guard targets.count == recordIDs.count else { throw AppIntentError.notFound }
    let ids = Set(targets.map(\.id))
    let invalidatesManualQueue = manualQueueContains(recordIDs)
    let models = Set(targets.map { ObjectIdentifier($0.item) })
    let remainingPins = allPinnedItems.filter { !ids.contains($0.id) }
    let state = AppState.shared
    let navigator = state.navigator
    let remainingSelection = navigator.selection.items.filter { !recordIDs.contains($0.item.persistentModelID) }
    let removedEditing = state.editingItem.map { recordIDs.contains($0.item.persistentModelID) } ?? false
    let removedLead = navigator.leadHistoryItem.map { recordIDs.contains($0.item.persistentModelID) } ?? false
    let nextLead = removedLead ? (remainingSelection.last ?? navigator.leadHistoryItem.flatMap { lead in
      nearestVisible(to: lead) { !ids.contains($0.id) }
    }) : nil

    let context = Storage.shared.context
    if context.hasChanges { try context.save() }
    do {
      for target in targets { deleteFromStorage(target.item) }
      context.processPendingChanges()
      try saveDeletions(context)
    } catch {
      context.rollback()
      throw error
    }

    cancelSequentialPaste()
    if invalidatesManualQueue { interruptPasteStack() }
    targets.forEach(cleanup)
    if remainingPins.count != allPinnedItems.count { pinManager.load(from: remainingPins) }
    allUnpinnedItems.removeAll { ids.contains($0.id) }
    filteredPinnedItems.removeAll { ids.contains($0.id) }
    filteredUnpinnedItems.removeAll { ids.contains($0.id) }
    sessionLog.remove { models.contains(ObjectIdentifier($0)) }
    if removedEditing { state.finishEditing() }
    updateUnpinnedShortcuts()
    if removedLead {
      navigator.isManualMultiSelect = false
      navigator.select(item: nextLead)
    }
    if !remainingSelection.isEmpty || !removedLead {
      navigator.selection = Selection(items: remainingSelection)
    }
  }

  @MainActor
  private func transferContents(from existingItem: HistoryItem, to newItem: HistoryItem) {
    existingItem.retainConvertedTIFFSources(from: newItem)
    deleteContents(of: newItem)
    newItem.contents = existingItem.contents
    existingItem.contents = []
  }

  @MainActor
  private func deleteFromStorage(_ item: HistoryItem) {
    deleteContents(of: item)
    Storage.shared.context.delete(item)
  }

  @MainActor
  private func deleteContents(of item: HistoryItem) {
    item.contents.forEach(Storage.shared.context.delete)
  }

  @MainActor
  func releasePreviewCaches() {
    for item in allStoredItems {
      item.releasePreviewImageCache()
    }
  }

  @MainActor
  private func cleanup(_ item: HistoryItemDecorator) {
    item.cleanupImages()
  }

  @MainActor
  private func performSelectionAction(
    for item: HistoryItemDecorator, flags modifierFlags: NSEvent.ModifierFlags, origin: PasteOrigin
  ) -> Bool {
    let action: HistoryItemAction = modifierFlags.isEmpty
      ? (Defaults[.pasteByDefault] ? .paste : .copy)
      : HistoryItemAction(modifierFlags)

    switch action {
    case .copy:
      cancelPastesForIndependentCopy()
      AppState.shared.popup.close()
      Clipboard.shared.copy(
        item.item,
        removeFormatting: modifierFlags.isEmpty && Defaults[.removeFormattingByDefault]
      )
    case .paste, .pasteWithoutFormatting:
      let removeFormatting = action == .pasteWithoutFormatting
        || (modifierFlags.isEmpty && Defaults[.removeFormattingByDefault])
      beginAutomaticPaste([item], removeFormatting: removeFormatting, origin: origin)
    case .unknown:
      return false
    }
    return true
  }

  @MainActor
  func select(_ item: HistoryItemDecorator?, flags modifierFlags: NSEvent.ModifierFlags, origin: PasteOrigin = .picker) {
    guard let item, performSelectionAction(for: item, flags: modifierFlags, origin: origin) else { return }
    Task {
      searchQuery = ""
    }
  }

  @MainActor
  func startPasteStack(items: [HistoryItemDecorator], flags modifierFlags: NSEvent.ModifierFlags) {
    guard AppState.shared.multiSelectionEnabled, let item = items.first else { return }
    let action = HistoryItemAction(modifierFlags)
    guard modifierFlags.isEmpty || action != .unknown else { return }
    cancelSequentialPaste()
    PasteStack.initializeIfNeeded()

    let stack = PasteStack(items: items, modifierFlags: modifierFlags)
    pasteStack = stack
    logger.info("Initialising PasteStack with \(stack.items.count) items")

    // Manual queue: prepare #1 but never send a synthetic Cmd+V (that would
    // both consume #1 and interfere with the user's physical-key monitor).
    AppState.shared.popup.close()
    Clipboard.shared.copy(item.item, removeFormatting: stack.removeFormatting, synchronizeFocus: false)
    stack.stagedGeneration = Clipboard.shared.changeCount
    searchQuery = ""
  }

  @MainActor
  func handlePasteStack() {
    guard let stack = pasteStack, !stack.isStagingNext else { return }
    if let staged = stack.stagedGeneration, Clipboard.shared.pasteboard.changeCount != staged {
      interruptPasteStack()
      return
    }

    guard !stack.items.isEmpty else {
      pasteStack = nil
      logger.info("PasteStack is empty")
      return
    }

    logger.debug("Advanced paste queue")

    stack.items.removeFirst()

    guard let item = stack.items.first else {
      pasteStack = nil
      logger.info("PasteStack is empty")
      return
    }

    logger.debug("Paste queue has \(stack.items.count) items remaining")
    stack.isStagingNext = true
    let generation = Clipboard.shared.pasteboard.changeCount

    Task {
      // Wait briefly so the target app finishes reading the just-pasted item before loading the next.
      try? await Task.sleep(for: .milliseconds(120))
      guard pasteStack === stack, stack.isStagingNext, let nextItem = stack.items.first else { return }
      guard Clipboard.shared.pasteboard.changeCount == generation else {
        interruptPasteStack()
        return
      }
      stack.isStagingNext = false
      Clipboard.shared.copy(nextItem.item, removeFormatting: stack.removeFormatting, synchronizeFocus: false)
      stack.stagedGeneration = Clipboard.shared.changeCount
    }
  }

  func interruptPasteStack() {
    guard pasteStack != nil else {
      return
    }
    logger.info("Interrupting PasteStack")
    pasteStack = nil
  }

  @MainActor
  func togglePin(_ item: HistoryItemDecorator?) {
    guard let item else { return }

    let wasPinned = item.isPinned
    pinManager.toggle(item)
    guard item.isPinned != wasPinned else { return }
    item.shortcuts = item.item.pin.map { KeyShortcut.create(character: $0) } ?? []

    if wasPinned {
      insertUnpinned(item)
    } else {
      numberedItems.removeAll { $0 == item }
      allUnpinnedItems.removeAll { $0 == item }
    }

    let hadSearch = !searchQuery.isEmpty
    searchQuery = ""
    if isFiltering && !hadSearch {
      updateSearchResults()
    } else if !isFiltering {
      updateUnpinnedShortcuts()
    }
    if item.isUnpinned {
      AppState.shared.navigator.scrollTarget = item.id
    }
  }

  @MainActor
  func movePin(from source: IndexSet, to destination: Int) {
    guard searchQuery.isEmpty else { return }
    pinManager.move(from: source, to: destination, within: pinnedItems)
    if isFiltering { updateSearchResults() }
  }

  @MainActor
  func updatePin(_ item: HistoryItem, to pin: String) {
    guard let itemDecorator = firstStoredItem(where: { $0.item.id == item.id }) else { return }

    let wasPinned = itemDecorator.isPinned
    pinManager.updatePin(of: itemDecorator, to: pin)
    if !wasPinned && itemDecorator.isPinned {
      numberedItems.removeAll { $0 == itemDecorator }
      allUnpinnedItems.removeAll { $0 == itemDecorator }
    }
    updateShortcuts()
  }

  @MainActor
  func refreshAfterEdit() {
    guard isFiltering else { return }
    updateSearchResults()
    AppState.shared.navigator.pruneHiddenSelection()
  }

  @MainActor
  private func findSimilarItem(_ item: HistoryItem) -> HistoryItem? {
    if let duplicate = firstStoredItem(where: { $0.item != item && $0.item.supersedes(item) }) {
      return duplicate.item
    }

    return isModified(item)
  }

  private func isModified(_ item: HistoryItem) -> HistoryItem? {
    item.modified.flatMap { sessionLog.item(for: $0) }
  }

  private func updateSearchResults() {
    if searchQuery.isEmpty {
      for item in allStoredItems where item.attributedTitle != nil { item.attributedTitle = nil }
      if activeFilter == .all {
        filteredPinnedItems.removeAll()
        filteredUnpinnedItems.removeAll()
      } else {
        filteredPinnedItems = allPinnedItems.filter { $0.matches(filter: activeFilter) }
        filteredUnpinnedItems = allUnpinnedItems.filter { $0.matches(filter: activeFilter) }
      }
    } else {
      let typePinned = activeFilter == .all ? allPinnedItems : allPinnedItems.filter { $0.matches(filter: activeFilter) }
      let typeUnpinned = activeFilter == .all ? allUnpinnedItems : allUnpinnedItems.filter { $0.matches(filter: activeFilter) }
      filteredPinnedItems = filteredItems(
        from: search.search(string: searchQuery, within: typePinned)
      )
      filteredUnpinnedItems = filteredItems(
        from: search.search(string: searchQuery, within: typeUnpinned)
      )
    }

    updateUnpinnedShortcuts()
  }

  private func filteredItems(from results: [Search.SearchResult]) -> [HistoryItemDecorator] {
    results.map { result in
      let item = result.object
      item.highlight(searchQuery, result.ranges)

      return item
    }
  }

  private func firstStoredItem(
    where predicate: (HistoryItemDecorator) -> Bool
  ) -> HistoryItemDecorator? {
    allPinnedItems.first(where: predicate) ?? allUnpinnedItems.first(where: predicate)
  }

  private func insertUnpinned(_ item: HistoryItemDecorator) {
    let sortBy = Defaults[.sortBy]
    let index = allUnpinnedItems.firstIndex { existing in
      switch sortBy {
      case .firstCopiedAt:
        return item.item.firstCopiedAt > existing.item.firstCopiedAt
      case .numberOfCopies:
        return item.item.numberOfCopies > existing.item.numberOfCopies
      case .lastCopiedAt:
        return item.item.lastCopiedAt > existing.item.lastCopiedAt
      }
    } ?? allUnpinnedItems.count
    allUnpinnedItems.insert(item, at: index)
  }

  private func updateShortcuts() {
    for item in pinManager.pinnedItems {
      if let pin = item.item.pin {
        item.shortcuts = KeyShortcut.create(character: pin)
      }
    }

    if isFiltering {
      updateSearchResults()
    } else {
      filteredPinnedItems.removeAll()
      filteredUnpinnedItems.removeAll()
      updateUnpinnedShortcuts()
    }
  }

  @MainActor
  func updateTitlesForSpecialSymbols() {
    for item in allStoredItems where !item.hasImage {
      updateTitle(item: item, title: item.item.generateTitle())
    }
    if isFiltering {
      updateSearchResults()
      AppState.shared.navigator.pruneHiddenSelection()
    }
  }

  @MainActor
  private func updateTitle(item: HistoryItemDecorator, title: String) {
    item.title = title
    item.item.title = title
  }

  // Only nine rows can have numeric shortcuts. Clear the previous owners even when filtered out.
  @ObservationIgnored private var numberedItems: [HistoryItemDecorator] = []

  private func updateUnpinnedShortcuts() {
    for item in numberedItems {
      item.shortcuts = []
    }

    numberedItems = Array(unpinnedItems.lazy.filter(\.isVisible).prefix(9))
    for (index, item) in numberedItems.enumerated() {
      item.shortcuts = KeyShortcut.create(character: String(index + 1))
    }
  }
}

/// Bounded map from recent pasteboard changeCount generations to HistoryItems for .modified tracking.
struct ChangeCountIndex<Item: AnyObject> {
  private let capacity: Int
  private var records: [Int: Item] = [:]
  private var age: [Int] = []

  init(capacity: Int = 512) {
    precondition(capacity > 0)
    self.capacity = capacity
  }

  var count: Int { records.count }

  func item(for generation: Int) -> Item? { records[generation] }

  mutating func record(_ item: Item, for generation: Int) {
    if records.updateValue(item, forKey: generation) != nil {
      age.removeAll { $0 == generation }
    }
    age.append(generation)
    if age.count > capacity {
      records.removeValue(forKey: age.removeFirst())
    }
  }

  mutating func replace(_ old: Item, with new: Item) {
    let aliases = records.keys.filter { records[$0] === old }
    for generation in aliases {
      records[generation] = new
    }
  }

  mutating func remove(where isRemoved: (Item) -> Bool) {
    records.removeValues(where: isRemoved)
    age.removeAll { records[$0] == nil }
  }

  mutating func removeAll() {
    records.removeAll()
    age.removeAll()
  }
}
