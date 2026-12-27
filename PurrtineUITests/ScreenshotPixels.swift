import CoreGraphics
import XCTest

/// Where the pixels of one colour sit in a picture, in points.
struct Band {
    let middleX: Double
    let middleY: Double
}

/// The pixels of an element's screenshot, one per point.
@MainActor
struct Pixels {
    struct Pixel {
        let red: Int
        let green: Int
        let blue: Int
    }

    private let bytes: [UInt8]
    private let width: Int
    private let height: Int

    init(of element: XCUIElement) {
        let image = element.screenshot().image
        let width = max(1, Int(image.size.width))
        let height = max(1, Int(image.size.height))
        var drawn = [UInt8](repeating: 0, count: width * height * 4)
        if let cgImage = image.cgImage {
            drawn.withUnsafeMutableBytes { buffer in
                let context = CGContext(
                    data: buffer.baseAddress,
                    width: width,
                    height: height,
                    bitsPerComponent: 8,
                    bytesPerRow: width * 4,
                    space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
                )
                context?.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            }
        }
        self.width = width
        self.height = height
        bytes = drawn
    }

    /// `nil` when fewer than 20 pixels match, so a stray edge pixel is no band.
    func band(where matches: (Pixel) -> Bool) -> Band? {
        var count = 0
        var sumX = 0
        var sumY = 0
        for index in 0..<(width * height) where matches(pixel(at: index)) {
            count += 1
            sumX += index % width
            sumY += index / width
        }
        guard count >= 20 else { return nil }
        return Band(middleX: Double(sumX) / Double(count), middleY: Double(sumY) / Double(count))
    }

    func share(where matches: (Pixel) -> Bool) -> Double {
        let count = (0..<(width * height)).count { matches(pixel(at: $0)) }
        return Double(count) / Double(width * height)
    }

    private func pixel(at index: Int) -> Pixel {
        let start = index * 4
        return Pixel(red: Int(bytes[start]), green: Int(bytes[start + 1]), blue: Int(bytes[start + 2]))
    }
}
