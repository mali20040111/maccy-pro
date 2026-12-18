import Foundation

extension History {
  func itemForIntent(number: Int) throws -> HistoryItemDecorator {
    let visibleItems = items
    guard number > 0, number <= visibleItems.count else { throw AppIntentError.notFound }
    return visibleItems[number - 1]
  }
}

enum AppIntentError: Swift.Error, CustomLocalizedStringResourceConvertible {
  case notFound
  case clearHistoryFailed

  var localizedStringResource: LocalizedStringResource {
    switch self {
    case .notFound: return "Clipboard item not found"
    case .clearHistoryFailed: return "Could not clear clipboard history"
    }
  }
}
