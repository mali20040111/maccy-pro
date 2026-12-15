import AppKit
import KeyboardShortcuts
import SwiftUI

struct PreviewItemView: View {
  private static let largeTextThreshold = 10_000

  var item: HistoryItemDecorator

  @Environment(AppState.self) private var appState
  @State private var failedImageItemID: UUID?

  private func openImageInPreview(_ image: NSImage) {
    guard let data = item.item.imageData ?? image.tiffRepresentation else { return }
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("MaccyPreview-\(item.id.uuidString).\(item.item.imageFileExtension)")
    do {
      try data.write(to: url, options: .atomic)
    } catch {
      NSApp.presentError(error)
      return
    }
    NSWorkspace.shared.open(url)
  }

  @ViewBuilder
  private func imagePreviewContent(_ image: NSImage) -> some View {
    Image(nsImage: image)
      .resizable()
      .aspectRatio(contentMode: .fit)
      .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
      .shadow(color: Color.black.opacity(0.12), radius: 6, x: 0, y: 2)
      .padding(8)
      .onTapGesture(count: 2) {
        openImageInPreview(image)
      }
  }

  @ViewBuilder
  private func previewCanvas() -> some View {
    if item.hasImage {
      ZStack(alignment: .topTrailing) {
        ZStack {
          RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(Color.primary.opacity(0.03))

          if let image = item.previewImage {
            imagePreviewContent(image)
          } else if failedImageItemID == item.id {
            Image(systemName: "photo.badge.exclamationmark")
              .font(.system(size: 28))
              .symbolRenderingMode(.multicolor)
          } else {
            Group {
              if let thumbnail = item.thumbnailImage {
                Image(nsImage: thumbnail)
                  .resizable()
                  .aspectRatio(contentMode: .fit)
                  .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                  .padding(8)
              } else {
                ProgressView()
                  .controlSize(.small)
              }
            }
            .task(id: item.id) {
              let loaded = await item.asyncGetPreviewImage()
              guard !Task.isCancelled else { return }
              if loaded == nil {
                failedImageItemID = item.id
              }
            }
          }
        }
        .overlay(
          RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.75)
        )

        if let image = item.previewImage {
          Button {
            openImageInPreview(image)
          } label: {
            Image(systemName: "arrow.up.left.and.arrow.down.right")
              .font(.system(size: 10, weight: .semibold))
              .foregroundStyle(.secondary)
              .padding(6)
              .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
              .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                  .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)
              )
          }
          .buttonStyle(.plain)
          .excludeFromWindowMovableByBackground()
          .padding(8)
          .help("Open in Preview (or double-click image)")
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    } else if let swatch = item.colorSwatchImage {
      VStack(spacing: 14) {
        Spacer(minLength: 0)
        Image(nsImage: swatch)
          .resizable()
          .frame(width: 150, height: 150)
          .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
          .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
              .strokeBorder(Color.primary.opacity(0.15), lineWidth: 1)
          )
          .shadow(color: Color.black.opacity(0.15), radius: 10, x: 0, y: 4)
        Text(item.title.trimmingCharacters(in: .whitespacesAndNewlines))
          .font(.system(size: 16, weight: .semibold, design: .monospaced))
          .textSelection(.enabled)
        Spacer(minLength: 0)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    } else if item.hasFileURLs {
      ScrollView {
        VStack(alignment: .leading, spacing: 10) {
          ForEach(item.fileURLs, id: \.self) { url in
            HStack(spacing: 10) {
              Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                .resizable()
                .frame(width: 32, height: 32)
              VStack(alignment: .leading, spacing: 2) {
                Text(url.lastPathComponent)
                  .font(.system(size: 13, weight: .semibold))
                  .lineLimit(1)
                Text(url.path)
                  .font(.system(size: 11))
                  .foregroundStyle(.secondary)
                  .lineLimit(2)
                  .truncationMode(.middle)
              }
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
          }
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    } else if item.previewText.byteCount >= Self.largeTextThreshold {
      LargeTextView(text: item.previewText.string)
        .id("textpreview-\(item.id)")
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    } else {
      ScrollView {
        Text(item.previewText.string)
          .font(.system(size: 13))
          .lineSpacing(3)
          .textSelection(.enabled)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(4)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      // Compact top strip with safe right inset so toolbar icons never clip
      HStack(spacing: 8) {
        if item.isLink,
           let url = URL(string: item.previewText.string.trimmingCharacters(in: .whitespacesAndNewlines)) {
          Button {
            NSWorkspace.shared.open(url)
            appState.popup.close()
          } label: {
            Label("Open Link", systemImage: "arrow.up.right.square")
              .font(.system(size: 11, weight: .medium))
              .foregroundStyle(.secondary)
          }
          .buttonStyle(.plain)
          .excludeFromWindowMovableByBackground()
        } else {
          Text(item.contentTypeLabel)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
        }
        Spacer()
        ToolbarView()
      }
      .padding(.horizontal, 14)
      .padding(.top, 8)
      .padding(.bottom, 4)

      // Maximized preview canvas (~85% of right pane height)
      previewCanvas()
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
        .layoutPriority(1)

      Divider()
        .overlay(Color.primary.opacity(0.08))

      // Ultra-compact 2-line metadata strip (replaces tall 6-row table)
      VStack(alignment: .leading, spacing: 4) {
        HStack(spacing: 6) {
          if let application = item.application {
            HStack(spacing: 4) {
              AppImageView(
                appImage: item.applicationImage,
                size: NSSize(width: 13, height: 13)
              )
              Text(application)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.primary)
            }
            Text("·").foregroundStyle(.tertiary)
          }

          if item.hasImage, let pixelSize = item.item.imagePixelSize {
            Text("\(Int(pixelSize.width)) × \(Int(pixelSize.height))")
              .font(.system(size: 11.5))
              .foregroundStyle(.secondary)
            if let size = item.imageSize {
              Text("·").foregroundStyle(.tertiary)
              Text(size)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
            }
          } else if !item.hasFileURLs {
            Text("\(item.characterCount) chars · \(item.wordCount) words")
              .font(.system(size: 11.5))
              .foregroundStyle(.secondary)
          } else {
            Text("\(item.fileURLs.count) file(s)")
              .font(.system(size: 11.5))
              .foregroundStyle(.secondary)
          }

          Spacer(minLength: 4)
        }
        .lineLimit(1)

        HStack(spacing: 6) {
          HStack(spacing: 4) {
            Text("First copied")
            Text(item.item.firstCopiedAt, style: .date)
            Text(item.item.firstCopiedAt, style: .time)
          }
          Text("·").foregroundStyle(.tertiary)
          Text("\(item.item.numberOfCopies)×")
          Spacer(minLength: 4)
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .lineLimit(1)
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 8)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}
