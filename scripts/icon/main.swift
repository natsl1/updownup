// From the project root: swift scripts/icon/main.swift /tmp/DeskTrace.iconset
// For the app bundle, compile DeskTrace.icon with actool (see build.sh).
import Foundation
import ImageIO
import UniformTypeIdentifiers

guard CommandLine.arguments.count == 2 else {
  fatalError("Usage: swift scripts/icon/main.swift OUTPUT.iconset")
}
let artwork = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("DeskTrace.icon/Assets/Meerkat.png")
guard let source = CGImageSourceCreateWithURL(artwork as CFURL, nil) else {
  fatalError("Cannot read icon artwork at \(artwork.path)")
}
let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
  for scale in [1, 2] {
    let suffix = scale == 2 ? "@2x" : ""
    let file = directory.appendingPathComponent("icon_\(points)x\(points)\(suffix).png")
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceThumbnailMaxPixelSize: points * scale
    ]
    guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
          let destination = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil)
    else { fatalError("Cannot create \(file.lastPathComponent)") }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { fatalError("Cannot write \(file.lastPathComponent)") }
  }
}
