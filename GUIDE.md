# Meeting Me 完整使用与开发指南

简体中文 · [English](GUIDE.en.md) · [Français](GUIDE.fr.md) · [Español](GUIDE.es.md) · [← 返回 README](README.zh-CN.md)

**[v2.9.3](SECURITY.md)** · 在线建立索引前，请分别确认每个项目和历史会议的发送地址。远程 Ollama 和旧索引也需要确认。地址变更后需要重新确认。自动网页搜索默认关闭。

## 浮动聊天 · v2.9.3（build 26）

在侧栏或 Meeting Me 菜单打开**浮动聊天**。默认模型为 **Codex App Server · `gpt-6.3-astra` · `medium`**（需要 Codex 0.179 或更高版本）；底部选择器可切换到 **设置 → 模型** 中已启用的任意路由（本机 CLI、Ollama/OpenAI 兼容端点、OpenAI、Anthropic、Gemini 等）。输入或按 **⌘V** 粘贴文字和**最多 4 张图片**（每张转为最长 1600 px 的 JPEG），检查缩略图后按 **⌘↩** 发送。快捷按钮**解释概念**、**总结幻灯片**、**翻译成葡语**可填入提示词。收起按钮把面板变成单行紧凑栏；回复流式返回时自动展开，完成后恢复单行。

**显式附加上下文：** 默认不附带任何会议数据。**框选**、**窗口**、**RAG**、**转录**按钮仅向当前消息添加上下文，并显示可见标记：手动框选或窗口截图、一个已建库的本地 RAG 项目（仅使用本地 GGUF 嵌入与内置重排），或最近 24 行转录（最多 8,000 字符）。发送成功后这些选择会清空；只有主动选择时，截图和文档才会发送给所选提供商。聊天仅保留最近 10 轮完整对话且不超过 48,000 UTF-8 字节，不写入会议归档，需要已认证的提供商。浮动窗口可能出现在屏幕共享中，不保证不可见。

录制时，点击“结束会议”即可停止录制并保留聊天窗口。“新聊天”也会清除撤销历史。取消操作无法撤回已发送给提供商的数据。

原生 macOS 会议助手。使用 SwiftUI、AppKit、Core Audio、Speech、Translation、Core ML、WebRTC AEC3 和 ScreenCaptureKit 构建。最低部署版本为 **macOS 15.0 (Sequoia)**（Apple Silicon）；**macOS 26.0+** 原生启用 Apple Speech (`SpeechAnalyzer`) 与无界面 Apple 离线翻译，**macOS 26.4+** 自动启用低延迟翻译策略。

## 启动和构建

双击 `dist/Meeting Me.app`。源代码可用 Xcode 打开 `Package.swift`。日常使用请启动带权限说明的应用包。

```sh
# 可选，启用 Apple Silicon 上的 Nemotron 3.5 (Core ML)
./scripts/enable-nemotron.sh

# 可选，构建纯进程内 WebRTC AEC3 静态库（需要 Rust / cargo）
./scripts/build-aec3.sh

# 本地构建
./scripts/build.sh
open "dist/Meeting Me.app"
swift test -j 6
```

基础构建不依赖第三方包。可选构建从指定修订引入 FluidAudio 与纯 Rust WebRTC AEC3 (`sonora`)，保留依赖许可。默认绿色波形图标由 `scripts/icon.swift` 绘制。「设置 → 通用 / 小窗与截图」可分别指定普通与隐身时的 Dock 图标。Launch 图标随包提供，活动监视器和访达图标取自本机。

所有 API 密钥统一加密保存在 macOS 钥匙串的单条目保险库 `vault.v1`（`service = local.meetingme.desktop`）中。使用本地开发证书签名时，后续更新版本可免弹窗无缝继承钥匙串访问；使用 ad-hoc 签名更新版本且存在旧密钥时，首次读取前会弹出一次简洁说明窗口，选择「始终允许」即可。

## 会前检查

1. 在「声音」选择线上、线下或仅系统模式。戴好耳机再点「测试声音」，分别播放语音和说话；如果使用电脑外放开会，可在主界面的线上会议设置行开启 **麦克风去回声（WebRTC AEC3）**。测试只测电平，离开设置时停止。
2. 「转录」可分开设置系统和麦克风语言。下拉菜单仅展示本机引擎及**已配置且已打开**的联网转录服务；需新增云端或远端 STT 时，在「联网转录服务」区块点 **`+ 添加联网转录`** 按需配置与开关。
   - **Apple Speech**（macOS 26.0+）：可手选美国英语、英国英语、法国法语、中文或输入语言代码；自动选语言时，每条音轨先用本机 Qwen3-ASR 0.6B 判断开头语音，再把原始语音交给对应的 Apple 离线语言包。
   - **联网 STT**：支持 **Deepgram**（实时流式 WebSocket，自动模式使用 `language=multi`）、**Soniox**（实时流式）、**OpenAI Whisper**、**Groq**、**ElevenLabs**（Scribe v2）、**Azure Speech**（Fast Transcription）、**IBM Watson**、**NVIDIA Riva / NIM**、**Google Cloud** 以及本地 **whisper.cpp**。
3. 「翻译」线上默认只处理系统声道，可另开麦克风文本翻译；线下自动翻译麦克风转录；Google Live 只接收系统音频。支持 **Apple 离线**（macOS 26.0+）、**Google Live Translate**、**Google 翻译**、**DeepL** 与本机 **Ollama**。Google 服务账号 JSON 可在翻译页或密钥页导入两个。
4. 「密钥」与「回答模型」均采用菜单按需添加模式：
   - 在「密钥」点 **`+ 添加密钥`** 选择所需的 AI 模型、语音转录或翻译服务，AI 密钥会验证可用模型列表后再保存。OpenAI、Groq、NVIDIA 密钥自动与对应的 Whisper / Groq / Riva 语音转录共享。Riva 转录仅向 nvidia.com 子域名的 HTTPS 地址发送 NVIDIA 密钥。NIM、嵌入和重排服务可以将同一密钥发送到自定义地址。请只使用可信的 HTTPS 地址。
   - 在「回答模型」点 **`+ 添加模型`** 选择供应商（支持 **OpenAI 原生、Anthropic (Claude)、Gemini、DeepSeek、OpenRouter、Groq、NVIDIA NIM、LiteLLM、Sidrune、9Router、AgentRouter、OpenAI 第三方/兼容** 共 12 家），支持多选模型或手动输入模型 ID，并可**鼠标直接拖拽调整优先级顺序**。
   - **会议内临时联网搜索（`🌐 联网`）**：支持 **DeepSeek、Gemini、OpenAI、Anthropic、OpenRouter** 五家官方联网方案，仅对当前会议生效。
5. 在「通用」或「提示词」可独立设置 **AI 默认回答语言**（与界面语言分离），通过 `{targetlanguage}` 变量传入提示词；手动改写任意提示词并去掉 `{targetlanguage}` 可自由覆盖。
6. 在主界面添加背景和资料，确认参会者同意录音及所选服务处理内容，再开始会议。PDF、Word、RTF、Markdown 等文件自动提取文字，扫描件需先 OCR。

语音识别说明见 [Google 多语言识别](https://docs.cloud.google.com/speech-to-text/docs/v1/enable-language-recognition-speech-to-text)、[Deepgram Nova-3](https://developers.deepgram.com/)、[Groq Speech to Text](https://console.groq.com/docs/speech-to-text) 和 [Soniox 语言识别](https://docs.soniox.com/stt/concepts/language-identification)。

## 本地识别

- Apple Speech（macOS 26.0+）、Soniox 和 Deepgram 使用实时流式识别；Google Cloud、Groq、OpenAI Whisper、ElevenLabs、Azure Speech、IBM Watson、NVIDIA Riva 和本机 Whisper 按停顿或约四秒分段识别。
- 本机 Whisper 连接运行中的 whisper.cpp `whisper-server`，默认访问 `http://127.0.0.1:8080/inference`。使用支持 Metal 的服务构建可利用 GPU。
- Nemotron 使用 [FluidAudio 多语言 Core ML 模型](https://huggingface.co/FluidInference/Nemotron-3.5-ASR-Streaming-Multilingual-0.6b-CoreML)，在 `~/Meeting Me/Models` 缓存 1120 ms 版本。选择该服务时预加载，同一进程的两条音轨和多场会议共享模型。神经网络引擎与 GPU 是独立硬件，实际分配由 Core ML 决定。重要会议建议等到界面显示就绪。
- 可选的 [Nemotron 3.5 MLX 8 位模型](https://huggingface.co/mlx-community/nemotron-3.5-asr-streaming-0.6b-8bit) 使用 Apple GPU。在转录设置选择 MLX 安装，或运行 `scripts/install-mlx.sh`。安装需要 uv 和网络。脚本校验模型文件，Python 环境独立存放在 `~/Meeting Me/Runtime/mlx`。运行时从本地加载，两个声道共用模型并各自维护识别状态。
- 在 M1 Max 上，用同一段 6.02 秒英文语音、100 毫秒一包送入发布版本的识别代码，预热后三次中位耗时约为 Core ML 1.42 秒、MLX 0.24 秒（MLX 计入与 Python 的通信）。此结果衡量处理速度，实际首字延迟还包括等待说话、分块和首次加载。
- [Qwen3-ASR 0.6B](https://huggingface.co/mlx-community/Qwen3-ASR-0.6B-8bit) 和 [Qwen3-ASR 1.7B](https://huggingface.co/mlx-community/Qwen3-ASR-1.7B-8bit) 使用 MLX 8 位模型。会议中分段识别，约每两秒更新一次临时文字，在停顿或约 12 秒时定稿。下载器会校验文件内容。
- 在「设置 → 转录」选择本机模型即可下载或移到废纸篓。macOS 26+ 下 Apple Speech 列出常用及手动选中的语言，支持按需下载与保留管理。

## 转录服务切换

「设置 → 转录 → 备用转录」可选联网服务的备用本地模型，默认使用 Nemotron MLX。任意联网转录明确报错时自动切换（Google 会先尝试另一个已配置账号）；在 macOS 26.0+ 上，本机模型报错时还会进一步兜底到 Apple Speech。静音和正常返回的空文本会继续等待，不会误切换。

每条音轨独立切换，并补送最近最多 60 秒尚未定稿的音频。「设置 → 声音」显示每路当前服务。macOS 26+ 可单独指定 Apple 备用语言，留空时沿用对应音轨的语言（自动时默认美国英语）。

## 设备切换与无声排查

建议在浏览器已经打开会议预览并启用麦克风后，使用「设置 → 声音 → 测试声音」。分别播放语音、自己说话，确认两路电平。选择系统默认麦克风和所有系统输出时，应用会跟随系统设备。指定设备断开后，请重新接入或手动选择可用的麦克风。

麦克风默认使用共享输入。连续约 6 秒收到全零样本时，小窗会询问是否切换采集方式。选择「保持」后，本次静音期间不再询问。设备断开或回调停止时会尝试重连。会议期间可以打开「设置 → 声音」查看当前方式、切换到另一种方式或重新连接麦克风。系统声道和麦克风分开重连。重连期间可能缺音，录音用静音补齐时间。电平正常但没有文字时，请检查转录语言、模型状态和问答栏中的错误。

## 窗口、快捷键与隐身模式

| 默认按键 | 操作 |
| --- | --- |
| ⌃⌥M | 隐藏或恢复窗口 |
| ⌃⌥H | 暂时隐藏小窗，默认 4 秒，可自定义按键和时长 |
| ⌃⌥P | 切换鼠标直通，也可从应用的「会议」菜单关闭 |
| ⇧Esc | 按住临时反转鼠标直通，松开恢复。左右 Shift 均可 |
| ⌃⌥R | 框选后立即发送，松开鼠标前按 Esc 或右键取消 |
| ⌃⌥1 到 5 | 按小窗从左到右的顺序触发会议操作 |
| ⌃⌥6 到 8 | 按三个截图图标的顺序发送截图 |
| ⌘↩ | 发送自由提问 |

在「设置 → 快捷键」点击按键后直接输入组合，可使用字母、数字、标点、Esc 和功能键。按单独的 Esc 取消录入。除隐藏或恢复外，全局组合只在会议期间申请独占注册。

右键 Dock 图标可打开主窗口、恢复会议小窗或退出鼠标直通。拖动小窗顶部移动。会议模式与字幕模式分别拥有独立字号，代码块字号按比例自动缩放。输入框左侧可点击受隐身保护的浮空模型面板快速切换优先模型；点击预设按钮右侧的 `🌐 联网` 可为当前会议临时开启或关闭联网搜索。

主界面可以切换到独立字幕窗口，实时翻译模式支持关闭「保存会议记录」而不写入历史。可在「设置 → 通用」配置长时间无操作自动结束时长（默认 5 分钟 + 1 分钟可取消倒计时），隐身模式下自动结束后静默保存，不会弹出主窗口。

框选后使用「设置 → 提示词 → 框选截图并发送」的独立提示词立即提问。截图过滤 Meeting Me 自身窗口，发送前请检查其他应用的敏感内容。

**共享前请在接收端确认。** 隐身模式隐藏菜单栏状态图标、保留 Dock 并默认切换为 Launch 伪装图标、清空窗口标题元数据，并向系统请求限制所有窗口、Sheet、小窗设置面板与模型切换浮窗的共享保护（`sharingType = .none` + `.transient` + `.ignoresCycle`）。应用在切换桌面、显示器、唤醒、弹出 Sheet 和恢复窗口时同步重新应用保护。应用的「会议」菜单可手动「重新应用窗口保护」。鼠标直通只改变点击行为；限时隐藏结束后窗口会自动恢复并沿用隐身和直通设置。

[Apple 对窗口共享属性的说明](https://developer.apple.com/documentation/appkit/nswindow/sharingtype-swift.enum/none)明确指出不能依靠此属性阻止全部截取。整屏共享、录屏、镜像以及系统独立进程绘制的文件选择对话框可能暴露内容。需要保密时只共享指定应用或标签页，或用 ⌃⌥M 持续隐藏，再从另一端确认。遵守会议、考试和面试规则。

## 会议记录

点击日期折叠或展开当天会议，支持**批量多选删除**。删除默认只从列表移除，原文件保留在原目录，移除目录中的隐藏标记 `.removed-from-history` 后重启即可恢复显示。开启「设置 → 通用 → 删除记录时将会议文件夹一起移到废纸篓」后，确认删除会移走整个会议目录。打开记录后，支持音乐歌词式同步高亮回放、单击定位、双击播放、对齐波形与进度条，也可复制全文或另存 UTF-8 TXT。译文独立保存，不参与提问或总结。

首页可导入本机能解码的音视频。导入会生成单声道会议录音，使用当前转录服务及主要语言，统一标为「导入音频」。云端识别会发送音频；若启用自动总结并配置回答模型，成功转录后也会发送转录。

## 存储与请求

- `~/Documents/Meeting Me/Settings` 保存偏好设置与会前草稿；`~/Documents/Meeting Me/Meetings` 按本地开始时间（精确到毫秒）分目录保存会议记录。密钥和服务账号加密存储在 macOS 钥匙串单条目保险库中。若文稿启用了 iCloud，同步也会覆盖会议资料。
- 每个启用声道单独保存 16 kHz 单声道 WAV，约 115 MB/小时。两路同步回放。每秒更新 WAV 长度，定稿转录、译文和问答逐条落盘。异常退出时最后尚未定稿的内容可能不完整，请预留磁盘空间。
- 首轮附完整背景、文件文字、双路时间线及本次截图。后续重放之前成功的用户和助手消息，包括历史图片，追加新发言、修订、撤销及变更的背景。隐藏麦克风字幕不会删除该轨转录。说话人按音源区分，线下多人共用一个麦克风时无法可靠识别个人。
- 服务切换会向下一启用模型发送同一请求。历史前缀可供服务端缓存，实际命中、计费和长度限制由服务商决定。超出上下文限制时会提示失败，不静默裁掉早期发言。
- 总结使用独立请求，只发送带时间和说话人的完整转录与总结指令。标题从 Markdown 一级标题提取。可在回答模型设置关闭自动总结。
- 系统或麦克风无声时先核对输入输出设备。蓝牙通话模式可能改变采样率，应用监测并重新连接。所有系统输出模式还可切换到 ScreenCaptureKit 音频采集（需要系统授权）。

## Google Meet 和耳机复测

1. 在无其他参会者的测试会议里启用浏览器麦克风。Meeting Me 选择线上会议、默认麦克风和所有系统输出。打开麦克风转录显示，并确认两路识别语言。
2. 播放一段语音，同时每隔几秒说一句可辨识的短句。先用内置麦克风，再接入耳机，最后断开。每次确认 macOS 的默认输入和输出实际切换，并记录切换时间。
3. 来电或切换耳机时，程序跳过无效音频包并监测设备恢复。系统暂停输入期间的语音无法补录。如果系统有声但麦克风无声，查看「设置 → 声音」的电平和当前采集方式，尝试切换。若有电平但没有文字，保留问答区错误信息和时间点以便区分采集与识别问题。
4. 结束后在记录中逐段回放，核对切换前后两路转录、时间与波形。硬件重连期间的真实声音无法从静音补位中恢复。
5. 另用无敏感内容的测试窗口核对共享。分别在普通、隐身、直通、限时恢复、切换桌面后查看接收端。整屏、单窗口、标签页应分别验证。

## 本地文档知识库（Micro-RAG · v2.0）

- **独立可完全关闭**：RAG 模块默认关闭，不启动任何本地推理进程、不占用额外内存；需要时点击左侧边栏 **「文档」** 一键开启，关闭后立刻恢复纯净 Lite 状态。
- **多项目独立建库**：可创建多个独立 Project，每个 Project 支持绑定多个本地文件夹（支持 PDF、Word/RTF、Markdown、代码与纯文本，自动识别无文字扫描版 PDF）。删除项目时会同步删除所有模型下对应的向量数据库。
- **按模型严格隔离存储**：向量库保存在 `~/Documents/Meeting Me/Embedding/<模型空间>/`，同一时间仅激活 1 个向量模型；切换到新模型时会提示先为当前模型建立索引，避免向量空间污染。
- **本地与在线 Embedding**：
  - **本地 GGUF（路线 A · 推荐）**：按需从 GitHub Releases 下载轻量 `llama-server`（~20 MB，免 Python/uv）与单文件模型（主力 `Qwen3-Embedding-0.6B` ~396 MB）至 `~/Meeting Me/`，空闲 5 分钟自动退出释放全部内存；
  - **本机 Ollama（路线 C）**：自动扫描本机 Ollama 模型直连 `/api/embed`；
  - **在线模型**：复用「设置 → 密钥」中已保存的 OpenAI、Gemini、OpenRouter、NVIDIA NIM 等密钥，建库前会先展示文件数与预估 Token 防误烧额度。
- **三档 Rerank 精排（1.2 秒超时熔断保底）**：默认 **L0 内置 RRF + 核心词覆盖**（0 开销）；可选 **L1 在线 Rerank API**（OpenRouter / NVIDIA / Jina / Voyage / Cohere）或 **L2 本地 GGUF**（复用同一个 `llama-server --reranking` 跑 `bge-reranker-v2-m3`）。
- **历史会议背景 & 小窗按需开关**：支持独立同步历史会议（仅索引总结与转录，不索引 AI 历史回答并自动排除当前会议）。使用在线向量模型时，首次发送前会先征求确认，之后每场会议结束时自动发送。会议悬浮小窗在 `🌐 联网` 旁提供独立的 **`📚 RAG`** 开关——**只有点亮后提问才会触发知识库检索**，未点开完全走原版极速回答；点右侧小箭头可弹出受隐身保护的快捷菜单切换项目。

## 自动检查更新（v2.0）

在 **设置 → 通用 → 软件更新** 可开启启动时静默检查（每 24 小时一次，隐身模式下绝不弹窗）或手动点击「检查更新」。发现 GitHub 新版本后可一键下载、核验 SHA-256 与代码签名并自动替换重启应用（请先将 `Meeting Me.app` 放入 `/Applications` 目录）。

<a id="mlx-uv-troubleshooting"></a>
## MLX 本地转录 `uv` 安装与排查

为保持软件轻量，Meeting Me 不内置 `uv`。首次下载 MLX 本地转录模型（`Nemotron 3.5 · MLX`、`Qwen3-ASR`）时，应用会自动检测本机是否已有 `uv`；若未安装，会自动从 `astral-sh/uv` GitHub Releases 按需下载静态二进制并做 SHA-256 校验，存放至 `~/Meeting Me/Runtime/bin/uv`。随后，每个 Python 软件包都会与应用自带的 SHA-256 列表核对，不一致时安装会停止。

如果因网络或代理原因自动下载失败，可在「终端」手动安装 `uv` 后回到应用重新点击下载：

```sh
# 方式一：官方安装脚本
curl -LsSf https://astral.sh/uv/install.sh | sh

# 方式二：Homebrew
brew install uv
```

若本机无法访问 GitHub 或 Hugging Face，请先配置系统代理，或改用无需 `uv` 的 **Nemotron 3.5 · Core ML** / **Apple Speech（macOS 26+）** / 任意在线转录服务。

## 回归测试

`swift test` 默认运行独立单元测试。在 macOS 26+ 安装英语语音包和英译简中离线包后，可指定一段包含英文单词 `project` 的单声道 16 kHz Int16 PCM，运行本机双路识别和翻译集成测试：

```sh
MEETING_TEST_PCM=/absolute/path/sample.pcm swift test -j 6
MEETING_TEST_NEMO=1 MEETING_TEST_PCM=/absolute/path/sample.pcm swift test --filter testLocalSpeechIntegration
# 同时安装两个 Nemotron 后端后对比本机性能
MEETING_TEST_PCM=/absolute/path/sample.pcm MEETING_BENCH_PCM=/absolute/path/sample.pcm swift test -c release -j 6
```

Debug 构建另有显式启用的本机诊断。可用 `CONFIGURATION=debug` 构建，注意构建脚本会更新 `dist` 内的应用包。运行 `open -n "dist/Meeting Me.app" --args --local-audio-check /absolute/path/report.log` 会实际采集默认麦克风和系统声音约 30 秒。默认系统法语、麦克风中文，可附加 `--english` 测试英语系统声道、`--screen-audio` 测试备用采集、`--switch` 延长至 60 秒手动切换耳机、`--compare-mics` 中途切换采集方式。正常完成后会清理临时会议，只留下统计报告。请在获准录音的环境使用。
