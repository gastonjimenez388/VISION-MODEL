import AVFoundation
import Photos
import PhotosUI
import SwiftUI
import UIKit

struct ReelItem: Identifiable {
    let id: UUID
    let original: UIImage
    var processed: UIImage?
    var scene: LayerScene?
    var selectedLayerID: Int?
    var selectedCutout: ImageLayer?
    var layeredPreview: UIImage?
    var selectionConfidence: Double?
    var isSelecting: Bool
    var isProcessing: Bool

    init(
        id: UUID = UUID(),
        original: UIImage,
        processed: UIImage? = nil,
        scene: LayerScene? = nil,
        selectedLayerID: Int? = nil,
        selectedCutout: ImageLayer? = nil,
        layeredPreview: UIImage? = nil,
        selectionConfidence: Double? = nil,
        isSelecting: Bool = false,
        isProcessing: Bool = false
    ) {
        self.id = id
        self.original = original
        self.processed = processed
        self.scene = scene
        self.selectedLayerID = selectedLayerID
        self.selectedCutout = selectedCutout
        self.layeredPreview = layeredPreview
        self.selectionConfidence = selectionConfidence
        self.isSelecting = isSelecting
        self.isProcessing = isProcessing
    }

    var displayedImage: UIImage {
        layeredPreview ?? processed ?? original
    }
}

struct ContentView: View {
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var reelItems: [ReelItem] = []
    @State private var isImporting = false
    @State private var isProcessing = false
    @State private var message: String?
    @State private var processingGeneration = UUID()
    @State private var selectionContext = SelectionContext()
    @State private var isShowingContext = false

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()

                if reelItems.isEmpty {
                    emptyState
                } else {
                    reel
                }
            }
            .navigationTitle("Imagen Reel")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    PhotosPicker(selection: $pickerItems, maxSelectionCount: 30, matching: .images) {
                        Label("Añadir", systemImage: "plus")
                    }
                    .disabled(isImporting || isProcessing)
                }

                ToolbarItem(placement: .topBarLeading) {
                    if !reelItems.isEmpty {
                        Button {
                            returnToHome()
                        } label: {
                            Label("Inicio", systemImage: "house")
                        }
                        .disabled(isImporting || isProcessing)
                    }
                }

            }
            .task(id: pickerItems) {
                await importSelectedImages()
            }
            .alert("Imagen Reel", isPresented: Binding(
                get: { message != nil },
                set: { if !$0 { message = nil } }
            )) {
                Button("Aceptar", role: .cancel) { message = nil }
            } message: {
                Text(message ?? "")
            }
            .sheet(isPresented: $isShowingContext) {
                ContextEditor(context: $selectionContext)
            }
        }
        .preferredColorScheme(.dark)
    }

    private var emptyState: some View {
        VStack(spacing: 20) {
            Image(systemName: "square.3.layers.3d")
                .font(.system(size: 64, weight: .light))
                .foregroundStyle(.white.opacity(0.8))

                Text("Tu reel de imágenes")
                .font(.title2.weight(.semibold))

            Text("Carga una imagen y toca una pieza para extraerla al frente")
                .foregroundStyle(.white.opacity(0.65))

            PhotosPicker(selection: $pickerItems, maxSelectionCount: 30, matching: .images) {
                Label("Cargar desde Galería", systemImage: "photo.badge.plus")
                    .font(.headline)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 13)
                    .background(.white)
                    .foregroundStyle(.black)
                    .clipShape(Capsule())
            }
            .disabled(isImporting)
        }
        .padding(32)
        .multilineTextAlignment(.center)
    }

    private var reel: some View {
        VStack(spacing: 0) {
            HStack {
                Label("Toca una pieza para extraerla", systemImage: "hand.tap")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white.opacity(0.82))

                Spacer()

                Button {
                    returnToHome()
                } label: {
                    Label("Nueva prueba", systemImage: "arrow.counterclockwise")
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .tint(.white)
                .foregroundStyle(.black)
                .accessibilityLabel("Nueva prueba: borrar imagen y volver al inicio")

                Button {
                    isShowingContext = true
                } label: {
                    Label("Contexto", systemImage: "scope")
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .tint(.white)
                .accessibilityLabel("Contexto de conjunto y pieza")
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)

            if selectionContext.area != .unknown ||
                !selectionContext.assembly.isEmpty ||
                !selectionContext.requestedPart.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "brain.head.profile")
                    Text(contextSummary)
                        .lineLimit(1)
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(.cyan.opacity(0.9))
                .padding(.horizontal, 18)
                .padding(.bottom, 8)
            }

            ScrollView(.vertical) {
                LazyVStack(spacing: 14) {
                    ForEach(Array(reelItems.enumerated()), id: \.element.id) { index, item in
                        ReelCard(item: item) { imagePoint in
                            selectLayer(at: imagePoint, itemIndex: index)
                        } onSave: {
                            saveToPhotos(item.displayedImage)
                        } onShare: {
                            share(item.displayedImage)
                        }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
            }
            .scrollIndicators(.hidden)
        }
    }

    private func importSelectedImages() async {
        guard !pickerItems.isEmpty else { return }

        isImporting = true
        defer {
            isImporting = false
            pickerItems = []
        }

        var imported: [ReelItem] = []
        for item in pickerItems {
            do {
                guard let data = try await item.loadTransferable(type: Data.self),
                      let image = UIImage(data: data) else { continue }
                imported.append(ReelItem(original: image))
            } catch {
                continue
            }
        }

        if !imported.isEmpty {
            reelItems.append(contentsOf: imported)
            beginProcessing(for: imported.map(\.id))
        }
    }

    private func beginProcessing(for itemIDs: [UUID]) {
        guard !itemIDs.isEmpty else { return }

        let generation = UUID()
        processingGeneration = generation
        isProcessing = true
        reelItems = reelItems.map { item in
            var updated = item
            if itemIDs.contains(item.id) {
                updated.isProcessing = true
                updated.selectedLayerID = nil
                updated.selectedCutout = nil
                updated.layeredPreview = nil
                updated.selectionConfidence = nil
                updated.isSelecting = false
            }
            return updated
        }

        let itemsToProcess = reelItems
            .filter { itemIDs.contains($0.id) }
            .map { (id: $0.id, original: $0.original) }
        Task.detached(priority: .userInitiated) {
            let processed = itemsToProcess.map { item in
                let result = ImageProcessor.processAndAnalyze(item.original)
                let preview = result.scene.flatMap {
                    ImageProcessor.composite(scene: $0, selectedLayerID: nil)
                }
                return (id: item.id, processed: result.processed, scene: result.scene, preview: preview)
            }

            await MainActor.run {
                guard processingGeneration == generation else { return }

                for result in processed {
                    guard let index = reelItems.firstIndex(where: { $0.id == result.id }) else { continue }
                    reelItems[index].processed = result.processed
                    reelItems[index].scene = result.scene
                    reelItems[index].layeredPreview = result.preview
                    reelItems[index].isProcessing = false
                }
                isProcessing = false
            }
        }
    }

    private func selectLayer(at imagePoint: CGPoint, itemIndex: Int) {
        guard reelItems.indices.contains(itemIndex),
              let scene = reelItems[itemIndex].scene,
              !reelItems[itemIndex].isProcessing,
              !reelItems[itemIndex].isSelecting else {
            return
        }

        let itemID = reelItems[itemIndex].id
        reelItems[itemIndex].isSelecting = true

        Task.detached(priority: .userInitiated) {
            let result = ImageProcessor.extractSelection(
                at: imagePoint,
                in: scene,
                context: selectionContext
            )
            let selectedCutout = result.layer

            await MainActor.run {
                guard let index = reelItems.firstIndex(where: { $0.id == itemID }) else { return }

                reelItems[index].isSelecting = false
                reelItems[index].selectedCutout = selectedCutout
                reelItems[index].selectedLayerID = selectedCutout?.id
                reelItems[index].selectionConfidence = selectedCutout == nil ? nil : result.confidence
                reelItems[index].layeredPreview = ImageProcessor.composite(
                    scene: scene,
                    selectedLayerID: selectedCutout?.id,
                    selectedLayer: selectedCutout
                )

                if selectedCutout == nil {
                    message = "No se encontró un contorno en ese punto. Toca el centro visible de una pieza."
                } else if result.confidence < 0.62 {
                    message = "La pieza quedó aislada, pero la evidencia es baja. Abre Contexto y especifica el conjunto o la pieza para validar la selección."
                    isShowingContext = true
                }
            }
        }
    }

    private func returnToHome() {
        processingGeneration = UUID()
        pickerItems = []
        reelItems = []
        isProcessing = false
        message = nil
        selectionContext = SelectionContext()
        isShowingContext = false
    }

    private var contextSummary: String {
        var values = [selectionContext.area.rawValue]
        if !selectionContext.assembly.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            values.append(selectionContext.assembly)
        }
        if !selectionContext.requestedPart.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            values.append("pieza: \(selectionContext.requestedPart)")
        }
        return values.joined(separator: " · ")
    }

    private func saveToPhotos(_ image: UIImage) {
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                Task { @MainActor in message = "Permite el acceso a Fotos para guardar la imagen." }
                return
            }

            PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAsset(from: image)
            } completionHandler: { success, _ in
                Task { @MainActor in
                    message = success ? "Imagen guardada en Fotos." : "No se pudo guardar la imagen."
                }
            }
        }
    }

    private func share(_ image: UIImage) {
        guard let windowScene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first,
            let rootViewController = windowScene.keyWindow?.rootViewController else { return }

        let controller = UIActivityViewController(activityItems: [image], applicationActivities: nil)
        controller.popoverPresentationController?.sourceView = rootViewController.view
        controller.popoverPresentationController?.sourceRect = CGRect(
            x: rootViewController.view.bounds.midX,
            y: rootViewController.view.bounds.midY,
            width: 0,
            height: 0
        )
        controller.popoverPresentationController?.permittedArrowDirections = []
        rootViewController.present(controller, animated: true)
    }
}

private struct ReelCard: View {
    let item: ReelItem
    let onSelect: (CGPoint) -> Void
    let onSave: () -> Void
    let onShare: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZoomableImageView(
                image: item.displayedImage,
                isBusy: item.isProcessing || item.isSelecting,
                onSelect: onSelect
            )

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(statusText)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white.opacity(0.85))

                    if item.scene != nil && !item.isProcessing && !item.isSelecting {
                        Text("Pinza para ampliar, arrastra y toca una pieza; el fondo quedará desenfocado")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.55))
                    }
                }

                Spacer()

                Button(action: onShare) {
                    Image(systemName: "square.and.arrow.up")
                }
                .accessibilityLabel("Compartir imagen")

                Button(action: onSave) {
                    Image(systemName: "arrow.down.to.line")
                }
                .accessibilityLabel("Guardar en Fotos")
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
        }
    }

    private var statusText: String {
        if item.isProcessing { return "Preparando imagen…" }
        if item.isSelecting { return "Analizando pieza tocada…" }
        if let confidence = item.selectionConfidence {
            return "Pieza aislada · confianza \(Int(confidence * 100))%"
        }
        if item.scene != nil { return "Componentes listos: toca uno para aislarlo" }
        if item.processed != nil { return "Procesada" }
        return "Original"
    }
}

private struct ContextEditor: View {
    @Binding var context: SelectionContext
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Ubicación", selection: $context.area) {
                        ForEach(AircraftArea.allCases) { area in
                            Text(area.rawValue).tag(area)
                        }
                    }
                    TextField("Conjunto o sistema (opcional)", text: $context.assembly)
                    TextField("Pieza solicitada: roller, actuador…", text: $context.requestedPart)
                } header: {
                    Text("Resolución contextual")
                } footer: {
                    Text("Este contexto ayuda a validar la selección visual. No inventa un nombre de pieza si todavía no existe un modelo aeronáutico entrenado.")
                }

                Section {
                    Label("La extracción sigue comenzando al tocar la imagen", systemImage: "hand.tap")
                    Label("La lupa permite seleccionar piezas pequeñas", systemImage: "magnifyingglass")
                }
                .font(.footnote)
            }
            .navigationTitle("Contexto V14")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Listo") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

private struct ZoomableImageView: View {
    let image: UIImage
    let isBusy: Bool
    let onSelect: (CGPoint) -> Void

    @State private var zoom: CGFloat = 1
    @State private var committedZoom: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var committedOffset: CGSize = .zero

    private let maximumZoom: CGFloat = 6

    var body: some View {
        GeometryReader { proxy in
            let bounds = CGRect(origin: .zero, size: proxy.size)
            let imageRect = AVMakeRect(aspectRatio: image.size, insideRect: bounds)

            ZStack {
                // Keep the image transform separate from the gesture surface.
                // SpatialTapGesture must report a point in the unscaled viewport;
                // attaching it to a scaled view makes the tap drift after zooming.
                ZStack {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(width: proxy.size.width, height: proxy.size.height)

                    if isBusy {
                        ProgressView()
                            .tint(.white)
                            .scaleEffect(1.3)
                            .padding(22)
                            .background(.black.opacity(0.55), in: Circle())
                    }
                }
                .scaleEffect(zoom)
                .offset(offset)

                if zoom > 1.01 && !isBusy {
                    VStack {
                        HStack {
                            Spacer()
                            Button {
                                withAnimation(.easeOut(duration: 0.2)) {
                                    zoom = 1
                                    committedZoom = 1
                                    offset = .zero
                                    committedOffset = .zero
                                }
                            } label: {
                                Label("Restablecer zoom", systemImage: "1.magnifyingglass")
                                    .labelStyle(.iconOnly)
                                    .font(.headline)
                                    .foregroundStyle(.white)
                                    .padding(10)
                                    .background(.black.opacity(0.62), in: Circle())
                            }
                            .padding(12)
                        }
                        Spacer()
                    }
                }
            }
            .contentShape(Rectangle())
            .gesture(
                MagnificationGesture()
                    .onChanged { value in
                        zoom = min(max(committedZoom * value, 1), maximumZoom)
                        offset = clampedOffset(offset, zoom: zoom, imageRect: imageRect)
                    }
                    .onEnded { _ in
                        committedZoom = zoom
                        committedOffset = offset
                    }
            )
            .simultaneousGesture(
                DragGesture()
                    .onChanged { value in
                        guard committedZoom > 1.01 || zoom > 1.01 else { return }
                        let proposed = CGSize(
                            width: committedOffset.width + value.translation.width,
                            height: committedOffset.height + value.translation.height
                        )
                        offset = clampedOffset(proposed, zoom: zoom, imageRect: imageRect)
                    }
                    .onEnded { _ in
                        committedOffset = offset
                    }
            )
            .simultaneousGesture(
                SpatialTapGesture()
                    .onEnded { value in
                        guard !isBusy else { return }

                        let untransformedPoint = CGPoint(
                            x: (value.location.x - bounds.midX - offset.width) / zoom + bounds.midX,
                            y: (value.location.y - bounds.midY - offset.height) / zoom + bounds.midY
                        )
                        guard imageRect.contains(untransformedPoint) else { return }

                        let imagePoint = CGPoint(
                            x: (untransformedPoint.x - imageRect.minX) / imageRect.width * image.size.width,
                            y: (untransformedPoint.y - imageRect.minY) / imageRect.height * image.size.height
                        )
                        let clampedPoint = CGPoint(
                            x: min(max(imagePoint.x, 0), image.size.width),
                            y: min(max(imagePoint.y, 0), image.size.height)
                        )
                        onSelect(clampedPoint)
                    }
            )
        }
        .frame(maxWidth: .infinity)
        .aspectRatio(image.size, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .clipped()
    }

    private func clampedOffset(_ proposed: CGSize, zoom: CGFloat, imageRect: CGRect) -> CGSize {
        // Clamp against the actual aspect-fit image, not the whole iPad card.
        // This keeps the coordinate transform stable for portrait photos and
        // prevents a pan from moving the logical image center away from view.
        let horizontalLimit = max(0, imageRect.width * (zoom - 1) / 2)
        let verticalLimit = max(0, imageRect.height * (zoom - 1) / 2)
        return CGSize(
            width: min(max(proposed.width, -horizontalLimit), horizontalLimit),
            height: min(max(proposed.height, -verticalLimit), verticalLimit)
        )
    }
}

#Preview {
    ContentView()
}
