import CoreImage
import ImageIO
import UIKit
import Vision

struct ImageLayer: Identifiable {
    let id: Int
    let image: UIImage
    let mask: CGImage
}

struct LayerScene {
    let base: UIImage
    let layers: [ImageLayer]
    let size: CGSize
}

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

    static func processAndAnalyze(_ image: UIImage) -> (processed: UIImage?, scene: LayerScene?) {
        let processed = process(image)

        guard #available(iOS 17.0, *),
              let scene = detectLayers(in: processed ?? image) else {
            return (processed, nil)
        }

        return (processed, scene)
    }

    static func composite(scene: LayerScene, selectedLayerID: Int?) -> UIImage? {
        guard let selectedLayerID,
              let selectedLayer = scene.layers.first(where: { $0.id == selectedLayerID }) else {
            return scene.base
        }

        let renderer = UIGraphicsImageRenderer(size: scene.size)
        let rect = CGRect(origin: .zero, size: scene.size)
        let background = blurredImage(scene.base) ?? scene.base

        return renderer.image { rendererContext in
            background.draw(in: rect)

            UIColor.black.withAlphaComponent(0.18).setFill()
            rendererContext.cgContext.fill(rect)

            drawLayer(
                selectedLayer,
                in: rendererContext.cgContext,
                rect: rect,
                scale: 1.08,
                alpha: 1
            )
        }
    }

    static func layer(at point: CGPoint, in scene: LayerScene) -> Int? {
        guard let firstMask = scene.layers.first?.mask else { return nil }
        let x = Int((point.x / scene.size.width * CGFloat(firstMask.width)).rounded())
        let y = Int((point.y / scene.size.height * CGFloat(firstMask.height)).rounded())

        guard x >= 0, y >= 0 else { return nil }

        for layer in scene.layers.reversed() {
            guard x < layer.mask.width, y < layer.mask.height else { continue }

            for offsetY in -12...12 {
                for offsetX in -12...12 {
                    let sampleX = x + offsetX
                    let sampleY = y + offsetY
                    guard sampleX >= 0, sampleY >= 0,
                          sampleX < layer.mask.width, sampleY < layer.mask.height else {
                        continue
                    }

                    if maskContains(layer.mask, x: sampleX, y: sampleY) {
                        return layer.id
                    }
                }
            }
        }

        return nil
    }

    private static func drawLayer(
        _ layer: ImageLayer,
        in context: CGContext,
        rect: CGRect,
        scale: CGFloat,
        alpha: CGFloat
    ) {
        context.saveGState()
        context.translateBy(x: rect.midX, y: rect.midY)
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -rect.midX, y: -rect.midY)
        layer.image.draw(in: rect, blendMode: .normal, alpha: alpha)
        context.restoreGState()
    }

    private static func maskContains(_ mask: CGImage, x: Int, y: Int) -> Bool {
        guard let data = mask.dataProvider?.data,
              let bytes = CFDataGetBytePtr(data) else {
            return false
        }

        let bytesPerPixel = max(1, mask.bitsPerPixel / 8)
        let dataLength = CFDataGetLength(data)
        let candidateRows = [y, mask.height - 1 - y]

        for row in candidateRows where row >= 0 && row < mask.height {
            let offset = row * mask.bytesPerRow + x * bytesPerPixel
            guard offset >= 0, offset < dataLength else { continue }
            if bytes[offset] > 18 {
                return true
            }
        }

        return false
    }

    private static func blurredImage(_ image: UIImage) -> UIImage? {
        guard let input = CIImage(image: image),
              let filter = CIFilter(name: "CIGaussianBlur") else {
            return nil
        }

        filter.setValue(input, forKey: kCIInputImageKey)
        filter.setValue(18, forKey: kCIInputRadiusKey)

        guard let output = filter.outputImage?.cropped(to: input.extent),
              let cgImage = context.createCGImage(output, from: input.extent) else {
            return nil
        }

        return UIImage(cgImage: cgImage, scale: image.scale, orientation: .up)
    }

    @available(iOS 17.0, *)
    private static func detectLayers(in image: UIImage) -> LayerScene? {
        let normalized = normalizedImage(image)
        guard let sourceCGImage = normalized.cgImage else { return nil }

        let requestHandler = VNImageRequestHandler(
            cgImage: sourceCGImage,
            orientation: .up,
            options: [:]
        )
        let request = VNGenerateForegroundInstanceMaskRequest()

        do {
            try requestHandler.perform([request])
        } catch {
            return nil
        }

        guard let observation = request.results?.first,
              !observation.allInstances.isEmpty else {
            return nil
        }

        let source = CIImage(cgImage: sourceCGImage)
        let transparentBackground = CIImage(color: .clear).cropped(to: source.extent)
        var layers: [ImageLayer] = []

        for instance in observation.allInstances.prefix(16) {
            do {
                let maskBuffer = try observation.generateScaledMaskForImage(
                    forInstances: IndexSet(integer: instance),
                    from: requestHandler
                )
                let mask = CIImage(cvPixelBuffer: maskBuffer)
                guard let maskCGImage = context.createCGImage(mask, from: source.extent),
                      let blendFilter = CIFilter(name: "CIBlendWithMask") else {
                    continue
                }

                blendFilter.setValue(source, forKey: kCIInputImageKey)
                blendFilter.setValue(transparentBackground, forKey: kCIInputBackgroundImageKey)
                blendFilter.setValue(mask, forKey: kCIInputMaskImageKey)

                guard let cutout = blendFilter.outputImage,
                      let cutoutCGImage = context.createCGImage(cutout, from: source.extent) else {
                    continue
                }

                layers.append(ImageLayer(
                    id: instance,
                    image: UIImage(cgImage: cutoutCGImage),
                    mask: maskCGImage
                ))
            } catch {
                continue
            }
        }

        guard !layers.isEmpty else { return nil }
        return LayerScene(base: normalized, layers: layers, size: normalized.size)
    }

    private static func normalizedImage(_ image: UIImage) -> UIImage {
        guard image.imageOrientation != .up else { return image }

        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(size: image.size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: image.size))
        }
    }

    private static func resizedImage(_ image: CIImage) -> CIImage {
        let extent = image.extent.integral
        let longestSide = max(extent.width, extent.height)

        guard longestSide > maxDimension else { return image }

        let scale = maxDimension / longestSide
        return image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
    }
}
