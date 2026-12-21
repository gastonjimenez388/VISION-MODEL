# Imagen Reel iOS

Aplicación iPadOS de una sola pantalla para cargar imágenes desde la fototeca, verlas en un único reel vertical y procesarlas localmente.

## Estado actual

- Destino exclusivo: iPadOS 16.0 o posterior.
- Un único reel vertical.
- Selección múltiple desde Fotos.
- Procesamiento local con Core Image: autoajuste de color y exposición, límite de 4096 px en el lado mayor para conservar detalle en el zoom y exportación JPEG de alta calidad.
- Extracción de piezas con Vision en iPadOS 17 o posterior: cada instancia detectada se convierte en una máscara transparente.
- Selección por toque: la pieza tocada se muestra aislada al frente y el resto de la imagen queda desenfocado detrás.
- El análisis del toque se ejecuta en segundo plano para mantener la interfaz disponible y mostrar su progreso.
- Botón Inicio para vaciar el reel y comenzar una nueva carga.
- Zoom con gesto de pinza, paneo y selección sobre la coordenada de la imagen original; el botón `1x` restaura la vista.
- El análisis comienza automáticamente al cargar la imagen; no hace falta pulsar una varita.
- Botón visible `Nueva prueba` para borrar el reel y volver a la pantalla inicial.
- La selección ejecuta primero una segmentación guiada en una región local alrededor del toque; así evita que una máscara global del asiento arrastre también el roller, cables o tornillos vecinos.
- Panel `Contexto V14` para registrar ubicación del conjunto, sistema y pieza solicitada; el resultado muestra una confianza de selección y pide contexto adicional cuando la evidencia es baja.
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

## Alcance del motor

La versión actual combina la máscara de instancias de Vision con una pasada guiada por punto en tres regiones locales y contornos interactivos como respaldo. Esto mejora el aislamiento de una pieza dentro de una asamblea, pero no asigna todavía nombres de ingeniería como “actuador”, “roller” o “tornillo”. El panel contextual V14 fusiona la evidencia visual con los datos que proporciona el técnico; no reemplaza todavía un modelo aeronáutico entrenado.

La integración futura de MobileSAM/Core ML, MobileNetV2 y un modelo de contexto debe incluir el archivo de licencia de código y de pesos de cada modelo. El nombre de un repositorio open source no alcanza por sí solo para autorizar la redistribución comercial de todos sus checkpoints.

El zoom es una ayuda para que el usuario pueda seleccionar piezas pequeñas; no inventa detalle que no exista en la fotografía. La selección se ejecuta en segundo plano y las coordenadas se convierten nuevamente al espacio de la imagen, incluso cuando la vista está ampliada o desplazada.
