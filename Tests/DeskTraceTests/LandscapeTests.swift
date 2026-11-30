import AppKit
import XCTest
@testable import DeskTrace

final class LandscapeTests: XCTestCase {
  func testBackgroundReusedAndRefreshedWithoutChangingCompositedPixels() throws {
    let cache = LandscapeBackground()
    let size = CGSize(width: 512, height: 312)
    let time = Date(timeIntervalSince1970: 1_795_920_000)
    let sky = DeskSky(at: time)
    let image = try XCTUnwrap(cache.image(sky: sky, height: 0, size: size, scale: 1))
    XCTAssertTrue(image === cache.image(sky: sky, height: 0, size: size, scale: 1))
    func render(background: CGImage?) throws -> Data {
      let ctx = try XCTUnwrap(CGContext(data: nil, width: 512, height: 312, bitsPerComponent: 8,
                                        bytesPerRow: 2048, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
      ctx.translateBy(x: 0, y: size.height)
      ctx.scaleBy(x: 1, y: -1)
      DeskLandscape.draw(in: ctx, size: size, pose: FlightPose(height: 0), tick: 3, sky: sky, background: background)
      return Data(bytes: ctx.data!, count: ctx.bytesPerRow * ctx.height)
    }
    let direct = try render(background: nil), cached = try render(background: image)
    // Quartz dithers gradients in device coordinates, including when a flipped view composites the raster.
    let maxChannelDifference = zip(direct, cached).reduce(0) { max($0, abs(Int($1.0) - Int($1.1))) }
    XCTAssertLessThanOrEqual(maxChannelDifference, 1)
    XCTAssertFalse(image === cache.image(sky: sky, height: 1, size: size, scale: 1))
    let future = DeskSky(at: time.addingTimeInterval(3600))
    let resized = try XCTUnwrap(cache.image(sky: future, height: 1, size: size, scale: 3))
    XCTAssertLessThanOrEqual(resized.width * resized.height * 4, 768 * 468 * 4)
  }
}
