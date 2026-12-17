import CoreImage
import UIKit

enum ImageProcessor {
    private static let context = CIContext()
    private static let maxDimension: CGFloat = 2048

    static func process(_ image: UIImage) -> UIImage? {
        guard let input = CIImage(image: image) else { return nil }

        var adjusted = input
        for filter in input.autoAdjustmentFilters() {
            filter.setValue(adjusted, forKey: kCIInputImageKey)
            adjusted = filter.outputImage ?? adjusted
        }

        let resized = resizedImage(adjusted)
        guard let cgImage = context.createCGImage(resized, from: resized.extent) else {
            return nil
        }

        return UIImage(cgImage: cgImage, scale: image.scale, orientation: image.imageOrientation)
    }

    private static func resizedImage(_ image: CIImage) -> CIImage {
        let extent = image.extent.integral
        let longestSide = max(extent.width, extent.height)

        guard longestSide > maxDimension else { return image }

        let scale = maxDimension / longestSide
        return image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
    }
}
