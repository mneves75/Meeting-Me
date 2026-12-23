import SwiftUI
import UniformTypeIdentifiers

// MARK: - Reusable Badges & Reply Language Picker

struct BadgePill: View {
    let text: String
    var icon: String? = nil
    var tint: Color = .secondary
    var filled: Bool = false

    var body: some View {
        HStack(spacing: 3) {
            if let icon { Image(systemName: icon).font(.caption2) }
            Text(text).font(.caption2.weight(.medium)).lineLimit(1)
        }
        .foregroundStyle(filled ? tint : tint.opacity(0.95))
        .padding(.horizontal, 6)
        .padding(.vertical, 2.5)
        .background(tint.opacity(filled ? 0.14 : 0.08), in: Capsule())
    }
}

struct ReplyLanguagePicker: View {
    @Binding var replyLanguage: String
    let uiLanguage: AppLanguage
    var compact: Bool = false
    @State private var customMode = false

    private var isCustom: Bool {
        let trimmed = replyLanguage.clean
        return customMode || (!trimmed.isEmpty && !ReplyLanguages.presets.contains(trimmed))
    }

    var body: some View {
        let l = uiLanguage
        let resolvedDefault = l.nativeName
        VStack(alignment: .leading, spacing: 8) {
            Picker(
                tr("默认回答语言", en: "Default Reply Language", fr: "Langue de réponse par défaut", es: "Idioma de respuesta predeterminado", pt: "Idioma padrão da resposta", in: l),
                selection: Binding(
                    get: { isCustom ? "__custom__" : replyLanguage.clean },
                    set: { value in
                        if value == "__custom__" {
                            customMode = true
                        } else {
                            customMode = false
                            replyLanguage = value
                        }
                    })
            ) {
                Text(
                    tr("跟随界面语言", en: "Follow Interface Language", fr: "Suivre la langue de l'interface", es: "Seguir el idioma de la interfaz", pt: "Seguir o idioma da interface", in: l)
                        + " (\(resolvedDefault))"
                ).tag("")
                Divider()
                ForEach(ReplyLanguages.presets, id: \.self) { preset in
                    Text(preset).tag(preset)
                }
                Divider()
                Text(tr("自定义…", en: "Custom...", fr: "Personnalisé…", es: "Personalizado…", pt: "Personalizar…", in: l)).tag("__custom__")
            }
            if isCustom {
                TextField(
                    tr(
                        "输入任意语言或要求，例如：中英双语（专业术语保留英文）、跟随会议原语言",
                        en: "Enter any language or style, e.g. Bilingual Chinese/English, Japanese, Follow meeting language",
                        fr: "Saisis une langue ou un style, ex. Bilingue FR/EN, Japonais, Langue de la réunion",
                        es: "Escribe cualquier idioma o estilo, p. ej. Bilingüe ES/EN, Japonés, Idioma de la reunión",
                        pt: "Digite um idioma ou estilo, como “chinês e inglês”, “japonês” ou “seguir o idioma da reunião”",
                        in: l),
                    text: $replyLanguage
                )
                .textFieldStyle(.roundedBorder)
            }
            if !compact {
                HStack(spacing: 6) {
                    Text(ReplyLanguages.token)
                        .font(.system(.caption, design: .monospaced).weight(.semibold))
                        .foregroundStyle(Color.jade)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.jade.opacity(0.11), in: RoundedRectangle(cornerRadius: 5))
                    Text("→")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(replyLanguage.clean.isEmpty ? resolvedDefault : replyLanguage.clean)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }
            }
        }
    }
}

// MARK: - Provider Groupings

private enum ProviderGroups {
    static let localCLI: [Provider] = [.codexAppServer, .piCLI]
    static let native: [Provider] = [.openai, .anthropic, .gemini, .deepseek, .groq, .nvidia]
    static let routers: [Provider] = [.openrouter, .litellm, .sidrune, .nineRouter, .agentRouter, .custom]
}

extension Provider: Identifiable { var id: String { rawValue } }

// MARK: - Model Settings (Menu-Driven, Clean Active List)

struct ModelSettings: View {
    @ObservedObject var s: Session
    var onOpenSecrets: () -> Void = {}

    @State private var lists = [Provider: [String]]()
    @State private var pickingProvider: Provider?
    @State private var draggingRouteID: UUID?
    @State private var dragVisualOffset: CGFloat = 0
    @State private var dragSwapDelta: CGFloat = 0
    @State private var rowHeight: CGFloat = 62

    private func hasKey(_ p: Provider) -> Bool {
        !Vault.read(p.rawValue).isEmpty
    }

    private var configuredRouteIDs: [UUID] {
        s.settings.routes.filter { !$0.model.clean.isEmpty }.map(\.id)
    }

    private func moveConfigured(_ id: UUID, _ delta: Int) {
        let visible = configuredRouteIDs
        guard let pos = visible.firstIndex(of: id), visible.indices.contains(pos + delta) else { return }
        let targetID = visible[pos + delta]
        guard let a = s.settings.routes.firstIndex(where: { $0.id == id }),
            let b = s.settings.routes.firstIndex(where: { $0.id == targetID })
        else { return }
        s.settings.routes.swapAt(a, b)
    }

    private func removeRoute(_ id: UUID) {
        s.settings.routes.removeAll { $0.id == id }
    }

    @ViewBuilder
    private func addModelMenu(lang l: AppLanguage) -> some View {
        Menu {
            Section(tr("本机 CLI 与订阅", en: "Local CLIs & Subscriptions", fr: "CLI locaux et abonnements", es: "CLI locales y suscripciones", pt: "Assinaturas e CLIs locais", in: l)) {
                ForEach(ProviderGroups.localCLI, id: \.self) { p in
                    Button {
                        pickingProvider = p
                    } label: {
                        Text(providerMenuLabel(p, lang: l))
                    }
                }
            }
            Section(tr("官方原生模型", en: "Official Native Providers", fr: "Fournisseurs natifs", es: "Proveedores nativos", pt: "Provedores nativos oficiais", in: l)) {
                ForEach(ProviderGroups.native, id: \.self) { p in
                    Button {
                        pickingProvider = p
                    } label: {
                        Text(providerMenuLabel(p, lang: l))
                    }
                }
            }
            Section(tr("路由网关与 OpenAI 第三方", en: "Routers & 3rd-Party OpenAI", fr: "Routeurs et tiers OpenAI", es: "Routers y terceros OpenAI", pt: "Roteadores e serviços de terceiros compatíveis com a OpenAI", in: l)) {
                ForEach(ProviderGroups.routers, id: \.self) { p in
                    Button {
                        pickingProvider = p
                    } label: {
                        Text(providerMenuLabel(p, lang: l))
                    }
                }
            }
        } label: {
            Label(tr("添加模型", en: "Add Model", fr: "Ajouter un modèle", es: "Añadir modelo", pt: "Adicionar modelo", in: l), systemImage: "plus")
        }
        .menuStyle(.borderedButton)
        .tint(Color.jade)
        .fixedSize()
    }

    private func providerMenuLabel(_ p: Provider, lang l: AppLanguage) -> String {
        var text = p.title(in: l)
        if p.supportsWebSearch { text += "  🌐" }
        let count = s.settings.selectedModels(for: p).count
        if count > 0 { text += " (\(count))" }
        return text
    }

    var body: some View {
        let l = s.lang
        let visibleIDs = configuredRouteIDs
        let enabledOrder = s.settings.enabledRoutes.map(\.id)
        let webCount = s.settings.enabledRoutes.filter { $0.provider.supportsWebSearch }.count

        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // Header card
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .center, spacing: 8) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(tr("回答模型", en: "AI Answer Models", fr: "Modèles de réponse IA", es: "Modelos de respuesta IA", pt: "Modelos de resposta da IA", in: l))
                                .font(.title3.weight(.semibold))
                            Text(tr(
                                "已启用模型按从上到下顺序调用，失败自动切换下一个。点击「添加模型」选择供应商并勾选模型。",
                                en: "Enabled models are tried from top to bottom with automatic failover. Click Add Model to choose a provider.",
                                fr: "Les modèles activés sont essayés dans l'ordre avec bascule automatique. Clique sur Ajouter un modèle.",
                                es: "Los modelos activados se prueban en orden con respaldo automático. Pulsa Añadir modelo.",
                                pt: "O app tenta os modelos ativos de cima para baixo. Se um falhar, passa ao próximo. Clique em Adicionar modelo para escolher um provedor.",
                                in: l))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        addModelMenu(lang: l)
                    }
                    Divider()
                    HStack(spacing: 10) {
                        BadgePill(
                            text: tr("已启用 \(enabledOrder.count)", en: "\(enabledOrder.count) Active", fr: "\(enabledOrder.count) actif(s)", es: "\(enabledOrder.count) activos", pt: "\(enabledOrder.count) ativos", in: l),
                            icon: "checkmark.circle.fill",
                            tint: enabledOrder.isEmpty ? .secondary : Color.jade,
                            filled: true)
                        BadgePill(
                            text: tr("支持联网 \(webCount)", en: "\(webCount) Web-Ready", fr: "\(webCount) Web", es: "\(webCount) Web", pt: "\(webCount) com busca na web", in: l),
                            icon: "globe",
                            tint: webCount == 0 ? .secondary : .blue,
                            filled: true)
                        Spacer()
                        Button {
                            onOpenSecrets()
                        } label: {
                            Label(tr("管理密钥", en: "Manage Keys", fr: "Clés API", es: "Claves API", pt: "Gerenciar chaves", in: l), systemImage: "key")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
                .padding(16)
                .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.08)))

                // Configured models list
                if visibleIDs.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "cpu")
                            .font(.largeTitle)
                            .foregroundStyle(.secondary.opacity(0.6))
                        Text(tr("尚未添加回答模型", en: "No AI models added yet", fr: "Aucun modèle IA ajouté", es: "Aún no hay modelos IA añadidos", pt: "Nenhum modelo de IA adicionado", in: l))
                            .font(.headline)
                        Text(tr(
                            "支持 OpenAI、Anthropic、Gemini、DeepSeek、OpenRouter、NVIDIA、LiteLLM、Sidrune、9Router、AgentRouter 等 12 家供应商，并支持每个供应商多选模型。",
                            en: "Supports 12 providers including OpenAI, Anthropic, Gemini, DeepSeek, OpenRouter, NVIDIA, LiteLLM, Sidrune, 9Router, AgentRouter, and custom OpenAI relays.",
                            fr: "Prend en charge 12 fournisseurs : OpenAI, Anthropic, Gemini, DeepSeek, OpenRouter, NVIDIA, LiteLLM, Sidrune, 9Router, AgentRouter et relais OpenAI.",
                            es: "Admite 12 proveedores: OpenAI, Anthropic, Gemini, DeepSeek, OpenRouter, NVIDIA, LiteLLM, Sidrune, 9Router, AgentRouter y relays OpenAI.",
                            pt: "Compatível com 12 provedores, entre eles OpenAI, Anthropic, Gemini, DeepSeek, OpenRouter, NVIDIA, LiteLLM, Sidrune, 9Router, AgentRouter e intermediários personalizados para OpenAI.",
                            in: l))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 460)
                        addModelMenu(lang: l)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 34)
                    .padding(.horizontal, 20)
                    .background(Color.primary.opacity(0.022), in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.07)))
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text(tr("已添加的模型（按优先级排序）", en: "Added Models (Priority Order)", fr: "Modèles ajoutés (ordre de priorité)", es: "Modelos añadidos (en orden de prioridad)", pt: "Modelos adicionados por ordem de prioridade", in: l))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(tr("可拖拽调整顺序", en: "Drag to reorder", fr: "Glisser pour réordonner", es: "Arrastra para reordenar", pt: "Arraste para reordenar", in: l))
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }

                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(visibleIDs, id: \.self) { id in
                                if let idx = s.settings.routes.firstIndex(where: { $0.id == id }) {
                                    let route = s.settings.routes[idx]
                                    let rank = enabledOrder.firstIndex(of: id).map { $0 + 1 }
                                    let needsKey = !route.provider.allowsOptionalKey && !hasKey(route.provider)
                                    let isRowDragging = draggingRouteID == id
                                    RouteRowCard(
                                        route: $s.settings.routes[idx],
                                        rank: rank,
                                        needsKey: needsKey,
                                        canMoveUp: visibleIDs.first != id,
                                        canMoveDown: visibleIDs.last != id,
                                        isDragging: isRowDragging,
                                        lang: l,
                                        onMoveUp: { withAnimation(.snappy(duration: 0.16)) { moveConfigured(id, -1) } },
                                        onMoveDown: { withAnimation(.snappy(duration: 0.16)) { moveConfigured(id, 1) } },
                                        onRemove: { removeRoute(id) },
                                        onPick: { pickingProvider = route.provider },
                                        onOpenSecrets: onOpenSecrets
                                    )
                                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { h in
                                        if h > 30, draggingRouteID == nil, abs(rowHeight - h) > 0.5 { rowHeight = h }
                                    }
                                    .offset(y: isRowDragging ? dragVisualOffset : 0)
                                    .zIndex(isRowDragging ? 10 : 0)
                                    .gesture(
                                        DragGesture(minimumDistance: 6, coordinateSpace: .named("routeReorderList"))
                                            .onChanged { value in
                                                if draggingRouteID != id {
                                                    draggingRouteID = id
                                                    dragSwapDelta = 0
                                                }
                                                let step = max(44, rowHeight + 10)
                                                var offset = value.translation.height - dragSwapDelta
                                                while true {
                                                    let currentList = configuredRouteIDs
                                                    guard let pos = currentList.firstIndex(of: id) else { break }
                                                    if offset > step * 0.55, pos + 1 < currentList.count {
                                                        let targetID = currentList[pos + 1]
                                                        dragSwapDelta += step
                                                        offset = value.translation.height - dragSwapDelta
                                                        withAnimation(.snappy(duration: 0.16)) {
                                                            s.settings.reorderRoute(id: id, to: targetID)
                                                        }
                                                    } else if offset < -step * 0.55, pos - 1 >= 0 {
                                                        let targetID = currentList[pos - 1]
                                                        dragSwapDelta -= step
                                                        offset = value.translation.height - dragSwapDelta
                                                        withAnimation(.snappy(duration: 0.16)) {
                                                            s.settings.reorderRoute(id: id, to: targetID)
                                                        }
                                                    } else {
                                                        break
                                                    }
                                                }
                                                let finalList = configuredRouteIDs
                                                let maxOvershoot = step * 0.35
                                                if let pos = finalList.firstIndex(of: id) {
                                                    if pos == 0 { offset = max(-maxOvershoot, offset) }
                                                    if pos == finalList.count - 1 { offset = min(maxOvershoot, offset) }
                                                }
                                                dragVisualOffset = offset
                                            }
                                            .onEnded { _ in
                                                withAnimation(.snappy(duration: 0.18)) {
                                                    dragVisualOffset = 0
                                                    dragSwapDelta = 0
                                                    draggingRouteID = nil
                                                }
                                            }
                                    )
                                }
                            }
                        }
                        .coordinateSpace(name: "routeReorderList")
                    }
                }

                // Local CLI runtimes card (Codex App Server & Pi CLI)
                CLIRuntimeSettingsCard(s: s, lang: l)

                // Auto-summary preference card
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(tr("会议结束后自动生成会议总结", en: "Auto-summarize when a meeting ends", fr: "Générer un compte rendu en fin de réunion", es: "Resumir automáticamente al terminar la reunión", pt: "Resumir automaticamente ao encerrar a reunião", in: l))
                            .font(.subheadline.weight(.medium))
                        Text(tr("仅根据原始会议转录生成，不包含你的私密提问与背景资料。", en: "Generated strictly from the raw transcript without private Q&A or notes.", fr: "Généré uniquement à partir de la transcription brute.", es: "Generado únicamente a partir de la transcripción original.", pt: "O resumo usa apenas a transcrição original e exclui perguntas e respostas privadas e notas.", in: l))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("", isOn: $s.settings.autoSummary).labelsHidden().toggleStyle(.switch)
                }
                .padding(14)
                .background(Color.primary.opacity(0.025), in: RoundedRectangle(cornerRadius: 11))
                .overlay(RoundedRectangle(cornerRadius: 11).stroke(Color.primary.opacity(0.08)))
            }
            .padding(22)
        }
        .onDisappear {
            draggingRouteID = nil
            dragVisualOffset = 0
            dragSwapDelta = 0
        }
        .sheet(item: $pickingProvider) { provider in
            ModelPickerSheet(
                s: s,
                provider: provider,
                models: Binding(get: { lists[provider] ?? [] }, set: { lists[provider] = $0 })
            )
        }
    }
}

private struct RouteRowCard: View {
    @Binding var route: ModelRoute
    let rank: Int?
    let needsKey: Bool
    let canMoveUp: Bool
    let canMoveDown: Bool
    let isDragging: Bool
    let lang: AppLanguage
    let onMoveUp: () -> Void
    let onMoveDown: () -> Void
    let onRemove: () -> Void
    let onPick: () -> Void
    let onOpenSecrets: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "line.3.horizontal")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .help(tr("拖拽调整顺序", en: "Drag to reorder", fr: "Glisser pour réordonner", es: "Arrastra para reordenar", pt: "Arraste para reordenar", in: lang))

            if let rank {
                Text("#\(rank)")
                    .font(.caption.weight(.bold).monospacedDigit())
                    .foregroundStyle(Color.jade)
                    .frame(width: 28)
                    .padding(.vertical, 3)
                    .background(Color.jade.opacity(0.14), in: RoundedRectangle(cornerRadius: 6))
            } else {
                Text("—")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(width: 28)
            }

            Toggle("", isOn: $route.enabled).labelsHidden().toggleStyle(.switch).controlSize(.small)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(route.provider.title(in: lang))
                        .font(.subheadline.weight(.semibold))
                    if route.provider.isLocalCLI {
                        BadgePill(
                            text: route.provider == .codexAppServer ? "Codex" : "Pi RPC",
                            icon: "terminal",
                            tint: Color.jade,
                            filled: true)
                    }
                    if route.provider == .piCLI,
                        let split = PiModelPolicy.splitModelID(route.model),
                        PiModelPolicy.isNonZDR(provider: split.provider, modelId: split.modelId)
                    {
                        BadgePill(text: "non-ZDR", icon: "exclamationmark.triangle.fill", tint: .orange, filled: true)
                    }
                    if route.provider.supportsWebSearch {
                        BadgePill(text: tr("联网", en: "Web", fr: "Web", es: "Web", pt: "Web", in: lang), icon: "globe", tint: .blue, filled: true)
                    }
                    if needsKey {
                        Button(action: onOpenSecrets) {
                            BadgePill(
                                text: tr("缺少密钥", en: "Key Needed", fr: "Clé requise", es: "Falta clave", pt: "Requer chave", in: lang),
                                icon: "key.fill", tint: .orange, filled: true)
                        }.buttonStyle(.plain)
                    }
                }
                Text(route.model)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer()

            Button(tr("换模型", en: "Models", fr: "Modèles", es: "Modelos", pt: "Modelos", in: lang), action: onPick)
                .buttonStyle(.bordered)
                .controlSize(.small)

            HStack(spacing: 2) {
                Button(action: onMoveUp) { Image(systemName: "chevron.up") }
                    .buttonStyle(.borderless)
                    .disabled(!canMoveUp)
                Button(action: onMoveDown) { Image(systemName: "chevron.down") }
                    .buttonStyle(.borderless)
                    .disabled(!canMoveDown)
                Button(action: onRemove) { Image(systemName: "trash").foregroundStyle(.secondary) }
                    .buttonStyle(.borderless)
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 10)
        .background(
            route.enabled ? Color.jade.opacity(isDragging ? 0.08 : 0.045) : Color.primary.opacity(isDragging ? 0.05 : 0.025),
            in: RoundedRectangle(cornerRadius: 11)
        )
        .background(
            RoundedRectangle(cornerRadius: 11)
                .fill(isDragging ? Color(nsColor: .controlBackgroundColor) : Color.clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11).stroke(
                isDragging
                    ? Color.jade.opacity(0.65)
                    : (route.enabled ? Color.jade.opacity(0.28) : Color.primary.opacity(0.08)),
                lineWidth: isDragging ? 1.5 : 1)
        )
        .shadow(color: isDragging ? .black.opacity(0.18) : .clear, radius: isDragging ? 10 : 0, y: isDragging ? 4 : 0)
        .scaleEffect(isDragging ? 1.012 : 1.0)
        .animation(.snappy(duration: 0.14), value: isDragging)
        .contentShape(RoundedRectangle(cornerRadius: 11))
    }
}

private struct CLIRuntimeSettingsCard: View {
    @ObservedObject var s: Session
    let lang: AppLanguage

    private var codexDetected: String? {
        CLIExecutableResolver.resolve("codex", override: s.settings.codexBinaryPath)
    }

    private var piDetected: String? {
        CLIExecutableResolver.resolve("pi", override: s.settings.piBinaryPath)
    }

    var body: some View {
        let codexPath = codexDetected
        let piPath = piDetected
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "terminal.fill")
                    .foregroundStyle(Color.jade)
                Text(tr("本机 CLI 引擎（Codex / Pi）", en: "Local CLI Runtimes (Codex / Pi)", fr: "Moteurs CLI locaux (Codex / Pi)", es: "Motores CLI locales (Codex / Pi)", pt: "Motores CLI locais (Codex / Pi)", in: lang))
                    .font(.subheadline.weight(.semibold))
                Spacer()
                BadgePill(
                    text: codexPath != nil ? "codex OK" : tr("未找到 codex", en: "codex missing", fr: "codex absent", es: "falta codex", pt: "codex ausente", in: lang),
                    tint: codexPath != nil ? Color.jade : .orange,
                    filled: true
                )
                BadgePill(
                    text: piPath != nil ? "pi OK" : tr("未找到 pi", en: "pi missing", fr: "pi absent", es: "falta pi", pt: "pi ausente", in: lang),
                    tint: piPath != nil ? Color.jade : .orange,
                    filled: true
                )
            }
            Divider()
            HStack(spacing: 16) {
                Toggle(
                    tr("自动使用 ~/bin/codex-auto home", en: "Auto-use ~/bin/codex-auto home", fr: "Utiliser ~/bin/codex-auto home", es: "Usar ~/bin/codex-auto home", pt: "Usar ~/bin/codex-auto home automaticamente", in: lang),
                    isOn: $s.settings.codexUseAutoHome
                )
                .font(.caption)
                .toggleStyle(.switch)
                .controlSize(.small)
                Spacer()
                Picker(tr("推理（手动）", en: "Manual effort", fr: "Effort manuel", es: "Esfuerzo manual", pt: "Esforço (manual)", in: lang), selection: $s.settings.codexReasoningEffort) {
                    Text("low").tag("low")
                    Text("medium").tag("medium")
                    Text("high").tag("high")
                }
                .labelsHidden()
                .frame(width: 96)
                Text(tr("主动观察: \(s.settings.codexWatchEffort)", en: "Watch: \(s.settings.codexWatchEffort)", fr: "Veille: \(s.settings.codexWatchEffort)", es: "Vigilancia: \(s.settings.codexWatchEffort)", pt: "Monitor: \(s.settings.codexWatchEffort)", in: lang))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Toggle(
                "Pi · " + PiModelPolicy.blockLabel(in: lang),
                isOn: $s.settings.piStrictPrivacyBlockNonZDR
            )
            .font(.caption)
            .toggleStyle(.switch)
            .controlSize(.small)
        }
        .padding(14)
        .background(Color.primary.opacity(0.025), in: RoundedRectangle(cornerRadius: 11))
        .overlay(RoundedRectangle(cornerRadius: 11).stroke(Color.primary.opacity(0.08)))
    }
}

private struct ModelPickerSheet: View {
    @ObservedObject var s: Session
    let provider: Provider
    @Binding var models: [String]
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var manualModel = ""
    @State private var loading = false
    @State private var error = ""
    @State private var codexHomeLabel = ""

    private var filtered: [String] {
        let q = query.clean.lowercased()
        let base: [String]
        if provider == .piCLI && s.settings.piStrictPrivacyBlockNonZDR {
            base = models.filter { id in
                guard let split = PiModelPolicy.splitModelID(id) else { return true }
                return !PiModelPolicy.isNonZDR(provider: split.provider, modelId: split.modelId)
            }
        } else {
            base = models
        }
        guard !q.isEmpty else { return base }
        return base.filter { $0.lowercased().contains(q) }
    }

    private func cliMeta(for id: String) -> CLIModelInfo? {
        switch provider {
        case .codexAppServer:
            return CLIRuntimeManager.shared.codex.cachedModelList.first(where: { $0.id == id })
        case .piCLI:
            return CLIRuntimeManager.shared.pi.cachedModelList.first(where: { $0.id == id })
        default:
            return nil
        }
    }

    private func load() async {
        loading = true; error = ""
        defer { loading = false }
        do {
            models = try await Models.list(provider, s.settings)
            if provider == .codexAppServer {
                let home = CLIRuntimeManager.shared.codex.currentCodexHome
                codexHomeLabel = CodexHomeResolver.displayLabel(home, in: s.lang)
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    var body: some View {
        let l = s.lang
        let selected = s.settings.selectedModels(for: provider)
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(provider.title(in: l))
                            .font(.headline)
                        if provider.supportsWebSearch {
                            BadgePill(text: tr("支持联网", en: "Web Search", fr: "Recherche web", es: "Búsqueda web", pt: "Busca na web", in: l), icon: "globe", tint: .blue, filled: true)
                        }
                    }
                    Text(
                        tr(
                            "勾选一个或多个模型加入启用列表（已选 \(selected.count) 个），也可手动输入模型 ID。",
                            en: "Check one or more models to add them (\(selected.count) selected), or enter a custom model ID.",
                            fr: "Coche un ou plusieurs modèles (\(selected.count) sélectionné(s)) ou saisis un ID.",
                            es: "Marca uno o varios modelos (\(selected.count) seleccionados) o escribe un ID.",
                            pt: "Marque os modelos que deseja adicionar (\(selected.count) selecionados) ou digite um ID de modelo personalizado.",
                            in: l)
                    ).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button(tr("刷新列表", en: "Refresh", fr: "Actualiser", es: "Actualizar", pt: "Atualizar", in: l)) {
                    Task { await load() }
                }.disabled(loading)
            }

            if provider == .codexAppServer {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Toggle(
                            tr("自动使用 ~/bin/codex-auto home", en: "Auto-use ~/bin/codex-auto home", fr: "Auto codex-auto home", es: "Auto codex-auto home", pt: "Usar ~/bin/codex-auto home", in: l),
                            isOn: $s.settings.codexUseAutoHome
                        )
                        .font(.caption)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        Spacer()
                        if !codexHomeLabel.isEmpty {
                            BadgePill(text: "CODEX_HOME: \(codexHomeLabel)", icon: "person.badge.key", tint: Color.jade, filled: true)
                        }
                    }
                    HStack(spacing: 8) {
                        TextField(
                            tr("可选：自定义 codex 路径", en: "Optional: custom codex binary path", fr: "Optionnel : chemin codex", es: "Opcional: ruta codex", pt: "Opcional: caminho do binário codex", in: l),
                            text: $s.settings.codexBinaryPath
                        )
                        .font(.system(.caption, design: .monospaced))
                        .textFieldStyle(.roundedBorder)
                        TextField(
                            tr("可选：自定义 CODEX_HOME", en: "Optional: custom CODEX_HOME", fr: "Optionnel : CODEX_HOME", es: "Opcional: CODEX_HOME", pt: "Opcional: CODEX_HOME manual", in: l),
                            text: $s.settings.codexCustomHome
                        )
                        .font(.system(.caption, design: .monospaced))
                        .textFieldStyle(.roundedBorder)
                    }
                }
                .padding(8)
                .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 8))
            }

            if provider == .piCLI {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Toggle(
                            PiModelPolicy.blockLabel(in: l),
                            isOn: $s.settings.piStrictPrivacyBlockNonZDR
                        )
                        .font(.caption)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Picker(tr("Thinking", en: "Thinking", fr: "Thinking", es: "Thinking", pt: "Thinking", in: l), selection: $s.settings.piThinkingLevel) {
                            Text("low").tag("low")
                            Text("medium").tag("medium")
                            Text("high").tag("high")
                        }
                        .labelsHidden()
                        .frame(width: 90)
                    }
                    TextField(
                        tr("可选：自定义 pi 路径（默认 ~/.bun/bin/pi）", en: "Optional: custom pi binary path (default ~/.bun/bin/pi)", fr: "Optionnel : chemin pi", es: "Opcional: ruta pi", pt: "Opcional: caminho do binário pi (padrão ~/.bun/bin/pi)", in: l),
                        text: $s.settings.piBinaryPath
                    )
                    .font(.system(.caption, design: .monospaced))
                    .textFieldStyle(.roundedBorder)
                }
                .padding(8)
                .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 8))
            }

            if provider.hasCustomBaseURL {
                HStack(spacing: 6) {
                    Text(tr("接口地址", en: "Base URL", fr: "URL", es: "URL", pt: "URL base", in: l))
                        .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    TextField(
                        provider.defaultBaseURL,
                        text: Binding(
                            get: { s.settings.baseURL(for: provider) },
                            set: { s.settings.setBaseURL($0, for: provider) }
                        )
                    )
                    .font(.system(.caption, design: .monospaced))
                    .textFieldStyle(.roundedBorder)
                    if provider == .sidrune {
                        Button("Global") { s.settings.setBaseURL("https://global.sidrune.ai/v1", for: .sidrune) }
                            .controlSize(.mini)
                        Button("CN") { s.settings.setBaseURL("https://cn.sidrune.ai/v1", for: .sidrune) }
                            .controlSize(.mini)
                    } else {
                        Button(tr("默认", en: "Reset", fr: "Défaut", es: "Defecto", pt: "Redefinir", in: l)) {
                            s.settings.setBaseURL(provider.defaultBaseURL, for: provider)
                        }
                        .controlSize(.mini)
                    }
                }
            }

            HStack(spacing: 8) {
                TextField(
                    tr("手动输入模型 ID（如 gpt-5 / claude-sonnet-4-6 / auto）", en: "Enter model ID manually (e.g. gpt-5, claude-sonnet-4-6)", fr: "Saisir un ID de modèle…", es: "Escribir ID de modelo…", pt: "Digite o ID do modelo (por exemplo, gpt-5 ou claude-sonnet-4-6)", in: l),
                    text: $manualModel
                )
                .font(.system(.callout, design: .monospaced))
                .textFieldStyle(.roundedBorder)
                .onSubmit { addManual() }
                Button(tr("添加", en: "Add", fr: "Ajouter", es: "Añadir", pt: "Adicionar", in: l)) { addManual() }
                    .disabled(manualModel.clean.isEmpty)
            }

            TextField(tr("搜索模型 ID…", en: "Filter model IDs...", fr: "Filtrer les modèles…", es: "Filtrar modelos…", pt: "Filtrar IDs de modelos…", in: l), text: $query)
                .textFieldStyle(.roundedBorder)

            if !error.isEmpty {
                Text(error).font(.callout).foregroundStyle(.red).textSelection(.enabled)
            }
            if loading && models.isEmpty {
                VStack(spacing: 8) {
                    ProgressView()
                    Text(tr("正在获取可用模型…", en: "Fetching available models...", fr: "Récupération des modèles…", es: "Obteniendo modelos…", pt: "Buscando modelos disponíveis…", in: l))
                        .font(.callout).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if filtered.isEmpty {
                Text(
                    models.isEmpty
                        ? tr("未拉取到模型列表，请先在「密钥」页配置密钥，或直接在上方手动输入模型 ID。", en: "No models loaded. Configure your API key in Keys first, or enter a model ID manually above.", fr: "Aucun modèle chargé. Configure la clé dans Clés ou ajoute un ID ci-dessus.", es: "No hay modelos cargados. Configura la clave en Claves o añade un ID arriba.", pt: "Nenhum modelo carregado. Configure a chave de API em Chaves ou digite um ID de modelo acima.", in: l)
                        : tr("没有匹配的模型", en: "No matching models", fr: "Aucun modèle correspondant", es: "Sin modelos coincidentes", pt: "Nenhum modelo corresponde ao filtro", in: l)
                ).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(filtered, id: \.self) { id in
                            let checked = selected.contains(id)
                            let meta = cliMeta(for: id)
                            let nonZDR = meta?.isNonZDR ?? (provider == .piCLI && PiModelPolicy.splitModelID(id).map { PiModelPolicy.isNonZDR(provider: $0.provider, modelId: $0.modelId) } == true)
                            Button {
                                s.settings.toggleModel(id, for: provider)
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: checked ? "checkmark.square.fill" : "square")
                                        .foregroundStyle(checked ? Color.jade : .secondary)
                                    Text(id).font(.system(.body, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                                    Spacer()
                                    if meta?.supportsVision == true {
                                        BadgePill(
                                            text: tr("视觉", en: "vision", fr: "vision", es: "visión", pt: "visão", in: l),
                                            icon: "eye", tint: .blue, filled: true)
                                    }
                                    if nonZDR {
                                        BadgePill(text: "non-ZDR", icon: "exclamationmark.triangle.fill", tint: .orange, filled: true)
                                    }
                                }
                                .padding(.horizontal, 10).padding(.vertical, 7)
                                .background(
                                    checked ? Color.jade.opacity(0.10) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 8)
                                )
                                .contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }
            HStack {
                if !selected.isEmpty {
                    Text(selected.sorted().joined(separator: ", "))
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Spacer()
                Button(tr("完成", en: "Done", fr: "Terminer", es: "Listo", pt: "Concluído", in: l)) {
                    dismiss()
                }.buttonStyle(.borderedProminent).tint(Color.jade).keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .frame(width: 520, height: 520)
        .task {
            if models.isEmpty { await load() }
        }
    }

    private func addManual() {
        let id = manualModel.clean
        guard !id.isEmpty else { return }
        if !s.settings.selectedModels(for: provider).contains(id) {
            s.settings.toggleModel(id, for: provider)
        }
        if !models.contains(id) { models.insert(id, at: 0) }
        manualModel = ""
    }
}

// MARK: - Secrets Settings (Menu-Driven, Shows Only Configured Entries)

enum SecretTarget: Identifiable, Hashable {
    case provider(Provider)
    case service(String)

    static func forOnlineASR(_ engine: ASR) -> SecretTarget? {
        switch engine {
        case .deepgram: return .service("Deepgram")
        case .soniox: return .service("Soniox")
        case .elevenlabs: return .service("ElevenLabs")
        case .azure: return .service("Azure Speech")
        case .ibmWatson: return .service("IBM Watson")
        case .google: return .service("Google Cloud")
        case .openai: return .provider(.openai)
        case .groq: return .provider(.groq)
        case .nvidiaRiva: return .provider(.nvidia)
        default: return nil
        }
    }

    var associatedDedicatedASR: ASR? {
        switch self {
        case .service("Deepgram"): return .deepgram
        case .service("Soniox"): return .soniox
        case .service("ElevenLabs"): return .elevenlabs
        case .service("Azure Speech"): return .azure
        case .service("IBM Watson"): return .ibmWatson
        case .service("Google Cloud"): return .google
        default: return nil
        }
    }

    var associatedOnlineASR: ASR? {
        if let dedicated = associatedDedicatedASR { return dedicated }
        switch self {
        case .provider(.openai): return .openai
        case .provider(.groq): return .groq
        case .provider(.nvidia): return .nvidiaRiva
        default: return nil
        }
    }

    var id: String {
        switch self {
        case .provider(let p): return "provider:" + p.rawValue
        case .service(let k): return "service:" + k
        }
    }

    var key: String {
        switch self {
        case .provider(let p): return p.rawValue
        case .service(let k): return k
        }
    }

    func title(in lang: AppLanguage) -> String {
        switch self {
        case .provider(let p): return p.title(in: lang)
        case .service(let k): return k == "Google Cloud" ? "Google Cloud API Key" : k
        }
    }

    func subtitle(in lang: AppLanguage) -> String {
        switch self {
        case .provider(let p):
            return p.subtitle(in: lang)
        case .service("Deepgram"):
            return tr("Nova-3 实时流式 WebSocket 语音转录（支持自动多语种）", en: "Nova-3 real-time streaming WebSocket STT", fr: "STT temps réel Nova-3 WebSocket", es: "STT en tiempo real Nova-3 WebSocket", pt: "Transcrição Nova-3 em tempo real via WebSocket", in: lang)
        case .service("Soniox"):
            return tr("超低延迟实时流式 WebSocket 语音转录", en: "Low-latency real-time streaming WebSocket STT", fr: "STT WebSocket temps réel basse latence", es: "STT WebSocket en tiempo real de baja latencia", pt: "Transcrição em tempo real de baixa latência via WebSocket", in: lang)
        case .service("ElevenLabs"):
            return tr("Scribe v2 高精度多语言语音转录（xi-api-key）", en: "Scribe v2 multilingual speech-to-text (xi-api-key)", fr: "Scribe v2 transcription multilingue (xi-api-key)", es: "Scribe v2 transcripción multilingüe (xi-api-key)", pt: "Transcrição multilíngue Scribe v2 (xi-api-key)", in: lang)
        case .service("Azure Speech"):
            return tr("Azure AI Speech Fast Transcription（同时配置区域）", en: "Azure AI Speech Fast Transcription (with region)", fr: "Azure AI Speech Fast Transcription (avec région)", es: "Azure AI Speech Fast Transcription (con región)", pt: "Transcrição rápida do Azure AI Speech (com região)", in: lang)
        case .service("IBM Watson"):
            return tr("IBM Cloud IAM API Key（同时填写服务实例地址）", en: "IBM Cloud IAM API Key (with instance URL)", fr: "Clé API IAM IBM Cloud (avec URL d'instance)", es: "Clave API IAM IBM Cloud (con URL de instancia)", pt: "Chave de API do IBM Cloud IAM (com URL da instância)", in: lang)
        case .service("Google Cloud"):
            return tr("用于 Google Cloud 语音转录与 Google 文本翻译", en: "Used for Google Cloud STT & Google Translate", fr: "Pour Google Cloud STT et Google Traduction", es: "Para Google Cloud STT y Google Traductor", pt: "Usada pelo Google Cloud STT e pelo Google Tradutor", in: lang)
        case .service("DeepL"):
            return tr("DeepL API Key（自动区分 Free :fx 与 Pro 端点）", en: "DeepL API Key (auto-detects Free :fx and Pro)", fr: "Clé API DeepL (détecte Free :fx et Pro)", es: "Clave API de DeepL (detecta Free :fx y Pro)", pt: "Chave de API do DeepL (detecta automaticamente Free :fx e Pro)", in: lang)
        default:
            return ""
        }
    }
}

struct Secrets: View {
    @ObservedObject var s: Session
    @State private var editing: SecretTarget?
    @State private var showGoogleAccounts = false
    @State private var revision = 0

    private static let sttKeys = ["Deepgram", "Soniox", "ElevenLabs", "Azure Speech", "IBM Watson", "Google Cloud"]

    private func isConfigured(_ key: String) -> Bool {
        _ = revision
        return !Vault.read(key).isEmpty
    }

    private var configuredProviders: [Provider] {
        _ = revision
        return Provider.allCases.filter { p in
            !p.isLocalCLI && (!Vault.read(p.rawValue).isEmpty || (p.hasCustomBaseURL && hasNonDefaultEndpoint(p)))
        }
    }

    private func hasNonDefaultEndpoint(_ p: Provider) -> Bool {
        let current = s.settings.baseURL(for: p).clean
        return !current.isEmpty && current != p.defaultBaseURL
    }

    private var configuredSTT: [String] {
        _ = revision
        return Self.sttKeys.filter { !Vault.read($0).isEmpty }
    }

    private var hasDeepL: Bool {
        _ = revision
        return !Vault.read("DeepL").isEmpty
    }

    private var googleAccountCount: Int {
        _ = revision
        return GoogleAuth.installed(s.settings.primaryAccount).count
    }

    private var totalConfigured: Int {
        _ = revision
        let providerKeys = Provider.allCases.filter { !$0.isLocalCLI && !Vault.read($0.rawValue).isEmpty }.count
        return providerKeys + configuredSTT.count + (hasDeepL ? 1 : 0) + googleAccountCount
    }

    @ViewBuilder
    private func addSecretMenu(lang l: AppLanguage) -> some View {
        Menu {
            Section(tr("官方 AI 模型", en: "Official AI Models", fr: "Modèles IA natifs", es: "Modelos IA nativos", pt: "Modelos oficiais de IA", in: l)) {
                ForEach(ProviderGroups.native, id: \.self) { p in
                    Button {
                        editing = .provider(p)
                    } label: {
                        Text(menuTitle(for: .provider(p), lang: l))
                    }
                }
            }
            Section(tr("路由网关与 OpenAI 第三方", en: "Routers & 3rd-Party OpenAI", fr: "Routeurs & OpenAI tiers", es: "Routers y OpenAI terceros", pt: "Roteadores e serviços de terceiros compatíveis com a OpenAI", in: l)) {
                ForEach(ProviderGroups.routers, id: \.self) { p in
                    Button {
                        editing = .provider(p)
                    } label: {
                        Text(menuTitle(for: .provider(p), lang: l))
                    }
                }
            }
            Section(tr("语音转录 (STT)", en: "Speech-to-Text (STT)", fr: "Dictée (STT)", es: "Voz a texto (STT)", pt: "Transcrição de fala (STT)", in: l)) {
                ForEach(Self.sttKeys, id: \.self) { key in
                    Button {
                        editing = .service(key)
                    } label: {
                        Text(menuTitle(for: .service(key), lang: l))
                    }
                }
            }
            Section(tr("文本翻译", en: "Translation", fr: "Traduction", es: "Traducción", pt: "Tradução", in: l)) {
                Button {
                    editing = .service("DeepL")
                } label: {
                    Text(menuTitle(for: .service("DeepL"), lang: l))
                }
            }
        } label: {
            Label(tr("添加密钥", en: "Add Key", fr: "Ajouter une clé", es: "Añadir clave", pt: "Adicionar chave", in: l), systemImage: "plus")
        }
        .menuStyle(.borderedButton)
        .tint(Color.jade)
        .fixedSize()
    }

    private func menuTitle(for target: SecretTarget, lang l: AppLanguage) -> String {
        var name = target.title(in: l)
        if case .provider(let p) = target, p.supportsWebSearch { name += "  🌐" }
        if isConfigured(target.key) { name = "✓ " + name }
        return name
    }

    private func clearSecret(_ target: SecretTarget) {
        do {
            try Vault.put(target.key, "")
        } catch {
            s.warn(error.localizedDescription)
            return
        }
        if case .provider(let p) = target, p.hasCustomBaseURL {
            s.settings.setBaseURL(p.defaultBaseURL, for: p)
        }
        if let asr = target.associatedOnlineASR, !s.settings.isOnlineASRConfigured(asr) {
            s.settings.setOnlineASR(asr, enabled: false)
        }
        revision += 1
    }

    var body: some View {
        let l = s.lang
        let savedProviders = configuredProviders
        let savedSTT = configuredSTT
        let savedDeepL = hasDeepL
        let hasAny = !savedProviders.isEmpty || !savedSTT.isEmpty || savedDeepL || googleAccountCount > 0

        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // Header card
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .center, spacing: 8) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(tr("API 密钥与服务", en: "API Keys & Services", fr: "Clés API et services", es: "Claves API y servicios", pt: "Chaves de API e serviços", in: l))
                                .font(.title3.weight(.semibold))
                            Text(tr(
                                "所有密钥统一加密保存在 macOS 钥匙串单条目保险库中；点击「添加密钥」按需选择并配置。",
                                en: "All secrets are stored encrypted in a single macOS Keychain vault. Click Add Key to configure only the services you use.",
                                fr: "Toutes les clés sont chiffrées dans une entrée unique du Trousseau macOS. Clique sur Ajouter une clé.",
                                es: "Todas las claves se guardan cifradas en una sola entrada del Llavero. Pulsa Añadir clave para añadir solo lo que uses.",
                                pt: "Todas as credenciais são criptografadas e ficam em um único cofre das Chaves do macOS. Clique em Adicionar chave para configurar apenas os serviços que usa.",
                                in: l))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        addSecretMenu(lang: l)
                    }
                    Divider()
                    HStack(spacing: 10) {
                        BadgePill(
                            text: tr("已配置 \(totalConfigured) 项", en: "\(totalConfigured) Configured", fr: "\(totalConfigured) configurée(s)", es: "\(totalConfigured) configuradas", pt: "\(totalConfigured) configuradas", in: l),
                            icon: "lock.shield.fill",
                            tint: totalConfigured > 0 ? Color.jade : .secondary,
                            filled: true)
                        Text(tr("OpenAI / Groq / NVIDIA 自动与对应语音转录共用密钥", en: "OpenAI, Groq, and NVIDIA share keys with their STT engines", fr: "OpenAI, Groq et NVIDIA partagent leurs clés avec le STT", es: "OpenAI, Groq y NVIDIA comparten clave con su STT", pt: "OpenAI, Groq e NVIDIA usam as mesmas chaves para os respectivos serviços de transcrição", in: l))
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        Spacer()
                        Button {
                            showGoogleAccounts.toggle()
                        } label: {
                            Label(
                                tr("Google 服务账号", en: "Google Service Accounts", fr: "Comptes Google", es: "Cuentas Google", pt: "Contas de serviço do Google", in: l),
                                systemImage: "person.badge.key")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
                .padding(16)
                .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.08)))

                if !hasAny && !showGoogleAccounts {
                    VStack(spacing: 12) {
                        Image(systemName: "key.horizontal")
                            .font(.largeTitle)
                            .foregroundStyle(.secondary.opacity(0.6))
                        Text(tr("暂未配置任何 API 密钥", en: "No API keys configured yet", fr: "Aucune clé API configurée", es: "Aún no hay claves API configuradas", pt: "Nenhuma chave de API configurada", in: l))
                            .font(.headline)
                        Text(tr(
                            "点击「添加密钥」从菜单选择所需的 AI 模型、语音转录或翻译服务。仅使用本机模型时可不配置密钥。",
                            en: "Click Add Key to pick an AI model, STT, or translation service from the menu. Leave blank if using local models only.",
                            fr: "Clique sur Ajouter une clé pour choisir un service IA, STT ou traduction. Facultatif pour les modèles locaux.",
                            es: "Pulsa Añadir clave para elegir un servicio IA, STT o traducción. Opcional si solo usas modelos locales.",
                            pt: "Clique em Adicionar chave e escolha um modelo de IA ou um serviço de transcrição ou tradução. Deixe em branco se usar apenas modelos locais.",
                            in: l))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 440)
                        addSecretMenu(lang: l)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 34)
                    .padding(.horizontal, 20)
                    .background(Color.primary.opacity(0.022), in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.07)))
                }

                if !savedProviders.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(tr("AI 回答模型", en: "AI Models", fr: "Modèles IA", es: "Modelos IA", pt: "Modelos de IA", in: l))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                        ForEach(savedProviders, id: \.self) { p in
                            let keySaved = isConfigured(p.rawValue)
                            ConfiguredSecretRow(
                                title: p.title(in: l),
                                detail: p.hasCustomBaseURL ? s.settings.baseURL(for: p) : p.subtitle(in: l),
                                keySaved: keySaved,
                                resetsURL: p.hasCustomBaseURL && hasNonDefaultEndpoint(p),
                                webSearch: p.supportsWebSearch,
                                sharedBadge: sharedKeyBadge(for: p, lang: l),
                                lang: l,
                                onEdit: { editing = .provider(p) },
                                onClear: { clearSecret(.provider(p)) }
                            )
                        }
                    }
                }

                if !savedSTT.isEmpty || savedDeepL {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(tr("语音转录与翻译服务", en: "Speech & Translation Services", fr: "Services vocaux et traduction", es: "Servicios de voz y traducción", pt: "Serviços de fala e tradução", in: l))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                        ForEach(savedSTT, id: \.self) { key in
                            let target = SecretTarget.service(key)
                            ConfiguredSecretRow(
                                title: target.title(in: l),
                                detail: serviceDetail(key, lang: l),
                                keySaved: true,
                                webSearch: false,
                                sharedBadge: nil,
                                lang: l,
                                onEdit: { editing = target },
                                onClear: { clearSecret(target) }
                            )
                        }
                        if savedDeepL {
                            ConfiguredSecretRow(
                                title: "DeepL",
                                detail: SecretTarget.service("DeepL").subtitle(in: l),
                                keySaved: true,
                                webSearch: false,
                                sharedBadge: nil,
                                lang: l,
                                onEdit: { editing = .service("DeepL") },
                                onClear: { clearSecret(.service("DeepL")) }
                            )
                        }
                    }
                }

                if showGoogleAccounts || googleAccountCount > 0 {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text(tr("Google Cloud 服务账号（优先于 Cloud API Key）", en: "Google Cloud Service Accounts (Preferred over API Key)", fr: "Comptes de service Google Cloud", es: "Cuentas de servicio de Google Cloud", pt: "Contas de serviço do Google Cloud (têm prioridade sobre a chave de API)", in: l))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            if showGoogleAccounts && googleAccountCount == 0 {
                                Button(tr("收起", en: "Hide", fr: "Masquer", es: "Ocultar", pt: "Ocultar", in: l)) {
                                    showGoogleAccounts = false
                                }.buttonStyle(.link).font(.caption)
                            }
                        }
                        VStack(alignment: .leading, spacing: 10) {
                            Accounts(s: s)
                        }
                        .padding(14)
                        .background(Color.primary.opacity(0.025), in: RoundedRectangle(cornerRadius: 11))
                        .overlay(RoundedRectangle(cornerRadius: 11).stroke(Color.primary.opacity(0.08)))
                    }
                }
            }
            .padding(22)
        }
        .sheet(item: $editing) { target in
            SecretEditorSheet(s: s, target: target, lang: l) {
                revision += 1
            }
        }
    }

    private func sharedKeyBadge(for p: Provider, lang l: AppLanguage) -> String? {
        switch p {
        case .openai: return tr("共用 Whisper", en: "Shares Whisper", fr: "Partagé STT", es: "Comparte STT", pt: "Mesma chave do Whisper", in: l)
        case .groq: return tr("共用 Groq STT", en: "Shares Groq STT", fr: "Partagé STT", es: "Comparte STT", pt: "Mesma chave do Groq STT", in: l)
        case .nvidia: return tr("共用 Riva", en: "Shares Riva", fr: "Partagé STT", es: "Comparte STT", pt: "Mesma chave do Riva", in: l)
        default: return nil
        }
    }

    private func serviceDetail(_ key: String, lang l: AppLanguage) -> String {
        if key == "Azure Speech" && !s.settings.azureSpeechRegion.clean.isEmpty {
            return tr("区域：", en: "Region: ", fr: "Région : ", es: "Región: ", pt: "Região: ", in: l) + s.settings.azureSpeechRegion.clean
        }
        if key == "IBM Watson" && !s.settings.ibmWatsonURL.clean.isEmpty {
            return s.settings.ibmWatsonURL.clean
        }
        return SecretTarget.service(key).subtitle(in: l)
    }
}

private struct ConfiguredSecretRow: View {
    let title: String
    let detail: String
    let keySaved: Bool
    var resetsURL = false
    let webSearch: Bool
    let sharedBadge: String?
    let lang: AppLanguage
    let onEdit: () -> Void
    let onClear: () -> Void
    @State private var confirming = false

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: keySaved ? "checkmark.circle.fill" : "link.circle.fill")
                .foregroundStyle(keySaved ? Color.jade : .blue)
                .font(.body)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title).font(.subheadline.weight(.semibold))
                    if webSearch {
                        BadgePill(text: tr("联网", en: "Web", fr: "Web", es: "Web", pt: "Web", in: lang), icon: "globe", tint: .blue, filled: true)
                    }
                    if let sharedBadge {
                        BadgePill(text: sharedBadge, icon: "waveform", tint: .purple)
                    }
                    if !keySaved {
                        BadgePill(text: tr("自定义地址", en: "Custom URL", fr: "URL perso", es: "URL propia", pt: "URL personalizada", in: lang), tint: .secondary)
                    }
                }
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            Button(tr("编辑", en: "Edit", fr: "Modifier", es: "Editar", pt: "Editar", in: lang), action: onEdit)
                .buttonStyle(.bordered)
                .controlSize(.small)
            Button {
                confirming = true
            } label: {
                Image(systemName: "trash").foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .help(tr("清除", en: "Clear", fr: "Effacer", es: "Borrar", pt: "Limpar", in: lang))
            .confirmsKeyRemoval(title, isPresented: $confirming, lang: lang, resetsURL: resetsURL, remove: onClear)
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 10)
        .background(Color.jade.opacity(0.035), in: RoundedRectangle(cornerRadius: 11))
        .overlay(RoundedRectangle(cornerRadius: 11).stroke(Color.jade.opacity(0.22), lineWidth: 1))
    }
}

extension View {
    /// A deleted key cannot be restored, and most services show a key only once.
    func confirmsKeyRemoval(
        _ name: String, isPresented: Binding<Bool>, lang l: AppLanguage, resetsURL: Bool = false, remove: @escaping () -> Void
    ) -> some View {
        alert(
            resetsURL
                ? tr("重置「\(name)」？", en: "Reset “\(name)”?", fr: "Réinitialiser « \(name) » ?", es: "¿Restablecer «\(name)»?", pt: "Redefinir “\(name)”?", in: l)
                : tr("移除「\(name)」的密钥？", en: "Remove the “\(name)” key?", fr: "Retirer la clé « \(name) » ?", es: "¿Quitar la clave «\(name)»?", pt: "Remover a chave “\(name)”?", in: l),
            isPresented: isPresented
        ) {
            Button(tr("移除", en: "Remove", fr: "Retirer", es: "Quitar", pt: "Remover", in: l), role: .destructive, action: remove)
            Button(tr("取消", en: "Cancel", fr: "Annuler", es: "Cancelar", pt: "Cancelar", in: l), role: .cancel) {}
        } message: {
            if resetsURL {
                Text(tr(
                    "将恢复默认地址并永久删除已保存的密钥。",
                    en: "The default URL will be restored and any saved key will be permanently deleted.",
                    fr: "L’adresse par défaut sera rétablie et toute clé enregistrée sera définitivement supprimée.",
                    es: "Se restaurará la URL predeterminada y se borrará definitivamente cualquier clave guardada.",
                    pt: "O endereço padrão será restaurado e qualquer chave salva será apagada em definitivo.",
                    in: l))
            } else {
                Text(tr(
                    "密钥将从钥匙串中删除，无法恢复。再次使用该服务时需要重新粘贴密钥。",
                    en: "The key is deleted from the Keychain and cannot be restored. To use the service again, you will need to paste the key again.",
                    fr: "La clé est supprimée du Trousseau et ne peut pas être restaurée. Pour réutiliser le service, il faudra la coller à nouveau.",
                    es: "La clave se borra del Llavero y no se puede recuperar. Para volver a usar el servicio, tendrás que pegarla otra vez.",
                    pt: "A chave será apagada das Chaves do macOS e não poderá ser recuperada. Para usar o serviço de novo, será preciso colar a chave outra vez.",
                    in: l))
            }
        }
    }
}

struct SecretEditorSheet: View {
    @ObservedObject var s: Session
    let target: SecretTarget
    let lang: AppLanguage
    var enableSTTOnSave: Bool = false
    let onSaved: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var value = ""
    @State private var reveal = false
    @State private var saved = false
    @State private var checking = false
    @State private var feedback = ""
    @State private var isError = false
    @State private var confirming = false

    private var provider: Provider? {
        if case .provider(let p) = target { return p }
        return nil
    }

    var body: some View {
        let l = lang
        let placeholder = saved
            ? tr("已保存在钥匙串（输入新密钥可替换）", en: "Saved in Keychain (type new key to replace)", fr: "Dans le Trousseau (saisir pour remplacer)", es: "Guardada en Llavero (escribe para cambiar)", pt: "Salva nas Chaves do macOS (digite outra para substituir)", in: l)
            : (provider?.allowsOptionalKey == true
                ? tr("可选（本地服务可留空）", en: "Optional (leave blank for local proxy)", fr: "Optionnel (local sans clé)", es: "Opcional (proxy local sin clave)", pt: "Opcional (deixe em branco para usar um proxy local)", in: l)
                : tr("粘贴 API Key…", en: "Paste API key...", fr: "Coller la clé API…", es: "Pegar clave API…", pt: "Cole a chave de API…", in: l))

        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(target.title(in: l)).font(.headline)
                        if provider?.supportsWebSearch == true {
                            BadgePill(text: tr("支持联网", en: "Web Search", fr: "Recherche web", es: "Búsqueda web", pt: "Busca na web", in: l), icon: "globe", tint: .blue, filled: true)
                        }
                        if saved {
                            BadgePill(text: tr("已配置", en: "Saved", fr: "Enregistrée", es: "Guardada", pt: "Salva", in: l), tint: Color.jade, filled: true)
                        }
                    }
                    Text(target.subtitle(in: l))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            if let p = provider, p.hasCustomBaseURL {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(tr("接口地址（含 /v1）", en: "Base URL (including /v1)", fr: "URL de base (avec /v1)", es: "URL base (con /v1)", pt: "URL base (incluindo /v1)", in: l))
                            .font(.caption.weight(.medium))
                        Spacer()
                        if p == .sidrune {
                            Button("Global") { s.settings.setBaseURL("https://global.sidrune.ai/v1", for: .sidrune) }
                                .controlSize(.mini)
                            Button("CN") { s.settings.setBaseURL("https://cn.sidrune.ai/v1", for: .sidrune) }
                                .controlSize(.mini)
                        } else {
                            Button(tr("恢复默认", en: "Reset Default", fr: "Par défaut", es: "Restablecer", pt: "Restaurar padrão", in: l)) {
                                s.settings.setBaseURL(p.defaultBaseURL, for: p)
                            }
                            .controlSize(.mini)
                        }
                    }
                    TextField(
                        p.defaultBaseURL,
                        text: Binding(
                            get: { s.settings.baseURL(for: p) },
                            set: { s.settings.setBaseURL($0, for: p) }
                        )
                    )
                    .font(.system(.callout, design: .monospaced))
                    .textFieldStyle(.roundedBorder)
                }
            }

            if target == .service("Azure Speech") {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(tr("Azure 服务区域", en: "Azure Speech Region", fr: "Région Azure Speech", es: "Región Azure Speech", pt: "Região do Azure Speech", in: l))
                            .font(.caption.weight(.medium))
                        Spacer()
                        ForEach(["eastus", "westeurope", "eastasia", "japaneast"], id: \.self) { region in
                            Button(region) { s.settings.azureSpeechRegion = region }.controlSize(.mini)
                        }
                    }
                    TextField("eastus", text: $s.settings.azureSpeechRegion)
                        .font(.system(.callout, design: .monospaced))
                        .textFieldStyle(.roundedBorder)
                }
            } else if target == .service("IBM Watson") {
                VStack(alignment: .leading, spacing: 6) {
                    Text(tr("IBM Watson 服务实例地址", en: "IBM Watson Instance URL", fr: "URL d'instance IBM Watson", es: "URL de instancia IBM Watson", pt: "URL da instância do IBM Watson", in: l))
                        .font(.caption.weight(.medium))
                    TextField("https://api.us-south.speech-to-text.watson.cloud.ibm.com/instances/...", text: $s.settings.ibmWatsonURL)
                        .font(.system(.callout, design: .monospaced))
                        .textFieldStyle(.roundedBorder)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("API Key").font(.caption.weight(.medium))
                HStack(spacing: 8) {
                    Group {
                        if reveal {
                            TextField(placeholder, text: $value)
                        } else {
                            SecureField(placeholder, text: $value)
                        }
                    }
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { save(value) }
                    Button { reveal.toggle() } label: {
                        Image(systemName: reveal ? "eye.slash" : "eye")
                    }.buttonStyle(.borderless)
                }
            }

            if !feedback.isEmpty {
                Text(feedback)
                    .font(.caption)
                    .foregroundStyle(isError ? .red : Color.jade)
                    .textSelection(.enabled)
            }

            HStack {
                if saved {
                    Button(tr("清除密钥", en: "Clear Key", fr: "Effacer", es: "Borrar clave", pt: "Apagar chave", in: l), role: .destructive) {
                        confirming = true
                    }
                    .disabled(checking)
                    .confirmsKeyRemoval(target.title(in: l), isPresented: $confirming, lang: l, remove: clear)
                }
                Spacer()
                Button(tr("关闭", en: "Close", fr: "Fermer", es: "Cerrar", pt: "Fechar", in: l)) {
                    onSaved()
                    dismiss()
                }
                Button(
                    checking
                        ? tr("验证中…", en: "Checking...", fr: "Vérification…", es: "Verificando…", pt: "Verificando…", in: l)
                        : (provider != nil
                            ? tr("验证并保存", en: "Verify & Save", fr: "Vérifier et enregistrer", es: "Verificar y guardar", pt: "Verificar e salvar", in: l)
                            : tr("保存", en: "Save", fr: "Enregistrer", es: "Guardar", pt: "Salvar", in: l))
                ) {
                    save(value)
                }
                .buttonStyle(.borderedProminent)
                .tint(Color.jade)
                .disabled(checking || value.clean.isEmpty)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 470)
        .onAppear { saved = !Vault.read(target.key).isEmpty }
    }

    private func clear() {
        feedback = ""; isError = false
        do {
            try Vault.put(target.key, "")
            if let asr = target.associatedOnlineASR, !s.settings.isOnlineASRConfigured(asr) {
                s.settings.setOnlineASR(asr, enabled: false)
            }
            value = ""; saved = false; onSaved()
            feedback = tr("已清除密钥", en: "Key cleared", fr: "Clé effacée", es: "Clave borrada", pt: "Chave apagada", in: lang)
        } catch {
            isError = true; feedback = error.localizedDescription
        }
    }

    private func save(_ text: String) {
        let trimmed = text.clean
        guard !checking, !trimmed.isEmpty else { return }
        checking = true; feedback = ""; isError = false
        let l = lang
        Task {
            defer { checking = false }
            do {
                if let p = provider {
                    let models = try await Models.list(p, s.settings, candidate: trimmed)
                    guard !models.isEmpty else {
                        throw Failure(tr("没有可访问的模型，请确认地址和权限。", en: "No accessible models found. Check the URL and permissions.", fr: "Aucun modèle accessible. Vérifie l'URL et les droits.", es: "No hay modelos accesibles. Revisa la URL y los permisos.", pt: "Nenhum modelo acessível. Verifique a URL e as permissões.", in: l))
                    }
                    try Vault.put(target.key, trimmed)
                    if enableSTTOnSave, let asr = target.associatedOnlineASR {
                        s.settings.setOnlineASR(asr, enabled: true)
                    }
                    value = ""; reveal = false; saved = true; onSaved()
                    feedback = tr("验证通过并已保存（可用 \(models.count) 个模型）", en: "Verified & saved (\(models.count) models available)", fr: "Vérifiée et enregistrée (\(models.count) modèles)", es: "Verificada y guardada (\(models.count) modelos)", pt: "Chave verificada e salva (\(models.count) modelos disponíveis)", in: l)
                } else {
                    try Vault.put(target.key, trimmed)
                    if let asr = target.associatedDedicatedASR, s.settings.isOnlineASRConfigured(asr) {
                        s.settings.setOnlineASR(asr, enabled: true)
                    }
                    value = ""; reveal = false; saved = true; onSaved()
                    dismiss()
                }
            } catch {
                isError = true
                feedback = tr("未更改原密钥 · ", en: "Key unchanged · ", fr: "Clé inchangée · ", es: "Clave sin cambios · ", pt: "Chave mantida · ", in: l)
                    + error.localizedDescription.replacingOccurrences(of: trimmed, with: "***")
            }
        }
    }
}
