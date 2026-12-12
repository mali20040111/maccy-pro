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
  private var sessionLog: [Int: HistoryItem] = [:]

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
          item.cleanupImages()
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

    for item in excess {
      cleanup(item)
      deleteFromStorage(item.item)
    }
    Storage.shared.context.processPendingChanges()
    try? Storage.shared.context.save()

    filteredUnpinnedItems.removeAll { excessIDs.contains($0.id) }
    sessionLog.removeValues { excessItems.contains($0.persistentModelID) }
    updateUnpinnedShortcuts()
    if let lead = AppState.shared.navigator.leadHistoryItem, excessIDs.contains(lead.id) {
      AppState.shared.navigator.select(item: firstUnpinnedItem ?? firstPinnedItem)
    }
  }

  @MainActor
  func insertIntoStorage(_ item: HistoryItem) throws {
    logger.info("Inserting item with id '\(item.title)'")
    Storage.shared.context.insert(item)
    Storage.shared.context.processPendingChanges()
    try? Storage.shared.context.save()
  }

  @discardableResult
  @MainActor
  func add(_ item: HistoryItem) -> HistoryItemDecorator {
    if #available(macOS 15.0, *) {
      try? History.shared.insertIntoStorage(item)
    } else {
      // On macOS 14 the history item needs to be inserted into storage directly after creating it.
      // It was already inserted after creation in Clipboard.swift
    }

    var replacedPinnedItem: HistoryItemDecorator?
    if let existingHistoryItem = findSimilarItem(item) {
      if isModified(item) == nil {
        transferContents(from: existingHistoryItem, to: item)
      }
      item.firstCopiedAt = existingHistoryItem.firstCopiedAt
      item.numberOfCopies += existingHistoryItem.numberOfCopies
      item.pin = existingHistoryItem.pin
      item.title = existingHistoryItem.title
      if !item.fromMaccy {
        item.application = existingHistoryItem.application
      }
      logger.info("Removing duplicate item '\(item.title)'")
      if let existingDecorator = firstStoredItem(where: { $0.item == existingHistoryItem }) {
        cleanup(existingDecorator)
        allUnpinnedItems.removeAll { $0 == existingDecorator }
        if existingDecorator.isPinned {
          replacedPinnedItem = existingDecorator
        }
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

    sessionLog[Clipboard.shared.changeCount] = item

    let itemDecorator: HistoryItemDecorator
    if let pin = item.pin {
      itemDecorator = HistoryItemDecorator(item, shortcuts: KeyShortcut.create(character: pin))
      if let replacedPinnedItem {
        pinManager.replace(replacedPinnedItem, with: itemDecorator)
      } else {
        pinManager.add(itemDecorator)
      }
    } else {
      itemDecorator = HistoryItemDecorator(item)
      insertUnpinned(itemDecorator)
    }

    if !item.fromMaccy {
      hasNewExternalCopy = true
    }

    if !isFiltering {
      updateUnpinnedShortcuts()
    } else {
      updateSearchResults()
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
    guard Defaults[.sortBy] != .firstCopiedAt else {
      return
    }

    let sortedItems = sorter.sort(allUnpinnedItems.map(\.item))
    let rank = Dictionary(uniqueKeysWithValues: sortedItems.enumerated().map { ($0.element.persistentModelID, $0.offset) })
    allUnpinnedItems.sort { (rank[$0.item.persistentModelID] ?? Int.max) < (rank[$1.item.persistentModelID] ?? Int.max) }
    if isFiltering {
      updateSearchResults()
    } else {
      updateUnpinnedShortcuts()
    }
  }

  @MainActor
  func copyOnly(_ item: HistoryItemDecorator?) {
    guard let item else { return }
    cancelSequentialPaste()
    AppState.shared.popup.close()
    Clipboard.shared.copy(item.item)
    Task {
      searchQuery = ""
    }
  }

  @MainActor
  func paste(_ item: HistoryItemDecorator?, removeFormatting: Bool = false) {
    guard let item else { return }
    cancelSequentialPaste()
    AppState.shared.popup.close()
    Clipboard.shared.copy(item.item, removeFormatting: removeFormatting)
    Clipboard.shared.paste()
    Task {
      searchQuery = ""
    }
  }

  @MainActor
  func copySelectedItems(_ selectedItems: [HistoryItemDecorator]) {
    guard !selectedItems.isEmpty else { return }
    if selectedItems.count == 1 {
      copyOnly(selectedItems.first)
      return
    }
    cancelSequentialPaste()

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
        Clipboard.shared.copy(first.item, removeFormatting: Defaults[.removeFormattingByDefault])
      }
      Task {
        searchQuery = ""
      }
    }
  }

  @MainActor
  func pasteAllSequentially(items selectedItems: [HistoryItemDecorator]) {
    guard !selectedItems.isEmpty else { return }
    pasteStack = nil
    AppState.shared.popup.close()

    cancelSequentialPaste()
    sequentialPasteTask = Task { @MainActor in
      guard !Task.isCancelled else { return }
      searchQuery = ""
      guard Accessibility.isAllowed else {
        if let first = selectedItems.first {
          Clipboard.shared.copy(first.item, removeFormatting: Defaults[.removeFormattingByDefault])
        }
        Accessibility.openSettings()
        return
      }

      for (index, decorator) in selectedItems.enumerated() {
        guard !Task.isCancelled else { return }
        Clipboard.shared.copy(decorator.item, removeFormatting: Defaults[.removeFormattingByDefault])
        Clipboard.shared.paste(activatePreviousApp: index == 0)
        if index < selectedItems.count - 1 {
          // Allow target app (including Electron/WeChat) time to ingest each item before copying next.
          let delayMs = decorator.hasImage ? 450 : 320
          try? await Task.sleep(for: .milliseconds(delayMs))
        }
      }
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
  func clear() {
    allUnpinnedItems.forEach(cleanup)
    allUnpinnedItems.removeAll()
    numberedItems.removeAll()
    filteredUnpinnedItems.removeAll()
    sessionLog.removeValues { $0.pin == nil }

    try? Storage.shared.context.transaction {
      try? Storage.shared.context.delete(
        model: HistoryItem.self,
        where: #Predicate { $0.pin == nil }
      )
      try? Storage.shared.context.delete(
        model: HistoryItemContent.self,
        where: #Predicate { $0.item?.pin == nil }
      )
    }
    Storage.shared.context.processPendingChanges()
    try? Storage.shared.context.save()

    finishClearingHistory()
  }

  @MainActor
  func clearAll() {
    allPinnedItems.forEach(cleanup)
    allUnpinnedItems.forEach(cleanup)
    allUnpinnedItems.removeAll()
    numberedItems.removeAll()
    filteredPinnedItems.removeAll()
    filteredUnpinnedItems.removeAll()
    pinManager.removeAll()
    sessionLog.removeAll()

    do {
      let context = Storage.shared.context
      try context.transaction {
        // Bulk deletion cannot remove children with live inverse relationships.
        try context.delete(
          model: HistoryItemContent.self,
          where: #Predicate { $0.item == nil }
        )
        try context.delete(model: HistoryItem.self)
        try context.delete(model: HistoryItemContent.self)
      }
    } catch {
      logger.error("Failed to clear storage: \(String(reflecting: error))")
    }
    Storage.shared.context.processPendingChanges()
    try? Storage.shared.context.save()

    finishClearingHistory()
  }

  private func cancelSequentialPaste() {
    sequentialPasteTask?.cancel()
    sequentialPasteTask = nil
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

    cleanup(item)
    deleteFromStorage(item.item)
    Storage.shared.context.processPendingChanges()
    try? Storage.shared.context.save()

    pinManager.remove(item)
    allUnpinnedItems.removeAll { $0 == item }
    filteredPinnedItems.removeAll { $0 == item }
    filteredUnpinnedItems.removeAll { $0 == item }
    sessionLog.removeValues { $0 == item.item }

    updateUnpinnedShortcuts()
  }

  @MainActor
  private func transferContents(from existingItem: HistoryItem, to newItem: HistoryItem) {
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
  private func performSelectionAction(for item: HistoryItemDecorator, flags modifierFlags: NSEvent.ModifierFlags) -> Bool {
    if modifierFlags.isEmpty {
      cancelSequentialPaste()
      AppState.shared.popup.close()
      Clipboard.shared.copy(item.item, removeFormatting: Defaults[.removeFormattingByDefault])
      if Defaults[.pasteByDefault] {
        Clipboard.shared.paste()
      }
      return true
    }

    switch HistoryItemAction(modifierFlags) {
    case .copy:
      cancelSequentialPaste()
      AppState.shared.popup.close()
      Clipboard.shared.copy(item.item)
    case .paste:
      cancelSequentialPaste()
      AppState.shared.popup.close()
      Clipboard.shared.copy(item.item)
      Clipboard.shared.paste()
    case .pasteWithoutFormatting:
      cancelSequentialPaste()
      AppState.shared.popup.close()
      Clipboard.shared.copy(item.item, removeFormatting: true)
      Clipboard.shared.paste()
    case .unknown:
      return false
    }
    return true
  }

  @MainActor
  func select(_ item: HistoryItemDecorator?, flags modifierFlags: NSEvent.ModifierFlags) {
    guard let item, performSelectionAction(for: item, flags: modifierFlags) else { return }
    Task {
      searchQuery = ""
    }
  }

  @MainActor
  func startPasteStack(selection: inout Selection<HistoryItemDecorator>, flags modifierFlags: NSEvent.ModifierFlags) {
    guard AppState.shared.multiSelectionEnabled, let item = selection.first else { return }
    PasteStack.initializeIfNeeded()

    let stack = PasteStack(items: selection.items, modifierFlags: modifierFlags)
    pasteStack = stack
    logger.info("Initialising PasteStack with \(stack.items.count) items")

    guard performSelectionAction(for: item, flags: modifierFlags) else { return }
    Task {
      searchQuery = ""
    }
  }

  @MainActor
  func handlePasteStack() {
    guard let stack = pasteStack else {
      return
    }

    guard let pasted = stack.items.first else {
      pasteStack = nil
      logger.info("PasteStack is empty")
      return
    }

    logger.info("PasteStack pasted \(pasted.item.title)")

    stack.items.removeFirst()

    guard let item = stack.items.first else {
      pasteStack = nil
      logger.info("PasteStack is empty")
      return
    }

    logger.info("Copying \(item.item.title) from PasteStack. \(stack.items.count) items remaining in stack.")

    Task {
      // Wait briefly so the target app finishes reading the just-pasted item before loading the next.
      try? await Task.sleep(for: .milliseconds(120))
      guard pasteStack === stack, stack.items.first === item else { return }
      if stack.modifierFlags.isEmpty {
        Clipboard.shared.copy(item.item, removeFormatting: Defaults[.removeFormattingByDefault])
      } else {
        switch HistoryItemAction(stack.modifierFlags) {
        case .copy:
          Clipboard.shared.copy(item.item)
        case .paste:
          Clipboard.shared.copy(item.item)
        case .pasteWithoutFormatting:
          Clipboard.shared.copy(item.item, removeFormatting: true)
        case .unknown:
          return
        }
      }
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
    if let lead = AppState.shared.navigator.leadHistoryItem,
       !items.contains(where: { $0.id == lead.id }) {
      AppState.shared.navigator.select(item: firstUnpinnedItem ?? firstPinnedItem)
    }
  }

  @MainActor
  private func findSimilarItem(_ item: HistoryItem) -> HistoryItem? {
    if let duplicate = firstStoredItem(where: { $0.item != item && $0.item.supersedes(item) }) {
      return duplicate.item
    }

    return isModified(item)
  }

  private func isModified(_ item: HistoryItem) -> HistoryItem? {
    item.modified.flatMap { sessionLog[$0] }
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
