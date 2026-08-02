import AppKit
import Foundation

@main
struct MascotImageLoadingRegression {
    static func main() throws {
        guard let assetPath = CommandLine.arguments.dropFirst().first else {
            throw RegressionFailure("Expected a mascot PNG path")
        }

        let assetURL = URL(fileURLWithPath: assetPath)
        let firstImage = try requireImage(
            CatMascotImageLoader.image(at: assetURL, maximumPixelSize: 128)
        )
        let secondImage = try requireImage(
            CatMascotImageLoader.image(at: assetURL, maximumPixelSize: 128)
        )

        guard firstImage === secondImage else {
            throw RegressionFailure("Expected repeated loads to reuse the cached NSImage")
        }

        try requireDimensions(firstImage, width: 128, height: 128)

        let smallerImage = try requireImage(
            CatMascotImageLoader.image(at: assetURL, maximumPixelSize: 64)
        )
        try requireDimensions(smallerImage, width: 64, height: 64)

        guard smallerImage !== firstImage else {
            throw RegressionFailure("Expected different decode sizes to use separate cache entries")
        }

        print("mascot-image cache=reused decoded=128x128 alternate=64x64")
    }

    private static func requireImage(_ image: NSImage?) throws -> NSImage {
        guard let image else {
            throw RegressionFailure("Expected the mascot image to load")
        }
        return image
    }

    private static func requireDimensions(
        _ image: NSImage,
        width: Int,
        height: Int
    ) throws {
        guard
            let representation = image.representations.first,
            representation.pixelsWide == width,
            representation.pixelsHigh == height
        else {
            let dimensions = image.representations.first.map {
                "\($0.pixelsWide)x\($0.pixelsHigh)"
            } ?? "missing"
            throw RegressionFailure(
                "Expected a \(width)x\(height) decoded image, got \(dimensions)"
            )
        }
    }
}

private struct RegressionFailure: Error, CustomStringConvertible {
    let description: String

    init(_ description: String) {
        self.description = description
    }
}
