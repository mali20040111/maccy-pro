import Defaults
import SwiftUI

// An NSPanel subclass that implements floating panel traits.
// https://stackoverflow.com/questions/46023769/how-to-show-a-window-without-stealing-focus-on-macos
class FloatingPanel<Content: View>: NSPanel, NSWindowDelegate {
  var isPresented: Bool = false
  var statusBarButton: NSStatusBarButton?
  private(set) var presentationID: UUID?
  private(set) var pasteDestination: PasteDestination?
  let onClose: () -> Void

  static var minPanelWidth: CGFloat { 680 }
  static var minPanelHeight: CGFloat { 420 }

  override var isMovable: Bool {
    get { true }
    set {}
  }

  init(
    contentRect: NSRect,
    identifier: String = "",
    statusBarButton: NSStatusBarButton? = nil,
    onClose: @escaping () -> Void,
    view: () -> Content
  ) {
    self.onClose = onClose

    super.init(
        contentRect: contentRect,
        styleMask: [.nonactivatingPanel, .resizable, .closable, .fullSizeContentView],
        backing: .buffered,
        defer: false
    )

    self.statusBarButton = statusBarButton
    self.identifier = NSUserInterfaceItemIdentifier(identifier)

    Defaults[.windowSize] = contentRect.size
    delegate = self

    animationBehavior = .none
    isFloatingPanel = true
    // TODO: Automatically detect Chrome autofill that uses window layer 999 and set to screenSaver (1000). See #1403.
    level = .statusBar
    collectionBehavior = [.auxiliary, .stationary, .moveToActiveSpace, .fullScreenAuxiliary]
    titleVisibility = .hidden
    titlebarAppearsTransparent = true
    isMovableByWindowBackground = true
    hidesOnDeactivate = false
    backgroundColor = .clear
    titlebarSeparatorStyle = .none

    // Hide all traffic light buttons
    standardWindowButton(.closeButton)?.isHidden = true
    standardWindowButton(.miniaturizeButton)?.isHidden = true
    standardWindowButton(.zoomButton)?.isHidden = true

    contentView = NSHostingView(
      rootView: FloatingPanelRootView(
        content: view(),
        onWindowDragEnded: { [weak self] in
          self?.saveWindowPosition()
        }
      )
    )
    applyRoundedCorners()
  }

  private func applyRoundedCorners() {
    let radius: CGFloat = 14

    for view in [contentView, contentView?.superview].compactMap({ $0 }) {
      view.wantsLayer = true
      view.layer?.cornerRadius = radius
      view.layer?.cornerCurve = .continuous
      view.layer?.masksToBounds = true
    }
  }

  func toggle(at popupPosition: PopupPosition = Defaults[.popupPosition]) {
    if isPresented {
      close()
    } else {
      open(at: popupPosition)
    }
  }

  func open(at popupPosition: PopupPosition = Defaults[.popupPosition]) {
    presentationID = UUID()
    #if DEBUG
    if AppDelegate.isTesting && History.isRunningUnitTests {
      alphaValue = 0
      ignoresMouseEvents = true
      orderBack(nil)
      isPresented = true
      return
    }
    #endif
    pasteDestination = PasteDestination.capture()

    let savedSize = Defaults[.windowSize]
    let visibleFrame = NSScreen.forPopup?.visibleFrame ?? NSScreen.main?.visibleFrame
    let maxWidth = (visibleFrame?.width ?? 1440) - 40
    let maxHeight = (visibleFrame?.height ?? 900) - 40
    let finalWidth = min(max(savedSize.width, Self.minPanelWidth), maxWidth)
    let finalHeight = min(max(savedSize.height, Self.minPanelHeight), maxHeight)

    setContentSize(NSSize(width: finalWidth, height: finalHeight))
    setFrameOrigin(popupPosition.origin(size: frame.size, statusBarButton: statusBarButton))
    orderFrontRegardless()
    makeKey()
    isPresented = true

    if popupPosition == .statusItem {
      DispatchQueue.main.async {
        self.statusBarButton?.isHighlighted = true
      }
    }
  }

  func saveWindowPosition() {
    if let screenFrame = screen?.visibleFrame {
      let anchorX = frame.minX + frame.width / 2 - screenFrame.minX
      let anchorY = frame.maxY - screenFrame.minY
      Defaults[.windowPosition] = NSPoint(x: anchorX / screenFrame.width, y: anchorY / screenFrame.height)
    }
  }

  func saveWindowFrame(frame: NSRect) {
    Defaults[.windowSize] = frame.size
    saveWindowPosition()
  }

  func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
    let finalFrameSize = NSSize(
      width: max(frameSize.width, Self.minPanelWidth),
      height: max(frameSize.height, Self.minPanelHeight)
    )
    saveWindowFrame(frame: NSRect(origin: frame.origin, size: finalFrameSize))
    return finalFrameSize
  }

  // Close automatically when out of focus, e.g. outside click.
  override func resignKey() {
    super.resignKey()
    // Don't hide while a modal interaction from this panel is active.
    if NSApp.alertWindow == nil && !AppState.shared.suppressPopupAutoClose {
      close()
    }
  }

  override func close() {
    super.close()
    let appState = AppState.shared
    appState.finishEditing()
    appState.isContextMenuOpen = false
    appState.pendingClearConfirmation = nil
    appState.failedClearHistory = nil
    appState.navigator.isDragAndDropInProgress = false
    appState.navigator.isManualMultiSelect = false
    appState.navigator.hoverSelectionWhileKeyboardNavigating = nil
    appState.history.releasePreviewCaches()
    isPresented = false
    presentationID = nil
    pasteDestination = nil
    statusBarButton?.isHighlighted = false
    onClose()
  }

  // Allow text inputs inside the panel can receive focus
  override var canBecomeKey: Bool {
    return true
  }
}

private struct FloatingPanelRootView<Content: View>: View {
  @State private var appState = AppState.shared

  let content: Content
  let onWindowDragEnded: () -> Void

  var body: some View {
    content
      // The safe area is ignored because the title bar still interferes with the geometry
      .ignoresSafeArea()
      .gesture(
        DragGesture()
          .onEnded { _ in
            onWindowDragEnded()
          }
      )
  }
}
