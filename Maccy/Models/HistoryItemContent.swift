import Foundation
import SwiftData

@Model
class HistoryItemContent {
  var type: String = ""
  var value: Data?
  // File URLs share one pasteboard type, and SwiftData relationships are unordered.
  var pasteboardIndex: Int?

  @Relationship
  var item: HistoryItem?

  init(type: String, value: Data? = nil, pasteboardIndex: Int? = nil) {
    self.type = type
    self.value = value
    self.pasteboardIndex = pasteboardIndex
  }
}
