# Meeting Me — Guía completa de uso y desarrollo

[简体中文](GUIDE.md) · [English](GUIDE.en.md) · [Français](GUIDE.fr.md) · Español · [← Volver al README](README.es.md)

**[v2.9.1](SECURITY.md)** · Antes de indexar en línea, confirma el destino de cada proyecto y de las reuniones anteriores. Esto incluye Ollama remoto y los índices antiguos. Si cambia la dirección, vuelve a confirmar. La búsqueda web automática está desactivada de forma predeterminada.

## Chat flotante · v2.9.1 (build 24)

Abre **Chat flotante** en la barra lateral o el menú de Meeting Me. El modelo predeterminado es **Codex App Server · `gpt-6.3-astra` · `medium`** (requiere Codex 0.179 o posterior); el selector inferior cambia a cualquier ruta habilitada en **Ajustes → Modelos** (CLI local, Ollama/endpoint compatible con OpenAI, OpenAI, Anthropic, Gemini, etc.). Escribe o pega texto y **hasta 4 imágenes** con **⌘V** (cada una se convierte en JPEG de hasta 1600 px), revisa las miniaturas y envía con **⌘↩**. Los botones **Explicar concepto**, **Resumir diapositiva** y **Traducir a PT-BR** rellenan el prompt. El botón de plegar convierte el panel en una barra compacta de una fila; se expande automáticamente mientras llega la respuesta en streaming y vuelve a plegarse al terminar.

**Contexto explícito:** no se adjuntan datos de reunión por defecto. Los botones **Región**, **Ventana**, **RAG** y **Transcripción** añaden contexto solo al mensaje actual, con insignias visibles: captura manual de una región o ventana, un proyecto RAG local indexado (el chat usa solo embeddings Local GGUF y rerank integrado), o hasta las últimas 24 líneas de transcripción (máx. 8.000 caracteres). Esas selecciones se limpian tras un envío correcto; las capturas y documentos solo se envían al proveedor elegido cuando los seleccionas. El chat conserva hasta 10 intercambios completos en 48.000 bytes UTF-8, no se guarda en los archivos de reunión y requiere un proveedor autenticado. La ventana puede verse al compartir pantalla; no hay garantía de invisibilidad.

Durante la grabación, usa **Finalizar reunión** para detenerla y mantener el chat abierto. Nuevo chat también borra el historial de deshacer. Cancelar no retira los datos ya enviados al proveedor.

Asistente de reuniones nativo para macOS creado con SwiftUI, AppKit, Core Audio, Speech, Translation, Core ML, WebRTC AEC3 y ScreenCaptureKit. Requiere **macOS 15.0 (Sequoia)** o posterior en **Apple Silicon**; **macOS 26.0+** habilita de forma nativa Apple Speech (`SpeechAnalyzer`) y la traducción sin conexión de Apple en segundo plano, y **macOS 26.4+** aplica automáticamente la estrategia de baja latencia.

## Inicio y compilación

Haz doble clic en `dist/Meeting Me.app`. Para inspeccionar el código fuente en Xcode, abre `Package.swift`. Para el uso diario, abre siempre el paquete `.app` para que macOS reconozca las descripciones de permisos.

```sh
# Opcional: habilitar Nemotron 3.5 (Core ML) en Apple Silicon
./scripts/enable-nemotron.sh

# Opcional: compilar la librería estática WebRTC AEC3 integrada (requiere Rust / cargo)
./scripts/build-aec3.sh

# Compilación local
./scripts/build.sh
open "dist/Meeting Me.app"
swift test -j 6
```

La compilación base no depende de paquetes de terceros. Las compilaciones opcionales incluyen FluidAudio y WebRTC AEC3 en Rust puro (`sonora`) junto con sus licencias. El icono verde predeterminado se genera con `scripts/icon.swift`. En **Ajustes → General / Panel** puedes elegir iconos distintos del Dock para modo normal y modo oculto.

Todas las claves API se guardan cifradas en una sola entrada del Llavero de macOS (`vault.v1` bajo el servicio `local.meetingme.desktop`). Con firma local de certificado el acceso se conserva entre versiones; al actualizar una versión ad-hoc con claves previas, aparece un aviso único antes de la solicitud del Llavero («Permitir siempre»).

## Revisión previa a la reunión

1. En **Audio**, elige Reunión en línea, Presencial o Traducción en vivo. Ponte auriculares y pulsa **Probar audio** para verificar ambos niveles; si usas altavoces del Mac, activa **Cancelación de eco (WebRTC AEC3)** en la fila de configuración de Reunión en línea.
2. En **Voz**, configura por separado el idioma del sistema y del micrófono. El selector solo muestra motores locales y servicios STT en línea que estén **configurados y activados**; usa **`+ Añadir STT en línea`** para configurar y habilitar motores en la nube.
   - **Apple Speech** (macOS 26.0+): selección manual o código de idioma. En Automático, Qwen3-ASR 0.6B local detecta el idioma en los primeros segundos y envía el audio original al paquete sin conexión correspondiente de Apple.
   - **STT en línea**: **Deepgram** (streaming WebSocket en tiempo real con `language=multi`), **Soniox** (streaming en tiempo real), **OpenAI Whisper**, **Groq**, **ElevenLabs** (Scribe v2), **Azure Speech** (Fast Transcription), **IBM Watson**, **NVIDIA Riva / NIM**, **Google Cloud** y **whisper.cpp** local.
3. En **Traducir**, el modo en línea traduce el audio del sistema por defecto (con opción para texto del micrófono); Presencial traduce el micrófono; Google Live solo recibe audio del sistema. Admite **Apple sin conexión** (macOS 26.0+), **Google Live Translate**, **Google Traductor**, **DeepL** y **Ollama** local. Se pueden importar hasta dos archivos JSON de cuenta de servicio de Google.
4. **Claves** y **Modelos** funcionan mediante menús de adición bajo demanda:
   - En **Claves**, pulsa **`+ Añadir clave`** para configurar solo los servicios que uses. Las claves IA se validan contra la lista de modelos antes de guardarse. OpenAI, Groq y NVIDIA comparten automáticamente su clave con Whisper, Groq STT y NVIDIA Riva. La transcripción con Riva solo envía la clave de NVIDIA a subdominios de nvidia.com por HTTPS. NIM, la generación de embeddings y la reordenación de resultados pueden enviar la misma clave a una URL personalizada. Usa solo direcciones HTTPS de confianza.
   - En **Modelos**, pulsa **`+ Añadir modelo`** entre **12 proveedores IA** (**OpenAI, Anthropic (Claude), Gemini, DeepSeek, OpenRouter, Groq, NVIDIA NIM, LiteLLM, Sidrune, 9Router, AgentRouter** y **Compatible OpenAI de terceros**), marca uno o varios modelos (o escribe un ID manual) y **arrastra y suelta** para ordenar la prioridad.
   - **Búsqueda web por reunión (`🌐 Web`)**: búsqueda web oficial en **DeepSeek, Gemini, OpenAI, Anthropic** y **OpenRouter**, activa solo durante la reunión actual.
5. En **General** o **Prompts**, elige un **idioma de respuesta predeterminado** independiente del idioma de la interfaz, inyectado mediante la variable `{targetlanguage}`. Si editas un prompt sin `{targetlanguage}`, tu instrucción anula la variable.
6. Adjunta notas o documentos (PDF, Word, RTF, Markdown, código, texto plano) en la pantalla de inicio y confirma el consentimiento de los participantes antes de grabar.

Documentación STT: [Google Multilingüe](https://docs.cloud.google.com/speech-to-text/docs/v1/enable-language-recognition-speech-to-text), [Deepgram Nova-3](https://developers.deepgram.com/), [Groq Speech to Text](https://console.groq.com/docs/speech-to-text) y [Soniox](https://docs.soniox.com/stt/concepts/language-identification).

## Transcripción local

- Apple Speech (macOS 26.0+), Soniox y Deepgram transcriben en streaming continuo. Google Cloud, Groq, OpenAI Whisper, ElevenLabs, Azure Speech, IBM Watson, NVIDIA Riva y Whisper local segmentan por pausas (~4 s).
- Whisper local se conecta a un servidor whisper.cpp `whisper-server` (por defecto `http://127.0.0.1:8080/inference`, compatible con Metal).
- Nemotron Core ML usa el [modelo multilingüe Core ML de FluidAudio](https://huggingface.co/FluidInference/Nemotron-3.5-ASR-Streaming-Multilingual-0.6b-CoreML) (1120 ms en `~/Meeting Me/Models`), compartido entre ambas pistas y reuniones sucesivas.
- La opción [Nemotron 3.5 MLX de 8 bits](https://huggingface.co/mlx-community/nemotron-3.5-asr-streaming-0.6b-8bit) se ejecuta en la GPU Apple mediante MLX (instálalo desde Ajustes → Voz o `scripts/install-mlx.sh`; entorno Python aislado en `~/Meeting Me/Runtime/mlx`).
- **Prueba en M1 Max**: con el mismo clip inglés de 6,02 s en bloques de 100 ms, la mediana en caliente fue de **1,42 s en Core ML** y **0,24 s en MLX** (incluyendo comunicación con Python).
- [Qwen3-ASR 0.6B](https://huggingface.co/mlx-community/Qwen3-ASR-0.6B-8bit) y [Qwen3-ASR 1.7B](https://huggingface.co/mlx-community/Qwen3-ASR-1.7B-8bit) en MLX de 8 bits muestran vistas previas cada ~2 s y confirman en pausas o ~12 s.

## Respaldo automático de transcripción

Selecciona un modelo local de respaldo en **Ajustes → Voz → Transcripción de respaldo** (Nemotron MLX por defecto). Si un servicio en la nube falla, Meeting Me cambia automáticamente al respaldo local (Google prueba primero su segunda cuenta) y en macOS 26.0+ finalmente a Apple Speech. Los silencios y respuestas vacías normales nunca provocan cambios falsos. Cada pista reenvía hasta los últimos 60 s de audio pendiente.

## Dispositivos y diagnóstico de silencio

Usa **Ajustes → Audio → Probar audio** con el micrófono ya activo en el navegador. El modo predeterminado sigue los cambios de dispositivo de macOS. Tras ~6 s de muestras en cero en el micrófono, el panel ofrece cambiar el modo de captura. Sistema y micrófono se reconectan por separado.

## Ventanas, atajos y modo oculto

| Atajo predeterminado | Acción |
| --- | --- |
| ⌃⌥M | Ocultar o mostrar ventanas |
| ⌃⌥H | Ocultar brevemente el panel (4 s por defecto, personalizable) |
| ⌃⌥P | Activar/desactivar paso de clic |
| ⇧Esc | Mantener pulsado para invertir temporalmente el paso de clic |
| ⌃⌥R | Capturar un área de pantalla y enviar al instante (Esc / clic derecho cancela) |
| ⌃⌥1 a 5 | Ejecutar las 5 acciones de reunión de izquierda a derecha |
| ⌃⌥6 a 8 | Ejecutar las 3 acciones de captura de pantalla en orden |
| ⌘↩ | Enviar pregunta libre |

Haz clic derecho en el icono del Dock para abrir la ventana principal, volver al panel o salir del paso de clic. Los modos Reunión y Subtítulos tienen tamaños de fuente independientes y bloques de código proporcionales. El selector de modelo a la izquierda del campo de texto abre un panel flotante protegido; el botón `🌐 Web` activa la búsqueda web solo para la reunión actual.

El cierre automático por inactividad se configura en **Ajustes → General** (5 min por defecto + cuenta regresiva cancelable de 1 min); en modo oculto guarda en silencio sin abrir la ventana principal.

**Verifica siempre desde el lado receptor antes de compartir pantalla.** El modo oculto esconde el icono de la barra de menús, mantiene el Dock disfrazado (Launch por defecto), limpia los títulos de ventana y aplica `sharingType = .none` + `.transient` + `.ignoresCycle` a todas las ventanas, hojas (sheets), ajustes del panel y el selector flotante de modelos. La protección se reaplica de forma síncrona al cambiar de espacio, pantalla, despertar, abrir una hoja o desde **Reunión → Reaplicar protección de ventana**.

La [documentación de Apple sobre `NSWindow.SharingType.none`](https://developer.apple.com/documentation/appkit/nswindow/sharingtype-swift.enum/none) advierte que esta propiedad no garantiza bloquear todas las formas de captura. Compartir pantalla completa, grabar pantalla, duplicar pantalla y los cuadros de diálogo de archivos del sistema (`NSOpenPanel`/`NSSavePanel`) pueden seguir siendo visibles. Para máxima privacidad comparte solo una app o pestaña, o mantén oculto Meeting Me con `⌃⌥M`.

## Historial de reuniones

Haz clic en una fecha para plegar o desplegar; usa el **borrado por lotes** para eliminar varias reuniones a la vez. Por defecto solo se ocultan del historial conservando los archivos (elimina `.removed-from-history` para restaurar). Activa la Papelera en **Ajustes → General** para borrar también los archivos. Incluye reproducción sincronizada tipo letras, navegación con un clic, reproducción con doble clic, onda alineada y exportación a TXT UTF-8. Puedes importar audio o vídeo local desde la pantalla de inicio.

## Almacenamiento y solicitudes

- `~/Documents/Meeting Me/Settings` guarda ajustes y borradores; `~/Documents/Meeting Me/Meetings` guarda carpetas de reuniones con marca temporal al milisegundo. Las claves residen en el Llavero de macOS.
- Cada canal activo graba WAV mono a 16 kHz (~115 MB/hora) con escritura continua de transcripciones, traducciones y respuestas.
- Los resúmenes automáticos solo envían la transcripción original con marcas de tiempo (nunca tus preguntas privadas ni notas de contexto).

## Base documental local (Micro-RAG · v2.0)

- **Módulo independiente desactivable**: apagado por defecto (0 procesos, 0 memoria). Actívalo desde **Documentos** en la barra lateral; al desactivarlo libera todos los recursos al instante.
- **Aislamiento por Proyecto y Modelo**: guardado en `~/Documents/Meeting Me/Embedding/<modelo>/` (SQLite3 FTS5 + Accelerate vDSP, cero dependencias). Eliminar un proyecto elimina también sus bases vectoriales.
- **Embeddings y Rerank de 3 niveles**: GGUF local (`llama-server` Metal sin Python/`uv` + `Qwen3-Embedding-0.6B`), Ollama local (`/api/embed`) o API en línea; Rerank **L0 RRF integrado**, **L1 API en línea** o **L2 GGUF local** (`bge-reranker-v2-m3`) con respaldo automático a 1,2 s.
- **Reuniones pasadas y botón RAG flotante**: el botón **`📚 RAG`** junto a `🌐 Web` en el panel flotante solo consulta tus documentos y reuniones pasadas cuando está activado. Con un modelo de embedding en línea, la app pide confirmación antes de enviar las reuniones pasadas; las siguientes se envían al terminar.

## Actualizaciones automáticas desde GitHub (v2.0)

En **Ajustes → General → Actualizaciones**, comprueba las últimas versiones en GitHub (comprobación silenciosa cada 24 h, sin ventanas emergentes en modo oculto) y actualiza automáticamente con verificación SHA-256 y `codesign` (coloca primero `Meeting Me.app` en `/Applications`).

<a id="mlx-uv-troubleshooting"></a>
## Solución de problemas de `uv` para transcripción local MLX

Para mantener la app ligera, Meeting Me no incluye `uv`. Al descargar un modelo MLX, descarga `uv` bajo demanda desde GitHub (`astral-sh/uv`) con verificación SHA-256 en `~/Meeting Me/Runtime/bin/uv`. Después compara cada paquete de Python con la lista SHA-256 incluida en la app y se detiene si alguno no coincide. Si falla por red o proxy, instálalo manualmente y vuelve a intentar:

```sh
curl -LsSf https://astral.sh/uv/install.sh | sh
# o: brew install uv
```

## Verificación con Google Meet y pruebas de regresión

Prueba en una llamada vacía los cambios entre micrófono integrado y auriculares, y valida el uso compartido de pantalla (completa, ventana y pestaña) en cada modo.

```sh
swift test -j 6
MEETING_TEST_PCM=/absolute/path/sample.pcm swift test -j 6
MEETING_TEST_NEMO=1 MEETING_TEST_PCM=/absolute/path/sample.pcm swift test --filter testLocalSpeechIntegration
MEETING_TEST_PCM=/absolute/path/sample.pcm MEETING_BENCH_PCM=/absolute/path/sample.pcm swift test -c release -j 6
```

Las compilaciones Debug incluyen un diagnóstico de hardware explícito (`open -n "dist/Meeting Me.app" --args --local-audio-check /absolute/path/report.log`, con opciones `--english`, `--screen-audio`, `--switch` y `--compare-mics`). Úsalo solo en entornos donde esté permitido grabar.
