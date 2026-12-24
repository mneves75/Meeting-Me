# Meeting Me (`mneves75/Meeting-Me` — Presentation Stealth & Live Copilot Fork `v2.9.2`)

**Compartilhamento de tela.** Com o app visível, pressione **⌃⌥M** (ou o atalho configurado) e confira se as janelas sumiram antes de compartilhar. O Companion não pode restaurá-las. Encerre o compartilhamento antes de usar o atalho novamente. Prefira compartilhar apenas outra janela ou aba. O modo discreto e a transparência não impedem capturas.

**Screen sharing.** With the app visible, press **⌃⌥M** (or your configured shortcut) and verify the windows disappear before sharing. Companion cannot bring them back. Stop sharing before pressing the shortcut again. Prefer sharing only another window or tab. Stealth and transparency cannot prevent capture.

**v2.9.2 · PT-BR.** Mudar a pausa automática não esconde mais o aviso de que a captura da tela parou. No Companion, um único endereço de rede já não consegue ocupar todas as conexões. A transcrição Riva não envia a chave da NVIDIA a nomes de servidor com caracteres codificados. Veja o [histórico de mudanças](CHANGELOG.md).

**v2.9.2 · EN.** Changing auto-pause no longer hides the message that the screen capture stopped. In the Companion, a single network address can no longer take every connection. Riva transcription does not send the NVIDIA key to host names with encoded characters. See the [changelog](CHANGELOG.md).

**v2.9.1 · PT-BR.** O app pede confirmação antes de apagar uma chave salva. Na transcrição Riva, a chave da NVIDIA só é enviada a subdomínios de `nvidia.com` por HTTPS. O NIM, a geração de embeddings e a reclassificação de resultados podem enviar a mesma chave ao endereço personalizado que você configurar. Use apenas endereços HTTPS de confiança. Veja o [histórico de mudanças](CHANGELOG.md).

**v2.9.1 · EN.** The app asks before deleting a saved key. Riva transcription sends the NVIDIA key only to HTTPS subdomains of `nvidia.com`. NIM, embeddings and reranking can send the same key to a custom endpoint you configure. Use only trusted HTTPS endpoints. See the [changelog](CHANGELOG.md).

**v2.9.0 · PT-BR.** Pesquisa na web a partir da tela, com fontes. Na pesquisa manual, confira o texto e o destino antes de enviar. A pesquisa envia a consulta, o idioma e instruções fixas. A análise inicial do slide é separada e pode enviar a imagem e trechos da reunião. O modo automático vem desligado e pode só sugerir, consultar documentos locais ou pesquisar com um provedor escolhido. A análise de um slide anterior passa a ter esse aviso. Detalhes em [docs/SCREEN_RESEARCH_SPEC.md](docs/SCREEN_RESEARCH_SPEC.md).

**v2.9.0 · EN.** Web research from the screen, with sources. Manual research shows the query and destination before sending. Research sends the query, language and fixed instructions. The separate slide analysis can send an image and meeting excerpts. The automatic mode is off by default and can only suggest, look in local documents, or search with one chosen provider. An analysis of an earlier slide now says so. Details in [docs/SCREEN_RESEARCH_SPEC.md](docs/SCREEN_RESEARCH_SPEC.md).

**v2.8.1 · Português (Brasil).** Em **Ajustes → Geral**, escolha **Português (Brasil)**. A atualização traduz mais 756 textos, incluindo avisos sobre gravação, envio de áudio e exclusão de arquivos. O idioma das respostas da IA continua configurável separadamente.

**v2.8.1 · English.** Choose **Português (Brasil)** in **Settings → General** for Brazilian Portuguese labels and notices throughout the native app. The AI reply language is a separate setting.

**v2.8.0 · PT-BR.** O Companion no celular recebe só o que mudou, em fluxo comprimido, e a página não se move quando chega texto novo. Legendas longas e controles respondem mais rápido. O app continua oculto quando uma reunião termina de iniciar, e a observação de tela volta ao reabrir a janela principal. Medições em [docs/HILLCLIMB_V28_REPORT.md](docs/HILLCLIMB_V28_REPORT.md).

**v2.8.0 · EN.** The phone Companion receives only what changed, over a compressed stream, and the page does not move when new text arrives. Long captions and controls respond faster. The app stays hidden when a meeting finishes starting, and Screen Watch resumes when the main window reopens. Measurements in [docs/HILLCLIMB_V28_REPORT.md](docs/HILLCLIMB_V28_REPORT.md).

**Aparência · PT-BR.** Em 0%, o fundo e a borda desaparecem nos painéis de reunião, legendas e chat. Reduzir Transparência mantém o fundo opaco. Ocultar o ícone do Dock no modo discreto vale para todas as janelas. O macOS controla a lista de Forçar Encerrar.

**Appearance · EN.** At 0%, meeting, caption and chat panels have a clear background and no border. Reduce Transparency keeps the background opaque. The Stealth Dock preference applies across all windows. macOS controls the Force Quit list.

**Indexação online.** Confirme o destino de cada projeto e das reuniões passadas, inclusive em índices antigos e no Ollama remoto. Se o endereço mudar, o app pede nova confirmação.

**[v2.9.2](SECURITY.md)** · Before online indexing, confirm the destination for each project and for past meetings. This also applies to remote Ollama and older indexes. A new address requires fresh approval. Automatic web research is off by default.

## Floating Chat / Chat flutuante (v2.9.2 · build 25)

**PT-BR.** Abra **Chat flutuante** na barra lateral ou no menu do Meeting Me. O modelo padrão é **Codex App Server · `gpt-6.3-astra` · `medium`** (exige o Codex 0.179 ou mais recente); o seletor no rodapé permite trocar para qualquer rota habilitada em **Configurações → Modelos** (CLI local, Ollama/endpoint compatível, OpenAI, Anthropic, Gemini etc.). Digite ou cole texto e **até 4 imagens** com **⌘V** (cada uma vira JPEG de até 1600 px), confira as miniaturas e envie com **⌘↩**. Os atalhos **Explicar conceito**, **Resumir slide** e **Traduzir para PT-BR** preenchem o prompt. O botão de recolher transforma o painel em uma barra de uma linha; ela se expande automaticamente enquanto uma resposta chega em streaming e volta a recolher ao terminar.

**PT-BR — contexto explícito.** Nada de reunião é anexado por padrão. Os botões **Região**, **Janela**, **RAG** e **Transcrição** adicionam contexto só para a mensagem atual, com selos visíveis: captura manual de região ou de janela, um projeto RAG local indexado (o chat usa somente embeddings Local GGUF e rerank embutido), ou até as últimas 24 linhas da transcrição (máximo de 8.000 caracteres). Essas escolhas são limpas após um envio bem-sucedido; capturas e documentos só vão para o provedor selecionado quando você os seleciona. O chat mantém até 10 trocas recentes dentro de 48.000 bytes UTF-8, não grava conversas nos arquivos de reunião e exige um provedor autenticado. A janela pode aparecer em compartilhamentos de tela; não há garantia de invisibilidade.

**EN.** Open **Floating Chat** from the sidebar or Meeting Me menu. The default is **Codex App Server · `gpt-6.3-astra` · `medium`** (needs Codex 0.179 or later); the footer selector switches to any route enabled in **Settings → Models** (local CLI, Ollama/OpenAI-compatible endpoint, OpenAI, Anthropic, Gemini, etc.). Type or paste text and **up to 4 images** with **⌘V** (each becomes a JPEG up to 1,600 px), review the thumbnails and press **⌘↩**. Quick chips **Explain concept**, **Summarize slide**, and **Translate to PT-BR** fill the prompt. The collapse button turns the panel into a single-row bar; it expands automatically while a reply streams in and returns to the bar when done.

**EN — explicit context.** No meeting data is attached by default. **Region**, **Window**, **RAG**, and **Transcript** buttons add context only to the current message, with visible badges: a manual region or window capture, one indexed local RAG project (chat uses Local GGUF embeddings and built-in reranking only), or up to the last 24 transcript lines (max 8,000 characters). Those selections clear after a successful send; captures and documents go to the selected provider only when you choose them. Recent chat keeps up to 10 complete exchanges within 48,000 UTF-8 bytes, is not saved to meeting archives, and requires an authenticated provider. The floating panel can appear in screen shares; no invisibility guarantee.

**PT-BR.** Durante a gravação, use **Encerrar reunião** para parar sem fechar o chat. **Nova conversa** também limpa o histórico de desfazer. Cancelar não recupera o que já foi enviado ao provedor.

**EN.** While recording, choose **End meeting** to stop the meeting and keep the chat open. New chat also clears undo history. Cancelling cannot retract data already sent to the provider.

[Security, data handling and reporting](SECURITY.md) · [Privacy checks and limitations](docs/CHAT_PRIVACY_AUDIT.md)

> **Fork summary (`v2.9.2`, MIT):** Extended from [`Zonghang-FU/Meeting-Me`](https://github.com/Zonghang-FU/Meeting-Me) for browser-based proprietary presentations and live screen tasks on macOS 15+ / 27.4 arm64. See [CHANGELOG.md](CHANGELOG.md), [docs/HILLCLIMB_V28_REPORT.md](docs/HILLCLIMB_V28_REPORT.md), [docs/LIVE_SCREEN_CLI_SPEC.md](docs/LIVE_SCREEN_CLI_SPEC.md), [docs/PRESENTATION_MODE_SPEC.md](docs/PRESENTATION_MODE_SPEC.md), and [AGENTS.md](AGENTS.md).
>
> - **Floating Chat context controls (`v2.7.0`):** Multi-provider model selector with the Codex `gpt-6.3-astra`/`medium` default, up to 4 pasted images, manual region/window capture, opt-in local RAG project and recent transcript excerpts with visible badges, quick prompt presets, and a compact single-row bar that auto-expands during streaming.
>
> - **State machines and models:** The meeting, the windows, Screen Watch, the CLI transport and the companion stream are explicit state machines with TLA+ models in `specs/tla/`. `./init.sh --tla` checks them and checks that a deliberate mistake in each new model is caught.
> - **Companion stream (`v2.8.0`):** One gzip stream per browser, the full state once, then differences. A slow phone skips states instead of queueing them. Native `<dialog>` sign-in, `PT/EN`, light and dark, strict `textContent` rendering.
> - **CI & dependencies:** `.github/workflows/ci.yml` (`macos-26`) checks models and lint in one job and builds and tests in another, with actions and tools pinned by hash.
> - **Local CLI Runtimes:** First-class **Codex App Server** (`codex app-server --listen stdio://` with `~/bin/codex-auto home`, a new isolated thread per question without tools, servers or personal instructions, `0600` temp image cleanup, unconditional approval denial; needs Codex 0.179 or later) and **Pi CLI** (`pi --mode rpc`, sandboxed flags, multi-slash OpenRouter IDs, `non-ZDR` badges on DeepSeek and OpenCode Go with an opt-in block), both with real-time token streaming and cancel support.
> - **Live Screen Copilot (`v2.4.0`, `⌃⌥W`):** Event-driven `ScreenCaptureKit` watcher (**Window**, **Region/ROI**, or **Display**) using **`SCStream` 1 FPS + `dirtyRects` + 500ms settle heartbeat** (default) or optional **Discrete Snapshot 2.5s**, Apple Vision `VisualChangeGate` (dwell stabilization, cooldown, rolling 60s budget cap, flick-back dedup with 1-char token fidelity, adaptive `.low`/`.high` LOD), 3 switchable profiles (`Apresentação / Estudo`, `Assistente Geral de Tela`, `Revisão / Código`), rolling 10-keyframe RAM **Slide Timeline**, and **auto-pause on overlay hide (`⌃⌥M`)**.
> - **Native `pt-BR` & Presentation Study Actions:** `Explicar conceito`, `Pesquisar na web` (one-shot forced web search), and `Explicar slide` (`⌃⌥E`).
> - **Strict Zero-Focus `NSPanel` (`zeroFocus = true`):** Overlay & popovers never become key windows (`window.onblur` / `document.hasFocus()` protection), with `FirstMouseHostingView` for reliable single-click buttons, clean `.accessory` Dock policy (`hideDockIcon = true`), no Dock icon spoofing, and `⌃⌥F` to toggle typing on demand.
> - **Proactive Concept Watch (`ConceptWatcher`):** Automatically detects non-trivial terms in live presentation speech (`.both` and `.room` modes) and shows compact, dismissible concept cards with web research that shows the query and its destination first.
> - **Authenticated Local LAN Remote Companion:** Opt-in, zero-dependency HTTP/1.1 + SSE web app (`127.0.0.1:17890` default, optional `0.0.0.0` LAN bind) with ephemeral in-memory random token, QR code `#token=` fragment pairing, `HttpOnly; SameSite=Strict` cookies, strict XSS-free DOM rendering, live **Streaming Card + Cancel**, **Screen Insight Card + Dismiss/Analyze Now**, **Slide Timeline chips**, profile cycling, and free-text Q&A from a phone/iPad.
> - **macOS 15+ / 27.4 `ScreenCaptureKit` notice:** Chrome/Safari `getDisplayMedia()` uses `ScreenCaptureKit`, which can ignore `NSWindow.sharingType = .none` in full-display captures. When sharing your screen, share only a single tab/window — or hide the Mac overlay (`⌃⌥M`) completely (auto-pausing Screen Watch) and follow the session on your phone via the Remote Companion.
> - **Quick start:** `./init.sh` (models and tests), `./init.sh --lint` (lint), `./init.sh --build` (build & sign `dist/Meeting Me.app`), `./init.sh --clean` (free build caches). `Settings.autoCheckUpdates` defaults to `false`.

---

<div align="center">

<img src="docs/images/icon.png" width="128" alt="Meeting Me">

# Meeting Me

**Ultra-fast, near-human local bilingual translation & AI meeting sidekick for Mac — pure native Swift, zero subscriptions!** ✨

Near-human local live translation · Real-time GPU transcription · Local Micro-RAG · Web-search AI Q&A · Free Cluely alternative 🚀

**🌍 Near-Human Local Translation · 💸 $0 Subscription · 🕵️ Free Stealth Mode · 📚 Modular Local RAG · 🌐 Live Web-Search Q&A · ⚡ Tiny Native Mac App**

![macOS](docs/images/badges/macos.svg)
![Swift](docs/images/badges/swift.svg)
![MLX](docs/images/badges/mlx.svg)
![Free](docs/images/badges/free.svg)
![Keychain](docs/images/badges/keychain.svg)
[![Download](docs/images/badges/download.svg)](https://github.com/mneves75/Meeting-Me/releases/latest)

English · [简体中文](README.zh-CN.md) · [Français](README.fr.md) · [Español](README.es.md) · [✨ Features](#complete-feature-tour) · [🚀 Get Started](#get-started) · [📖 Complete Guide](GUIDE.en.md)

<br>

<img src="docs/images/panel.png" width="700" alt="Meeting Me floating panel in Stealth Mode showing live bilingual transcript, active RAG toggle, grounded Python code answer, and knowledge citations">

</div>

Jump into a two-hour call in another language with smooth live captions, scroll back anytime you miss a sentence, and hit one shortcut when it’s your turn to speak — Meeting Me pulls the full conversation context, optionally queries your **local Micro-RAG document & past-meeting knowledge base**, and drafts a natural, ready-to-say answer grounded in your real notes 💬 When the call wraps up, your split-track audio, timestamped transcript, and structured summary stay right on your Mac.

**The entire stack can run 100% offline and free!** Pair **Apple Speech** or **MLX GPU transcription** with **native `Hy-MT3 1.8B` (Metal GPU, zero Ollama needed)**, **Ollama**, or **Apple Offline Translation**, **Local GGUF (`Qwen3-Embedding-0.6B`) / Ollama RAG**, and **Local Ollama LLM** — zero API bills, zero monthly quotas, zero meeting bots. Native **English, Simplified Chinese, French, Spanish, and Brazilian Portuguese** interfaces are built in (automatically defaulting to **English** when your macOS language is not one of the five), and your AI reply language (`{targetlanguage}`) can be configured independently from the app UI language.

---

## 🌍 Ultra-High-Performance Local Bilingual Translation — Far Beyond Teams & Google Meet

Most built-in meeting captions (**Microsoft Teams**, **Google Meet**, **Zoom**) suffer from choppy word-for-word literal output, mid-sentence breaks, and sluggish multi-paragraph lag. Meeting Me takes a completely different engineering approach:

- **Deeply Optimized Streaming Translation Engine:** Our local translation pipeline uses macOS `NaturalLanguage` sentence boundary detection with **live streaming sentence stitching**, abbreviation & short-clause protection, and a **configurable comma/semicolon clause splitter** (`, ， ; ；`) for long unpunctuated speech. Mid-sentence ASR fragments stitch seamlessly across chunks, completed sentences lock immediately without redundant re-translation, and live preview updates focus strictly on the **single active sentence** — keeping subtitles ultra-responsive and flicker-free.
- **One-Click Native `Hy-MT3 1.8B` (Metal GPU, Zero Ollama Needed):** Download, monitor progress, or remove **Hy-MT3 1.8B (Q4_K_M, 1.35 GB)** directly in **Settings → Translate**. Runs on Meeting Me's on-demand Metal `llama-server` across **macOS 15.0+ and 26.0+**, supports **102 languages** with automatic source-language detection (just pick your target language), auto-prewarms for instant startup, and unloads cleanly when idle or on quit.
- **Near-Human Accuracy Across Local & Cloud Engines:** Pair the optimized streaming engine with native **Hy-MT3 1.8B**, **Ollama** (e.g., **Hy-MT3 7B** or **TranslateGemma 4B**), **Apple Offline Translation** (macOS 26.0+), or cloud services (**Google Live Translate**, **Google Translate**, **DeepL**) to deliver fluent, context-aware bilingual subtitles approaching **human translator quality** — right on your Mac, with zero subscription fees.

---

## 🔥 Why Meeting Me instead of pricey Cluely?

[Cluely](https://cluely.com/pricing) is seriously expensive — especially its stealth mode (**Pro + Undetectability**), which costs **$249.99**! 💸

Meeting Me delivers stealth window protection, Apple Silicon GPU transcription, bilingual captions, a modular local Micro-RAG knowledge base, editable prompts, and full-context AI Q&A in a tiny native Mac app for **$0**.

| What matters to you | Meeting Me 2.0 ✨ | [Cluely Pricing](https://cluely.com/pricing) |
| --- | --- | --- |
| 🕵️ Stealth mode & window protection | **100% free & built-in!** Local hide and restore, brief hiding, click-through & hold-to-interact, optional Dock icon, custom global hotkeys | Expensive — stealth mode (**Pro + Undetectability**) costs **$249.99** |
| 📚 Local Micro-RAG knowledge base | **Built-in & optional!** Index entire local folders (PDF/DOCX/MD/Code) + past meetings via local GGUF, Ollama, or online APIs with 3-tier reranking and per-call toggle | Starter limits attached files & context |
| ⏱️ Long meetings & non-stop Q&A | **Free with zero local quotas or minute caps** | Starter caps AI replies & notes; unlimited requires pricey subscriptions |
| 🧠 Model freedom & cost | **Total freedom:** run 100% offline for free, or bring your own API keys across **12 AI providers** & **14 STT engines** | Locked into recurring hosted plans |
| ✍️ Prompts & reply language | **Customize every action prompt** with independent `{targetlanguage}` reply language & drag-and-drop model failover | Hosted defaults |
| 🔐 Secrets & zero background bloat | **Single macOS Keychain vault** for all keys; files stay local; zero meeting bots; zero processes left running after you quit | Cloud-hosted processing |

> 💡 Window sharing protection depends on macOS and your conferencing client and cannot guarantee invisibility under every full-screen share or recorder. Always verify from the receiving side first.

---

## ⚡ Ultra-Lite Native Mac Architecture

Pure **Swift, SwiftUI, AppKit, Core Audio, SQLite3 FTS5, and Accelerate vDSP** in a compact **~19 MB** app bundle — zero Electron, zero bundled model weights, zero third-party RAG dependencies, and **zero lingering background processes** when you close or quit the app.

- **On-Demand Everything:** Only use Apple Speech? You don't even need Python, `uv`, or `llama-server`. Need MLX GPU ASR or Local GGUF RAG? Meeting Me downloads the official standalone `uv` or Metal `llama-server` and verified models on demand with real-time stage & MB/MB progress bars.
- **Zero-Footprint Modular RAG:** Turn the RAG master switch off and it uses **0 processes and 0 MB of RAM** — even the floating panel hides the RAG button cleanly.

| Transcription Need | Supported Engines |
| --- | --- |
| 🏃 Zero-setup built-in | **Apple Speech (`SpeechAnalyzer`)** — macOS 26.0+ offline packs with auto-language detection |
| 🚀 Max Apple Silicon GPU speed | **MLX** — **Nemotron 3.5**, **Qwen3-ASR 0.6B**, **Qwen3-ASR 1.7B** (auto-installs standalone `uv` + isolated Python 3.12 runtime) |
| 🧩 System-managed acceleration | **Core ML** — **Nemotron 3.5** across Apple Silicon |
| ☁️ Cloud & self-hosted STT | **Deepgram (Streaming Nova-3)**, **Soniox (Streaming)**, **OpenAI Whisper**, **Groq**, **ElevenLabs (Scribe v2)**, **Azure Speech**, **IBM Watson**, **NVIDIA Riva / NIM**, **Google Cloud**, and local **whisper.cpp** |

📊 **Real M1 Max benchmark:** On a 6.02-second English clip, warmed-up Nemotron finished in a median of **0.24s on MLX** and **1.42s on Core ML**.

🛡️ **Automatic ASR failover:** If any online STT service hiccups, Meeting Me automatically switches each track to your fallback local model (then Apple Speech on macOS 26+) and replays up to 60 seconds of uncommitted audio — without ever falsely switching during silence.

<p align="center"><img src="docs/images/settings-speech.png" width="820" alt="Settings Speech tab showing MLX Nemotron 3.5, online STT services, fallback transcription, and Apple Speech offline packs"></p>

---

## ✨ Complete Feature Tour

### 01 · 🎙️ Ready-to-Meet Workspace, Dual-Track Capture & WebRTC AEC3

Choose between **Online Meeting** (split-track System Audio + Microphone), **In-Person** (Mic Only), or **Live Translate** (System Audio Only). When joining calls on laptop speakers, flip on the built-in in-process **WebRTC AEC3 echo cancellation & noise suppression** — zero macOS audio ducking, zero interference with Zoom, Teams, Meet, or browsers. Set up your pre-meeting **RAG project**, add custom meeting notes, or attach reference files before hitting **Start Meeting**.

<p align="center"><img src="docs/images/home.png" width="820" alt="Meeting Me main Meeting workspace with Online/In-Person/Live Translate modes, Echo Cancellation toggle, pre-meeting RAG bar, and meeting context"></p>

---

### 02 · 🎬 Standalone Bilingual Captions Mode (`Live Translate`)

Watching a keynote, lecture, or foreign stream? Flip on **Captions Mode** for a sleek, distraction-free floating bilingual subtitle bar with **independent Captions font size and line counts** (separate from Meeting Mode), optional **continuous inline translation flow** (no line breaks between translated sentences for faster reading), background opacity, dark/light theme, and an optional **no-save Live Translate mode** when you just want real-time subtitles without saving to History. Supports **Hy-MT3 1.8B** (local Metal GPU, macOS 15+), **Apple Offline Translation** (macOS 26.0+), **Google Live Translate**, **Google Translate**, **DeepL**, and local **Ollama**.

<p align="center"><img src="docs/images/subtitles.png" width="760" alt="Standalone floating bilingual captions window in English UI"></p>

---

### 03 · 📚 Modular Local Micro-RAG Knowledge Base *(New in v2.0)*

Turn your technical specs, architecture docs, resumes, codebases, and past meetings into a fast, private, project-scoped knowledge base — **completely isolated** in its own Swift module (`MeetingMeRAG`) and controlled by an independent global ON/OFF switch.

<p align="center"><img src="docs/images/documents.png" width="820" alt="Documents Micro-RAG page showing active local Qwen3-Embedding-0.6B model, Past Meetings context, indexed Projects with Scan File Changes, and scrollable full-chunk Search Test"></p>

- **On-Demand Per-Meeting RAG Toggle (`📚 RAG ▾`):** In the floating meeting panel right next to `🌐 Web`, Meeting Me **only queries RAG when you explicitly turn `RAG` ON**. Click the chevron to switch active Projects or toggle Past Meetings via a stealth-protected popover, and inspect collapsible **`Cited N knowledge excerpts`** directly beneath grounded answers.
- **Zero Background File Watchers — Manual File-Change Scan:** Click **Scan File Changes** whenever your folder changes. Meeting Me detects added, modified, and deleted files (automatically removing stale vectors), alerts on missing folders, and automatically re-chunks if you adjust chunk size — with zero `FSEvents` background daemons.
- **Full-Chunk Scrollable Search Test Sandbox:** Test queries directly inside **Documents** before your call. Every hit displays its source citation, character count, relevance score, one-click copy button, and **complete untruncated chunk text** inside a scrollable viewer.
- **Model-Isolated Per-Project Databases:** Stored cleanly under `~/Documents/Meeting Me/Embedding/<model>/projects/<uuid>.sqlite` + `_meetings.sqlite`, powered by macOS built-in **SQLite3 FTS5** + **Accelerate vDSP** exact SIMD cosine search. Incompatible embedding dimensions never collide, and deleting a project cleans its database across all model spaces.

#### Embedding Routes, Chunk Sizing & 3-Tier Reranking

<p align="center"><img src="docs/images/rag-models.png" width="680" alt="Embedding & Rerank Settings sheet showing per-model recommended chunk size, Local Offline GGUF models, Local Ollama, Online scanned models, and Rerank tab"></p>

- **3 Embedding Backends:**
  - **Local Offline (GGUF · Recommended):** Downloads official arm64 Metal `llama-server` + single-file GGUF weights (`Qwen3-Embedding-0.6B`, `BGE-M3`, `Nomic Embed Text v1.5`, or your own `.gguf`) with live progress bars and **5-minute idle auto-unload** (0 GPU RAM when idle).
  - **Local Ollama:** Auto-discovers installed embedding models via `/api/tags` and embeds via `/api/embed`.
  - **Online APIs:** Reuses only the providers already configured in **Settings → Keys**, scans live available embedding models (excluding retired Gemini models), and verifies exact vector dimensions before activating.
- **Community-Benchmarked Optimal Chunk Size (Customizable `400–8000` chars):** Defaults to **1,400 chars** with a one-click **`Rec. XXXX`** button tailored to your active embedding model (`1,400` for Qwen3-Embedding-0.6B / BGE-M3 / OpenAI small, `1,000` for Nomic v1.5, `1,600` for Gemini Embedding, `1,800` for OpenAI large, `900` for NVIDIA nv-embedqa) plus presets (`800 / 1400 / 2400 / 4000`) and a custom stepper.
- **3-Tier Reranking with 1.2s Deadline Circuit Breaker:**
  - **L0 Built-in RRF** (default, `< 1 ms`, zero dependencies): Reciprocal Rank Fusion + core-term coverage + recency + per-source diversity.
  - **L1 Online Rerank API:** OpenRouter, NVIDIA NIM, Jina AI, Voyage AI, Cohere, or OpenAI-compatible `/rerank`.
  - **L2 Local GGUF Reranker:** `BGE Reranker v2 M3` reusing the same on-demand `llama-server --reranking`.
  - If L1 or L2 exceeds the latency budget (configurable `0.5s–3.0s`, default `1.2s`), it automatically falls back to L0 so a live meeting answer is never stalled.

---

### 04 · 🤖 Context-Aware AI Assistant, Screen Vision & 12-Provider Failover

Every query carries the complete chronological transcript (including live revisions), optional background context, and — when toggled on — live web search or grounded RAG excerpts:

- **One-Click Actions & Global Shortcuts:** **Question** (pinpoints the exact unanswered question and constraints), **Answer** (drafts a spoken-ready reply grounded in your notes), **Recap**, **Follow-up** (3 sharp follow-up questions), and **Custom**.
- **Full-Screen & Region Screenshot Vision:** Snap a display or drag a region to solve coding prompts or analyze slides — renders clean Markdown, proportional code blocks, and one-click copy.
- **Per-Meeting Web Search (`🌐 Web`):** Temporarily turn on official web search for the current call (**DeepSeek, Gemini, OpenAI, Anthropic, OpenRouter**) — automatically routes to a search-capable model and resets when the meeting ends.
- **12 AI Providers & Drag-and-Drop Failover:** Configure **OpenAI, Anthropic (Claude), Gemini, DeepSeek, OpenRouter, Groq, NVIDIA NIM, LiteLLM, Sidrune, 9Router, AgentRouter**, and any **OpenAI-compatible endpoint (including local Ollama)**. Multi-select models per provider, drag to reorder priority, and fail over seamlessly.

<p align="center"><img src="docs/images/settings-models.png" width="820" alt="Settings Models tab showing multi-provider AI answer routes with drag-and-drop priority and Web-ready badges"></p>

---

### 05 · 📂 Synced Lyrics-Style Playback, Audio Import & Clean History

Review past calls or import local audio/video files in **History**. Click any timestamped line to seek, double-click to play from that sentence, and enjoy **music-player-style synced transcript highlighting** with smart scroll protection, aligned waveform & scrub bar, **batch delete**, and cleanly separated `Settings/`, `Meetings/`, and `Embedding/` directories. Automatic post-meeting summaries use **only the raw transcript** — your private Q&A and background notes never leak into the summary.

<p align="center"><img src="docs/images/history.png" width="820" alt="History meeting detail showing waveform, playback scrubber, synced timestamped transcript, and Summarize action"></p>

---

### 06 · 🕵️ Free Stealth Mode, Panel Customization & GitHub Auto-Updater

- **Stealth mode** applies the legacy AppKit sharing preference to the dashboard, meeting panel, captions, Floating Chat and popovers. macOS can still capture any visible content. Use the local hide shortcut before sharing. The timed hide action automatically restores the window.
- **Fully Customizable Floating Overlays:** Fine-tune Dark/Light theme, opacity (`60%–100%`), **separate Meeting & Captions font sizes and transcript/translation line counts**, a shared **continuous translation flow** toggle (joining translated sentences inline with spacing instead of forced line breaks), speaker-clutter-free overlays, and minimum panel width.
- **Built-In GitHub Auto-Updater *(New in v2.0)*:** Check for the latest GitHub Release manually or quietly on launch in **Settings → General**, with one-click download, **SHA-256 + `CFBundleIdentifier` + `codesign --verify --deep --strict`** validation, rollback-safe atomic `.app` swap, and automatic relaunch.

<p align="center">
  <img src="docs/images/settings-panel.png" width="820" alt="Settings Panel tab showing floating panel theme, opacity, independent font sizes, line counts, and screenshot capture">
</p>

<p align="center">
  <img src="docs/images/settings-general.png" width="820" alt="Settings General tab showing interface language, independent AI reply language with {targetlanguage}, and inactivity auto-stop">
</p>

<p align="center">
  <img src="docs/images/settings-updates.png" width="820" alt="Settings General bottom section showing Dock Icon disguise, Knowledge Base RAG master toggle, and Software Update v2.0">
</p>

---

## 🚀 Get Started

Requires **macOS 15.0+ (Sequoia)** on **Apple Silicon**. *(Built-in Apple Speech `SpeechAnalyzer` and Apple Offline Translation require macOS 26.0+, with low-latency translation strategy on macOS 26.4+; macOS 15 supports local **Hy-MT3 1.8B** Metal GPU translation, MLX ASR, Nemotron Core ML, Whisper, all Cloud STT engines, Google / DeepL / Ollama / Google Live Translation, WebRTC AEC3, Micro-RAG, Auto-Updater, and Stealth Mode in full.)*

### Option 1 · Download Prebuilt App *(Recommended — No Xcode needed)*

1. Download [`MeetingMe-v2.9.2-arm64.zip`](https://github.com/mneves75/Meeting-Me/releases/tag/v2.9.2).
2. Verify the ZIP against the accompanying `.sha256` file.
3. Extract the ZIP, move `Meeting Me.app` to `/Applications` and open it.

> Future updates can be installed directly from **Settings → General → Check for Updates** once the app is inside `/Applications`.

### Option 2 · Build from Source

Requires a compatible Xcode. Two commands and you're live:

```sh
./scripts/build.sh
open "dist/Meeting Me.app"
```

### First-Time Setup

1. 🌍 Pick your language anytime in **Settings → General** (English, 简体中文, Français, Español, or Follow System — unsupported system languages automatically default to English).
2. 🎧 Choose your meeting mode and audio devices in **Settings → Audio**, then click **Test Audio** to verify levels.
3. 🗣️ Download an Apple Speech offline pack or click **Download** on an MLX model in **Settings → Speech** (`uv` + Python 3.12 runtime installs automatically on demand).
4. 📚 *(Optional)* Enable **RAG Knowledge Base** in **Documents** (or **Settings → General**), download a local GGUF embedding model or pick Ollama / Online, link your project folders, and click **Build Index**.
5. ▶️ Hit **Start Meeting**! Live transcription and captions work great even without configuring any LLM.

Read [📖 GUIDE.en.md](GUIDE.en.md) for Core ML builds, WebRTC AEC3 compilation, RAG architecture details, MLX/`uv` troubleshooting, and custom shortcuts.

---

## 🔐 Privacy & Security Architecture

- **Single macOS Keychain Vault:** Every API key (all 12 AI providers, cloud STT services, translation providers, online rerankers) and **Google Cloud service account JSON** is encrypted in **macOS Keychain** (`local.meetingme.desktop`) — never written to plaintext config files, and Gemini keys are sent exclusively via HTTP headers (never in URL query strings).
- **100% Local Data Ownership:** Recordings, transcripts, summaries, and RAG vector stores live under `~/Documents/Meeting Me/{Settings, Meetings, Embedding}`. Zero telemetry, zero meeting bots.
- **Zero Background Footprint on Quit:** Closing the main window when idle or quitting Meeting Me synchronously shuts down all local worker processes (`llama-server` and `mlx_worker.py`) — nothing stays running in the background.
- Always obtain participant consent and follow your meeting, exam, or interview policies. For strictly offline use, review your primary/fallback engines, auto-summary, auto-update, and iCloud Drive sync settings.
