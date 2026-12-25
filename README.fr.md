<div align="center">

<img src="docs/images/icon.png" width="128" alt="Meeting Me">

# Meeting Me

**Traduction bilingue locale ultra-performante & copilote IA natif Mac — 100 % Swift, zéro abonnement !** ✨

Traduction locale quasi-humaine · Transcription GPU en direct · Micro-RAG local · Q&R avec recherche web · Alternative gratuite à Cluely 🚀

**🌍 Traduction locale quasi-humaine · 💸 0 $ d’abonnement · 🕵️ Mode discret gratuit · 📚 RAG local modulaire · 🌐 Recherche web en direct · ⚡ App Mac native ultra-légère**

![macOS](docs/images/badges/macos.svg)
![Swift](docs/images/badges/swift.svg)
![MLX](docs/images/badges/mlx.svg)
![Free](docs/images/badges/free.svg)
![Keychain](docs/images/badges/keychain.svg)
[![Download](docs/images/badges/download.svg)](https://github.com/mneves75/Meeting-Me/releases/latest)

[English](README.md) · [简体中文](README.zh-CN.md) · Français · [Español](README.es.md) · [✨ Fonctionnalités](#tour-complet-des-fonctionnalités) · [🚀 Démarrage rapide](#démarrage-rapide) · [📖 Guide complet](GUIDE.fr.md)

<br>

<img src="docs/images/panel.png" width="700" alt="Fenêtre flottante Meeting Me en mode discret affichant la transcription bilingue, le bouton RAG activé, une réponse Python et les citations RAG">

</div>

**[v2.9.3](SECURITY.md)** · Avant toute indexation en ligne, confirmez la destination de chaque projet et des réunions passées. Cela inclut Ollama à distance et les anciens index. Confirmez de nouveau si l’adresse change. La recherche web automatique est désactivée par défaut.

## Chat flottant · v2.9.3 (build 26)

Ouvrez **Chat flottant** dans la barre latérale ou le menu de Meeting Me. Le modèle par défaut est **Codex App Server · `gpt-6.3-astra` · `medium`** (nécessite Codex 0.179 ou une version ultérieure) ; le sélecteur en bas bascule vers toute route activée dans **Réglages → Modèles** (CLI local, Ollama/point de terminaison compatible OpenAI, OpenAI, Anthropic, Gemini, etc.). Saisissez ou collez du texte et **jusqu’à 4 images** avec **⌘V** (chacune devient un JPEG jusqu’à 1600 px), vérifiez les vignettes puis envoyez avec **⌘↩**. Les raccourcis **Expliquer le concept**, **Résumer la diapositive** et **Traduire en PT-BR** remplissent le prompt. Le bouton de repli transforme le panneau en barre compacte sur une ligne ; elle s’étend automatiquement pendant le streaming de la réponse puis se replie à la fin.

**Contexte explicite :** aucune donnée de réunion n’est jointe par défaut. Les boutons **Zone**, **Fenêtre**, **RAG** et **Transcription** ajoutent un contexte uniquement pour le message en cours, avec des badges visibles : capture manuelle d’une zone ou d’une fenêtre, un projet RAG local indexé (le chat utilise uniquement des embeddings Local GGUF et le rerank intégré), ou jusqu’aux 24 dernières lignes de transcription (8 000 caractères max.). Ces choix sont effacés après un envoi réussi ; les captures et documents ne partent vers le fournisseur choisi que si vous les sélectionnez. Le chat conserve jusqu’à 10 échanges complets dans 48 000 octets UTF-8, n’est pas enregistré dans les archives de réunion et exige un fournisseur authentifié. La fenêtre peut apparaître lors d’un partage d’écran ; aucune invisibilité garantie.

Pendant l’enregistrement, cliquez sur **Terminer la réunion** pour l’arrêter sans fermer le chat. Nouveau chat efface aussi l’historique des annulations. Annuler ne retire pas les données déjà transmises au fournisseur.

Suivez une réunion de deux heures en langue étrangère avec des sous-titres fluides, remontez dans la discussion si vous manquez une phrase et appuyez sur un raccourci quand vient votre tour de parler : Meeting Me exploite le fil complet de l’appel, interroge à la demande votre **base de connaissances Micro-RAG locale (documents + réunions passées)** et rédige une réponse naturelle prête à être prononcée 💬 En fin d’appel, l’audio multipiste, la transcription horodatée et le compte rendu restent sur votre Mac.

**Tout peut tourner 100 % hors ligne gratuitement !** Associez **Apple Speech** ou **MLX sur GPU**, **`Hy-MT3 1.8B` local (GPU Metal, sans Ollama)**, **Ollama** ou **Apple Traduction hors ligne**, **RAG local GGUF (`Qwen3-Embedding-0.6B`) / Ollama** et **Ollama LLM** : zéro facture d’API, zéro quota mensuel, aucun bot dans vos appels. L’interface est traduite en **français, anglais, chinois simplifié et espagnol** (bascule automatiquement en **anglais** si la langue système n’est pas prise en charge), avec une langue de réponse IA (`{targetlanguage}`) indépendante.

---

## 🌍 Traduction bilingue locale ultra-performante — Loin devant Teams et Google Meet

Les sous-titres intégrés de **Microsoft Teams**, **Google Meet** ou **Zoom** traduisent souvent mot à mot, coupent au milieu des phrases et accumulent de la latence. Meeting Me adopte un moteur de traduction locale profondément optimisé :

- **Moteur de traduction en flux avec couture de phrases :** segmentation `NaturalLanguage` en temps réel, recollement automatique des fins de phrases coupées, protection des abréviations françaises/anglaises et **découpe configurable aux virgules/points-virgules** (`, ， ; ；`) sur les longs passages sans point tout en gardant la fin inachevée pour la segmenter avec la suite. Chaque phrase terminée se verrouille instantanément sans retraduction inutile, et l’aperçu en direct se concentre uniquement sur la **phrase en cours**.
- **`Hy-MT3 1.8B` natif en un clic (GPU Metal, sans Ollama) :** téléchargez, suivez la progression ou supprimez **Hy-MT3 1.8B (Q4_K_M, 1,35 Go)** directement dans **Réglages → Traduire**. Propulsé par `llama-server` Metal à la demande sur **macOS 15.0+ et 26.0+**, il couvre **102 langues** avec détection automatique de la langue source (choisissez uniquement la langue cible), se préchauffe automatiquement et libère la mémoire dès qu’il est inactif ou fermé.
- **Qualité proche de la traduction humaine sur moteurs locaux et cloud :** associez ce pipeline à **Hy-MT3 1.8B** local, **Ollama** (p. ex. **Hy-MT3 7B** ou **TranslateGemma 4B**), **Apple Traduction hors ligne** (macOS 26.0+) ou aux services cloud (**Google Live Translate**, **Google Translate**, **DeepL**) pour des sous-titres fluides et naturels **comparables à un traducteur humain**, 100 % privés et gratuits.

---

## 🔥 Pourquoi choisir Meeting Me plutôt que Cluely ?

[Cluely](https://cluely.com/pricing) coûte très cher — en particulier son mode discret (**Pro + Undetectability**) facturé **249,99 $** ! 💸

Meeting Me intègre gratuitement la protection au partage d’écran, la transcription sur GPU Apple Silicon, les sous-titres bilingues, une base documentaire Micro-RAG locale modulaire, des prompts personnalisables et un assistant IA complet dans une app Mac native ultra légère à **0 $**.

| Ce qui compte pour vous | Meeting Me 2.0 ✨ | [Tarifs Cluely](https://cluely.com/pricing) |
| --- | --- | --- |
| 🕵️ Mode discret & protection | **100 % gratuit et intégré !** Protection capture (`sharingType = .none`), masquage bref, clic traversant & maintien, icône Dock personnalisée, raccourcis globaux | Très cher — le mode discret (**Pro + Undetectability**) coûte **249,99 $** |
| 📚 Base documentaire Micro-RAG locale | **Intégré et désactivable !** Indexez des dossiers complets (PDF/DOCX/MD/Code) + réunions passées en GGUF local, Ollama ou API en ligne avec rerank à 3 niveaux | Limité sur le forfait Starter |
| ⏱️ Longues réunions & Q&R illimitées | **Gratuit, sans quota local ni limite de minutes** | Le plan Starter plafonne réponses IA et notes |
| 🧠 Liberté totale des modèles | **Vos règles :** 100 % hors ligne gratuit ou vos clés sur **12 fournisseurs IA** & **14 moteurs STT** | Abonnement hébergé récurrent |
| ✍️ Prompts & langue de réponse | **Chaque prompt est modifiable**, avec variable `{targetlanguage}` indépendante et bascule multi-modèles par glisser-déposer | Réglages hébergés par défaut |
| 🔐 Confidentialité & zéro résidu | **Coffre unique dans le Trousseau macOS**, fichiers locaux, aucun bot, aucun processus laissé en arrière-plan à la fermeture | Traitement dans le cloud |

> 💡 La protection de fenêtre dépend de macOS et de votre logiciel de visioconférence et ne garantit pas l’invisibilité dans tous les modes de partage d’écran complet ou d’enregistrement. Vérifiez toujours côté destinataire.

---

## ⚡ Architecture native Mac ultra-légère

Développé en **Swift, SwiftUI, AppKit, Core Audio, SQLite3 FTS5 et Accelerate vDSP** dans un bundle compact d’environ **19 Mo** — sans Electron, sans poids embarqués, sans dépendance RAG tierce et **zéro processus résiduel** une fois l’app quittée.

- **Tout à la demande :** si vous utilisez uniquement Apple Speech, ni Python, ni `uv`, ni `llama-server` ne sont nécessaires. Pour MLX ou RAG local GGUF, Meeting Me télécharge automatiquement le binaire officiel `uv` ou `llama-server` Metal avec barre de progression en direct (étape + Mo/Mo).
- **Module RAG réellement isolé :** désactivez l’interrupteur global RAG et le module consomme **0 processus et 0 Mo de RAM**.

| Besoin de transcription | Moteurs pris en charge |
| --- | --- |
| 🏃 Démarrage immédiat | **Apple Speech (`SpeechAnalyzer`)** — packs hors ligne macOS 26.0+ avec détection automatique de langue |
| 🚀 Puissance GPU Apple Silicon | **MLX** — **Nemotron 3.5**, **Qwen3-ASR 0.6B**, **Qwen3-ASR 1.7B** (télécharge automatiquement `uv` autonome + Python 3.12 isolé) |
| 🧩 Accélération gérée par macOS | **Core ML** — **Nemotron 3.5** |
| ☁️ Cloud & auto-hébergé | **Deepgram (Streaming Nova-3)**, **Soniox (Streaming)**, **OpenAI Whisper**, **Groq**, **ElevenLabs (Scribe v2)**, **Azure Speech**, **IBM Watson**, **NVIDIA Riva / NIM**, **Google Cloud** et **whisper.cpp** local |

📊 **Mesure réelle (M1 Max) :** sur un extrait anglais de 6,02 s, Nemotron préchauffé termine en médiane en **0,24 s sous MLX** et **1,42 s sous Core ML**.

🛡️ **Bascule automatique :** en cas d’erreur d’un moteur cloud, chaque piste bascule vers votre modèle local de secours (puis Apple Speech sous macOS 26+) en rejouant jusqu’à 60 s d’audio non validé.

<p align="center"><img src="docs/images/settings-speech.png" width="820" alt="Onglet Settings Speech montrant MLX Nemotron 3.5, services STT en ligne et secours local"></p>

---

## ✨ Tour complet des fonctionnalités

### 01 · 🎙️ Espace de préparation, double piste & WebRTC AEC3

Choisissez **Online Meeting** (son système + micro sur pistes séparées), **In-Person** (micro seul) ou **Live Translate** (son système seul). Sur haut-parleurs, activez l’**annulation d’écho WebRTC AEC3** intégrée sans baisser le volume ni perturber Zoom/Teams. Choisissez votre **projet RAG**, ajoutez un ordre du jour ou des pièces jointes avant de lancer l’appel.

<p align="center"><img src="docs/images/home.png" width="820" alt="Écran principal Meeting avec modes audio, WebRTC AEC3, barre RAG pré-réunion et contexte"></p>

---

### 02 · 🎬 Mode Sous-titres bilingues autonome (`Live Translate`)

Pour un cours, une conférence ou une vidéo en VO, activez **Captions Mode** : bandeau flottant épuré avec **taille de police et nombre de lignes indépendants** du mode Réunion, option de **traduction en flux continu sans retour à la ligne** pour une lecture plus rapide, opacité, thème clair/sombre et option **sans enregistrement**. Compatible **Hy-MT3 1.8B** (GPU Metal local, macOS 15+), **Apple hors ligne** (macOS 26.0+), **Google Live Translate**, **Google Translate**, **DeepL** et **Ollama** local.

<p align="center"><img src="docs/images/subtitles.png" width="760" alt="Fenêtre flottante autonome de sous-titres bilingues"></p>

---

### 03 · 📚 Base de connaissances Micro-RAG locale modulaire *(Nouveau en v2.0)*

Transformez vos spécifications, dossiers de projet, CV, code et réunions passées en base de recherche privée — isolée dans le module Swift `MeetingMeRAG` et pilotée par un interrupteur global ON/OFF.

<p align="center"><img src="docs/images/documents.png" width="820" alt="Onglet Documents Micro-RAG avec modèle Qwen3-Embedding-0.6B, réunions passées, projets indexés et test de recherche défilable"></p>

- **Interrupteur RAG à la demande en réunion (`📚 RAG ▾`) :** placé juste à côté de `🌐 Web`, le panneau n’interroge la base documentaire **que lorsque `RAG` est activé**. Cliquez sur la flèche pour changer de projet ou inclure les réunions passées dans un menu protégé par le mode discret, avec citations dépliables **`Cited N knowledge excerpts`** sous la réponse.
- **Scan manuel des modifications (zéro surveillance en arrière-plan) :** aucun démon `FSEvents` permanent. Cliquez sur **Scan File Changes** pour détecter ajouts, modifications, suppressions (nettoyage automatique des vecteurs obsolètes), dossiers manquants et changements de taille de découpage.
- **Test de recherche avec défilement intégral :** testez vos requêtes dans **Documents** et consultez le **texte complet sans troncature** de chaque segment dans une zone défilable avec compteur de caractères, score et copie en un clic.
- **Bases SQLite isolées par modèle :** stockées dans `~/Documents/Meeting Me/Embedding/<modèle>/projects/<uuid>.sqlite` + `_meetings.sqlite`, propulsées par **SQLite3 FTS5 + Accelerate vDSP SIMD**.

#### Modèles Embedding, taille de segments & Rerank à 3 niveaux

<p align="center"><img src="docs/images/rag-models.png" width="680" alt="Fenêtre Embedding & Rerank Settings avec taille de bloc recommandée par modèle, GGUF local, Ollama et API en ligne"></p>

- **3 sources d’Embedding :** **Local hors ligne GGUF** (`Qwen3-Embedding-0.6B`, `BGE-M3`, `Nomic Embed Text v1.5` ou `.gguf` personnalisé via `llama-server` Metal avec déchargement auto après 5 min d’inactivité), **Ollama local** (`/api/embed`) et **API en ligne** (réutilise uniquement les fournisseurs déjà configurés dans **Settings → Keys** avec scan en direct et sonde de dimension).
- **Taille de découpage optimale par modèle (`400–8000` car.) :** `1 400` par défaut avec bouton **`Rec. XXXX`** adapté au modèle actif (`1 400` Qwen3 / BGE-M3 / OpenAI small, `1 000` Nomic v1.5, `1 600` Gemini, `1 800` OpenAI large, `900` NVIDIA nv-embedqa), préréglages `800 / 1400 / 2400 / 4000` et réglage fin.
- **Rerank à 3 niveaux avec coupe-circuit 1,2 s :** **L0 RRF intégré** (`< 1 ms`), **L1 API en ligne** (OpenRouter, NVIDIA NIM, Jina AI, Voyage AI, Cohere, Compatible) et **L2 GGUF local** (`BGE Reranker v2 M3`). Repli automatique vers L0 en cas de dépassement.

---

### 04 · 🤖 Assistant IA contextuel, vision d’écran & 12 fournisseurs

- **Actions rapides & raccourcis :** **Question**, **Answer**, **Recap**, **Follow-up** et **Custom**, plus **capture d’écran ou de zone** avec rendu Markdown et blocs de code copiables en un clic.
- **Recherche web par réunion (`🌐 Web`) :** recherche officielle **DeepSeek, Gemini, OpenAI, Anthropic, OpenRouter**, réinitialisée à la fin de l’appel.
- **12 fournisseurs IA & bascule par glisser-déposer :** **OpenAI, Anthropic (Claude), Gemini, DeepSeek, OpenRouter, Groq, NVIDIA NIM, LiteLLM, Sidrune, 9Router, AgentRouter** et tout endpoint **compatible OpenAI (dont Ollama)**.

<p align="center"><img src="docs/images/settings-models.png" width="820" alt="Onglet Settings Models avec 12 fournisseurs IA et priorité par glisser-déposer"></p>

---

### 05 · 📂 Lecture synchronisée façon paroles, import audio & historique propre

Réécoutez vos appels ou importez un fichier audio/vidéo dans **History** : **lecture synchronisée façon paroles**, forme d’onde alignée, **suppression par lot** et dossiers `Settings/`, `Meetings/`, `Embedding/` séparés. Les résumés automatiques n’utilisent que la transcription brute.

<p align="center"><img src="docs/images/history.png" width="820" alt="Détail d'une réunion dans History avec forme d'onde, transcription horodatée synchronisée et résumé"></p>

---

### 06 · 🕵️ Mode discret gratuit, panneau sur mesure & mise à jour GitHub

- **Mode discret renforcé & fenêtres sur mesure :** applique `sharingType = .none` sur toutes les fenêtres, popovers, feuilles et sélecteurs de fichiers, avec **icône Dock personnalisable** (Normal / Discret), masquage de la barre de menus, clic traversant, masquage éclair, **polices et nombres de lignes séparés entre mode Réunion et mode Sous-titres**, option de **traduction continue sans saut de ligne** et arrêt automatique silencieux.
- **Mise à jour automatique intégrée *(v2.0)* :** vérifiez et installez la dernière release GitHub depuis **Settings → General**, avec vérification **SHA-256 + Bundle ID + `codesign --verify --deep --strict`**, remplacement atomique sécurisé avec retour arrière et relance automatique.

<p align="center"><img src="docs/images/settings-panel.png" width="820" alt="Onglet Settings Panel : thème, opacité, polices indépendantes et captures"></p>
<p align="center"><img src="docs/images/settings-general.png" width="820" alt="Onglet Settings General : langue d'interface, langue de réponse IA {targetlanguage} et arrêt automatique"></p>
<p align="center"><img src="docs/images/settings-updates.png" width="820" alt="Section inférieure Settings General : icône Dock, interrupteur RAG et mise à jour v2.0"></p>

---

## 🚀 Démarrage rapide

Nécessite un Mac **Apple Silicon** sous **macOS 15.0+ (Sequoia)**. *(Apple Speech `SpeechAnalyzer` et la traduction hors ligne Apple nécessitent macOS 26.0+ ; macOS 15 prend entièrement en charge la traduction locale **Hy-MT3 1.8B** GPU Metal, MLX, Core ML, Whisper, ASR cloud, Google/DeepL/Ollama/Google Live Translate, WebRTC AEC3, Micro-RAG, mise à jour auto et mode discret.)*

### Option 1 · Télécharger l’app prête à l’emploi *(sans Xcode)*

1. Téléchargez [`MeetingMe-v2.9.3-arm64.zip`](https://github.com/mneves75/Meeting-Me/releases/tag/v2.9.3).
2. Vérifiez le ZIP avec le fichier `.sha256` fourni.
3. Décompressez le ZIP, déplacez `Meeting Me.app` dans `/Applications` et ouvrez l’application.

### Option 2 · Compiler depuis les sources

```sh
./scripts/build.sh
open "dist/Meeting Me.app"
```

Voir [📖 GUIDE.fr.md](GUIDE.fr.md) pour les détails complets (Core ML, AEC3, RAG, dépannage MLX/`uv` et raccourcis).

---

## 🔐 Sécurité & confidentialité avant tout

- **Trousseau macOS (Keychain) :** toutes les clés API et comptes de service Google Cloud sont chiffrés dans un coffre unique (`local.meetingme.desktop`), jamais en clair sur disque.
- **Vos données restent chez vous :** `~/Documents/Meeting Me/{Settings, Meetings, Embedding}` — zéro télémétrie, aucun bot en réunion, et **arrêt synchrone de tous les processus locaux (`llama-server`, `mlx_worker.py`) dès la fermeture**.
- Pensez à obtenir le consentement des participants et à respecter les règles de vos réunions, examens ou entretiens.
