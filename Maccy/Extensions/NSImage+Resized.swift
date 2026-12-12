import AppKit.NSImage
import ImageIO
import UniformTypeIdentifiers

// Based on https://stackoverflow.com/questions/73062803/resizing-nsimage-keeping-aspect-ratio-reducing-the-image-size-while-trying-to-sc.
extension NSImage {
  /// Returns the pixel dimensions of the image.
  /// On Retina displays, this differs from `size` which returns logical points.
  nonisolated var pixelSize: NSSize {
    if let bitmapRep = representations.first(where: { $0 is NSBitmapImageRep }) as? NSBitmapImageRep {
      return NSSize(width: CGFloat(bitmapRep.pixelsWide), height: CGFloat(bitmapRep.pixelsHigh))
    }
    // Fallback to logical size if no bitmap representation is available
    return size
  }

  /// Reads pixel dimensions from image headers only (~0.02ms, zero bitmap decoding).
  nonisolated static func pixelSize(from data: Data) -> NSSize? {
    let options = [kCGImageSourceShouldCache: false] as CFDictionary
    guard let source = CGImageSourceCreateWithData(data as CFData, options),
          let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [CFString: Any],
          let width = properties[kCGImagePropertyPixelWidth] as? CGFloat,
          let height = properties[kCGImagePropertyPixelHeight] as? CGFloat,
          width > 0, height > 0 else {
      return nil
    }
    let orientation = properties[kCGImagePropertyOrientation] as? UInt32 ?? 1
    if orientation >= 5 && orientation <= 8 {
      return NSSize(width: height, height: width)
    }
    return NSSize(width: width, height: height)
  }

  /// Hardware-accelerated ImageIO downsampling directly from encoded image bytes.
  /// Returns a Sendable CGImage + point size for safe off-main-thread execution.
  nonisolated static func downsampledCGImage(
    from data: Data,
    to maxSize: NSSize,
    scale: CGFloat = 2
  ) -> (cgImage: CGImage, pointSize: NSSize)? {
    let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
    guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions),
          let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, sourceOptions) as? [CFString: Any],
          let pixelWidth = properties[kCGImagePropertyPixelWidth] as? CGFloat,
          let pixelHeight = properties[kCGImagePropertyPixelHeight] as? CGFloat,
          pixelWidth > 0, pixelHeight > 0 else {
      return nil
    }

    let orientation = properties[kCGImagePropertyOrientation] as? UInt32 ?? 1
    let orientedWidth = (orientation >= 5 && orientation <= 8) ? pixelHeight : pixelWidth
    let orientedHeight = (orientation >= 5 && orientation <= 8) ? pixelWidth : pixelHeight

    let dpiX = (properties[kCGImagePropertyDPIWidth] as? CGFloat).flatMap { $0 > 0 ? $0 : nil } ?? 72
    let dpiY = (properties[kCGImagePropertyDPIHeight] as? CGFloat).flatMap { $0 > 0 ? $0 : nil } ?? 72
    let pointWidth = orientedWidth * 72 / dpiX
    let pointHeight = orientedHeight * 72 / dpiY

    let ratio = min(maxSize.width / pointWidth, maxSize.height / pointHeight)
    let targetPointSize: NSSize
    let maxPixelDimension: CGFloat
    if ratio >= 1 {
      targetPointSize = NSSize(width: pointWidth, height: pointHeight)
      maxPixelDimension = max(orientedWidth, orientedHeight)
    } else {
      targetPointSize = NSSize(width: pointWidth * ratio, height: pointHeight * ratio)
      maxPixelDimension = min(
        max(orientedWidth, orientedHeight),
        ceil(max(targetPointSize.width, targetPointSize.height) * max(scale, 1))
      )
    }

    let thumbOptions: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceShouldCacheImmediately: true,
      kCGImageSourceThumbnailMaxPixelSize: max(1, Int(maxPixelDimension))
    ]

    guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) else {
      return nil
    }
    return (cgImage, targetPointSize)
  }

  /// Fast lossless ImageIO PNG re-encoding directly from raw image bytes (skips NSImage/TIFF roundtrip).
  /// Preserves pixel data, color space, DPI, and orientation; returns nil for multi-frame images.
  nonisolated static func pngData(from data: Data) -> Data? {
    let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
    guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions),
          CGImageSourceGetCount(source) == 1,
          let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
      return nil
    }
    let output = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(
      output,
      UTType.png.identifier as CFString,
      1,
      nil
    ) else {
      return nil
    }
    var pngProperties: [CFString: Any] = [:]
    if let sourceProps = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
      if let dpiWidth = sourceProps[kCGImagePropertyDPIWidth] {
        pngProperties[kCGImagePropertyDPIWidth] = dpiWidth
      }
      if let dpiHeight = sourceProps[kCGImagePropertyDPIHeight] {
        pngProperties[kCGImagePropertyDPIHeight] = dpiHeight
      }
      if let orientation = sourceProps[kCGImagePropertyOrientation] {
        pngProperties[kCGImagePropertyOrientation] = orientation
      }
    }
    CGImageDestinationAddImage(destination, cgImage, pngProperties.isEmpty ? nil : pngProperties as CFDictionary)
    guard CGImageDestinationFinalize(destination) else {
      return nil
    }
    return output as Data
  }

  func resized(to newSize: NSSize) -> NSImage {
    guard size.width > 0, size.height > 0 else { return self }
    let ratio = min(newSize.width / size.width, newSize.height / size.height)
    let targetSize = NSSize(width: size.width * ratio, height: size.height * ratio)

    // Don't attempt to size up.
    if targetSize.height >= size.height {
      return self
    }

    return NSImage(size: targetSize, flipped: false) { destRect in
      if let context = NSGraphicsContext.current {
        context.imageInterpolation = .high
        self.draw(in: destRect, from: NSRect.zero, operation: .copy, fraction: 1)
      }

      return true
    }
  }
}
