import Foundation

/// Original-image copies handed off to Preview / external viewers live in a private
/// directory (`0700`) with `0600` files, isolated from other temporary files so they
/// can be safely pruned on expiry, failed handoff, or explicit history clear.
actor ExternalPreviewFiles {
  static let shared: ExternalPreviewFiles = {
    var name = "org.p0deje.Maccy.ExternalImagePreviews-v1"
    #if DEBUG
    if CommandLine.arguments.contains("enable-testing") || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
      name += "-test-\(UUID().uuidString)"
    }
    #endif
    return ExternalPreviewFiles(directory: URL.temporaryDirectory.appendingPathComponent(name, isDirectory: true))
  }()
  nonisolated static let retention: TimeInterval = 7 * 24 * 60 * 60
  private static let allowedExtensions = Set(["png", "jpg", "jpeg", "heic", "tiff", "tif"])

  private let directory: URL
  private var pendingHandoffs = Set<String>()
  private var removeAfterHandoff = Set<String>()
  private var isTerminating = false
  private var lastSweep: Date?

  init(directory: URL) {
    self.directory = directory
  }

  func write(_ data: Data, fileExtension: String) throws -> URL {
    guard !isTerminating else { throw CancellationError() }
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
    let wasCleared = removeAfterHandoff.remove(name) != nil
    guard pendingHandoffs.remove(name) != nil, wasCleared || !opened, isPrivateDirectory() else { return }
    // Do not recursively remove a directory or touch a replaced symlink at the same path.
    let file = directory.appendingPathComponent(name)
    let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey]
    guard let values = try? file.resourceValues(forKeys: keys),
          values.isRegularFile == true, values.isSymbolicLink != true else { return }
    try? FileManager.default.removeItem(at: file)
  }

  /// Removes all managed external preview copies (for example when the user explicitly clears history).
  func removeAll(terminating: Bool = false) {
    if terminating {
      // At process exit a pending workspace callback may never return.
      isTerminating = true
      pendingHandoffs.removeAll()
      removeAfterHandoff.removeAll()
    } else {
      removeAfterHandoff.formUnion(pendingHandoffs)
    }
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

/// Serializes user gestures (open, clear, quit) on the UI actor, while keeping file I/O off it.
/// A pre-clear request may not reopen an old file; a post-clear request waits for that purge.
@MainActor
final class ExternalPreviewRequests {
  static let shared = ExternalPreviewRequests(files: .shared)
  private let files: ExternalPreviewFiles
  private var revision: UInt = 0
  private var purge: Task<Void, Never>?
  private var terminating = false

  init(files: ExternalPreviewFiles) {
    self.files = files
  }

  func open(_ data: Data, fileExtension: String, viewer: @escaping @MainActor (URL) -> Bool) -> Task<Bool?, Error> {
    let expected = revision
    let barrier = purge
    return Task {
      await barrier?.value
      guard expected == revision, !terminating else { return nil }
      let url = try await files.write(data, fileExtension: fileExtension)
      guard expected == revision, !terminating else {
        await files.finishHandoff(url, opened: false)
        return nil
      }
      let opened = viewer(url)
      await files.finishHandoff(url, opened: opened)
      return opened
    }
  }

  @discardableResult
  func clear(terminating: Bool = false) -> Task<Void, Never> {
    revision &+= 1
    self.terminating = self.terminating || terminating
    let barrier = purge
    let next = Task {
      await barrier?.value
      await files.removeAll(terminating: terminating)
    }
    purge = next
    return next
  }
}
