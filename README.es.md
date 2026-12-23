<div align="center">

<img src="docs/images/icon.png" width="128" alt="Meeting Me">

# Meeting Me

**Traducción bilingüe local ultrarrápida y copiloto IA nativo para Mac — 100 % Swift, cero suscripciones.** ✨

Traducción local casi humana · Transcripción GPU en vivo · Micro-RAG local · Preguntas con búsqueda web · Alternativa gratis a Cluely 🚀

**🌍 Traducción local casi humana · 💸 $0 Suscripción · 🕵️ Modo oculto gratis · 📚 RAG local modular · 🌐 Búsqueda web en vivo · ⚡ App Mac nativa ligera**

![macOS](docs/images/badges/macos.svg)
![Swift](docs/images/badges/swift.svg)
![MLX](docs/images/badges/mlx.svg)
![Free](docs/images/badges/free.svg)
![Keychain](docs/images/badges/keychain.svg)
[![Download](docs/images/badges/download.svg)](https://github.com/mneves75/Meeting-Me/releases/latest)

[English](README.md) · [简体中文](README.zh-CN.md) · [Français](README.fr.md) · Español · [✨ Funciones](#recorrido-completo-de-funciones) · [🚀 Inicio rápido](#inicio-rápido) · [📖 Guía completa](GUIDE.es.md)

<br>

<img src="docs/images/panel.png" width="700" alt="Panel flotante de Meeting Me en modo oculto mostrando transcripción bilingüe, botón RAG activado, respuesta con código Python y citas RAG">

</div>

**[v2.9.1](SECURITY.md)** · Antes de indexar en línea, confirma el destino de cada proyecto y de las reuniones anteriores. Esto incluye Ollama remoto y los índices antiguos. Si cambia la dirección, vuelve a confirmar. La búsqueda web automática está desactivada de forma predeterminada.

## Chat flotante · v2.9.1 (build 24)

Abre **Chat flotante** en la barra lateral o el menú de Meeting Me. El modelo predeterminado es **Codex App Server · `gpt-6.3-astra` · `medium`** (requiere Codex 0.179 o posterior); el selector inferior cambia a cualquier ruta habilitada en **Ajustes → Modelos** (CLI local, Ollama/endpoint compatible con OpenAI, OpenAI, Anthropic, Gemini, etc.). Escribe o pega texto y **hasta 4 imágenes** con **⌘V** (cada una se convierte en JPEG de hasta 1600 px), revisa las miniaturas y envía con **⌘↩**. Los botones **Explicar concepto**, **Resumir diapositiva** y **Traducir a PT-BR** rellenan el prompt. El botón de plegar convierte el panel en una barra compacta de una fila; se expande automáticamente mientras llega la respuesta en streaming y vuelve a plegarse al terminar.

**Contexto explícito:** no se adjuntan datos de reunión por defecto. Los botones **Región**, **Ventana**, **RAG** y **Transcripción** añaden contexto solo al mensaje actual, con insignias visibles: captura manual de una región o ventana, un proyecto RAG local indexado (el chat usa solo embeddings Local GGUF y rerank integrado), o hasta las últimas 24 líneas de transcripción (máx. 8.000 caracteres). Esas selecciones se limpian tras un envío correcto; las capturas y documentos solo se envían al proveedor elegido cuando los seleccionas. El chat conserva hasta 10 intercambios completos en 48.000 bytes UTF-8, no se guarda en los archivos de reunión y requiere un proveedor autenticado. La ventana puede verse al compartir pantalla; no hay garantía de invisibilidad.

Durante la grabación, usa **Finalizar reunión** para detenerla y mantener el chat abierto. Nuevo chat también borra el historial de deshacer. Cancelar no retira los datos ya enviados al proveedor.

Sigue una reunión de dos horas en otro idioma con subtítulos fluidos, retrocede si te pierdes una frase y pulsa un atajo cuando te toque hablar: Meeting Me entiende toda la conversación, consulta bajo demanda tu **base de conocimiento Micro-RAG local (documentos + reuniones pasadas)** y redacta una respuesta natural lista para decir en voz alta 💬 Al colgar, el audio por pistas, la transcripción horodatada y el resumen se quedan en tu Mac.

**¡Todo puede funcionar 100 % sin conexión y gratis!** Combina **Apple Speech** o **MLX en GPU**, **`Hy-MT3 1.8B` local (GPU Metal, sin Ollama)**, **Ollama** o **Traducción sin conexión de Apple**, **RAG local GGUF (`Qwen3-Embedding-0.6B`) / Ollama** y **Ollama LLM**: cero facturas de API, cero cuotas mensuales y cero bots en la llamada. Incluye interfaz nativa en **español, inglés, francés y chino simplificado** (si tu idioma de macOS no está entre los cuatro, usa **inglés** automáticamente), con un idioma de respuesta IA (`{targetlanguage}`) independiente.

---

## 🌍 Traducción bilingüe local de altísimo rendimiento — Muy superior a Teams y Google Meet

La traducción integrada de **Microsoft Teams**, **Google Meet** o **Zoom** suele ser literal, se corta a mitad de frase y acumula retraso. Meeting Me emplea un motor de traducción en tiempo real profundamente optimizado:

- **Motor en flujo con unión inteligente de frases:** segmentación en vivo con `NaturalLanguage`, unión automática de fragmentos cortados, protección de abreviaturas y **corte configurable en comas/puntos y coma** (`, ， ; ；`) para tramos largos sin punto conservando el final incompleto para unirlo con el siguiente segmento. Cada frase terminada se fija al instante sin retraducciones innecesarias y la vista previa en vivo se centra solo en la **frase actual**.
- **`Hy-MT3 1.8B` nativo en un clic (GPU Metal, sin Ollama):** descarga, sigue el progreso o elimina **Hy-MT3 1.8B (Q4_K_M, 1,35 GB)** directamente en **Ajustes → Traducir**. Funciona con `llama-server` Metal bajo demanda en **macOS 15.0+ y 26.0+**, cubre **102 idiomas** con detección automática del idioma de origen (solo eliges el idioma de destino), se precalienta automáticamente y libera memoria al quedar inactivo o al salir.
- **Precisión cercana a la traducción humana en motores locales y cloud:** combina este motor con **Hy-MT3 1.8B** local, **Ollama** (p. ej. **Hy-MT3 7B** o **TranslateGemma 4B**), **Traducción sin conexión de Apple** (macOS 26.0+) o motores cloud (**Google Live Translate**, **Google Translate**, **DeepL**) para subtítulos naturales **prácticamente a nivel de traducción humana**, 100 % privados y gratuitos.

---

## 🔥 ¿Por qué Meeting Me en lugar del carísimo Cluely?

[Cluely](https://cluely.com/pricing) es muy caro — especialmente su modo oculto (**Pro + Undetectability**), que cuesta **$249.99**! 💸

Meeting Me incluye gratis protección al compartir pantalla, transcripción local en GPU Apple Silicon, subtítulos bilingües, base documental Micro-RAG modular, prompts editables y asistente IA con contexto completo en una app Mac nativa ligera por **$0**.

| Lo que te importa | Meeting Me 2.0 ✨ | [Planes de Cluely](https://cluely.com/pricing) |
| --- | --- | --- |
| 🕵️ Modo oculto y protección | **¡100 % gratis e integrado!** Protección de captura (`sharingType = .none`), ocultación breve, paso de clic y retención, icono del Dock, atajos globales | Muy caro — el modo oculto (**Pro + Undetectability**) cuesta **$249.99** |
| 📚 Base documental Micro-RAG local | **Integrado y desactivable.** Indexa carpetas completas (PDF/DOCX/MD/Código) + reuniones pasadas con GGUF local, Ollama o APIs con rerank de 3 niveles | Limitado en Starter |
| ⏱️ Reuniones largas y preguntas sin fin | **Gratis, sin cuotas locales ni límites de minutos** | Starter limita respuestas IA y notas |
| 🧠 Libertad total de modelos | **Tú decides:** 100 % local gratis o tus claves en **12 proveedores IA** y **14 motores STT** | Atado a planes mensuales |
| ✍️ Prompts e idioma de respuesta | **Edita cada botón y prompt**, con `{targetlanguage}` independiente y conmutación arrastrando modelos | Valores alojados por defecto |
| 🔐 Privacidad y cero procesos residuales | **Bóveda única en el Llavero de macOS**, archivos locales, cero bots y cero procesos en segundo plano al salir | Procesamiento en la nube |

> 💡 La protección de ventana depende de macOS y de tu app de videollamadas, por lo que no puede garantizar invisibilidad total en todas las grabaciones o al compartir pantalla completa. Compruébalo siempre desde el lado receptor.

---

## ⚡ Arquitectura nativa Mac ultraligera

Escrito en **Swift, SwiftUI, AppKit, Core Audio, SQLite3 FTS5 y Accelerate vDSP** en solo **~19 MB** — cero Electron, cero pesos incluidos, cero dependencias externas de RAG y **cero procesos residuales** al cerrar o salir de la app.

- **Todo bajo demanda:** si solo usas Apple Speech, no necesitas Python, `uv` ni `llama-server`. Para MLX o RAG local GGUF, Meeting Me descarga automáticamente `uv` oficial o `llama-server` Metal con barra de progreso en tiempo real (etapa + MB/MB).
- **Módulo RAG completamente aislado:** al apagar el interruptor general de RAG, usa **0 procesos y 0 MB de RAM**.

| Necesidad de transcripción | Motores compatibles |
| --- | --- |
| 🏃 Listo al instante | **Apple Speech (`SpeechAnalyzer`)** — paquetes sin conexión macOS 26.0+ con detección automática |
| 🚀 Máxima velocidad GPU Apple Silicon | **MLX** — **Nemotron 3.5**, **Qwen3-ASR 0.6B**, **Qwen3-ASR 1.7B** (instala `uv` independiente + Python 3.12 aislado automáticamente) |
| 🧩 Aceleración del sistema | **Core ML** — **Nemotron 3.5** |
| ☁️ Nube y autoalojado | **Deepgram (Streaming Nova-3)**, **Soniox (Streaming)**, **OpenAI Whisper**, **Groq**, **ElevenLabs (Scribe v2)**, **Azure Speech**, **IBM Watson**, **NVIDIA Riva / NIM**, **Google Cloud** y **whisper.cpp** local |

📊 **Prueba real en M1 Max:** en un clip de inglés de 6,02 s, Nemotron precalentado tardó una mediana de **0,24 s en MLX** y **1,42 s en Core ML**.

🛡️ **Respaldo automático:** si un motor en la nube falla, cada pista cambia automáticamente a tu modelo local de respaldo (y luego a Apple Speech en macOS 26+) reproduciendo hasta 60 s de audio pendiente.

<p align="center"><img src="docs/images/settings-speech.png" width="820" alt="Pestaña Settings Speech con MLX Nemotron 3.5, servicios STT en línea y respaldo local"></p>

---

## ✨ Recorrido completo de funciones

### 01 · 🎙️ Espacio previo a la reunión, doble pista y WebRTC AEC3

Elige entre **Online Meeting** (audio del sistema + micrófono separados), **In-Person** (solo micrófono) o **Live Translate** (solo audio del sistema). Al usar altavoces, activa la **cancelación de eco WebRTC AEC3** integrada sin bajar el volumen ni interferir con Zoom/Teams. Configura tu **proyecto RAG**, notas de contexto y archivos adjuntos antes de pulsar **Start Meeting**.

<p align="center"><img src="docs/images/home.png" width="820" alt="Pantalla principal Meeting con modos de audio, WebRTC AEC3, barra RAG y contexto de reunión"></p>

---

### 02 · 🎬 Modo Subtítulos bilingües independiente (`Live Translate`)

¿Clases, charlas o vídeos en otro idioma? Activa **Captions Mode** para una barra flotante bilingüe con **tamaño de fuente y líneas independientes** del modo Reunión, opción de **traducción continua en línea sin saltos de línea** para leer más rápido, opacidad, tema oscuro/claro y opción **sin guardado en Historial**. Compatible con **Hy-MT3 1.8B** (GPU Metal local, macOS 15+), **Apple sin conexión** (macOS 26.0+), **Google Live Translate**, **Google Translate**, **DeepL** y **Ollama** local.

<p align="center"><img src="docs/images/subtitles.png" width="760" alt="Barra flotante independiente de subtítulos bilingües"></p>

---

### 03 · 📚 Base documental Micro-RAG local modular *(Nuevo en v2.0)*

Convierte tus especificaciones, carpetas de proyecto, CV, código y reuniones anteriores en una base de conocimiento privada — aislada en el módulo Swift `MeetingMeRAG` y controlada mediante un interruptor general ON/OFF.

<p align="center"><img src="docs/images/documents.png" width="820" alt="Pestaña Documents Micro-RAG con modelo Qwen3-Embedding-0.6B, reuniones pasadas, proyectos indexados y prueba de búsqueda desplazable"></p>

- **Interruptor RAG bajo demanda en reunión (`📚 RAG ▾`):** junto a `🌐 Web`, Meeting Me **solo consulta tus documentos cuando activas `RAG`**. Despliega el menú protegido por el modo oculto para cambiar de proyecto o incluir reuniones pasadas y revisa citas desplegables **`Cited N knowledge excerpts`** bajo cada respuesta.
- **Escaneo manual de cambios (sin monitores en segundo plano):** cero procesos `FSEvents` residentes. Pulsa **Scan File Changes** para detectar archivos añadidos, modificados o eliminados (borrando vectores obsoletos), carpetas ausentes y cambios de tamaño de bloque.
- **Prueba de búsqueda con desplazamiento completo:** prueba consultas en **Documents** y lee el **texto completo sin recortes** de cada fragmento dentro de una caja con barra de desplazamiento, conteo de caracteres, puntuación y copia en un clic.
- **Bases SQLite aisladas por modelo:** guardadas en `~/Documents/Meeting Me/Embedding/<modelo>/projects/<uuid>.sqlite` + `_meetings.sqlite`, impulsadas por **SQLite3 FTS5 + Accelerate vDSP SIMD**.

#### Modelos Embedding, tamaño de bloques y Rerank de 3 niveles

<p align="center"><img src="docs/images/rag-models.png" width="680" alt="Ventana Embedding & Rerank Settings con tamaño de bloque recomendado, GGUF local, Ollama y APIs en línea"></p>

- **3 rutas de Embedding:** **Local sin conexión GGUF** (`Qwen3-Embedding-0.6B`, `BGE-M3`, `Nomic Embed Text v1.5` o `.gguf` propio vía `llama-server` Metal con descarga automática tras 5 min de inactividad), **Ollama local** (`/api/embed`) y **APIs en línea** (reutiliza solo los proveedores ya configurados en **Settings → Keys** con escaneo en vivo y sonda de dimensiones).
- **Tamaño de bloque óptimo por modelo (`400–8000` car.):** `1,400` por defecto con botón **`Rec. XXXX`** adaptado al modelo activo (`1,400` Qwen3 / BGE-M3 / OpenAI small, `1,000` Nomic v1.5, `1,600` Gemini, `1,800` OpenAI large, `900` NVIDIA nv-embedqa), ajustes rápidos `800 / 1400 / 2400 / 4000` y selector fino.
- **Rerank en 3 niveles con protección de 1,2 s:** **L0 RRF integrado** (`< 1 ms`), **L1 API en línea** (OpenRouter, NVIDIA NIM, Jina AI, Voyage AI, Cohere, Compatible) y **L2 GGUF local** (`BGE Reranker v2 M3`), con respaldo instantáneo a L0 si supera el límite de tiempo.

---

### 04 · 🤖 Asistente IA con contexto, visión de pantalla y 12 proveedores

- **Acciones rápidas y atajos:** **Question**, **Answer**, **Recap**, **Follow-up** y **Custom**, más **captura de pantalla o área** con Markdown limpio y bloques de código copiables en un clic.
- **Búsqueda web por reunión (`🌐 Web`):** búsqueda oficial en **DeepSeek, Gemini, OpenAI, Anthropic y OpenRouter**, reiniciada al finalizar la llamada.
- **12 proveedores IA con prioridad por arrastre:** **OpenAI, Anthropic (Claude), Gemini, DeepSeek, OpenRouter, Groq, NVIDIA NIM, LiteLLM, Sidrune, 9Router, AgentRouter** y cualquier servidor **compatible con OpenAI (incluido Ollama)**.

<p align="center"><img src="docs/images/settings-models.png" width="820" alt="Pestaña Settings Models con proveedores IA y orden de prioridad por arrastre"></p>

---

### 05 · 📂 Reproducción sincronizada tipo letras, importación e historial limpio

Revisa reuniones o importa audio/vídeo en **History**: **reproducción sincronizada tipo letras**, forma de onda alineada, **eliminación por lotes** y carpetas separadas `Settings/`, `Meetings/` y `Embedding/`. Los resúmenes automáticos usan solo la transcripción original.

<p align="center"><img src="docs/images/history.png" width="820" alt="Detalle de reunión en History con forma de onda, transcripción sincronizada y resumen"></p>

---

### 06 · 🕵️ Modo oculto gratis, personalización y actualizador GitHub

- **Modo oculto reforzado y paneles a medida:** fuerza `sharingType = .none` en todas las ventanas, menús emergentes, hojas y selectores de archivos, con **icono del Dock personalizable** (Normal / Oculto), ocultación de barra de menú, paso de clic, ocultación breve, **fuentes y líneas independientes entre modo Reunión y modo Subtítulos**, opción de **traducción continua sin saltos de línea** y cierre silencioso por inactividad.
- **Actualizador automático integrado *(v2.0)*:** comprueba e instala la última versión de GitHub desde **Settings → General**, con verificación **SHA-256 + Bundle ID + `codesign --verify --deep --strict`**, sustitución atómica con reversión segura y reinicio automático.

<p align="center"><img src="docs/images/settings-panel.png" width="820" alt="Pestaña Settings Panel: tema, opacidad, tamaños de fuente independientes y capturas"></p>
<p align="center"><img src="docs/images/settings-general.png" width="820" alt="Pestaña Settings General: idioma de interfaz, idioma de respuesta {targetlanguage} y cierre automático"></p>
<p align="center"><img src="docs/images/settings-updates.png" width="820" alt="Sección inferior Settings General: icono Dock, interruptor RAG y actualizaciones v2.0"></p>

---

## 🚀 Inicio rápido

Requiere un Mac **Apple Silicon** con **macOS 15.0+ (Sequoia)**. *(Apple Speech `SpeechAnalyzer` y la traducción sin conexión de Apple requieren macOS 26.0+; macOS 15 admite por completo la traducción local **Hy-MT3 1.8B** GPU Metal, MLX, Core ML, Whisper, ASR en la nube, Google/DeepL/Ollama/Google Live Translate, WebRTC AEC3, Micro-RAG, actualizador automático y modo oculto.)*

### Opción 1 · Descargar app precompilada *(sin Xcode)*

1. Descarga [`MeetingMe-v2.9.1-arm64.zip`](https://github.com/mneves75/Meeting-Me/releases/tag/v2.9.1).
2. Comprueba el ZIP con el archivo `.sha256` adjunto.
3. Descomprime el ZIP, mueve `Meeting Me.app` a `/Applications` y abre la aplicación.

### Opción 2 · Compilar desde el código fuente

```sh
./scripts/build.sh
open "dist/Meeting Me.app"
```

Consulta [📖 GUIDE.es.md](GUIDE.es.md) para Core ML, AEC3, detalles de RAG, solución de problemas MLX/`uv` y atajos.

---

## 🔐 Privacidad y seguridad ante todo

- **Llavero de macOS (Keychain):** todas las claves API y cuentas de servicio de Google Cloud se cifran en una bóveda única (`local.meetingme.desktop`), nunca en texto plano.
- **Tus archivos son tuyos:** `~/Documents/Meeting Me/{Settings, Meetings, Embedding}` — cero telemetría, cero bots en la llamada y **cierre síncrono de todos los procesos locales (`llama-server`, `mlx_worker.py`) al salir**.
- Obtén el consentimiento de los participantes y respeta las normas de tu reunión, examen o entrevista.
