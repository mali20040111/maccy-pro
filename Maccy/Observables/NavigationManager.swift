import Foundation
import SwiftUI

@Observable
class NavigationManager { // swiftlint:disable:this type_body_length
  private var history: History
  private var footer: Footer

  init(history: History, footer: Footer) {
    self.history = history
    self.footer = footer
  }

  var selection: Selection<HistoryItemDecorator> = Selection() {
    willSet {
      selection.forEach { _, item in item.selectionIndex = -1 }
      newValue.forEach { index, item in item.selectionIndex = index }
    }
  }

  var scrollTarget: UUID?
  var leadSelection: UUID? {
    if let item = leadHistoryItem {
      return item.id
    }
    if let footerItem = footer.selectedItem {
      return footerItem.id
    }
    return history.pasteStack?.id
  }
  private(set) var leadHistoryItem: HistoryItemDecorator? {
    didSet {
      guard oldValue?.id != leadHistoryItem?.id else { return }

      // Announce the visual selection change, keeping repeated navigation updates concise.
      if let item = leadHistoryItem {
        announceForAccessibility {
          var parts = [item.hasImage ?
                       NSLocalizedString("history_item_image_accessibility_generic", comment: "") :
                       item.title]
          if let application = item.application {
            parts.append(application)
          }
          if item.isPinned {
            parts.append(NSLocalizedString("history_item_pinned_accessibility_value", comment: ""))
          }
          return parts.joined(separator: ", ")
        }
      }
    }
  }

  var pasteStackSelected: Bool {
    return leadSelection != nil && leadSelection == history.pasteStack?.id
  }

  var isManualMultiSelect: Bool = false
  var isMultiSelectInProgress: Bool {
    return isManualMultiSelect || selection.count > 1
  }
  var isDragAndDropInProgress: Bool = false {
    didSet {
      updateSelectionState()
    }
  }

  var hoverSelectionWhileKeyboardNavigating: UUID?
  var isKeyboardNavigating: Bool = true {
    didSet {
      guard isKeyboardNavigating != oldValue else { return }
      updateSelectionState()
    }
  }
  
  private func updateSelectionState() {
    if !isKeyboardNavigating && !isMultiSelectInProgress && !isDragAndDropInProgress,
       let hoverSelection = hoverSelectionWhileKeyboardNavigating {
      hoverSelectionWhileKeyboardNavigating = nil
      selectWithoutScrolling(id: hoverSelection)
    }
  }

  var isFirstItemHighlighted: Bool { history.firstVisibleItem == leadHistoryItem }

  func select(id: UUID) {
    if let item = history.items.first(where: { $0.id == id }) {
      select(item: item, footerItem: nil)
    } else if let item = footer.items.first(where: { $0.id == id }) {
      select(item: nil, footerItem: item)
    } else {
      select(item: nil, footerItem: nil)
    }
  }

  func select(item: HistoryItemDecorator? = nil, footerItem: FooterItem? = nil) {
    withTransaction(Transaction()) {
      selectWithoutScrolling(item: item, footerItem: footerItem)
      scrollTarget = item?.id
    }
  }

  /// Deduplication replaces one row/model. Keep other selected rows, their
  /// order, and footer focus rather than treating the replacement as a click.
  func replaceHistoryReference(_ old: HistoryItemDecorator, with new: HistoryItemDecorator) {
    if selection.items.contains(old) {
      selection = Selection(items: selection.items.map { $0 == old ? new : $0 })
    }
    if leadHistoryItem == old { leadHistoryItem = new }
    if scrollTarget == old.id { scrollTarget = new.id }
    if hoverSelectionWhileKeyboardNavigating == old.id { hoverSelectionWhileKeyboardNavigating = new.id }
  }

  /// Drop any selected or hovered rows that are no longer visible under the
  /// active filter/search so destructive actions never touch hidden items.
  func pruneHiddenSelection() {
    let visibleIDs = Set(history.items.map(\.id))
    if let hover = hoverSelectionWhileKeyboardNavigating, !visibleIDs.contains(hover) {
      hoverSelectionWhileKeyboardNavigating = nil
    }
    if let target = scrollTarget, !visibleIDs.contains(target) {
      scrollTarget = nil
    }

    let visibleSelection = selection.items.filter { visibleIDs.contains($0.id) }
    let selectionChanged = visibleSelection.count != selection.count
    let leadHidden = leadHistoryItem.map { !visibleIDs.contains($0.id) } ?? false
    guard selectionChanged || leadHidden else { return }

    if !visibleSelection.isEmpty {
      selection = Selection(items: visibleSelection)
      if leadHidden {
        leadHistoryItem = visibleSelection.last
        scrollTarget = leadSelection
      }
      return
    }

    isManualMultiSelect = false
    if footer.selectedItem != nil && leadHistoryItem == nil {
      selection = Selection()
    } else {
      select(item: history.firstUnpinnedItem ?? history.firstPinnedItem)
    }
  }

  func restoreSelectionAfterReload() {
    hoverSelectionWhileKeyboardNavigating = nil
    let fallback = history.firstUnpinnedItem ?? history.firstPinnedItem
    guard !selection.isEmpty else {
      if footer.selectedItem == nil { select(item: fallback) }
      return
    }

    let visible = Dictionary(
      history.items.map { ($0.item.persistentModelID, $0) },
      uniquingKeysWith: { first, _ in first }
    )
    let restored = selection.items.compactMap { visible[$0.item.persistentModelID] }
    guard !restored.isEmpty else {
      isManualMultiSelect = false
      select(item: fallback)
      return
    }

    let lead = leadHistoryItem.flatMap { visible[$0.item.persistentModelID] }
    selection = Selection(items: restored)
    if footer.selectedItem != nil && leadHistoryItem == nil {
      scrollTarget = nil
    } else {
      footer.selectedItem = nil
      leadHistoryItem = lead ?? restored.last
      scrollTarget = leadSelection
    }
  }

  func addToSelection(item: HistoryItemDecorator, shouldScroll: Bool = true) {
    var newSelectionState = selection
    var newLeadItem = leadHistoryItem

    if item.isSelected {
      if newSelectionState.count <= 1 {
        isManualMultiSelect = !isManualMultiSelect
      } else {
        newSelectionState.remove(item)
        if item == newLeadItem {
          newLeadItem = newSelectionState.items.last ?? leadHistoryItem
        }
      }
    } else {
      newSelectionState.add(item)
      newLeadItem = item
    }

    withTransaction(Transaction()) {
      selection = newSelectionState
      leadHistoryItem = newLeadItem
      if shouldScroll {
        scrollTarget = leadSelection
      }
    }
  }

  func extendSelection(
    from fromItem: HistoryItemDecorator,
    to toItem: HistoryItemDecorator,
    isRange: Bool,
    shouldScroll: Bool = true
  ) {
    var newSelectionState = selection

    if isRange {
      if let itemRange = history.visibleBetween(
        from: fromItem,
        to: toItem,
        inOrder: false
      ) {
        newSelectionState = Selection(items: itemRange)
      }
    } else {
      if toItem.isSelected {
        newSelectionState.remove(fromItem)
      } else {
        newSelectionState.add(toItem)
      }
    }

    withTransaction(Transaction()) {
      selection = newSelectionState
      leadHistoryItem = toItem
      if shouldScroll {
        scrollTarget = leadSelection
      }
    }
  }

  func selectWithoutScrolling(id: UUID) {
    if let stack = history.pasteStack,
       stack.id == id {
      selectWithoutScrolling(item: nil, footerItem: nil)
    } else if let item = history.items.first(where: { $0.id == id }) {
      if !isMultiSelectInProgress {
        selectWithoutScrolling(item: item, footerItem: nil)
      }
    } else if let item = footer.items.first(where: { $0.id == id }) {
      selectWithoutScrolling(item: nil, footerItem: item)
    } else {
      selectWithoutScrolling(item: nil, footerItem: nil)
    }
  }

  func selectWithoutScrolling(
    item: HistoryItemDecorator? = nil,
    footerItem: FooterItem? = nil
  ) {
    if let item = item {
      selectInHistory(item)
    } else if let footerItem = footerItem {
      selectInFooter(footerItem)
    } else {
      leadHistoryItem = nil
      selection = .init()
      footer.selectedItem = nil
    }
  }

  private func selectInHistory(_ item: HistoryItemDecorator) {
    leadHistoryItem = item
    selection = .init(items: [item])
    footer.selectedItem = nil
  }

  private func selectInFooter(_ item: FooterItem) {
    leadHistoryItem = nil
    if !isMultiSelectInProgress {
      selection = .init()
    }
    footer.selectedItem = item
  }

  private func selectFromKeyboardNavigation(
    item: HistoryItemDecorator? = nil,
    footerItem: FooterItem? = nil
  ) {
    isKeyboardNavigating = true
    isManualMultiSelect = false
    select(item: item, footerItem: footerItem)
  }

  private func extendHistorySelectionFromKeyboardNavigation(
    from fromItem: HistoryItemDecorator,
    to toItem: HistoryItemDecorator,
    isRange: Bool
  ) {
    isKeyboardNavigating = true
    extendSelection(from: fromItem, to: toItem, isRange: isRange)
  }

  func highlightFirst() {
    if let item = history.firstVisibleItem {
      selectFromKeyboardNavigation(item: item)
    } else {
      selectFromKeyboardNavigation(item: nil)
    }
  }

  func highlightPrevious() {
    guard let lead = leadSelection else { return }

    if let historyItem = history.firstVisibleItem(where: { $0.id == lead }) {
      if let nextItem = history.visibleItem(before: historyItem) {
        selectFromKeyboardNavigation(item: nextItem)
      } else if history.pasteStack != nil {
        selectWithoutScrolling(item: nil)
      } else {
        highlightFirst()
      }
    } else if let footerItem = footer.firstVisibleItem(where: { $0.id == lead }) {
      if let nextItem = footer.visibleItem(before: footerItem) {
        selectFromKeyboardNavigation(footerItem: nextItem)
      } else if let nextItem = history.lastVisibleItem {
        selectFromKeyboardNavigation(item: nextItem)
      }
    }
  }

  func highlightNext(allowCycle: Bool = false) {
    guard let lead = leadSelection else { return }

    if leadSelection == history.pasteStack?.id {
      highlightFirst()
      return
    }

    if let historyItem = history.firstVisibleItem(where: { $0.id == lead }) {
      if let nextItem = history.visibleItem(after: historyItem) {
        selectFromKeyboardNavigation(item: nextItem)
      } else if let nextItem = footer.firstVisibleItem {
        selectFromKeyboardNavigation(footerItem: nextItem)
      } else if allowCycle {
        highlightFirst()
      }
    } else if let footerItem = footer.firstVisibleItem(where: { $0.id == lead }) {
      if let nextItem = footer.visibleItem(after: footerItem) {
        selectFromKeyboardNavigation(footerItem: nextItem)
      } else if let nextItem = footer.firstVisibleItem {
        selectFromKeyboardNavigation(footerItem: nextItem)
      } else if allowCycle {
        // End of footer; cycle to the beginning
        highlightFirst()
      }
    }
  }

  func highlightLast() {
    guard let lead = leadSelection else { return }

    if let historyItem = history.firstVisibleItem(where: { $0.id == lead }) {
      if historyItem == history.lastVisibleItem,
         let nextItem = footer.firstVisibleItem {
        selectFromKeyboardNavigation(footerItem: nextItem)
      } else {
        selectFromKeyboardNavigation(item: history.lastVisibleItem)
      }
    } else if footer.selectedItem != nil {
      selectFromKeyboardNavigation(footerItem: footer.lastVisibleItem)
    } else {
      selectFromKeyboardNavigation(footerItem: footer.firstVisibleItem)
    }
  }

  func extendHighlightToNext() {
    if let leadSelection,
       let leadItem = history.firstVisibleItem(where: {$0.id == leadSelection}) {
      guard let nextItem = history.visibleItem(after: leadItem) else { return }
      extendHistorySelectionFromKeyboardNavigation(from: leadItem, to: nextItem, isRange: false)
    } else {
      highlightNext()
    }
  }

  func extendHighlightToPrevious() {
    if let leadSelection,
       let leadItem = history.firstVisibleItem(where: {$0.id == leadSelection}) {
      guard let nextItem = history.visibleItem(before: leadItem) else { return }
      extendHistorySelectionFromKeyboardNavigation(from: leadItem, to: nextItem, isRange: false)
    } else {
      highlightPrevious()
    }
  }

  func extendHighlightToFirst() {
    if let leadSelection,
       let leadItem = history.firstVisibleItem(where: {$0.id == leadSelection}) {
      guard let nextItem = history.firstVisibleItem else { return }
      extendHistorySelectionFromKeyboardNavigation(from: leadItem, to: nextItem, isRange: true)
    } else {
      highlightFirst()
    }
  }

  func extendHighlightToLast() {
    if let leadSelection,
       let leadItem = history.firstVisibleItem(where: {$0.id == leadSelection}) {
      guard let nextItem = history.lastVisibleItem else { return }
      extendHistorySelectionFromKeyboardNavigation(from: leadItem, to: nextItem, isRange: true)
    } else {
      highlightFirst()
    }
  }

}
