import Foundation

/// Original-image copies handed off to Preview / external viewers live in a private
/// directory (`0700`) with `0600` files, isolated from other temporary files so they
/// can be safely pruned on expiry, failed handoff, or explicit history clear.
actor ExternalPreviewFiles {
  static let shared = ExternalPreviewFiles(
    directory: URL.temporaryDirectory.appendingPathComponent("org.p0deje.Maccy.ExternalImagePreviews-v1", isDirectory: true)
  )
  nonisolated static let retention: TimeInterval = 7 * 24 * 60 * 60
  private static let allowedExtensions = Set(["png", "jpg", "jpeg", "heic", "tiff", "tif"])

  private let directory: URL
  private var pendingHandoffs = Set<String>()
  private var lastSweep: Date?

  init(directory: URL) {
    self.directory = directory
  }

  func write(_ data: Data, fileExtension: String) throws -> URL {
    guard Self.allowedExtensions.contains(fileExtension) else {
      throw CocoaError(.fileWriteInvalidFileName)
    }

    let manager = FileManager.default
    if !manager.fileExists(atPath: directory.path) {
      try manager.createDirectory(
        at: directory,
        withIntermediateDirectories: false,
        attributes: [.posixPermissions: 0o700]
      )
    }
    guard isPrivateDirectory() else { throw CocoaError(.fileWriteNoPermission) }

    // Never overwrite a document that's already open in a viewer or being edited.
    let url = directory.appendingPathComponent(UUID().uuidString).appendingPathExtension(fileExtension)
    try data.write(to: url, options: .atomic)
    try? manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    // Directory enumeration may canonicalize /var as /private/var.
    pendingHandoffs.insert(url.lastPathComponent)
    return url
  }

  func finishHandoff(_ url: URL, opened: Bool) {
    let name = url.lastPathComponent
    guard pendingHandoffs.remove(name) != nil, !opened, isPrivateDirectory() else { return }
    try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
  }

  /// Removes all managed external preview copies (for example when the user explicitly clears history).
  func removeAll() {
    guard isPrivateDirectory() else { return }
    let manager = FileManager.default
    let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey]
    guard let entries = try? manager.contentsOfDirectory(
      at: directory,
      includingPropertiesForKeys: Array(keys),
      options: [.skipsHiddenFiles]
    ) else { return }

    for entry in entries {
      guard !pendingHandoffs.contains(entry.lastPathComponent),
            Self.allowedExtensions.contains(entry.pathExtension),
            UUID(uuidString: entry.deletingPathExtension().lastPathComponent) != nil,
            let values = try? entry.resourceValues(forKeys: keys),
            values.isRegularFile == true,
            values.isSymbolicLink != true else { continue }
      try? manager.removeItem(at: entry)
    }
  }

  func removeExpired(
    now: Date = .now,
    minimumSweepInterval: TimeInterval = 0,
    canRemove: @MainActor @Sendable (URL) -> Bool
  ) async {
    guard lastSweep.map({ now.timeIntervalSince($0) >= minimumSweepInterval }) ?? true,
          isPrivateDirectory() else { return }
    lastSweep = now
    let keys: Set<URLResourceKey> = [
      .isRegularFileKey, .isSymbolicLinkKey, .creationDateKey, .contentModificationDateKey
    ]
    let manager = FileManager.default
    guard let entries = try? manager.contentsOfDirectory(
      at: directory,
      includingPropertiesForKeys: Array(keys),
      options: [.skipsHiddenFiles]
    ) else { return }

    for entry in entries {
      guard !pendingHandoffs.contains(entry.lastPathComponent),
            Self.allowedExtensions.contains(entry.pathExtension),
            UUID(uuidString: entry.deletingPathExtension().lastPathComponent) != nil,
            let values = try? entry.resourceValues(forKeys: keys),
            values.isRegularFile == true,
            values.isSymbolicLink != true,
            let modified = values.contentModificationDate,
            now.timeIntervalSince(max(values.creationDate ?? modified, modified)) >= Self.retention,
            await canRemove(entry),
            !pendingHandoffs.contains(entry.lastPathComponent),
            isPrivateDirectory() else { continue }
      try? manager.removeItem(at: entry)
    }
  }

  private func isPrivateDirectory() -> Bool {
    guard let attributes = try? FileManager.default.attributesOfItem(atPath: directory.path),
          attributes[.type] as? FileAttributeType == .typeDirectory,
          let permissions = attributes[.posixPermissions] as? NSNumber else { return false }
    return permissions.intValue & 0o077 == 0
  }
}
