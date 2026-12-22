<div align="center">

<img src="docs/images/icon.png" width="128" alt="Meeting Me">

# Meeting Me

**超高性能本地双语实时翻译 & Mac 原生 AI 会议助手 · 纯血 Swift 打造，告别天价订阅！** ✨

媲美人工的本地实时翻译 · GPU 流式转录 · 本地 Micro-RAG 知识库 · 联网上下文问答 · 免费 Cluely 替代方案 🚀

**🌍 超高性能本地双语翻译 · 💸 $0 订阅 · 🕵️ 免费隐身模式 · 📚 独立模块 RAG · 🌐 联网实时问答 · ⚡ 小巧 Mac 原生**

![macOS](docs/images/badges/macos.svg)
![Swift](docs/images/badges/swift.svg)
![MLX](docs/images/badges/mlx.svg)
![Free](docs/images/badges/free.svg)
![Keychain](docs/images/badges/keychain.svg)
[![Download](docs/images/badges/download.svg)](https://github.com/mneves75/Meeting-Me/releases/latest)

[English](README.md) · 简体中文 · [Français](README.fr.md) · [Español](README.es.md) · [✨ 功能详解](#完整功能介绍) · [🚀 快速开始](#快速开始) · [📖 完整指南](GUIDE.md)

<br>

<img src="docs/images/panel.png" width="700" alt="Meeting Me 悬浮会议小窗（英文界面预览），展示隐身模式、双语实时字幕、RAG 开关、代码回答与知识库引用">

</div>

**[v2.9.0](SECURITY.md)** · 在线建立索引前，请分别确认每个项目和历史会议的发送地址。远程 Ollama 和旧索引也需要确认。地址变更后需要重新确认。自动网页搜索默认关闭。

## 浮动聊天 · v2.9.0（build 23）

在侧栏或 Meeting Me 菜单打开**浮动聊天**。默认模型为 **Codex App Server · `gpt-6.3-astra` · `medium`**（需要 Codex 0.179 或更高版本）；底部选择器可切换到 **设置 → 模型** 中已启用的任意路由（本机 CLI、Ollama/OpenAI 兼容端点、OpenAI、Anthropic、Gemini 等）。输入或按 **⌘V** 粘贴文字和**最多 4 张图片**（每张转为最长 1600 px 的 JPEG），检查缩略图后按 **⌘↩** 发送。快捷按钮**解释概念**、**总结幻灯片**、**翻译成葡语**可填入提示词。收起按钮把面板变成单行紧凑栏；回复流式返回时自动展开，完成后恢复单行。

**显式附加上下文：** 默认不附带任何会议数据。**框选**、**窗口**、**RAG**、**转录**按钮仅向当前消息添加上下文，并显示可见标记：手动框选或窗口截图、一个已建库的本地 RAG 项目（仅使用本地 GGUF 嵌入与内置重排），或最近 24 行转录（最多 8,000 字符）。发送成功后这些选择会清空；只有主动选择时，截图和文档才会发送给所选提供商。聊天仅保留最近 10 轮完整对话且不超过 48,000 UTF-8 字节，不写入会议归档，需要已认证的提供商。浮动窗口可能出现在屏幕共享中，不保证不可见。

录制时，点击“结束会议”即可停止录制并保留聊天窗口。“新聊天”也会清除撤销历史。取消操作无法撤回已发送给提供商的数据。

开一场两小时的全英文会议？边听边看顺滑的双语字幕，走神漏听随时往回翻！轮到你发言时，轻按快捷键，AI 自动结合完整会议上下文，并在你开启 **`📚 RAG`** 时检索你的**本地项目文档与历史会议知识库**，帮你组织好“直接能说出口”的自然回答 💬 散会之后，分轨录音、带时间戳的全文转录和结构化纪要全部稳稳留在你自己的 Mac 里。

**整套流程可以 100% 本地离线免费跑完！** 使用 **Apple Speech** 或 **MLX GPU 转录** + **本地 Metal GPU `Hy-MT3 1.8B`（无需 Ollama）/ Ollama / Apple 离线翻译** + **本地 GGUF（`Qwen3-Embedding-0.6B`）/ Ollama 知识库 RAG** + **本机 Ollama 大模型**，一分钱 API 费都不用花，无任何会议机器人进会。原生内置**简体中文、English、Français、Español** 四语界面（系统语言不在支持列表时自动默认使用 **English**），且界面语言与 AI 回答语言（`{targetlanguage}`）完全独立可配。

---

## 🌍 超高性能本地双语实时翻译 —— 质量远超 Teams、Google Meet 等内置翻译

主流会议软件（**Microsoft Teams**、**Google Meet**、**Zoom**）自带的实时翻译往往生硬直译、半句乱断、延迟高。Meeting Me 在翻译引擎层做了深度工程优化：

- **深度优化的流式按句缝合翻译引擎：** 基于 macOS `NaturalLanguage` 实时分句、跨切片残尾自动粘合、英/法语缩写与短段防误切，以及**可自定义阈值的无句号长段逗号/分号（`, ， ; ；`）切分机制**（保留残尾继续与下一段粘合）。整条流式链路始终**只专注当前一句话**，已说完的句子即刻锁定不重复翻译，定稿零闪烁、超低延迟跳字。
- **一键直装 `Hy-MT3 1.8B`（Metal GPU，无需 Ollama）：** 直接在 **「设置 → 翻译」** 一键下载、查看实时进度或删除 **Hy-MT3 1.8B（Q4_K_M，1.35 GB）**。基于按需 Metal `llama-server` 原生推理，完整支持 **macOS 15.0+ 与 26.0+**，覆盖 **102 种语言**并自动识别原文语种（无需手动选原文语言，只需指定译文语言），自动预热秒出字、闲置自动卸载、退出零残留。
- **配合专用本地翻译模型，准确率接近人工翻译：** 结合原生 **Hy-MT3 1.8B**、**Ollama**（如 **Hy-MT3 7B** 或 **TranslateGemma 4B**）、**Apple 离线翻译**（macOS 26.0+）或云端翻译（**Google Live Translate**、**Google 翻译**、**DeepL**），在极低硬件开销下即可输出自然连贯、**接近专业人工翻译水准**的双语实时字幕，且 100% 隐私本地可控、零月费。

---

## 🔥 为什么选 Meeting Me，而不是天价 Cluely？

[Cluely](https://cluely.com/pricing) 真的太贵了——尤其是大家最想要的**隐身模式（Pro + Undetectability）要价 $249.99**！💸

而 Meeting Me 把隐身模式、本地 GPU 转录、实时双语字幕、本地 Micro-RAG 文档知识库、自定义提示词和全上下文 AI 问答全部做进了免费开源的轻量级 Mac 原生应用里，**$0 订阅，随你畅用**！

| 你最关心的事 | Meeting Me 2.0 ✨ | [Cluely 官方方案](https://cluely.com/pricing) |
| --- | --- | --- |
| 🕵️ 隐身模式与窗口保护 | **全免费内置！** 窗口截屏保护（`sharingType = .none`）、限时隐藏、鼠标直通与按住交互、Dock 伪装图标、全自定义全局快捷键 | 价格昂贵，隐身模式（Pro + Undetectability）要价 **$249.99** |
| 📚 本地 Micro-RAG 文档知识库 | **免费内置且可独立总开关！** 支持整个文件夹（PDF/DOCX/MD/代码）+ 历史会议向量索引、本地 GGUF / Ollama / 在线模型、三级精排与会中按需开关 | 免费版限制文件数量与上下文 |
| ⏱️ 长时间开会、高频提问 | **完全免费，本地转录和提问 0 配额、0 时长限制** | Starter 限制 AI 回答和笔记次数，畅用全靠高价订阅 |
| 🧠 模型自由与成本 | **完全由你决定：** 100% 本地 0 成本，或自带 API Key 接入 **12 家大模型商** 与 **14 种语音识别引擎** | 绑定托管订阅，月月付费 |
| ✍️ 提示词与独立回答语言 | **每个快捷按钮提示词随便改**，支持独立的 `{targetlanguage}` 默认回答语言与拖拽式多模型故障转移 | 以托管默认为准 |
| 🔐 密钥安全与零后台残留 | **单条目 macOS 钥匙串保险库**统一加密；文件全留本地；无机器人进会；退出软件立即清理所有子进程，零后台驻留 | 云端托管处理 |

> 💡 窗口保护依赖 macOS 与会议软件机制，无法保证所有录屏或整屏共享场景 100% 不可见，重要场合请先在接收端实测确认。

---

## ⚡ 极简轻量化原生 Mac 架构

纯血 **Swift + SwiftUI + AppKit + Core Audio + SQLite3 FTS5 + Accelerate vDSP** 打造，安装包仅约 **19 MB** —— 告别臃肿 Electron、零内置权重、零第三方 RAG 依赖，**关闭或退出软件后零后台残留进程**。

- **一切按需下载：** 只用系统自带 Apple Speech 时，无需安装 Python、`uv` 或 `llama-server`。需要 MLX GPU 识别或本地 GGUF RAG 时，软件会自动按需下载官方独立 `uv` 或 Metal 加速 `llama-server` 与校验模型，并提供实时阶段 + MB/MB 进度条。
- **真正可独立关闭的 RAG 模块：** 关闭 RAG 总开关后 **0 进程、0 内存占用**，会议小窗也不显示任何多余控件。

| 使用需求 | 推荐引擎 |
| --- | --- |
| 🏃 零配置光速上手 | **Apple Speech（`SpeechAnalyzer`）** —— macOS 26.0+ 离线语音包，支持自动语种识别 |
| 🚀 榨干 Apple Silicon GPU | **MLX 加速** —— **Nemotron 3.5**、**Qwen3-ASR 0.6B**、**Qwen3-ASR 1.7B**（无 `uv` 时自动从 GitHub 下载独立 `uv` 并部署隔离 Python 3.12 环境） |
| 🧩 系统级硬件调度 | **Core ML** —— **Nemotron 3.5**，自动调度 Apple Silicon 算力 |
| ☁️ 云端与自建服务 | **Deepgram（流式 Nova-3）**、**Soniox（流式）**、**OpenAI Whisper**、**Groq**、**ElevenLabs（Scribe v2）**、**Azure Speech**、**IBM Watson**、**NVIDIA Riva / NIM**、**Google Cloud** 及本地 **whisper.cpp** |

📊 **本机实测（M1 Max）：** 同一段 6.02 秒英文录音，Nemotron 预热后中位耗时仅 **MLX 0.24 秒**、**Core ML 1.42 秒**。[查看测试方法](GUIDE.md#本地识别)

🛡️ **自动掉线兜底：** 云端识别出错时，按声道自动无缝切换到本地备用模型（macOS 26+ 最终托底 Apple Speech）并自动回放最近最多 60 秒未定稿音频，静音绝不误切换。

<p align="center"><img src="docs/images/settings-speech.png" width="820" alt="Settings Speech 界面预览：本地 MLX Nemotron 3.5、云端转录管理、备用转录与 Apple 离线语言包"></p>

---

## ✨ 完整功能介绍

### 01 · 🎙️ 会前工作台、双轨分录与 WebRTC AEC3 去回声

一键切换 **Online Meeting（线上双轨：系统声音 + 麦克风）**、**In-Person（线下仅麦克风）** 或 **Live Translate（仅系统声音）**。用笔记本外放开会时，可直接开启纯进程内 **WebRTC AEC3 麦克风去回声与降噪** —— 不压低系统音量、绝不干扰 Zoom / Teams / 浏览器通话。开会前还可直接选择默认 **RAG 项目**、填写会议背景并拖入参考附件。

<p align="center"><img src="docs/images/home.png" width="820" alt="Meeting 主界面预览：三种模式卡片、WebRTC 回声消除、会前 RAG 项目设置栏与会议背景附件"></p>

---

### 02 · 🎬 独立双语悬浮字幕模式（`Live Translate`）

看外语网课、技术发布会或海外直播？开启 **Captions Mode（字幕模式）**，弹出极简无打扰悬浮双语字幕条：拥有**独立的字幕字号与转录/翻译行数设置**（与会议模式完全隔离）、支持**译文连续排布不换行**（句间以空格隔开，小空间阅读更快）、透明度、深浅皮肤，并支持开启 **实时翻译不保存历史**，纯当外挂字幕不占历史空间。支持 **Hy-MT3 1.8B**（本地 Metal GPU，macOS 15+）、**Apple 离线翻译**（macOS 26.0+）、**Google Live Translate**、**Google 翻译**、**DeepL** 与本机 **Ollama**。

<p align="center"><img src="docs/images/subtitles.png" width="760" alt="独立悬浮双语字幕窗口预览"></p>

---

### 03 · 📚 独立模块本地 Micro-RAG 文档知识库 *（v2.0 全新升级）*

把你的架构文档、简历、技术方案、代码库与历史会议变成私密、极速、按项目隔离的本地知识库 —— 核心代码完全物理隔离在独立 Swift 模块 `MeetingMeRAG` 中，可随时通过总开关完整启用或彻底关闭。

<p align="center"><img src="docs/images/documents.png" width="820" alt="Documents 知识库管理界面预览：当前本地 Qwen3-Embedding-0.6B 模型、历史会议索引、项目文件变动扫描与可滚动完整切片检索测试"></p>

- **会议小窗按需开关（`📚 RAG ▾`）：** 位于悬浮小窗 `🌐 Web` 按钮旁边，**只有主动点开 `RAG` 开关时提问才会检索知识库**；关闭即恢复普通上下文回答。点击下拉箭头可在隐身保护浮层中即时切换项目或历史会议范围，回答下方自动展示可折叠的 **`参考了 N 处知识库资料`** 引用来源。
- **纯手动「文件变动扫描」（零后台常驻监听）：** 不挂载任何后台 `FSEvents` 监听进程，保持软件极致轻量。手动点击 **Scan File Changes** 即可自动识别新增、修改、已删除文件（同步清理失效向量片段）、标注丢失文件夹，并在修改切片大小后自动触发重新切片。
- **可滚动完整切片检索测试：** 在「文档」页底部直接输入测试问题，命中结果放在带独立滚动条的视图框中，**无行数截断**，可完整审阅每一条切片全文、字符数、相关度得分并一键复制。
- **按模型彻底隔离的 SQLite 向量空间：** 存储在 `~/Documents/Meeting Me/Embedding/<模型>/projects/<项目ID>.sqlite` 与 `_meetings.sqlite`，基于 macOS 原生 **SQLite3 FTS5 + Accelerate vDSP SIMD** 实现精确混合检索。不同维度向量永不混库，删除项目时自动联动清理所有模型目录下的对应数据库。

#### Embedding 路线、模型推荐切片大小与三级精排

<p align="center"><img src="docs/images/rag-models.png" width="680" alt="Embedding & Rerank 模型配置弹窗预览：模型推荐与自定义切片大小、本地 GGUF / Ollama / 在线扫描切换与 Rerank 精排"></p>

- **三条 Embedding 路线自由选：**
  - **本地离线 GGUF（推荐）：** 自动从 `ggml-org/llama.cpp` 按需下载 arm64 Metal `llama-server` 与单文件 `.gguf` 模型（内置 `Qwen3-Embedding-0.6B`、`BGE-M3`、`Nomic Embed Text v1.5` 及自定义本地 `.gguf`），带实时字节进度条，闲置 **5 分钟自动卸载释放显存**。
  - **本机 Ollama：** 自动扫描 `/api/tags` 发现本机已拉取的向量模型，通过 `/api/embed` 推理。
  - **在线服务商：** 仅展示你在「设置 → 密钥」中已配置密钥的服务商，实时扫描可用 Embedding 模型（自动过滤已下线的旧版 Gemini 模型）并实测真实输出维度。
- **社区推荐最优切片 + 自由定制（`400–8000` 字）：** 默认 **`1,400` 字**，顶部根据当前选中的模型动态给出 **`Rec. XXXX`（推荐切片）** 一键按钮（Qwen3-Embedding-0.6B / BGE-M3 / OpenAI small 推荐 `1400`、Nomic v1.5 推荐 `1000`、Gemini Embedding 推荐 `1600`、OpenAI large 推荐 `1800`、NVIDIA nv-embedqa 推荐 `900`），并支持 `800 / 1400 / 2400 / 4000` 快捷预设与自定义步进调节。
- **三级精排（Rerank）+ 1.2 秒熔断回退：**
  - **L0 内置 RRF**（默认，`< 1 ms`、零依赖）：倒数排名融合 + 核心词覆盖率加权 + 时效与来源多样性控制。
  - **L1 在线 Rerank API：** 支持 OpenRouter、NVIDIA NIM、Jina AI、Voyage AI、Cohere 及兼容 `/rerank` 接口。
  - **L2 本地 GGUF 精排：** 支持 `BGE Reranker v2 M3`，直接复用 `llama-server --reranking`。
  - L1 / L2 超时（默认 `1.2s`，可在 `0.5s–3.0s` 调节）立即自动回退 L0，绝不拖慢会议实时回答。

---

### 04 · 🤖 听懂整场会的 AI 助手、屏幕视觉与 12 家模型故障转移

每次提问都完整携带带时间戳的双路发言（含实时修正）、会议背景资料以及按需注入的联网或 RAG 片段：

- **快捷指令与全局热键：** 一键触发 **要回答的问题（Question）**、**我应该回答什么（Answer）**、**当前在讲什么（Recap）**、**跟进问题（Follow-up）** 与 **自定义（Custom）**。
- **整屏 / 框选截图解题：** 快捷键框选题目或 PPT，自动以规范 Markdown、等比例代码块与一键复制排版呈现。
- **会议内临时联网搜索（`🌐 Web`）：** 支持 **DeepSeek、Gemini、OpenAI、Anthropic、OpenRouter** 官方联网工具，自动切换支持联网的模型，仅对当前会议生效并在散会后重置。
- **12 家 AI 服务商 + 拖拽故障转移：** 原生支持 **OpenAI、Anthropic (Claude)、Gemini、DeepSeek、OpenRouter、Groq、NVIDIA NIM、LiteLLM、Sidrune、9Router、AgentRouter** 及任意 **OpenAI 兼容接口（含本机 Ollama）**；支持同服务商多选模型与拖拽调整优先级。

<p align="center"><img src="docs/images/settings-models.png" width="820" alt="Settings Models 界面预览：多服务商 AI 回答模型列表、拖拽优先级与联网能力标识"></p>

---

### 05 · 📂 歌词同步回放、音视频导入与整洁历史管理

在 **History（会议记录）** 中回看往期会议或导入本地音视频转录：支持**音乐歌词式高亮同步回放**（单击定位、双击播放、手动浏览防打扰滚动）、对齐波形与进度条、**批量删除**，且 `Settings/`、`Meetings/`、`Embedding/` 三大目录完全分离。会后自动纪要严格仅依据原始转录生成，你的私密提问与背景笔记绝不混入纪要。

<p align="center"><img src="docs/images/history.png" width="820" alt="History 会议详情界面预览：音频波形回放条、歌词同步时间戳转录与一键总结"></p>

---

### 06 · 🕵️ 免费隐身模式、小窗定制与 GitHub 自动更新

- **加固级隐身模式（100% 免费）：** 在主窗口、悬浮小窗、独立字幕条、快捷浮层（`RAGQuickMenu` / `ModelQuickMenu` / `PanelMenu`）、文件选择器、弹窗 Sheet 与框选截屏遮罩上全链路强制 `sharingType = .none` + 窗口菜单排除，并在空间切换、外接屏变更、唤醒与激活时持续重加固。提供 **Dock 图标伪装**（正常/隐身独立配置）、隐藏菜单栏图标、**鼠标直通 + 按住交互**、**限时隐藏**、一键全局隐藏热键与静默自动结束。
- **高度可定制悬浮小窗：** 自由调节深/浅皮肤、透明度、**会议模式与字幕模式各自独立的字号及转录/翻译行数**、双模式通用的**译文自动换行/连续续写开关**、无多余发言人标签的极简字幕显示与最小宽度。
- **内置 GitHub 检查更新与安全自动更新 *（v2.0 新增）*：** 在 **Settings → General** 中一键检查 GitHub 最新 Release（也支持启动静默检查，隐身模式绝不弹窗），自动下载 `arm64.zip` 并执行 **SHA-256 + Bundle ID + `codesign --verify --deep --strict`** 校验，失败自动回滚、成功原子替换并重启。

<p align="center">
  <img src="docs/images/settings-panel.png" width="820" alt="Settings Panel 界面预览：悬浮小窗主题、透明度、会议与字幕独立字号及截屏设置">
</p>

<p align="center">
  <img src="docs/images/settings-general.png" width="820" alt="Settings General 界面预览：四语界面切换、独立 AI 回答语言 {targetlanguage} 与无活动自动结束">
</p>

<p align="center">
  <img src="docs/images/settings-updates.png" width="820" alt="Settings General 下半部分预览：Dock 图标伪装、RAG 知识库总开关与 GitHub 软件自动更新 v2.0">
</p>

---

## 🚀 快速开始

需要 **Apple Silicon Mac** 与 **macOS 15.0+（Sequoia）**。*（系统原生 Apple Speech 离线识别与 Apple 离线翻译需要 macOS 26.0+，macOS 26.4+ 自动启用低延迟翻译策略；macOS 15 完整支持本地 **Hy-MT3 1.8B** Metal GPU 翻译、MLX GPU 识别、Nemotron Core ML、Whisper、全部云端识别、Google / DeepL / Ollama / Google Live 翻译、WebRTC AEC3、Micro-RAG、自动更新与隐身模式。）*

### 方式一 · 直接下载免编译版 *（推荐，无需 Xcode）*

1. 下载 [`MeetingMe-v2.9.0-arm64.zip`](https://github.com/mneves75/Meeting-Me/releases/tag/v2.9.0).
2. 使用随附的 `.sha256` 文件核对 ZIP。
3. 解压 ZIP，把 `Meeting Me.app` 移至 `/Applications` 并打开。

> 移入 `/Applications` 后，后续版本可直接在 **「设置 → 通用 → 检查更新」** 中一键自动更新并重启。

### 方式二 · 从源码自行编译

需要兼容的 Xcode，两行命令即可打包并启动：

```sh
./scripts/build.sh
open "dist/Meeting Me.app"
```

### 首次使用配置

1. 🌍 可随时在 **「设置 → 通用」** 切换语言（简体中文 / English / Français / Español / 跟随系统；若系统语言不在支持列表中自动默认英文）。
2. 🎧 在 **「设置 → 声音」** 选好模式与音频设备，点击 **测试声音** 确认电平跳动。
3. 🗣️ 在 **「设置 → 转录」** 下载 Apple Speech 语言包，或点击下载 MLX 模型（缺失 `uv` 时会自动按需下载独立版 `uv` 与 Python 3.12 环境）。
4. 📚 *（可选）* 在 **「文档」**（或 **「设置 → 通用」**）打开 RAG 知识库总开关，下载本地 GGUF 模型或选择 Ollama / 在线模型，关联项目文件夹并点击 **建立索引**。
5. ▶️ 点击 **开始会议** 即可开聊！仅使用转录和双语字幕时，甚至无需配置任何大模型 API。

完整进阶配置、Core ML / AEC3 构建、RAG 架构说明与 MLX/`uv` 排查请查阅 [📖 完整指南（GUIDE.md）](GUIDE.md)。

---

## 🔐 隐私与安全设计

- **单条目 macOS 钥匙串保险库：** 所有大模型、云端转录、翻译与在线 Rerank API 密钥以及 **Google Cloud 服务账号 JSON** 均统一加密保存在 **macOS Keychain**（`local.meetingme.desktop`），绝不明文写入配置文件；Gemini 密钥严格通过 HTTP Header 传递，不暴露在 URL 参数中。
- **100% 本地数据主权：** 录音、转录、纪要与 RAG 向量库均保存在 `~/Documents/Meeting Me/{Settings, Meetings, Embedding}`，零遥测、无会议机器人。
- **退出零后台驻留：** 非会议状态下关闭主窗口或退出应用时，同步彻底终止所有本地推理子进程（`llama-server` 与 `mlx_worker.py`），绝不遗留后台常驻进程。
- 开始前请确认参会者知情同意，并遵守会议、考试或面试规则。若追求 100% 离线，请同时检查主/备服务、自动总结、自动检查更新及 iCloud 文稿同步设置。
