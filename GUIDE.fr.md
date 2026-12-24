# Meeting Me — Guide complet utilisateur & développeur

[简体中文](GUIDE.md) · [English](GUIDE.en.md) · Français · [Español](GUIDE.es.md) · [← Retour au README](README.fr.md)

**[v2.9.2](SECURITY.md)** · Avant toute indexation en ligne, confirmez la destination de chaque projet et des réunions passées. Cela inclut Ollama à distance et les anciens index. Confirmez de nouveau si l’adresse change. La recherche web automatique est désactivée par défaut.

## Chat flottant · v2.9.2 (build 25)

Ouvrez **Chat flottant** dans la barre latérale ou le menu de Meeting Me. Le modèle par défaut est **Codex App Server · `gpt-6.3-astra` · `medium`** (nécessite Codex 0.179 ou une version ultérieure) ; le sélecteur en bas bascule vers toute route activée dans **Réglages → Modèles** (CLI local, Ollama/point de terminaison compatible OpenAI, OpenAI, Anthropic, Gemini, etc.). Saisissez ou collez du texte et **jusqu’à 4 images** avec **⌘V** (chacune devient un JPEG jusqu’à 1600 px), vérifiez les vignettes puis envoyez avec **⌘↩**. Les raccourcis **Expliquer le concept**, **Résumer la diapositive** et **Traduire en PT-BR** remplissent le prompt. Le bouton de repli transforme le panneau en barre compacte sur une ligne ; elle s’étend automatiquement pendant le streaming de la réponse puis se replie à la fin.

**Contexte explicite :** aucune donnée de réunion n’est jointe par défaut. Les boutons **Zone**, **Fenêtre**, **RAG** et **Transcription** ajoutent un contexte uniquement pour le message en cours, avec des badges visibles : capture manuelle d’une zone ou d’une fenêtre, un projet RAG local indexé (le chat utilise uniquement des embeddings Local GGUF et le rerank intégré), ou jusqu’aux 24 dernières lignes de transcription (8 000 caractères max.). Ces choix sont effacés après un envoi réussi ; les captures et documents ne partent vers le fournisseur choisi que si vous les sélectionnez. Le chat conserve jusqu’à 10 échanges complets dans 48 000 octets UTF-8, n’est pas enregistré dans les archives de réunion et exige un fournisseur authentifié. La fenêtre peut apparaître lors d’un partage d’écran ; aucune invisibilité garantie.

Pendant l’enregistrement, cliquez sur **Terminer la réunion** pour l’arrêter sans fermer le chat. Nouveau chat efface aussi l’historique des annulations. Annuler ne retire pas les données déjà transmises au fournisseur.

Assistant de réunion natif pour macOS conçu avec SwiftUI, AppKit, Core Audio, Speech, Translation, Core ML, WebRTC AEC3 et ScreenCaptureKit. Système minimal requis : **macOS 15.0 (Sequoia)** sur **Apple Silicon** ; **macOS 26.0+** active nativement Apple Speech (`SpeechAnalyzer`) et la traduction hors ligne Apple sans interface, et **macOS 26.4+** active automatiquement la stratégie basse latence.

## Lancement et compilation

Double-cliquez sur `dist/Meeting Me.app`. Pour ouvrir le code source dans Xcode, ouvrez `Package.swift`. Au quotidien, lancez toujours le bundle `.app` pour bénéficier des descriptions d’autorisations macOS.

```sh
# Optionnel : activer Nemotron 3.5 (Core ML) sur Apple Silicon
./scripts/enable-nemotron.sh

# Optionnel : compiler la bibliothèque statique WebRTC AEC3 intégrée (nécessite Rust / cargo)
./scripts/build-aec3.sh

# Compilation locale
./scripts/build.sh
open "dist/Meeting Me.app"
swift test -j 6
```

La compilation de base ne dépend d’aucun paquet tiers. Les options intègrent FluidAudio et WebRTC AEC3 en Rust pur (`sonora`) avec leurs licences. L’icône verte par défaut est générée par `scripts/icon.swift`. **Réglages → Général / Fenêtre** permet de choisir séparément les icônes du Dock en mode normal et discret.

Toutes les clés API sont chiffrées dans une seule entrée du Trousseau macOS (`vault.v1` sous le service `local.meetingme.desktop`). Une compilation signée avec un certificat local conserve l’accès au Trousseau d’une version à l’autre ; en cas de mise à jour d’une version ad-hoc contenant déjà des clés, un avis unique s’affiche avant la demande d’autorisation macOS (« Toujours autoriser »).

## Vérification avant réunion

1. Dans **Audio**, choisissez Réunion en ligne, En présentiel ou Traduction en direct. Mettez un casque puis cliquez sur **Tester l’audio** pour vérifier les deux niveaux ; sur haut-parleurs, activez **Annulation d’écho (WebRTC AEC3)** sur l’écran d’accueil en mode Réunion en ligne.
2. Dans **Dictée**, définissez séparément la langue système et celle du micro. Le menu des moteurs n’affiche que les moteurs locaux et les services STT en ligne **configurés et activés** ; utilisez **`+ Ajouter STT en ligne`** pour configurer et activer vos moteurs cloud.
   - **Apple Speech** (macOS 26.0+) : choix manuel ou code de langue. En mode Automatique, Qwen3-ASR 0.6B en local détecte la langue sur les premières secondes puis rejoue l’audio brut vers le pack hors ligne Apple correspondant.
   - **STT en ligne** : **Deepgram** (streaming WebSocket temps réel avec `language=multi`), **Soniox** (streaming temps réel), **OpenAI Whisper**, **Groq**, **ElevenLabs** (Scribe v2), **Azure Speech** (Fast Transcription), **IBM Watson**, **NVIDIA Riva / NIM**, **Google Cloud** et **whisper.cpp** local.
3. Dans **Traduire**, le mode en ligne traduit le son système par défaut (traduction texte du micro en option) ; le présentiel traduit le micro ; Google Live ne reçoit que le son système. Prend en charge **Apple hors ligne** (macOS 26.0+), **Google Live Translate**, **Google Traduction**, **DeepL** et **Ollama** local. Jusqu’à deux fichiers JSON de compte de service Google peuvent être importés.
4. **Clés** et **Modèles** fonctionnent par ajout à la demande via menu :
   - Dans **Clés**, cliquez sur **`+ Ajouter une clé`** pour configurer uniquement vos services. Les clés IA sont vérifiées via la liste des modèles avant enregistrement. Les clés OpenAI, Groq et NVIDIA sont automatiquement partagées avec Whisper, Groq STT et NVIDIA Riva. La transcription Riva envoie la clé NVIDIA uniquement aux sous-domaines de nvidia.com via HTTPS. NIM, la génération de vecteurs et le reclassement des résultats peuvent envoyer la même clé à une adresse personnalisée. Utilisez uniquement des adresses HTTPS de confiance.
   - Dans **Modèles**, cliquez sur **`+ Ajouter un modèle`** parmi **12 fournisseurs IA** (**OpenAI, Anthropic (Claude), Gemini, DeepSeek, OpenRouter, Groq, NVIDIA NIM, LiteLLM, Sidrune, 9Router, AgentRouter** et **Compatible OpenAI tiers**), cochez un ou plusieurs modèles (ou saisissez un ID manuellement) et **glissez-déposez** pour définir l’ordre de priorité.
   - **Recherche web par réunion (`🌐 Web`)** : recherche officielle prise en charge par **DeepSeek, Gemini, OpenAI, Anthropic** et **OpenRouter**, active uniquement pour la réunion en cours.
5. Dans **Général** ou **Prompts**, définissez une **langue de réponse par défaut** indépendante de la langue de l’interface, transmise aux prompts via `{targetlanguage}`. Personnaliser un prompt sans `{targetlanguage}` remplace librement cette variable.
6. Ajoutez vos notes et documents (PDF, Word, RTF, Markdown, code, texte brut) sur l’écran d’accueil et obtenez l’accord des participants avant d’enregistrer.

Documentation STT : [Google Multilingue](https://docs.cloud.google.com/speech-to-text/docs/v1/enable-language-recognition-speech-to-text), [Deepgram Nova-3](https://developers.deepgram.com/), [Groq Speech to Text](https://console.groq.com/docs/speech-to-text) et [Soniox](https://docs.soniox.com/stt/concepts/language-identification).

## Transcription locale

- Apple Speech (macOS 26.0+), Soniox et Deepgram fonctionnent en streaming temps réel. Google Cloud, Groq, OpenAI Whisper, ElevenLabs, Azure Speech, IBM Watson, NVIDIA Riva et Whisper local découpent par pauses (~4 s).
- Whisper local se connecte à un serveur whisper.cpp `whisper-server` (par défaut `http://127.0.0.1:8080/inference`, compatible Metal).
- Nemotron Core ML utilise le [modèle multilingue Core ML de FluidAudio](https://huggingface.co/FluidInference/Nemotron-3.5-ASR-Streaming-Multilingual-0.6b-CoreML) (1120 ms en cache dans `~/Meeting Me/Models`), partagé entre les deux pistes et d’une réunion à l’autre.
- L’option [Nemotron 3.5 MLX 8 bits](https://huggingface.co/mlx-community/nemotron-3.5-asr-streaming-0.6b-8bit) utilise le GPU Apple via MLX (installation depuis Réglages → Dictée ou `scripts/install-mlx.sh`, environnement isolé dans `~/Meeting Me/Runtime/mlx`).
- **Mesure M1 Max** : sur le même extrait anglais de 6,02 s envoyé par paquets de 100 ms, la médiane après préchauffage est de **1,42 s sur Core ML** et **0,24 s sur MLX** (communication Python incluse).
- [Qwen3-ASR 0.6B](https://huggingface.co/mlx-community/Qwen3-ASR-0.6B-8bit) et [Qwen3-ASR 1.7B](https://huggingface.co/mlx-community/Qwen3-ASR-1.7B-8bit) en MLX 8 bits mettent à jour l’aperçu environ toutes les 2 s et finalisent aux pauses ou vers 12 s.

## Bascule automatique de transcription

Choisissez un modèle local de secours dans **Réglages → Dictée → Transcription de secours** (Nemotron MLX par défaut). En cas d’erreur explicite d’un moteur cloud, Meeting Me bascule automatiquement sur le secours local (Google essaie d’abord son second compte), puis sur Apple Speech sous macOS 26.0+. Les silences et réponses vides normales ne déclenchent jamais de bascule. Chaque piste rejoue jusqu’aux 60 dernières secondes d’audio non finalisé.

## Périphériques et dépannage silence

Testez dans **Réglages → Audio → Tester l’audio** une fois le micro actif dans votre navigateur. Le mode par défaut suit les changements de périphériques macOS. Si le micro reçoit ~6 s d’échantillons nuls, la fenêtre flottante propose de changer de mode de capture. Les pistes système et micro se reconnectent indépendamment.

## Fenêtres, raccourcis et mode discret

| Raccourci par défaut | Action |
| --- | --- |
| ⌃⌥M | Masquer ou afficher les fenêtres |
| ⌃⌥H | Masquer brièvement la fenêtre (4 s par défaut, personnalisable) |
| ⌃⌥P | Activer/désactiver le clic traversant |
| ⇧Esc | Maintenir pour inverser temporairement le clic traversant |
| ⌃⌥R | Capturer une zone d’écran et envoyer immédiatement (Échap / clic droit pour annuler) |
| ⌃⌥1 à 5 | Déclencher les 5 actions de réunion de gauche à droite |
| ⌃⌥6 à 8 | Déclencher les 3 captures d’écran dans l’ordre |
| ⌘↩ | Envoyer la question libre |

Faites un clic droit sur l’icône du Dock pour ouvrir la fenêtre principale, revenir à la fenêtre flottante ou quitter le clic traversant. Les modes Réunion et Sous-titres disposent de tailles de police indépendantes et de blocs de code proportionnels. Le sélecteur de modèle à gauche du champ de saisie ouvre une fenêtre flottante protégée ; le bouton `🌐 Web` active la recherche web uniquement pour la réunion en cours.

La fin automatique après inactivité se règle dans **Réglages → Général** (5 min par défaut + compte à rebours d’1 min annulable) ; en mode discret, elle enregistre silencieusement sans ouvrir la fenêtre principale.

**Vérifiez toujours côté destinataire avant de partager votre écran.** Le mode discret masque l’icône de barre des menus, déguise l’icône du Dock (Launch par défaut), vide les titres de fenêtre et applique `sharingType = .none` + `.transient` + `.ignoresCycle` sur toutes les fenêtres, feuilles (sheets), réglages rapides et le sélecteur de modèle flottant. La protection est réappliquée de façon synchrone lors des changements d’espace, d’écran, de réveil, d’ouverture de feuille et via **Réunion → Réappliquer la protection de fenêtre**.

La [documentation Apple sur `NSWindow.SharingType.none`](https://developer.apple.com/documentation/appkit/nswindow/sharingtype-swift.enum/none) précise que cet attribut ne garantit pas le blocage de toute capture. Le partage plein écran, l’enregistrement d’écran, la recopie vidéo et les dialogues système de fichiers (`NSOpenPanel`/`NSSavePanel`) peuvent rester visibles. Pour une confidentialité stricte, partagez uniquement une application ou un onglet, ou masquez Meeting Me avec `⌃⌥M`.

## Historique des réunions

Cliquez sur une date pour plier/déplier ; la **suppression par lot** permet d’effacer plusieurs réunions d’un coup. Par défaut, la suppression retire uniquement la réunion de la liste tout en conservant les fichiers (supprimez `.removed-from-history` pour restaurer). Activez l’option Corbeille dans **Réglages → Général** pour supprimer également les fichiers. La lecture synchronisée façon paroles offre navigation au clic, lecture au double-clic, forme d’onde alignée et export TXT UTF-8. L’import audio/vidéo est disponible depuis l’accueil.

## Stockage et requêtes

- `~/Documents/Meeting Me/Settings` stocke les réglages et brouillons ; `~/Documents/Meeting Me/Meetings` stocke les réunions horodatées à la milliseconde. Les secrets sont dans le Trousseau macOS.
- Chaque canal actif enregistre un WAV mono 16 kHz (~115 Mo/heure). Transcriptions, traductions et réponses sont écrites au fil de l’eau.
- Les comptes rendus n’envoient que la transcription brute horodatée (jamais vos questions privées ni notes de contexte).

## Base documentaire locale (Micro-RAG · v2.0)

- **Module indépendant désactivable** : désactivé par défaut (0 processus, 0 mémoire). Activez-le dans l’onglet **Documents** ; le couper libère immédiatement toute ressource.
- **Isolation par Projet et par Modèle** : stocké dans `~/Documents/Meeting Me/Embedding/<modèle>/` (SQLite3 FTS5 + Accelerate vDSP, zéro dépendance). Supprimer un projet supprime aussi ses bases vectorielles.
- **Embeddings & Rerank 3 niveaux** : GGUF local (`llama-server` Metal sans Python/`uv` + `Qwen3-Embedding-0.6B`), Ollama local (`/api/embed`) ou API en ligne ; Rerank **L0 RRF intégré**, **L1 API en ligne** ou **L2 GGUF local** (`bge-reranker-v2-m3`) avec repli automatique à 1,2 s.
- **Réunions passées & bouton RAG flottant** : le bouton **`📚 RAG`** à côté de `🌐 Web` dans la fenêtre flottante n’interroge vos documents et réunions passées que lorsqu’il est activé. Avec un modèle d’embedding en ligne, l’app demande votre accord avant d’envoyer les réunions passées ; les suivantes partent à la fin de chaque réunion.

## Mises à jour GitHub automatiques (v2.0)

Dans **Réglages → Général → Mise à jour**, vérifiez les nouvelles versions sur GitHub (vérification silencieuse toutes les 24 h, jamais de popup en mode discret) et mettez à jour automatiquement avec vérification SHA-256 et `codesign` (installez d’abord `Meeting Me.app` dans `/Applications`).

<a id="mlx-uv-troubleshooting"></a>
## Dépannage `uv` pour la transcription locale MLX

Pour rester léger, Meeting Me n’embarque pas `uv`. Lors du téléchargement d’un modèle MLX, `uv` est téléchargé à la demande depuis GitHub (`astral-sh/uv`) avec vérification SHA-256 dans `~/Meeting Me/Runtime/bin/uv`. Chaque paquet Python est ensuite comparé à la liste SHA-256 fournie avec l’app, et l’installation s’arrête si l’un d’eux ne correspond pas. En cas d’échec réseau, installez-le manuellement puis relancez le téléchargement :

```sh
curl -LsSf https://astral.sh/uv/install.sh | sh
# ou : brew install uv
```

## Vérification Google Meet & tests de régression

Testez sur un appel vide les transitions micro intégré ↔ casque et vérifiez le partage d’écran (plein écran, fenêtre, onglet) dans chaque mode.

```sh
swift test -j 6
MEETING_TEST_PCM=/absolute/path/sample.pcm swift test -j 6
MEETING_TEST_NEMO=1 MEETING_TEST_PCM=/absolute/path/sample.pcm swift test --filter testLocalSpeechIntegration
MEETING_TEST_PCM=/absolute/path/sample.pcm MEETING_BENCH_PCM=/absolute/path/sample.pcm swift test -c release -j 6
```

Les compilations Debug incluent un diagnostic matériel explicite (`open -n "dist/Meeting Me.app" --args --local-audio-check /absolute/path/report.log`, options `--english`, `--screen-audio`, `--switch`, `--compare-mics`). Utilisez-le uniquement dans un cadre autorisant l’enregistrement.
