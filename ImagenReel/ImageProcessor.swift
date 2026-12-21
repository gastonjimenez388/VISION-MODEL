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

enum AircraftArea: String, CaseIterable, Identifiable {
    case unknown = "Sin especificar"
    case seatPan = "Seat pan / asiento"
    case armrest = "Apoyabrazo"
    case seatMechanism = "Mecanismo del asiento"
    case cabinPanel = "Panel o revestimiento de cabina"
    case landingGear = "Tren de aterrizaje"
    case other = "Otro conjunto"

    var id: String { rawValue }
}

struct SelectionContext {
    var area: AircraftArea = .unknown
    var assembly: String = ""
    var requestedPart: String = ""
}

struct ExtractionResult {
    let layer: ImageLayer?
    let confidence: Double
}

enum ContextualFusionEngine {
    /// V14 currently fuses explicit technician context with visual evidence.
    /// It does not pretend that a free-text request is a trained part classifier.
    static func score(visualConfidence: Double, context: SelectionContext) -> Double {
        var score = visualConfidence
        if context.area != .unknown { score += 0.08 }
        if !context.assembly.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { score += 0.04 }
        if !context.requestedPart.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { score += 0.03 }
        return min(0.99, score)
    }
}

enum ImageProcessor {
    private static let context = CIContext()
    // Keep more source detail for zoomed selection of screws, cables and small fittings.
    // A future tiled pyramid can raise this without holding the entire image in memory.
    private static let maxDimension: CGFloat = 4096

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

    static func composite(
        scene: LayerScene,
        selectedLayerID: Int?,
        selectedLayer: ImageLayer? = nil
    ) -> UIImage? {
        guard let selectedLayer = selectedLayer ?? scene.layers.first(where: { $0.id == selectedLayerID }) else {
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

    /// Creates a coherent cutout around the exact point touched by the user.
    /// A local, point-guided Vision pass runs first. This prevents a global
    /// foreground group (for example the whole seat pan) from winning when the
    /// technician taps a roller, screw or actuator inside that group.
    @available(iOS 11.0, *)
    static func extractLayer(at point: CGPoint, in scene: LayerScene) -> ImageLayer? {
        extractSelection(at: point, in: scene, context: .init()).layer
    }

    @available(iOS 11.0, *)
    static func extractSelection(
        at point: CGPoint,
        in scene: LayerScene,
        context: SelectionContext
    ) -> ExtractionResult {
        let normalized = normalizedImage(scene.base)
        guard let sourceCGImage = normalized.cgImage else {
            return ExtractionResult(layer: nil, confidence: 0)
        }

        // The UI sends image-space points after undoing aspect-fit, zoom and
        // pan. Clamp once more at the processor boundary so a rounding error
        // can never select a neighboring component outside the image.
        let scenePoint = CGPoint(
            x: min(max(point.x, 0), scene.size.width),
            y: min(max(point.y, 0), scene.size.height)
        )

        if #available(iOS 17.0, *) {
            if let guided = guidedInstanceLayer(at: scenePoint, in: scene, sourceCGImage: sourceCGImage) {
                return ExtractionResult(
                    layer: guided.layer,
                    confidence: ContextualFusionEngine.score(
                        visualConfidence: guided.confidence,
                        context: context
                    )
                )
            }
        }

        // Prefer a complete Vision instance over a tiny internal contour.
        if let instance = bestInstanceLayer(at: scenePoint, in: scene) {
            return ExtractionResult(
                layer: instance,
                confidence: ContextualFusionEngine.score(visualConfidence: 0.56, context: context)
            )
        }

        let handler = VNImageRequestHandler(
            cgImage: sourceCGImage,
            orientation: .up,
            options: [:]
        )
        let request = VNDetectContoursRequest()
        request.contrastAdjustment = 1.0
        request.maximumImageDimension = 1536

        do {
            try handler.perform([request])
        } catch {
            return ExtractionResult(layer: nil, confidence: 0)
        }

        guard let observation = request.results?.first else {
            return ExtractionResult(layer: nil, confidence: 0)
        }
        let normalizedPoint = CGPoint(
            x: scenePoint.x / scene.size.width,
            y: 1 - (scenePoint.y / scene.size.height)
        )

        let topLevelContours = observation.topLevelContours.filter { contour in
            let box = contour.normalizedPath.boundingBoxOfPath
            return box.width >= 0.012 && box.height >= 0.012 &&
                box.contains(normalizedPoint) &&
                contour.normalizedPath.contains(normalizedPoint, using: .winding)
        }
        let contours = (topLevelContours.isEmpty ? flattenedContours(observation.topLevelContours) : topLevelContours)
            .filter { contour in
                let box = contour.normalizedPath.boundingBoxOfPath
                return box.width >= 0.012 && box.height >= 0.012 &&
                    box.contains(normalizedPoint) &&
                    contour.normalizedPath.contains(normalizedPoint, using: .winding)
            }
            .sorted { lhs, rhs in
                let leftBox = lhs.normalizedPath.boundingBoxOfPath
                let rightBox = rhs.normalizedPath.boundingBoxOfPath
                let leftArea = leftBox.width * leftBox.height
                let rightArea = rightBox.width * rightBox.height
                return leftArea < rightArea
            }

        for contour in contours.prefix(12) {
            guard let mask = maskImage(for: contour, size: scene.size),
                  let cutout = cutoutImage(source: sourceCGImage, mask: mask) else {
                continue
            }

            return ExtractionResult(
                layer: ImageLayer(id: 100_000, image: cutout, mask: mask),
                confidence: ContextualFusionEngine.score(visualConfidence: 0.42, context: context)
            )
        }

        return ExtractionResult(layer: nil, confidence: 0)
    }

    @available(iOS 17.0, *)
    private static func guidedInstanceLayer(
        at point: CGPoint,
        in scene: LayerScene,
        sourceCGImage: CGImage
    ) -> (layer: ImageLayer, confidence: Double)? {
        let fullRect = CGRect(origin: .zero, size: scene.size)
        guard fullRect.contains(point) else { return nil }

        // Smaller crops resolve individual components; the larger crop is a
        // safety net for a long actuator or a component near the image edge.
        let cropFractions: [CGFloat] = [0.30, 0.44, 0.62]
        var best: (layer: ImageLayer, confidence: Double, coverage: Double, support: Double)?

        for (cropIndex, fraction) in cropFractions.enumerated() {
            let cropSize = CGSize(
                width: max(256, scene.size.width * fraction),
                height: max(256, scene.size.height * fraction)
            )
            let crop = centeredRect(around: point, size: cropSize, inside: fullRect)
            let pixelsPerPointX = CGFloat(sourceCGImage.width) / scene.size.width
            let pixelsPerPointY = CGFloat(sourceCGImage.height) / scene.size.height
            let cgCropRect = CGRect(
                x: crop.minX * pixelsPerPointX,
                y: CGFloat(sourceCGImage.height) - crop.maxY * pixelsPerPointY,
                width: crop.width * pixelsPerPointX,
                height: crop.height * pixelsPerPointY
            ).integral

            guard let cropCGImage = sourceCGImage.cropping(to: cgCropRect) else { continue }
            let localPoint = CGPoint(x: point.x - crop.minX, y: point.y - crop.minY)
            let requestHandler = VNImageRequestHandler(cgImage: cropCGImage, orientation: .up, options: [:])
            let request = VNGenerateForegroundInstanceMaskRequest()

            do {
                try requestHandler.perform([request])
            } catch {
                continue
            }

            guard let observation = request.results?.first else { continue }
            for instance in observation.allInstances.prefix(16) {
                do {
                    let maskBuffer = try observation.generateScaledMaskForImage(
                        forInstances: IndexSet(integer: instance),
                        from: requestHandler
                    )
                    let maskCIImage = CIImage(cvPixelBuffer: maskBuffer)
                    guard let localMask = context.createCGImage(maskCIImage, from: maskCIImage.extent) else {
                        continue
                    }
                    let localPointInMask = pixelPoint(
                        localPoint,
                        imageSize: CGSize(width: crop.width, height: crop.height),
                        mask: localMask
                    )
                    guard maskContains(
                        localMask,
                        x: localPointInMask.x,
                        y: localPointInMask.y
                    ) else {
                        continue
                    }

                    let localSupport = sampledMaskSupport(
                        localMask,
                        x: localPointInMask.x,
                        y: localPointInMask.y
                    )
                    let coverage = sampledMaskCoverage(localMask)
                    guard coverage >= 0.004, coverage <= 0.82,
                          localSupport >= 0.45,
                          !maskTouchesEdge(localMask) else {
                        continue
                    }

                    guard let localCutout = cutoutImage(source: cropCGImage, mask: localMask),
                          let placedCutout = placeCutout(localCutout, in: crop, sceneSize: scene.size) else {
                        continue
                    }

                    let candidateConfidence = min(0.94, 0.72 + (1 - coverage) * 0.20)
                    let candidate = (
                        layer: ImageLayer(
                            id: 200_000 + cropIndex,
                            image: placedCutout,
                            mask: localMask
                        ),
                        confidence: candidateConfidence,
                        coverage: coverage,
                        support: localSupport
                    )

                    // A tap in the interior is stronger evidence than a mask
                    // that merely crosses the tap. Balance interior support
                    // with compactness: a large seat-pan mask can contain the
                    // tap, but it is not the roller the technician selected.
                    let compactness = localSupport * (1 - min(1, coverage * 1.35))
                    if best == nil ||
                        compactness > best!.support * (1 - min(1, best!.coverage * 1.35)) + 0.04 ||
                        (abs(compactness - best!.support * (1 - min(1, best!.coverage * 1.35))) <= 0.04 &&
                         candidate.coverage < best!.coverage) {
                        best = candidate
                    }
                } catch {
                    continue
                }
            }
        }

        return best.map { (layer: $0.layer, confidence: $0.confidence) }
    }

    private static func centeredRect(around point: CGPoint, size: CGSize, inside bounds: CGRect) -> CGRect {
        let width = min(size.width, bounds.width)
        let height = min(size.height, bounds.height)
        var rect = CGRect(
            x: point.x - width / 2,
            y: point.y - height / 2,
            width: width,
            height: height
        )
        if rect.minX < bounds.minX { rect.origin.x = bounds.minX }
        if rect.maxX > bounds.maxX { rect.origin.x = bounds.maxX - rect.width }
        if rect.minY < bounds.minY { rect.origin.y = bounds.minY }
        if rect.maxY > bounds.maxY { rect.origin.y = bounds.maxY - rect.height }
        return rect.integral
    }

    private static func placeCutout(_ cutout: UIImage, in rect: CGRect, sceneSize: CGSize) -> UIImage? {
        let renderer = UIGraphicsImageRenderer(size: sceneSize)
        return renderer.image { _ in
            cutout.draw(in: rect)
        }
    }

    private static func maskTouchesEdge(_ mask: CGImage) -> Bool {
        let lastX = max(0, mask.width - 1)
        let lastY = max(0, mask.height - 1)
        for x in stride(from: 0, through: lastX, by: max(1, mask.width / 64)) {
            if maskContains(mask, x: x, y: 0) || maskContains(mask, x: x, y: lastY) { return true }
        }
        for y in stride(from: 0, through: lastY, by: max(1, mask.height / 64)) {
            if maskContains(mask, x: 0, y: y) || maskContains(mask, x: lastX, y: y) { return true }
        }
        return false
    }

    private static func bestInstanceLayer(at point: CGPoint, in scene: LayerScene) -> ImageLayer? {
        guard !scene.layers.isEmpty else { return nil }

        let candidates = scene.layers.filter { layer in
            let layerPoint = pixelPoint(point, imageSize: scene.size, mask: layer.mask)
            return maskContains(layer.mask, x: layerPoint.x, y: layerPoint.y)
        }

        return candidates.min { lhs, rhs in
            sampledMaskCoverage(lhs.mask) < sampledMaskCoverage(rhs.mask)
        }
    }

    /// Estimates mask coverage without scanning every pixel. The smallest
    /// complete instance containing the tap wins, which helps with screws,
    /// brackets and cables when Vision returns overlapping proposals.
    private static func sampledMaskCoverage(_ mask: CGImage) -> Double {
        guard mask.width > 0, mask.height > 0 else { return 1 }
        let step = max(1, min(mask.width, mask.height) / 96)
        var active = 0
        var samples = 0

        for y in stride(from: 0, to: mask.height, by: step) {
            for x in stride(from: 0, to: mask.width, by: step) {
                samples += 1
                if maskContains(mask, x: x, y: y) {
                    active += 1
                }
            }
        }

        return samples == 0 ? 1 : Double(active) / Double(samples)
    }

    private static func sampledMaskSupport(_ mask: CGImage, x: Int, y: Int) -> Double {
        let radius = max(2, min(mask.width, mask.height) / 48)
        var active = 0
        var samples = 0

        for sampleY in stride(from: y - radius, through: y + radius, by: max(1, radius / 3)) {
            for sampleX in stride(from: x - radius, through: x + radius, by: max(1, radius / 3)) {
                guard sampleX >= 0, sampleY >= 0,
                      sampleX < mask.width, sampleY < mask.height else { continue }
                samples += 1
                if maskContains(mask, x: sampleX, y: sampleY) { active += 1 }
            }
        }

        return samples == 0 ? 0 : Double(active) / Double(samples)
    }

    private static func pixelPoint(
        _ point: CGPoint,
        imageSize: CGSize,
        mask: CGImage
    ) -> (x: Int, y: Int) {
        guard imageSize.width > 0, imageSize.height > 0 else { return (0, 0) }
        let x = Int((point.x / imageSize.width * CGFloat(mask.width - 1)).rounded())
        let y = Int((point.y / imageSize.height * CGFloat(mask.height - 1)).rounded())
        return (
            min(max(x, 0), max(0, mask.width - 1)),
            min(max(y, 0), max(0, mask.height - 1))
        )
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
        // `pixelPoint` uses the image's top-left coordinate system. A CGImage
        // data provider stores rows from the bottom, so exactly one vertical
        // conversion is required here. Testing both rows made a tap match an
        // unrelated instance mirrored across the image and was a major cause
        // of extracting the whole seat pan instead of the roller.
        guard x >= 0, x < mask.width, y >= 0, y < mask.height else {
            return false
        }
        let row = mask.height - 1 - y
        let offset = row * mask.bytesPerRow + x * bytesPerPixel
        guard offset >= 0, offset < dataLength else { return false }
        return bytes[offset] > 18
    }

    @available(iOS 11.0, *)
    private static func flattenedContours(_ contours: [VNContour]) -> [VNContour] {
        contours.reduce(into: [VNContour]()) { result, contour in
            result.append(contour)
            result.append(contentsOf: flattenedContours(contour.childContours))
        }
    }

    private static func maskImage(for contour: VNContour, size: CGSize) -> CGImage? {
        let width = max(1, Int(size.width.rounded()))
        let height = max(1, Int(size.height.rounded()))
        let colorSpace = CGColorSpaceCreateDeviceGray()
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else {
            return nil
        }

        context.setFillColor(gray: 1, alpha: 1)
        context.saveGState()
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: CGFloat(width), y: -CGFloat(height))
        context.addPath(contour.normalizedPath)
        context.fillPath()
        context.restoreGState()

        return context.makeImage()
    }

    private static func cutoutImage(source: CGImage, mask: CGImage) -> UIImage? {
        let sourceImage = CIImage(cgImage: source)
        let maskImage = CIImage(cgImage: mask)
        let clearBackground = CIImage(color: .clear).cropped(to: sourceImage.extent)
        guard let blend = CIFilter(name: "CIBlendWithMask") else { return nil }

        blend.setValue(sourceImage, forKey: kCIInputImageKey)
        blend.setValue(clearBackground, forKey: kCIInputBackgroundImageKey)
        blend.setValue(maskImage, forKey: kCIInputMaskImageKey)

        guard let output = blend.outputImage,
              let cgImage = context.createCGImage(output, from: sourceImage.extent) else {
            return nil
        }

        return UIImage(cgImage: cgImage)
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
