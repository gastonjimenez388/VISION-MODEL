# Imagen Reel iOS

Aplicación iPadOS de una sola pantalla para cargar imágenes desde la fototeca, verlas en un único reel vertical y procesarlas localmente.

## Estado actual

- Destino exclusivo: iPadOS 16.0 o posterior.
- Un único reel vertical.
- Selección múltiple desde Fotos.
- Procesamiento local con Core Image: autoajuste de color y exposición, límite de 2048 px en el lado mayor y exportación JPEG de alta calidad.
- Extracción de piezas con Vision en iPadOS 17 o posterior: cada instancia detectada se convierte en una máscara transparente.
- Selección por toque: la pieza tocada se muestra aislada al frente y el resto de la imagen queda desenfocado detrás.
- El análisis del toque se ejecuta en segundo plano para mantener la interfaz disponible y mostrar su progreso.
- Botón Inicio para vaciar el reel y comenzar una nueva carga.
- Guardado de la imagen procesada en Fotos.
- Compartir una imagen procesada.

## Dependencias y licencia

- No se incluyen modelos, imágenes, fuentes, SDKs de terceros ni servicios externos.
- La segmentación usa Vision y la composición usa Core Image, frameworks del sistema Apple disponibles en el dispositivo; no se redistribuyen dentro del proyecto.
- El código propio de este repositorio se ofrece bajo la licencia MIT, apta para uso comercial.

## Abrir en Xcode

Abrir `ImagenReel.xcodeproj` en Xcode 15 o posterior y ejecutar el scheme `ImagenReel` en un iPad o simulador.

## Generar una IPA desde GitHub

El workflow `.github/workflows/ios-ipa.yml` compila una IPA sin firma y la publica como artifact descargable. Esa IPA sirve para verificar la compilación; para instalarla en un iPad físico se necesita firmarla con una cuenta Apple y un provisioning profile.

Para una IPA instalable en un iPad real, más adelante habrá que añadir al repositorio los secretos de firma de Apple y activar la firma en el workflow.

El pipeline de procesamiento está aislado en `ImagenReel/ImageProcessor.swift`, incluyendo las máscaras de instancias y la composición de pieza extraída sobre un fondo desenfocado.
