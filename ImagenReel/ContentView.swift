import Photos
import PhotosUI
import SwiftUI
import UIKit

struct ReelItem: Identifiable {
    let id: UUID
    let original: UIImage
    var processed: UIImage?
    var isProcessing: Bool

    init(id: UUID = UUID(), original: UIImage, processed: UIImage? = nil, isProcessing: Bool = false) {
        self.id = id
        self.original = original
        self.processed = processed
        self.isProcessing = isProcessing
    }
}

struct ContentView: View {
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var reelItems: [ReelItem] = []
    @State private var isImporting = false
    @State private var isProcessing = false
    @State private var message: String?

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

                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        processAll()
                    } label: {
                        Label("Procesar", systemImage: "wand.and.stars")
                    }
                    .disabled(reelItems.isEmpty || isProcessing)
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
        }
        .preferredColorScheme(.dark)
    }

    private var emptyState: some View {
        VStack(spacing: 20) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 64, weight: .light))
                .foregroundStyle(.white.opacity(0.8))

            Text("Tu reel de imágenes")
                .font(.title2.weight(.semibold))

            Text("Carga imágenes desde Fotos para comenzar")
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
        ScrollView(.vertical) {
            LazyVStack(spacing: 14) {
                ForEach(reelItems) { item in
                    ReelCard(item: item) {
                        saveToPhotos(item.processed ?? item.original)
                    } onShare: {
                        share(item.processed ?? item.original)
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
        }
        .scrollIndicators(.hidden)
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
        }
    }

    private func processAll() {
        isProcessing = true
        reelItems = reelItems.map { item in
            var updated = item
            updated.isProcessing = true
            return updated
        }

        let itemsToProcess = reelItems
        Task.detached(priority: .userInitiated) {
            let processed = itemsToProcess.map { item in
                ReelItem(
                    id: item.id,
                    original: item.original,
                    processed: ImageProcessor.process(item.original),
                    isProcessing: false
                )
            }

            await MainActor.run {
                reelItems = processed
                isProcessing = false
            }
        }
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
    let onSave: () -> Void
    let onShare: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(uiImage: item.processed ?? item.original)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 18))
                .overlay {
                    if item.isProcessing {
                        ProgressView()
                            .tint(.white)
                            .scaleEffect(1.3)
                            .padding(22)
                            .background(.black.opacity(0.55), in: Circle())
                    }
                }

            HStack {
                Text(item.processed == nil ? "Original" : "Procesada")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white.opacity(0.75))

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
}

#Preview {
    ContentView()
}
