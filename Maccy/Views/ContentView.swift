import Defaults
import SwiftData
import SwiftUI

struct ContentView: View {
  @Default(.openPreviewAutomatically) private var openPreviewAutomatically
  @Default(.showFooter) private var showFooter
  @State private var appState = AppState.shared
  @State private var modifierFlags = ModifierFlags()
  @State private var scenePhase: ScenePhase = .background
  @State private var previewPaneWidth: CGFloat = Defaults[.previewWidth]
  @State private var dragStartPreviewWidth: CGFloat?
  @State private var isHoveringDivider = false

  @FocusState private var searchFocused: Bool

  private func updateDividerCursor(hovering: Bool) {
    guard hovering != isHoveringDivider else { return }
    isHoveringDivider = hovering
    if hovering {
      if #available(macOS 15.0, *) {
        NSCursor.columnResize.push()
      } else {
        NSCursor.resizeLeftRight.push()
      }
    } else {
      NSCursor.pop()
    }
  }

  var body: some View {
    ZStack {
      if #available(macOS 26.0, *) {
        GlassEffectView()
      } else {
        VisualEffectView(material: .hudWindow, blendingMode: .behindWindow)
      }

      KeyHandlingView(searchQuery: $appState.history.searchQuery, searchFocused: $searchFocused) {
        VStack(spacing: 0) {
          HeaderView(searchFocused: $searchFocused)

          Divider()
            .overlay(Color.primary.opacity(0.08))

          GeometryReader { geometry in
            let totalWidth = max(geometry.size.width, 640)
            let clampedPreview = min(max(previewPaneWidth, 320), totalWidth - 260)
            let listWidth = appState.isPreviewVisible ? (totalWidth - clampedPreview - 1) : totalWidth

            HStack(spacing: 0) {
              HistoryListView(
                searchQuery: $appState.history.searchQuery,
                searchFocused: $searchFocused
              )
              .frame(width: listWidth)
              .frame(maxHeight: .infinity)
              .onAppear {
                searchFocused = true
              }
              .onMouseMove {
                appState.navigator.isKeyboardNavigating = false
              }

              if appState.isPreviewVisible {
                ZStack {
                  Color.primary.opacity(0.08)
                    .frame(width: 1)
                  Color.white.opacity(0.001)
                    .frame(width: 7)
                }
                .frame(width: 1)
                .contentShape(Rectangle().inset(by: -3))
                .excludeFromWindowMovableByBackground()
                .onHover { updateDividerCursor(hovering: $0) }
                .onDisappear { updateDividerCursor(hovering: false) }
                .gesture(
                  DragGesture()
                    .onChanged { value in
                      let base = dragStartPreviewWidth ?? clampedPreview
                      if dragStartPreviewWidth == nil {
                        dragStartPreviewWidth = clampedPreview
                      }
                      previewPaneWidth = min(max(base - value.translation.width, 320), totalWidth - 260)
                    }
                    .onEnded { _ in
                      dragStartPreviewWidth = nil
                      Defaults[.previewWidth] = previewPaneWidth
                    }
                )

                SlideoutContentView()
                  .frame(width: clampedPreview)
                  .frame(maxHeight: .infinity)
              }
            }
          }
          .frame(maxWidth: .infinity, maxHeight: .infinity)

          if showFooter || appState.pendingClearConfirmation != nil {
            Divider()
              .overlay(Color.primary.opacity(0.08))
            FooterView(footer: appState.footer)
          }
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .task {
        try? await appState.history.load()
      }
    }
    .overlay(
      RoundedRectangle(cornerRadius: 14, style: .continuous)
        .strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)
        .allowsHitTesting(false)
    )
    .environment(appState)
    .environment(modifierFlags)
    .environment(\.scenePhase, scenePhase)
    .onChange(of: openPreviewAutomatically) { _, enabled in
      appState.isPreviewVisible = enabled
    }
    .onChange(of: appState.isEditingItem) { _, isEditingItem in
      searchFocused = !isEditingItem
    }
    .sheet(item: $appState.editingItem, onDismiss: {
      appState.finishEditing()
    }) { item in
      ItemEditorView(for: item)
    }
    .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) {
      guard !appState.isEditingItem else { return }

      if let window = $0.object as? NSWindow,
         let bundleIdentifier = Bundle.main.bundleIdentifier,
         window.identifier == NSUserInterfaceItemIdentifier(bundleIdentifier) {
        scenePhase = .active
      }
    }
    .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) {
      guard !appState.isEditingItem else { return }

      if let window = $0.object as? NSWindow,
         let bundleIdentifier = Bundle.main.bundleIdentifier,
         window.identifier == NSUserInterfaceItemIdentifier(bundleIdentifier) {
        scenePhase = .background
      }
    }
  }
}

#Preview {
  ContentView()
    .environment(\.locale, .init(identifier: "en"))
    .modelContainer(Storage.shared.container)
}
