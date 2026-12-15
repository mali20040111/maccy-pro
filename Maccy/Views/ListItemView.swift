import Defaults
import SwiftUI

enum SelectionAppearance {
  case none
  case topConnection
  case bottomConnection
  case topBottomConnection

  func rect(cornerRadius: CGFloat) -> some Shape {
    var cornerRadii = RectangleCornerRadii()
    switch self {
    case .none:
      cornerRadii.topLeading = cornerRadius
      cornerRadii.topTrailing = cornerRadius
      cornerRadii.bottomLeading = cornerRadius
      cornerRadii.bottomTrailing = cornerRadius
    case .topConnection:
      cornerRadii.bottomLeading = cornerRadius
      cornerRadii.bottomTrailing = cornerRadius
    case .bottomConnection:
      cornerRadii.topLeading = cornerRadius
      cornerRadii.topTrailing = cornerRadius
    case .topBottomConnection:
      break
    }
    return .rect(cornerRadii: cornerRadii)
  }
}

struct ListItemView<Title: View, ID: Hashable>: View {
  var id: ID
  var selectionId: UUID
  var appIcon: ApplicationImage?
  var image: NSImage?
  var accessoryImage: NSImage?
  var attributedTitle: AttributedString?
  var shortcuts: [KeyShortcut]
  var isSelected: Bool
  var selectionIndex: Int?
  var help: LocalizedStringKey?
  var selectionAppearance: SelectionAppearance = .none
  var isImage: Bool = false
  var isPinned: Bool = false
  var typeSymbol: String?
  var onDelete: (() -> Void)?
  // Complete description used when the row's visual content is hidden from accessibility.
  var accessibilityLabel: String = ""
  @ViewBuilder var title: () -> Title

  @Default(.showApplicationIcons) private var showIcons
  @Environment(ModifierFlags.self) private var modifierFlags
  @State private var isHoveringRow = false
  @State private var isHoveringDelete = false

  // Use the same selection number for the visible badge and accessibility value.
  private var displaySelectionIndex: String? {
    selectionIndex.map { "\($0 + 1)" }
  }

  var body: some View {
    HStack(spacing: 9) {
      // Leading visual badge: crisp rounded thumbnail for images, swatch for color, or app/type icon
      if isImage {
        Group {
          if let image {
            Image(nsImage: image)
              .resizable()
              .aspectRatio(contentMode: .fill)
          } else {
            ZStack {
              Color.primary.opacity(0.08)
              Image(systemName: "photo")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            }
          }
        }
        .frame(width: 24, height: 24)
        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        .overlay(
          RoundedRectangle(cornerRadius: 5, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.5)
        )
        .accessibilityIdentifier("copy-history-item")
        .accessibilityHidden(true)
      } else if let accessoryImage {
        Image(nsImage: accessoryImage)
          .resizable()
          .frame(width: 18, height: 18)
          .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
          .overlay(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
              .strokeBorder(Color.primary.opacity(0.18), lineWidth: 0.5)
          )
          .accessibilityIdentifier("copy-history-item")
          .accessibilityHidden(true)
      } else if showIcons, let appIcon {
        AppImageView(appImage: appIcon, size: NSSize(width: 18, height: 18))
      } else if let typeSymbol {
        Image(systemName: typeSymbol)
          .font(.system(size: 13))
          .foregroundStyle(.secondary)
          .frame(width: 18, height: 18)
      }

      ListItemTitleView(attributedTitle: attributedTitle, title: title)
        .font(.system(size: 13, weight: isSelected ? .medium : .regular))
        .accessibilityHidden(true)

      Spacer(minLength: 4)

      HStack(spacing: 6) {
        if let onDelete {
          Color.clear
            .frame(width: 20, height: 20)
            .overlay {
              if isHoveringRow || isSelected {
                Button {
                  onDelete()
                } label: {
                  Image(systemName: "trash")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(isHoveringDelete ? Color.red : Color.secondary.opacity(0.75))
                    .frame(width: 20, height: 20)
                    .background(
                      RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(isHoveringDelete ? Color.red.opacity(0.14) : Color.clear)
                    )
                }
                .buttonStyle(.plain)
                .excludeFromWindowMovableByBackground()
                .onHover { hovering in
                  isHoveringDelete = hovering
                }
                .onDisappear {
                  isHoveringDelete = false
                }
                .help("Delete item (⌃X)")
              }
            }
        }

        if isPinned {
          Image(systemName: "pin.fill")
            .font(.system(size: 9))
            .foregroundStyle(.secondary.opacity(0.75))
        }

        if let displaySelectionIndex {
          Text(displaySelectionIndex)
            .font(.system(size: 10, weight: .bold, design: .rounded))
            .frame(minWidth: 18, minHeight: 18)
            .background(Color.accentColor, in: Circle())
            .foregroundStyle(Color.white)
            .accessibilityHidden(true)
        }

        if !shortcuts.isEmpty {
          ZStack(alignment: .trailing) {
            ForEach(shortcuts) { shortcut in
              let visible = shortcut.isVisible(shortcuts, modifierFlags.flags)
              KeyboardShortcutView(shortcut: shortcut)
                .font(.system(size: 11, weight: .regular))
                .foregroundStyle(.secondary)
                .opacity(visible ? 0.7 : 0)
                .accessibilityHidden(true)
                .frame(width: visible ? nil : 0)
            }
          }
        }
      }
    }
    .padding(.horizontal, 10)
    .frame(height: 36)
    .id(id)
    .frame(maxWidth: .infinity, alignment: .leading)
    .foregroundStyle(.primary)
    // Subtle frosted pill selection highlight
    .background(
      isSelected
        ? Color.primary.opacity(0.11)
        : (isHoveringRow ? Color.primary.opacity(0.05) : Color.white.opacity(0.001)),
      in: selectionAppearance.rect(cornerRadius: 8)
    )
    .onHover { hovering in
      isHoveringRow = hovering
    }
    .onDisappear {
      isHoveringRow = false
      isHoveringDelete = false
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(accessibilityLabel))
    .accessibilityAddTraits(isSelected ? .isSelected : [])
    .accessibilityValue(Text(displaySelectionIndex ?? ""))
    .help(help ?? "")
  }
}
