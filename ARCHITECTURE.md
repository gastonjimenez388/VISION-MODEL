# Arquitectura propuesta para VISION MODEL

## Objetivo

Separar cada pieza visible de una fotografía técnica —incluidas piezas pequeñas, cables, tornillos y componentes parcialmente ocultos— mediante una interacción asistida por el usuario. El resultado esperado es una máscara por instancia, un recorte transparente y una vista con la pieza elegida en primer plano.

## Pipeline por etapas

1. **Entrada y pirámide de imagen**
   - Conservar la orientación y la imagen fuente.
   - Crear una versión de trabajo de hasta 4096 px para el primer prototipo.
   - Evolucionar a tiles/pyramid cache para que el zoom cargue solo la zona visible y no consuma toda la memoria del iPad.

2. **Propuestas automáticas**
   - Usar `VNGenerateForegroundInstanceMaskRequest` cuando está disponible.
   - Usar contornos, bordes, color local y conectividad como propuestas auxiliares.
   - No considerar una propuesta como verdad: una asamblea mecánica puede llegar agrupada en una sola instancia.

3. **Segmentación interactiva por instancia**
   - La implementación actual hace primero tres pasadas locales guiadas por el punto tocado. Esto evita que la máscara global de Vision devuelva una asamblea completa cuando el objetivo es un roller o un tornillo.
   - Toque o trazo positivo: píxeles que pertenecen a la pieza.
   - Toque o trazo negativo: píxeles de la pieza vecina que deben excluirse.
   - Refinar la máscara con afinidad de color/textura, bordes, distancia al trazo y suavidad morfológica.
   - Mantener la pieza seleccionada al frente y desenfocar el resto.

4. **Inventario y seguimiento**
   - Guardar una máscara independiente por pieza, no una sola máscara para toda la escena.
   - Evitar que piezas con contacto físico se fusionen por defecto.
   - Permitir “dividir”, “unir”, “agregar píxeles” y “quitar píxeles” antes de confirmar el recorte.

5. **Inteligencia contextual V14**
   - `SelectionContext` registra ubicación, conjunto y pieza solicitada.
   - `ContextualFusionEngine` combina la confianza visual con el contexto declarado y expone una confianza de selección.
   - `ContextEditor` implementa la primera versión de Dynamic Context Resolution: solicita contexto adicional cuando la evidencia es baja.
   - Esta capa todavía no inventa etiquetas aeronáuticas; identificación y aislamiento siguen siendo procesos separados.

6. **Clasificación opcional**
   - Para devolver nombres como actuador, roller, cable o tornillo hace falta un modelo entrenado con ejemplos del dominio.
   - El clasificador debe ejecutarse después de la segmentación y recibir el recorte/máscara, no la foto completa sin contexto.
   - Core ML es el destino de despliegue; los pesos deben incorporarse solo después de verificar licencia comercial y redistribución.

## Sobre ReLU y “autoaprendizaje”

ReLU es una función de activación interna de algunas redes. Puede ser útil dentro de un modelo, pero por sí sola no reconoce piezas ni mejora una máscara. No debe tratarse como una funcionalidad de usuario.

El iPad no debe cambiar silenciosamente los pesos del modelo con cada toque. La estrategia segura es guardar las correcciones como datos de sesión: imagen, máscara aceptada, trazos positivos/negativos y nivel de confianza. Esas correcciones pueden formar un conjunto de entrenamiento versionado y entrenarse fuera del dispositivo; luego se valida un nuevo modelo y se distribuye explícitamente. Así se conserva reproducibilidad, privacidad y control de licencias.

## Estado de este repositorio

- Implementado: reel, procesamiento local automático al cargar, segmentación guiada por toque en regiones locales, máscara de instancias Vision como respaldo, extracción al frente, fondo desenfocado, zoom/paneo, contexto V14, confianza de selección y botón Nueva prueba.
- Pendiente: MobileSAM/Core ML con pesos auditados, trazos positivos/negativos, edición manual de máscara, separación automática de piezas que se tocan, embeddings MobileNetV2, clasificación semántica, grafo de conocimiento y cache de tiles.
- Dependencias externas: ninguna. El código usa Vision, Core Image, UIKit y SwiftUI del sistema, y el código propio está bajo MIT.
