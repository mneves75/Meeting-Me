import AppKit
import MeetingMeRAG
import SwiftUI

// MARK: - Main Sidebar "Documents" Tab (Isolated UI for MeetingMeRAG)

struct DocumentsView: View {
    @ObservedObject var s: Session
    @ObservedObject var coordinator: RAGCoordinator
    @State private var showingModelSheet = false
    @State private var showingNewProject = false
    @State private var newProjectName = ""
    @State private var projectToDelete: RAGProject?
    @State private var spaceToDelete: ModelSpaceSummary?
    @State private var showModelSpaces = false

    init(s: Session) {
        self.s = s
        self.coordinator = s.rag
    }

    var body: some View {
        let l = s.lang
        if !s.settings.ragModuleEnabled {
            disabledGate(in: l)
        } else {
            enabledBody(in: l)
                .onAppear { coordinator.refresh(settings: s.settings) }
                .sheet(isPresented: $showingModelSheet) {
                    RAGModelConfigSheet(s: s, coordinator: coordinator) {
                        showingModelSheet = false
                        coordinator.refresh(settings: s.settings)
                    }
                }
                .alert(
                    tr("删除项目及向量数据库？", en: "Delete Project and Vector Database?", fr: "Supprimer le projet et sa base vectorielle ?", es: "¿Eliminar proyecto y base vectorial?", pt: "Excluir projeto e banco de dados vetorial?", in: l),
                    isPresented: Binding(get: { projectToDelete != nil }, set: { if !$0 { projectToDelete = nil } })
                ) {
                    Button(tr("删除", en: "Delete", fr: "Supprimer", es: "Eliminar", pt: "Excluir", in: l), role: .destructive) {
                        if let p = projectToDelete {
                            coordinator.deleteProject(p, settings: &s.settings)
                            projectToDelete = nil
                        }
                    }
                    Button(tr("取消", en: "Cancel", fr: "Annuler", es: "Cancelar", pt: "Cancelar", in: l), role: .cancel) {
                        projectToDelete = nil
                    }
                } message: {
                    Text(tr(
                        "将删除「\(projectToDelete?.name ?? "")」的项目配置以及所有模型目录下对应的向量数据库文件。原始本地文档不会被修改或删除。",
                        en: "This removes \"\(projectToDelete?.name ?? "")\" and its vector databases across all models. Your original files are untouched.",
                        fr: "Supprime « \(projectToDelete?.name ?? "") » et ses bases vectorielles pour tous les modèles. Tes fichiers d'origine restent intacts.",
                        es: "Elimina «\(projectToDelete?.name ?? "")» y sus bases vectoriales en todos los modelos. Tus archivos originales no se tocan.",
                        pt: "Isso remove “\(projectToDelete?.name ?? "")” e seus bancos de dados vetoriais em todos os modelos. Os arquivos originais serão mantidos.",
                        in: l))
                }
                .alert(
                    tr("清理旧模型向量数据库？", en: "Remove Unused Model Index?", fr: "Supprimer l'index de cet ancien modèle ?", es: "¿Eliminar índice del modelo anterior?", pt: "Remover índice de modelo sem uso?", in: l),
                    isPresented: Binding(get: { spaceToDelete != nil }, set: { if !$0 { spaceToDelete = nil } })
                ) {
                    Button(tr("删除", en: "Delete", fr: "Supprimer", es: "Eliminar", pt: "Excluir", in: l), role: .destructive) {
                        if let sp = spaceToDelete {
                            coordinator.deleteModelSpace(sp.spaceKey, settings: s.settings)
                            spaceToDelete = nil
                        }
                    }
                    Button(tr("取消", en: "Cancel", fr: "Annuler", es: "Cancelar", pt: "Cancelar", in: l), role: .cancel) {
                        spaceToDelete = nil
                    }
                } message: {
                    Text(spaceToDelete?.spaceKey ?? "")
                }
        }
    }

    private func disabledGate(in l: AppLanguage) -> some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "books.vertical.circle.fill")
                .font(.system(size: 50))
                .foregroundStyle(Color.jade)
            Text(tr("文档知识库（RAG）", en: "Document Knowledge Base (RAG)", fr: "Base documentaire (RAG)", es: "Base documental (RAG)", pt: "Base de conhecimento de documentos (RAG)", in: l))
                .font(.title2.bold())
            Toggle(
                tr("启用 RAG 知识库", en: "Enable RAG Knowledge Base", fr: "Activer RAG", es: "Activar RAG", pt: "Ativar base de conhecimento RAG", in: l),
                isOn: $s.settings.ragModuleEnabled
            )
            .toggleStyle(.switch)
            .controlSize(.large)
            .padding(.horizontal, 18).padding(.vertical, 10)
            .background(Color.jade.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
            Spacer()
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func enabledBody(in l: AppLanguage) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                headerRow(in: l)
                statusBanners(in: l)
                modelCard(in: l)
                pastMeetingsCard(in: l)
                projectsSection(in: l)
                searchSandboxCard(in: l)
            }
            .padding(24)
        }
    }

    private func headerRow(in l: AppLanguage) -> some View {
        HStack {
            Spacer()
            Button {
                try? Store.prepare(Store.embeddingDirectory)
                NSWorkspace.shared.open(Store.embeddingDirectory)
            } label: {
                Label(tr("Embedding 目录", en: "Embedding Folder", fr: "Dossier Embedding", es: "Carpeta Embedding", pt: "Pasta de embeddings", in: l), systemImage: "folder")
            }
            Button {
                coordinator.refresh(settings: s.settings, scanChanges: true)
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .help(tr("检测变动并刷新", en: "Check changes & refresh", fr: "Vérifier et actualiser", es: "Comprobar cambios", pt: "Verificar alterações e atualizar", in: l))
        }
    }

    @ViewBuilder
    private func statusBanners(in l: AppLanguage) -> some View {
        RAGProgressBanner(coordinator: coordinator, lang: l)

        if let pending = coordinator.pendingOnlineConfirmation {
            VStack(alignment: .leading, spacing: 8) {
                Label(onlineConfirmation(pending, in: l), systemImage: "exclamationmark.triangle").font(.callout)
                HStack {
                    Button(tr("确认并开始向量化", en: "Confirm & Index", fr: "Confirmer et indexer", es: "Confirmar e indexar", pt: "Confirmar e indexar", in: l)) {
                        coordinator.confirmOnlineIndex(settings: s.settings, activeMeetingID: s.meeting?.id)
                    }.buttonStyle(.borderedProminent).tint(.jade).controlSize(.small)
                    Button(tr("取消", en: "Cancel", fr: "Annuler", es: "Cancelar", pt: "Cancelar", in: l)) {
                        coordinator.pendingOnlineConfirmation = nil
                    }.controlSize(.small)
                }
            }
            .padding(12)
            .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
        }
    }

    private func onlineConfirmation(_ request: RAGCoordinator.OnlineIndexRequest, in l: AppLanguage) -> String {
        let spec = request.spec
        let service = "\(spec.backend.displayName) (\(URL(string: spec.endpoint)?.host ?? spec.endpoint))"
        switch request {
        case .project(let project, let preview, _):
            return tr(
                "在线付费模型建库确认：项目「\(project.name)」的 \(preview.readableFiles) 个可读文件（约 \(preview.estimatedTokens) Tokens）将发送到 \(service)。之后扫描发现的新文件也会发送。",
                en: "Online embedding confirmation: \(preview.readableFiles) readable files of \"\(project.name)\" (~\(preview.estimatedTokens) tokens) go to \(service). Files that later scans find go there too.",
                fr: "Confirmation API en ligne : \(preview.readableFiles) fichiers lisibles de « \(project.name) » (~\(preview.estimatedTokens) tokens) partent vers \(service). Les fichiers trouvés plus tard aussi.",
                es: "Confirmación API en línea: \(preview.readableFiles) archivos legibles de «\(project.name)» (~\(preview.estimatedTokens) tokens) se envían a \(service). Los que se encuentren después, también.",
                pt: "Confirmação de API online: \(preview.readableFiles) arquivos legíveis de “\(project.name)” (~\(preview.estimatedTokens) tokens) vão para \(service). Os encontrados depois também.",
                in: l)
        case .pastMeetings:
            return tr(
                "在线向量模型确认：所有历史会议的转录和总结将发送到 \(service)。之后每场会议结束时也会自动发送。",
                en: "Online embedding confirmation: the transcripts and summaries of all past meetings go to \(service). After that, each meeting goes there when it ends.",
                fr: "Confirmation API en ligne : les transcriptions et résumés de toutes les réunions passées partent vers \(service). Ensuite, chaque réunion y part à la fin.",
                es: "Confirmación API en línea: las transcripciones y los resúmenes de todas las reuniones pasadas se envían a \(service). Después, cada reunión se envía al terminar.",
                pt: "Confirmação de API online: as transcrições e os resumos de todas as reuniões passadas vão para \(service). Depois disso, cada reunião vai para lá ao terminar.",
                in: l)
        }
    }

    private func modelCard(in l: AppLanguage) -> some View {
        let active = s.settings.ragEmbeddingModel
        let hasSpace = coordinator.engine.hasModelSpace(active.spaceKey)
        let localInstalled = active.backend != .localGGUF
            || !s.settings.ragCustomLocalEmbeddingPath.isEmpty
            || (coordinator.runtimeInstalled && coordinator.installedLocalEmbeddings.contains(active.modelId))

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(tr("向量模型", en: "Embedding Model", fr: "Modèle Embedding", es: "Modelo Embedding", pt: "Modelo de embeddings", in: l))
                        .font(.headline)
                    HStack(spacing: 8) {
                        Text(active.backend.displayName)
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Color.jade.opacity(0.14), in: Capsule())
                        Text(active.modelId)
                            .font(.system(.callout, design: .monospaced))
                        Text("\(active.dimensions)d")
                            .font(.caption).foregroundStyle(.secondary)
                        Text("·")
                            .foregroundStyle(.secondary)
                        Text(tr("切片 \(s.settings.ragChunking.clampedTarget) 字", en: "Chunk \(s.settings.ragChunking.clampedTarget)", fr: "Bloc \(s.settings.ragChunking.clampedTarget)", es: "Bloque \(s.settings.ragChunking.clampedTarget)", pt: "Trecho de \(s.settings.ragChunking.clampedTarget)", in: l))
                            .font(.caption).foregroundStyle(.secondary)
                        Text("·")
                            .foregroundStyle(.secondary)
                        Text(rerankBadgeText(in: l))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button(tr("模型与精排", en: "Models & Rerank", fr: "Modèles & Rerank", es: "Modelos y Rerank", pt: "Modelos e reclassificação", in: l)) {
                    showingModelSheet = true
                }.buttonStyle(.borderedProminent).tint(.jade)
            }

            if active.backend == .localGGUF && !localInstalled {
                HStack {
                    Label(
                        tr("模型尚未下载", en: "Model not downloaded yet", fr: "Modèle non téléchargé", es: "Modelo no descargado", pt: "Modelo ainda não baixado", in: l),
                        systemImage: "arrow.down.circle"
                    ).font(.caption).foregroundStyle(.orange)
                    Spacer()
                    if active.downloadURL != nil {
                        Button(tr("立即下载", en: "Download", fr: "Télécharger", es: "Descargar", pt: "Baixar", in: l)) {
                            coordinator.downloadLocalEmbedding(active, settings: s.settings)
                        }.controlSize(.small).disabled(coordinator.isBusy)
                    }
                }
            } else if !hasSpace && !coordinator.projects.isEmpty {
                Label(
                    tr("当前模型尚未创建向量数据库，请为下方项目建立索引。", en: "No vector database for this model yet. Build an index below.", fr: "Aucune base pour ce modèle. Indexe un projet ci-dessous.", es: "Sin base para este modelo. Indexa un proyecto abajo.", pt: "Ainda não há banco de dados vetorial para este modelo. Crie um índice abaixo.", in: l),
                    systemImage: "info.circle"
                ).font(.caption).foregroundStyle(.orange)
            }

            if !coordinator.modelSpaces.isEmpty {
                DisclosureGroup(
                    tr("已存储的模型向量库空间（\(coordinator.modelSpaces.count)）", en: "Stored Model Vector Spaces (\(coordinator.modelSpaces.count))", fr: "Espaces vectoriels stockés (\(coordinator.modelSpaces.count))", es: "Espacios vectoriales guardados (\(coordinator.modelSpaces.count))", pt: "Espaços vetoriais salvos por modelo (\(coordinator.modelSpaces.count))", in: l),
                    isExpanded: $showModelSpaces
                ) {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(coordinator.modelSpaces) { sp in
                            HStack {
                                Image(systemName: sp.spaceKey == active.spaceKey ? "checkmark.circle.fill" : "internaldrive")
                                    .foregroundStyle(sp.spaceKey == active.spaceKey ? Color.jade : .secondary)
                                Text(sp.spaceKey).font(.system(.caption, design: .monospaced)).lineLimit(1)
                                Spacer()
                                Text(tr("\(sp.projectCount) 项目", en: "\(sp.projectCount) projects", fr: "\(sp.projectCount) projets", es: "\(sp.projectCount) proyectos", pt: "\(sp.projectCount) projetos", in: l))
                                    .font(.caption).foregroundStyle(.secondary)
                                Text(ByteCountFormatter.string(fromByteCount: sp.totalBytes, countStyle: .file))
                                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                if sp.spaceKey != active.spaceKey {
                                    Button(tr("清理", en: "Delete", fr: "Supprimer", es: "Eliminar", pt: "Excluir", in: l)) {
                                        spaceToDelete = sp
                                    }.buttonStyle(.link).foregroundStyle(.red).font(.caption)
                                }
                            }
                        }
                    }.padding(.top, 6)
                }.font(.caption)
            }
        }
        .padding(14)
        .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.secondary.opacity(0.2)))
    }

    private func rerankBadgeText(in l: AppLanguage) -> String {
        switch s.settings.ragRerank.mode {
        case .builtIn:
            return tr("精排：L0 内置 RRF", en: "Rerank: L0 Built-in RRF", fr: "Rerank : L0 RRF intégré", es: "Rerank: L0 RRF integrado", pt: "Reclassificação · L0 RRF integrado", in: l)
        case .online:
            return tr("精排：L1 ", en: "Rerank: L1 ", fr: "Rerank : L1 ", es: "Rerank: L1 ", pt: "Reclassificação · L1 ", in: l) + s.settings.ragRerank.onlineProvider.displayName
        case .localGGUF:
            return tr("精排：L2 本地 GGUF", en: "Rerank: L2 Local GGUF", fr: "Rerank : L2 GGUF local", es: "Rerank: L2 GGUF local", pt: "Reclassificação · L2 GGUF local", in: l)
        }
    }

    private func pastMeetingsCard(in l: AppLanguage) -> some View {
        let ms = coordinator.meetingsStatus
        return HStack(spacing: 12) {
            Image(systemName: "clock.arrow.circlepath").font(.title3).foregroundStyle(Color.jade)
            VStack(alignment: .leading, spacing: 3) {
                Toggle(
                    tr("历史会议背景", en: "Past Meetings Context", fr: "Réunions passées", es: "Reuniones pasadas", pt: "Contexto de reuniões anteriores", in: l),
                    isOn: $s.settings.ragIncludePastMeetings
                ).font(.callout.weight(.medium))
                Text(
                    ms.exists && ms.chunkCount > 0
                        ? tr("\(ms.meetingCount) 场会议 · \(ms.chunkCount) 片段", en: "\(ms.meetingCount) meetings · \(ms.chunkCount) chunks", fr: "\(ms.meetingCount) réunions · \(ms.chunkCount) segments", es: "\(ms.meetingCount) reuniones · \(ms.chunkCount) fragmentos", pt: "\(ms.meetingCount) reuniões · \(ms.chunkCount) trechos", in: l)
                        : tr("未同步", en: "Not synced", fr: "Non synchronisé", es: "Sin sincronizar", pt: "Sem sincronização", in: l)
                ).font(.caption).foregroundStyle(.secondary)
                if ms.exists && coordinator.pastMeetingsNeedConsent(settings: s.settings) {
                    Text(tr("在你扫描并同意发送之前，新会议不会加入此索引。", en: "New meetings stay out of this index until you scan and agree to send them.", fr: "Les nouvelles réunions n'entrent pas dans cet index tant que tu n'as pas scanné et accepté l'envoi.", es: "Las reuniones nuevas no entran en este índice hasta que escanees y aceptes el envío.", pt: "Novas reuniões ficam fora deste índice até você escanear e aceitar o envio.", in: l))
                        .font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer()
            Button(tr("变动扫描", en: "Scan Changes", fr: "Scanner", es: "Escanear", pt: "Verificar alterações", in: l)) {
                coordinator.syncPastMeetings(settings: s.settings, activeMeetingID: s.meeting?.id)
            }.disabled(coordinator.isBusy)
        }
        .padding(14)
        .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.secondary.opacity(0.2)))
    }

    private func projectsSection(in l: AppLanguage) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(tr("项目", en: "Projects", fr: "Projets", es: "Proyectos", pt: "Projetos", in: l)).font(.headline)
                Spacer()
                if showingNewProject {
                    TextField(tr("项目名称", en: "Project name", fr: "Nom du projet", es: "Nombre", pt: "Nome do projeto", in: l), text: $newProjectName)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 200)
                        .onSubmit { createProjectFromField() }
                    Button(tr("创建", en: "Create", fr: "Créer", es: "Crear", pt: "Criar", in: l)) { createProjectFromField() }
                        .buttonStyle(.borderedProminent).tint(.jade)
                        .disabled(newProjectName.clean.isEmpty)
                    Button(tr("取消", en: "Cancel", fr: "Annuler", es: "Cancelar", pt: "Cancelar", in: l)) {
                        showingNewProject = false; newProjectName = ""
                    }
                } else {
                    Button {
                        showingNewProject = true
                    } label: {
                        Label(tr("新建项目", en: "New Project", fr: "Nouveau projet", es: "Nuevo proyecto", pt: "Novo projeto", in: l), systemImage: "plus")
                    }
                }
            }

            if coordinator.projects.isEmpty {
                Text(tr("暂无项目，点击「新建项目」添加文件夹。", en: "No projects yet. Click New Project to link folders.", fr: "Aucun projet.", es: "Sin proyectos.", pt: "Ainda não há projetos. Clique em Novo projeto para vincular pastas.", in: l))
                    .font(.callout).foregroundStyle(.secondary)
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.primary.opacity(0.02), in: RoundedRectangle(cornerRadius: 10))
            } else {
                ForEach(coordinator.projects) { project in
                    projectCard(project, in: l)
                }
            }
        }
    }

    private func projectCard(_ project: RAGProject, in l: AppLanguage) -> some View {
        let status = coordinator.statuses[project.id]
        let diff = coordinator.changes[project.id]
        let selected = s.settings.ragSelectedProjectID == project.id
        let activeModel = s.settings.ragEmbeddingModel
        let localModelReady = activeModel.backend != .localGGUF
            || !s.settings.ragCustomLocalEmbeddingPath.isEmpty
            || (coordinator.runtimeInstalled && coordinator.installedLocalEmbeddings.contains(activeModel.modelId))

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button {
                    s.settings.ragSelectedProjectID = selected ? nil : project.id
                } label: {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(selected ? Color.jade : .secondary)
                }.buttonStyle(.plain)

                Text(project.name).font(.headline)
                if selected {
                    Text(tr("当前项目", en: "Active", fr: "Actif", es: "Activo", pt: "Ativo", in: l))
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Color.jade.opacity(0.16), in: Capsule())
                        .foregroundStyle(Color.jade)
                }
                Spacer()
                Button {
                    pickFolders(for: project)
                } label: {
                    Label(tr("添加文件夹", en: "Add Folder", fr: "Ajouter dossier", es: "Añadir carpeta", pt: "Adicionar pasta", in: l), systemImage: "folder.badge.plus")
                }.controlSize(.small).disabled(coordinator.isBusy)

                Button {
                    if !localModelReady {
                        showingModelSheet = true
                    } else {
                        coordinator.requestSyncProject(project, settings: s.settings)
                    }
                } label: {
                    Label(
                        (status?.exists == true)
                            ? tr("文件变动扫描", en: "Scan File Changes", fr: "Scanner les changements", es: "Escanear cambios", pt: "Verificar alterações nos arquivos", in: l)
                            : tr("建立索引", en: "Build Index", fr: "Indexer", es: "Crear índice", pt: "Criar índice", in: l),
                        systemImage: "arrow.triangle.2.circlepath"
                    )
                }.controlSize(.small).buttonStyle(.borderedProminent).tint((diff?.hasChanges == true && status?.exists == true) ? .orange : .jade)
                    .disabled(coordinator.isBusy || project.folderPaths.isEmpty)

                Button(role: .destructive) {
                    projectToDelete = project
                } label: {
                    Image(systemName: "trash")
                }.buttonStyle(.plain).foregroundStyle(.red).disabled(coordinator.isBusy)
            }

            HStack(spacing: 10) {
                if let status, status.exists {
                    Label(
                        tr("\(status.readyFileCount) 文件 · \(status.chunkCount) 片段 · \(ByteCountFormatter.string(fromByteCount: status.databaseBytes, countStyle: .file))",
                           en: "\(status.readyFileCount) files · \(status.chunkCount) chunks · \(ByteCountFormatter.string(fromByteCount: status.databaseBytes, countStyle: .file))",
                           fr: "\(status.readyFileCount) fichiers · \(status.chunkCount) segments",
                           es: "\(status.readyFileCount) archivos · \(status.chunkCount) fragmentos",
                           pt: "\(status.readyFileCount) arquivos · \(status.chunkCount) trechos · \(ByteCountFormatter.string(fromByteCount: status.databaseBytes, countStyle: .file))",
                           in: l),
                        systemImage: "checkmark.seal"
                    ).font(.caption).foregroundStyle(Color.jade)

                    if let diff, diff.hasChanges {
                        let parts = changeBadgeParts(diff, in: l)
                        Label(parts, systemImage: "dot.radiowaves.left.and.right")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.orange)
                    }
                    if status.ocrRequiredCount > 0 {
                        Label(tr("\(status.ocrRequiredCount) 扫描件", en: "\(status.ocrRequiredCount) scanned", fr: "\(status.ocrRequiredCount) scannés", es: "\(status.ocrRequiredCount) escaneados", pt: "\(status.ocrRequiredCount) digitalizados", in: l), systemImage: "doc.viewfinder")
                            .font(.caption).foregroundStyle(.orange)
                    }
                    if status.failedCount > 0 {
                        Label(tr("\(status.failedCount) 失败", en: "\(status.failedCount) failed", fr: "\(status.failedCount) échecs", es: "\(status.failedCount) fallos", pt: "\(status.failedCount) com falha", in: l), systemImage: "exclamationmark.triangle")
                            .font(.caption).foregroundStyle(.orange)
                    }
                } else {
                    Label(
                        tr("尚未建库", en: "Not indexed", fr: "Non indexé", es: "Sin índice", pt: "Sem índice", in: l),
                        systemImage: "exclamationmark.circle"
                    ).font(.caption).foregroundStyle(.orange)
                }
            }

            if project.folderPaths.isEmpty {
                Text(tr("暂无文件夹", en: "No folders", fr: "Aucun dossier", es: "Sin carpetas", pt: "Nenhuma pasta", in: l))
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                let missingSet = Set(diff?.missingFolders ?? [])
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(project.folderPaths, id: \.self) { path in
                        let missing = missingSet.contains(path)
                        HStack(spacing: 6) {
                            Image(systemName: missing ? "folder.badge.questionmark" : "folder")
                                .font(.caption)
                                .foregroundStyle(missing ? .orange : .secondary)
                            Text(path).font(.system(.caption, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                                .foregroundStyle(missing ? .orange : .primary)
                            if missing {
                                Text(tr("文件夹不存在", en: "Missing", fr: "Introuvable", es: "No existe", pt: "Não encontrado", in: l))
                                    .font(.caption2).foregroundStyle(.orange)
                            }
                            Spacer()
                            Button {
                                coordinator.removeFolder(path, from: project, settings: s.settings)
                            } label: {
                                Image(systemName: "xmark.circle").font(.caption).foregroundStyle(.secondary)
                            }.buttonStyle(.plain).disabled(coordinator.isBusy)
                        }
                    }
                }
            }
        }
        .padding(14)
        .background(selected ? Color.jade.opacity(0.05) : Color.primary.opacity(0.025), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(selected ? Color.jade.opacity(0.6) : Color.secondary.opacity(0.2)))
    }

    private func changeBadgeParts(_ diff: ProjectChangeSummary, in l: AppLanguage) -> String {
        var parts = [String]()
        if diff.addedCount > 0 { parts.append(tr("+\(diff.addedCount) 新增", en: "+\(diff.addedCount) new", fr: "+\(diff.addedCount)", es: "+\(diff.addedCount)", pt: "+\(diff.addedCount) novos", in: l)) }
        if diff.modifiedCount > 0 { parts.append(tr("\(diff.modifiedCount) 修改", en: "\(diff.modifiedCount) changed", fr: "\(diff.modifiedCount) mod.", es: "\(diff.modifiedCount) mod.", pt: "\(diff.modifiedCount) alterados", in: l)) }
        if diff.deletedCount > 0 { parts.append(tr("\(diff.deletedCount) 已删", en: "\(diff.deletedCount) deleted", fr: "\(diff.deletedCount) suppr.", es: "\(diff.deletedCount) elim.", pt: "\(diff.deletedCount) excluídos", in: l)) }
        return parts.joined(separator: " · ")
    }

    private func searchSandboxCard(in l: AppLanguage) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(tr("检索测试", en: "Search Test", fr: "Test de recherche", es: "Prueba de búsqueda", pt: "Teste de busca", in: l))
                    .font(.headline)
                Spacer()
                if !coordinator.testSummary.isEmpty {
                    Text(coordinator.testSummary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            HStack {
                TextField(
                    tr("输入测试问题…", en: "Enter a test query...", fr: "Question test…", es: "Consulta de prueba…", pt: "Digite uma consulta de teste…", in: l),
                    text: $coordinator.testQuery
                )
                .textFieldStyle(.roundedBorder)
                .onSubmit { coordinator.runTestSearch(settings: s.settings) }
                Button(tr("试搜", en: "Search", fr: "Chercher", es: "Buscar", pt: "Buscar", in: l)) {
                    coordinator.runTestSearch(settings: s.settings)
                }
                .disabled(coordinator.testing || coordinator.testQuery.clean.isEmpty)
            }
            if !coordinator.testSnippets.isEmpty {
                ScrollView(.vertical) {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(Array(coordinator.testSnippets.enumerated()), id: \.offset) { idx, hit in
                            testSnippetCard(idx: idx, hit: hit, in: l)
                        }
                    }
                    .padding(2)
                }
                .scrollIndicators(.visible)
                .frame(minHeight: 220, maxHeight: 460)
                .padding(6)
                .background(Color.primary.opacity(0.015), in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.secondary.opacity(0.15)))
            }
        }
        .padding(14)
        .background(Color.primary.opacity(0.025), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.secondary.opacity(0.2)))
    }

    private func testSnippetCard(idx: Int, hit: RAGSnippet, in l: AppLanguage) -> some View {
        let countLabel = tr(
            "\(hit.text.count) 字",
            en: "\(hit.text.count) chars",
            fr: "\(hit.text.count) car.",
            es: "\(hit.text.count) car.",
            pt: "\(hit.text.count) caracteres",
            in: l
        )
        let copyHelp = tr("复制完整片段", en: "Copy full chunk", fr: "Copier le segment", es: "Copiar fragmento", pt: "Copiar trecho completo", in: l)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("#\(idx + 1)  \(hit.citationLabel)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.jade)
                    .lineLimit(1)
                Spacer()
                Text(countLabel)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                Text(String(format: "%.3f", hit.score))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(hit.text, forType: .string)
                } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help(copyHelp)
            }
            Divider()
            Text(hit.text)
                .font(.caption)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.14)))
    }

    private func createProjectFromField() {
        let name = newProjectName.clean
        guard !name.isEmpty else { return }
        if let created = coordinator.createProject(name: name, folders: [], settings: s.settings) {
            if s.settings.ragSelectedProjectID == nil {
                s.settings.ragSelectedProjectID = created.id
            }
        }
        newProjectName = ""
        showingNewProject = false
    }

    private func pickFolders(for project: RAGProject) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.canCreateDirectories = false
        if s.settings.stealth {
            panel.title = ""
            panel.sharingType = .none
            panel.isExcludedFromWindowsMenu = true
            panel.collectionBehavior.insert([.transient, .ignoresCycle])
        }
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        coordinator.addFolders(panel.urls, to: project, settings: s.settings)
    }
}

// MARK: - Reusable Live Download / Indexing Progress & Status Banner

struct RAGProgressBanner: View {
    @ObservedObject var coordinator: RAGCoordinator
    let lang: AppLanguage

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if coordinator.isBusy {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(coordinator.busyLabel).font(.callout).lineLimit(2)
                        Spacer()
                        if let frac = coordinator.progressFraction, frac > 0 {
                            Text("\(Int(frac * 100))%").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        Button(tr("取消", en: "Cancel", fr: "Annuler", es: "Cancelar", pt: "Cancelar", in: lang)) {
                            coordinator.cancelActiveTask()
                        }.controlSize(.small)
                    }
                    if let frac = coordinator.progressFraction, frac > 0 {
                        ProgressView(value: frac).tint(.jade)
                    } else {
                        ProgressView().progressViewStyle(.linear).tint(.jade)
                    }
                }
                .padding(11)
                .background(Color.jade.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
            }

            if !coordinator.notice.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.jade)
                    Text(coordinator.notice).font(.caption)
                    Spacer()
                    Button { coordinator.notice = "" } label: { Image(systemName: "xmark").font(.caption) }.buttonStyle(.plain)
                }
                .padding(9)
                .background(Color.jade.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
            }

            if !coordinator.error.isEmpty {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
                    Text(coordinator.error).font(.caption).textSelection(.enabled)
                    Spacer()
                    Button { coordinator.error = "" } label: { Image(systemName: "xmark").font(.caption) }.buttonStyle(.plain)
                }
                .padding(9)
                .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
            }
        }
    }
}

// MARK: - Clean Tabbed Embedding & Rerank Configuration Sheet

private enum RAGSheetTab: Hashable { case embedding, rerank }
private enum EmbeddingSourceTab: Hashable { case localGGUF, ollama, online }

struct RAGModelConfigSheet: View {
    @ObservedObject var s: Session
    @ObservedObject var coordinator: RAGCoordinator
    let onClose: () -> Void

    @State private var sheetTab: RAGSheetTab = .embedding
    @State private var sourceTab: EmbeddingSourceTab
    @State private var selectedOnlineBackend: EmbeddingBackendKind
    @State private var filterText = ""
    @State private var probingModelID: String?
    @State private var probeBanner = ""
    @State private var rerankKeyInput = ""
    @State private var rerankKeySaved = false

    init(s: Session, coordinator: RAGCoordinator, onClose: @escaping () -> Void) {
        self.s = s
        self.coordinator = coordinator
        self.onClose = onClose
        let cur = s.settings.ragEmbeddingModel.backend
        if cur == .localGGUF {
            _sourceTab = State(initialValue: .localGGUF)
            _selectedOnlineBackend = State(initialValue: .openai)
        } else if cur == .ollama {
            _sourceTab = State(initialValue: .ollama)
            _selectedOnlineBackend = State(initialValue: .openai)
        } else {
            _sourceTab = State(initialValue: .online)
            _selectedOnlineBackend = State(initialValue: cur)
        }
    }

    var body: some View {
        let l = s.lang
        VStack(spacing: 0) {
            HStack {
                Text(tr("向量模型与精排设置", en: "Embedding & Rerank Settings", fr: "Embedding & Rerank", es: "Embedding y Rerank", pt: "Ajustes de embeddings e reclassificação", in: l))
                    .font(.headline)
                Spacer()
                Picker("", selection: $sheetTab) {
                    Text(tr("向量模型 (Embedding)", en: "Embedding Model", fr: "Modèle Embedding", es: "Modelo Embedding", pt: "Modelo de embeddings", in: l)).tag(RAGSheetTab.embedding)
                    Text(tr("精排模型 (Rerank)", en: "Rerank Model", fr: "Modèle Rerank", es: "Modelo Rerank", pt: "Modelo de reclassificação", in: l)).tag(RAGSheetTab.rerank)
                }
                .pickerStyle(.segmented)
                .frame(width: 280)
                Spacer()
                Button(tr("完成", en: "Done", fr: "Terminer", es: "Listo", pt: "Concluído", in: l)) {
                    onClose()
                }.buttonStyle(.borderedProminent).tint(.jade)
            }
            .padding(16)
            Divider()

            // Live progress & error bar visible directly inside the sheet!
            if coordinator.isBusy || !coordinator.notice.isEmpty || !coordinator.error.isEmpty {
                RAGProgressBanner(coordinator: coordinator, lang: l)
                    .padding(.horizontal, 18).padding(.top, 12)
            }

            if sheetTab == .embedding {
                embeddingBody(in: l)
            } else {
                rerankBody(in: l)
            }
        }
        .frame(width: 640, height: 590)
        .onAppear {
            coordinator.refresh(settings: s.settings)
            let configured = coordinator.configuredOnlineBackends(settings: s.settings)
            if !configured.contains(selectedOnlineBackend), let first = configured.first {
                selectedOnlineBackend = first
            }
            rerankKeySaved = !Vault.read(RAGCoordinator.rerankVaultKey(for: s.settings.ragRerank.onlineProvider)).isEmpty
            if sourceTab == .ollama {
                Task { await coordinator.scanModels(for: .ollama, settings: s.settings) }
            } else if sourceTab == .online, configured.contains(selectedOnlineBackend) {
                Task { await coordinator.scanModels(for: selectedOnlineBackend, settings: s.settings) }
            }
        }
    }

    // MARK: - Embedding Tab

    private func embeddingBody(in l: AppLanguage) -> some View {
        let active = s.settings.ragEmbeddingModel
        return VStack(alignment: .leading, spacing: 12) {
            // Active model + chunk size strip
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.seal.fill").foregroundStyle(Color.jade)
                    Text(tr("当前模型：", en: "Active:", fr: "Actif :", es: "Activo:", pt: "Ativo:", in: l)).font(.caption).foregroundStyle(.secondary)
                    Text("\(active.backend.displayName) · \(active.modelId)").font(.system(.caption, design: .monospaced).weight(.semibold)).lineLimit(1)
                    Text("\(active.dimensions)d").font(.caption2).padding(.horizontal, 5).padding(.vertical, 1).background(Color.jade.opacity(0.14), in: Capsule())
                    Spacer()
                }
                let recChunk = active.recommendedChunkChars
                HStack(spacing: 6) {
                    Text(tr("切片大小", en: "Chunk", fr: "Bloc", es: "Bloque", pt: "Trecho", in: l))
                        .font(.caption).foregroundStyle(.secondary)
                    Button(tr("推荐 \(recChunk)", en: "Rec. \(recChunk)", fr: "Rec. \(recChunk)", es: "Rec. \(recChunk)", pt: "Sugestão · \(recChunk)", in: l)) {
                        s.settings.ragChunking.targetChars = recChunk
                    }
                    .controlSize(.mini)
                    .buttonStyle(.bordered)
                    .tint(s.settings.ragChunking.clampedTarget == recChunk ? .jade : .secondary)
                    ForEach(ChunkingConfig.presets.filter { $0 != recChunk }, id: \.self) { size in
                        let activeSize = s.settings.ragChunking.clampedTarget == size
                        Button("\(size)") {
                            s.settings.ragChunking.targetChars = size
                        }
                        .controlSize(.mini)
                        .buttonStyle(.bordered)
                        .tint(activeSize ? .jade : .secondary)
                    }
                    Stepper(
                        "\(s.settings.ragChunking.clampedTarget) " + tr("字", en: "chars", fr: "car.", es: "car.", pt: "caracteres", in: l),
                        value: $s.settings.ragChunking.targetChars,
                        in: 400...8000,
                        step: 200
                    )
                    .font(.caption.monospacedDigit())
                    Spacer()
                    Text(tr("重叠 \(s.settings.ragChunking.overlapChars)", en: "Overlap \(s.settings.ragChunking.overlapChars)", fr: "Chevauch. \(s.settings.ragChunking.overlapChars)", es: "Solape \(s.settings.ragChunking.overlapChars)", pt: "Sobreposição de \(s.settings.ragChunking.overlapChars)", in: l))
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 8))

            Picker("", selection: $sourceTab) {
                Text(tr("本地离线 (GGUF · 推荐)", en: "Local Offline (GGUF)", fr: "Local hors ligne (GGUF)", es: "Local sin conexión (GGUF)", pt: "Local offline (GGUF)", in: l)).tag(EmbeddingSourceTab.localGGUF)
                Text(tr("本机 Ollama", en: "Local Ollama", fr: "Ollama local", es: "Ollama local", pt: "Ollama local", in: l)).tag(EmbeddingSourceTab.ollama)
                Text(tr("在线服务（已配密钥）", en: "Online (Configured Keys)", fr: "En ligne (Clés configurées)", es: "En línea (Claves activas)", pt: "Online (chaves configuradas)", in: l)).tag(EmbeddingSourceTab.online)
            }
            .pickerStyle(.segmented)
            .onChange(of: sourceTab) { _, tab in
                filterText = ""
                probeBanner = ""
                if tab == .ollama {
                    Task { await coordinator.scanModels(for: .ollama, settings: s.settings) }
                } else if tab == .online {
                    let configured = coordinator.configuredOnlineBackends(settings: s.settings)
                    if !configured.contains(selectedOnlineBackend), let first = configured.first {
                        selectedOnlineBackend = first
                    }
                    if configured.contains(selectedOnlineBackend) {
                        Task { await coordinator.scanModels(for: selectedOnlineBackend, settings: s.settings) }
                    }
                }
            }

            if !probeBanner.isEmpty {
                HStack(spacing: 6) {
                    if probingModelID != nil { ProgressView().controlSize(.small) }
                    Text(probeBanner).font(.caption).foregroundStyle(.secondary)
                }
            }

            switch sourceTab {
            case .localGGUF: localGGUFBody(in: l)
            case .ollama: ollamaBody(in: l)
            case .online: onlineBody(in: l)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func localGGUFBody(in l: AppLanguage) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(RAGCatalog.localEmbeddingModels) { preset in
                    let installed = coordinator.runtimeInstalled && coordinator.installedLocalEmbeddings.contains(preset.modelId)
                    let isDownloadingThis = coordinator.downloadingModelID == preset.modelId
                    let isSelected = s.settings.ragEmbeddingModel.backend == .localGGUF
                        && s.settings.ragEmbeddingModel.modelId == preset.modelId
                        && s.settings.ragCustomLocalEmbeddingPath.isEmpty

                    HStack(spacing: 10) {
                        Button {
                            if installed {
                                s.settings.ragCustomLocalEmbeddingPath = ""
                                s.settings.ragEmbeddingModel = preset
                            } else if !coordinator.isBusy {
                                s.settings.ragCustomLocalEmbeddingPath = ""
                                s.settings.ragEmbeddingModel = preset
                                coordinator.downloadLocalEmbedding(preset, settings: s.settings)
                            }
                        } label: {
                            HStack(spacing: 10) {
                                if isDownloadingThis {
                                    ProgressView().controlSize(.small).frame(width: 16)
                                } else {
                                    Image(systemName: isSelected ? "checkmark.circle.fill" : (installed ? "circle" : "arrow.down.circle"))
                                        .foregroundStyle(isSelected ? Color.jade : (installed ? .secondary : Color.jade))
                                        .frame(width: 16)
                                }
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(preset.displayName).font(.callout.weight(.medium))
                                    HStack(spacing: 6) {
                                        Text("\(preset.dimensions)d · \(ByteCountFormatter.string(fromByteCount: preset.expectedBytes ?? 0, countStyle: .file))")
                                            .font(.caption).foregroundStyle(.secondary)
                                        if !installed && !isDownloadingThis {
                                            Text(tr("未下载 · 点击下载", en: "Not downloaded · Click to download", fr: "Non téléchargé", es: "Sin descargar", pt: "Ainda não baixado · Clique para baixar", in: l))
                                                .font(.caption2).foregroundStyle(.orange)
                                        }
                                    }
                                }
                                Spacer()
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(coordinator.isBusy && !isDownloadingThis)

                        if isDownloadingThis {
                            if let frac = coordinator.progressFraction, frac > 0 {
                                Text("\(Int(frac * 100))%").font(.caption.monospacedDigit()).foregroundStyle(Color.jade)
                            } else {
                                Text(tr("下载中…", en: "Downloading...", fr: "Téléchargement…", es: "Descargando…", pt: "Baixando…", in: l))
                                    .font(.caption).foregroundStyle(Color.jade)
                            }
                        } else if installed {
                            if isSelected {
                                Text(tr("使用中", en: "Active", fr: "Actif", es: "Activo", pt: "Ativo", in: l))
                                    .font(.caption.weight(.semibold)).foregroundStyle(Color.jade)
                            } else {
                                Button(tr("启用", en: "Use", fr: "Utiliser", es: "Usar", pt: "Usar", in: l)) {
                                    s.settings.ragCustomLocalEmbeddingPath = ""
                                    s.settings.ragEmbeddingModel = preset
                                }.buttonStyle(.borderedProminent).tint(.jade).controlSize(.small)
                            }
                            Button(tr("删除", en: "Remove", fr: "Supprimer", es: "Eliminar", pt: "Remover", in: l)) {
                                coordinator.removeLocalEmbedding(preset, settings: s.settings)
                            }.controlSize(.small).disabled(coordinator.isBusy)
                        } else {
                            Button(tr("下载", en: "Download", fr: "Télécharger", es: "Descargar", pt: "Baixar", in: l)) {
                                s.settings.ragCustomLocalEmbeddingPath = ""
                                s.settings.ragEmbeddingModel = preset
                                coordinator.downloadLocalEmbedding(preset, settings: s.settings)
                            }.buttonStyle(.borderedProminent).tint(.jade).controlSize(.small).disabled(coordinator.isBusy)
                        }
                    }
                    .padding(12)
                    .background(isSelected ? Color.jade.opacity(0.08) : Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(isSelected ? Color.jade.opacity(0.6) : Color.secondary.opacity(0.18)))
                }

                Divider().padding(.vertical, 4)
                HStack {
                    Text(s.settings.ragCustomLocalEmbeddingPath.isEmpty ? tr("自定义本地 .gguf 模型", en: "Custom local .gguf", fr: "Fichier .gguf local", es: "Archivo .gguf local", pt: "Arquivo .gguf local personalizado", in: l) : s.settings.ragCustomLocalEmbeddingPath)
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button(tr("选择 .gguf…", en: "Browse .gguf...", fr: "Parcourir…", es: "Elegir…", pt: "Escolher arquivo .gguf…", in: l)) {
                        if let path = pickGGUFFile() {
                            let name = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
                            let spec = EmbeddingModelSpec(backend: .localGGUF, modelId: name, displayName: name, dimensions: 1024)
                            s.settings.ragCustomLocalEmbeddingPath = path
                            s.settings.ragEmbeddingModel = spec
                            probeAndSelect(spec: spec)
                        }
                    }.controlSize(.small).disabled(coordinator.isBusy)
                }
            }
        }
    }

    private func ollamaBody(in l: AppLanguage) -> some View {
        let models = coordinator.discoveredModels[.ollama] ?? []
        let filtered = filterText.clean.isEmpty ? models : models.filter { $0.id.localizedCaseInsensitiveContains(filterText.clean) }
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                TextField(tr("筛选本机 Ollama 模型…", en: "Filter local Ollama models...", fr: "Filtrer les modèles Ollama…", es: "Filtrar modelos de Ollama…", pt: "Filtrar modelos locais do Ollama…", in: l), text: $filterText)
                    .textFieldStyle(.roundedBorder)
                Button(tr("重新扫描", en: "Rescan", fr: "Scanner", es: "Escanear", pt: "Verificar novamente", in: l)) {
                    Task { await coordinator.scanModels(for: .ollama, settings: s.settings) }
                }.disabled(coordinator.discoveringBackend == .ollama)
            }
            if !coordinator.discoveryError.isEmpty {
                Text(coordinator.discoveryError).font(.caption).foregroundStyle(.orange)
            }
            if coordinator.discoveringBackend == .ollama && models.isEmpty {
                VStack(spacing: 8) {
                    ProgressView()
                    Text(tr("正在扫描本机 Ollama (\(s.settings.ollama))…", en: "Scanning local Ollama (\(s.settings.ollama))...", fr: "Scan d'Ollama…", es: "Escaneando Ollama…", pt: "Verificando o Ollama local (\(s.settings.ollama))…", in: l))
                        .font(.caption).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if filtered.isEmpty {
                VStack(spacing: 6) {
                    Text(tr("未检测到可用 Ollama 模型。请先启动 Ollama 并拉取向量模型（如 `ollama pull qwen3-embedding:0.6b` 或 `ollama pull bge-m3`）。", en: "No Ollama models found. Start Ollama and pull an embedding model (e.g. `ollama pull qwen3-embedding:0.6b`).", fr: "Aucun modèle Ollama détecté.", es: "No se encontraron modelos de Ollama.", pt: "Nenhum modelo do Ollama encontrado. Inicie o Ollama e baixe um modelo de embeddings, por exemplo, com `ollama pull qwen3-embedding:0.6b`.", in: l))
                        .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }.padding(20).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                scannedModelList(models: filtered, backend: .ollama, in: l)
            }
        }
    }

    private func onlineBody(in l: AppLanguage) -> some View {
        let configured = coordinator.configuredOnlineBackends(settings: s.settings)
        return VStack(alignment: .leading, spacing: 10) {
            if configured.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "key.slash").font(.largeTitle).foregroundStyle(.secondary)
                    Text(tr("暂无已配置的在线服务商", en: "No Configured Online Providers", fr: "Aucun fournisseur configuré", es: "Sin proveedores configurados", pt: "Nenhum provedor online configurado", in: l))
                        .font(.headline)
                    Button(tr("前往「设置」配置密钥", en: "Open Settings", fr: "Ouvrir Réglages", es: "Abrir Ajustes", pt: "Abrir Ajustes", in: l)) {
                        onClose()
                        s.page = .settings
                    }.buttonStyle(.borderedProminent).tint(.jade)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: 8) {
                    Picker(tr("已配置服务商", en: "Configured Provider", fr: "Fournisseur", es: "Proveedor", pt: "Provedor configurado", in: l), selection: $selectedOnlineBackend) {
                        ForEach(configured) { b in
                            Text(b.displayName).tag(b)
                        }
                    }
                    .frame(maxWidth: 250)
                    .onChange(of: selectedOnlineBackend) { _, newBackend in
                        filterText = ""
                        probeBanner = ""
                        Task { await coordinator.scanModels(for: newBackend, settings: s.settings) }
                    }
                    Button(tr("扫描可用模型", en: "Scan Models", fr: "Scanner", es: "Escanear", pt: "Buscar modelos", in: l)) {
                        Task { await coordinator.scanModels(for: selectedOnlineBackend, settings: s.settings) }
                    }.disabled(coordinator.discoveringBackend == selectedOnlineBackend)
                    Spacer()
                }

                let ep = coordinator.defaultBaseURL(for: selectedOnlineBackend, settings: s.settings)
                if !ep.isEmpty {
                    Text(tr("接口地址：", en: "Endpoint: ", fr: "Endpoint : ", es: "Endpoint: ", pt: "Endpoint: ", in: l) + ep)
                        .font(.system(.caption2, design: .monospaced)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }

                TextField(tr("筛选扫描出的 Embedding 模型…", en: "Filter discovered embedding models...", fr: "Filtrer les modèles…", es: "Filtrar modelos…", pt: "Filtrar modelos de embeddings encontrados…", in: l), text: $filterText)
                    .textFieldStyle(.roundedBorder)

                if !coordinator.discoveryError.isEmpty {
                    Text(coordinator.discoveryError).font(.caption).foregroundStyle(.orange).textSelection(.enabled)
                }

                let models = coordinator.discoveredModels[selectedOnlineBackend] ?? []
                let filtered = filterText.clean.isEmpty ? models : models.filter { $0.id.localizedCaseInsensitiveContains(filterText.clean) || $0.displayName.localizedCaseInsensitiveContains(filterText.clean) }

                if coordinator.discoveringBackend == selectedOnlineBackend && models.isEmpty {
                    VStack(spacing: 8) {
                        ProgressView()
                        Text(tr("正在扫描 \(selectedOnlineBackend.displayName) 可用向量模型…", en: "Scanning available embedding models from \(selectedOnlineBackend.displayName)...", fr: "Scan des modèles disponibles…", es: "Escaneando modelos disponibles…", pt: "Buscando modelos de embeddings disponíveis em \(selectedOnlineBackend.displayName)…", in: l))
                            .font(.caption).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if filtered.isEmpty {
                    VStack(spacing: 6) {
                        Text(
                            models.isEmpty
                                ? tr("未扫描到可用向量模型，请点击「扫描可用模型」或检查密钥/网络权限。", en: "No embedding models returned. Click Scan Models or check your key/network.", fr: "Aucun modèle trouvé.", es: "No se encontraron modelos.", pt: "Nenhum modelo de embeddings retornado. Clique em Buscar modelos ou verifique a chave e a rede.", in: l)
                                : tr("没有匹配的模型", en: "No matching models", fr: "Aucun résultat", es: "Sin coincidencias", pt: "Nenhum modelo corresponde ao filtro", in: l)
                        ).font(.callout).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    scannedModelList(models: filtered, backend: selectedOnlineBackend, in: l)
                }
            }
        }
    }

    private func scannedModelList(models: [DiscoveredEmbeddingModel], backend: EmbeddingBackendKind, in l: AppLanguage) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 6) {
                ForEach(models) { item in
                    let isSelected = s.settings.ragEmbeddingModel.backend == backend && s.settings.ragEmbeddingModel.modelId == item.id
                    let isProbing = probingModelID == item.id
                    Button {
                        let base = coordinator.defaultBaseURL(for: backend, settings: s.settings)
                        let spec = EmbeddingModelSpec(
                            backend: backend,
                            modelId: item.id,
                            displayName: "\(backend.displayName) · \(item.id)",
                            dimensions: item.dimensionsHint ?? 1536,
                            endpoint: base
                        )
                        probeAndSelect(spec: spec)
                    } label: {
                        HStack(spacing: 10) {
                            if isProbing {
                                ProgressView().controlSize(.small).frame(width: 16)
                            } else {
                                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(isSelected ? Color.jade : .secondary)
                                    .frame(width: 16)
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.id).font(.system(.callout, design: .monospaced).weight(isSelected ? .semibold : .regular)).lineLimit(1)
                                HStack(spacing: 8) {
                                    if let d = item.dimensionsHint {
                                        Text("\(d)d").font(.caption2).foregroundStyle(.secondary)
                                    }
                                    if let ctx = item.contextLength {
                                        Text("ctx \(ctx)").font(.caption2).foregroundStyle(.secondary)
                                    }
                                    if !item.note.isEmpty {
                                        Text(item.note).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                }
                            }
                            Spacer()
                            if isSelected {
                                Text("\(s.settings.ragEmbeddingModel.dimensions)d")
                                    .font(.caption.monospacedDigit().weight(.semibold))
                                    .foregroundStyle(Color.jade)
                            }
                        }
                        .padding(.horizontal, 10).padding(.vertical, 8)
                        .background(isSelected ? Color.jade.opacity(0.10) : Color.primary.opacity(0.025), in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(isSelected ? Color.jade.opacity(0.55) : .clear))
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain).disabled(probingModelID != nil)
                }
            }
        }
    }

    // MARK: - Rerank Tab

    private func rerankBody(in l: AppLanguage) -> some View {
        Form {
            Section(tr("精排方式", en: "Rerank Mode", fr: "Mode Rerank", es: "Modo Rerank", pt: "Modo de reclassificação", in: l)) {
                Picker(tr("当前方式", en: "Active Mode", fr: "Mode", es: "Modo", pt: "Modo ativo", in: l), selection: $s.settings.ragRerank.mode) {
                    Text(tr("L0 内置 RRF", en: "L0 Built-in RRF", fr: "L0 RRF intégré", es: "L0 RRF integrado", pt: "L0 RRF integrado", in: l)).tag(RerankMode.builtIn)
                    Text(tr("L1 在线 Rerank", en: "L1 Online Rerank", fr: "L1 Rerank en ligne", es: "L1 Rerank en línea", pt: "L1 Reclassificação online", in: l)).tag(RerankMode.online)
                    Text(tr("L2 本地 GGUF", en: "L2 Local GGUF", fr: "L2 GGUF local", es: "L2 GGUF local", pt: "L2 GGUF local", in: l)).tag(RerankMode.localGGUF)
                }.pickerStyle(.radioGroup)
            }

            if s.settings.ragRerank.mode == .online {
                Section(tr("在线 Rerank 服务配置", en: "Online Rerank Provider", fr: "Fournisseur Rerank en ligne", es: "Proveedor Rerank en línea", pt: "Provedor de reclassificação online", in: l)) {
                    Picker(tr("服务商", en: "Provider", fr: "Fournisseur", es: "Proveedor", pt: "Provedor", in: l), selection: $s.settings.ragRerank.onlineProvider) {
                        ForEach(OnlineRerankProvider.allCases) { p in
                            Text(p.displayName).tag(p)
                        }
                    }
                    .onChange(of: s.settings.ragRerank.onlineProvider) { _, newP in
                        s.settings.ragRerank.onlineModel = newP.defaultModel
                        s.settings.ragRerank.onlineEndpoint = ""
                        rerankKeyInput = ""
                        rerankKeySaved = !Vault.read(RAGCoordinator.rerankVaultKey(for: newP)).isEmpty
                    }
                    TextField(tr("精排模型 ID", en: "Rerank Model ID", fr: "ID du modèle", es: "ID del modelo", pt: "ID do modelo de reclassificação", in: l), text: $s.settings.ragRerank.onlineModel)
                    TextField(tr("自定义接口地址（留空使用官方默认）", en: "Endpoint URL (blank = default)", fr: "URL (vide = défaut)", es: "URL (vacío = defecto)", pt: "URL do endpoint (em branco para usar o padrão)", in: l), text: $s.settings.ragRerank.onlineEndpoint)

                    let shared = s.settings.ragRerank.onlineProvider == .openrouter || s.settings.ragRerank.onlineProvider == .nvidia
                    if shared {
                        let hasMain = !Vault.read(RAGCoordinator.rerankVaultKey(for: s.settings.ragRerank.onlineProvider)).isEmpty
                        Label(
                            hasMain
                                ? tr("已自动复用「设置 → 密钥」中保存的 \(s.settings.ragRerank.onlineProvider.displayName) 密钥。", en: "Reusing saved \(s.settings.ragRerank.onlineProvider.displayName) key from Settings → Keys.", fr: "Réutilise la clé enregistrée.", es: "Reutiliza la clave guardada.", pt: "Usando a chave de \(s.settings.ragRerank.onlineProvider.displayName) salva em Ajustes → Chaves.", in: l)
                                : tr("请先在「设置 → 密钥」中添加 \(s.settings.ragRerank.onlineProvider.displayName) 密钥。", en: "Add \(s.settings.ragRerank.onlineProvider.displayName) key in Settings → Keys first.", fr: "Ajoute la clé dans Réglages → Clés.", es: "Añade la clave en Ajustes → Claves.", pt: "Primeiro, adicione a chave de \(s.settings.ragRerank.onlineProvider.displayName) em Ajustes → Chaves.", in: l),
                            systemImage: hasMain ? "checkmark.circle" : "exclamationmark.triangle"
                        ).font(.caption).foregroundStyle(hasMain ? Color.jade : .orange)
                    } else {
                        HStack {
                            SecureField(
                                rerankKeySaved
                                    ? tr("已保存密钥（留空保持不变）", en: "Key saved (leave blank to keep)", fr: "Clé enregistrée", es: "Clave guardada", pt: "Chave salva (deixe em branco para mantê-la)", in: l)
                                    : tr("输入 \(s.settings.ragRerank.onlineProvider.displayName) API Key", en: "Enter \(s.settings.ragRerank.onlineProvider.displayName) API Key", fr: "Clé API", es: "Clave API", pt: "Digite a chave de API de \(s.settings.ragRerank.onlineProvider.displayName)", in: l),
                                text: $rerankKeyInput
                            )
                            Button(tr("保存密钥", en: "Save Key", fr: "Enregistrer", es: "Guardar", pt: "Salvar chave", in: l)) {
                                let keyName = RAGCoordinator.rerankVaultKey(for: s.settings.ragRerank.onlineProvider)
                                try? Vault.put(keyName, rerankKeyInput)
                                rerankKeySaved = !Vault.read(keyName).isEmpty
                                rerankKeyInput = ""
                            }.controlSize(.small).disabled(rerankKeyInput.clean.isEmpty)
                        }
                    }
                }
            } else if s.settings.ragRerank.mode == .localGGUF {
                Section(tr("本地 GGUF 精排模型", en: "Local GGUF Rerank Model", fr: "Modèle Rerank GGUF local", es: "Modelo Rerank GGUF local", pt: "Modelo local de reclassificação GGUF", in: l)) {
                    ForEach(RAGCatalog.localRerankerModels) { rr in
                        let installed = coordinator.runtimeInstalled && coordinator.installedLocalRerankers.contains(rr.id)
                        let isDownloadingThis = coordinator.downloadingModelID == rr.id
                        HStack {
                            Button {
                                if !installed && !coordinator.isBusy {
                                    coordinator.downloadLocalReranker(rr, settings: s.settings)
                                }
                            } label: {
                                HStack(spacing: 8) {
                                    if isDownloadingThis {
                                        ProgressView().controlSize(.small).frame(width: 16)
                                    } else {
                                        Image(systemName: installed ? "checkmark.circle.fill" : "arrow.down.circle")
                                            .foregroundStyle(Color.jade)
                                            .frame(width: 16)
                                    }
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(rr.displayName).font(.callout.weight(.medium))
                                        Text(ByteCountFormatter.string(fromByteCount: rr.expectedBytes, countStyle: .file))
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain).disabled(coordinator.isBusy && !isDownloadingThis)

                            if isDownloadingThis {
                                Text(tr("下载中…", en: "Downloading...", fr: "Téléchargement…", es: "Descargando…", pt: "Baixando…", in: l))
                                    .font(.caption).foregroundStyle(Color.jade)
                            } else if installed {
                                Text(tr("已下载", en: "Installed", fr: "Installé", es: "Instalado", pt: "Instalado", in: l))
                                    .font(.caption.weight(.semibold)).foregroundStyle(Color.jade)
                                Button(tr("删除", en: "Remove", fr: "Supprimer", es: "Eliminar", pt: "Remover", in: l)) {
                                    coordinator.removeLocalReranker(rr, settings: s.settings)
                                }.controlSize(.small).disabled(coordinator.isBusy)
                            } else {
                                Button(tr("下载", en: "Download", fr: "Télécharger", es: "Descargar", pt: "Baixar", in: l)) {
                                    coordinator.downloadLocalReranker(rr, settings: s.settings)
                                }.buttonStyle(.borderedProminent).tint(.jade).controlSize(.small).disabled(coordinator.isBusy)
                            }
                        }
                    }
                }
            }

            if s.settings.ragRerank.mode != .builtIn {
                Section(tr("实时性保护", en: "Latency Guard", fr: "Protection latence", es: "Protección de latencia", pt: "Limite de latência", in: l)) {
                    HStack {
                        Text(tr("超时自动回退 L0：\(String(format: "%.1f", s.settings.ragRerank.timeoutSeconds)) 秒", en: "Fallback to L0 after: \(String(format: "%.1f", s.settings.ragRerank.timeoutSeconds))s", fr: "Repli L0 après : \(String(format: "%.1f", s.settings.ragRerank.timeoutSeconds)) s", es: "Respaldo L0 tras: \(String(format: "%.1f", s.settings.ragRerank.timeoutSeconds)) s", pt: "Usar L0 após \(String(format: "%.1f", s.settings.ragRerank.timeoutSeconds)) s", in: l))
                            .font(.callout)
                        Slider(value: $s.settings.ragRerank.timeoutSeconds, in: 0.5...3.0, step: 0.1)
                    }
                }
            }
        }.formStyle(.grouped)
    }

    private func probeAndSelect(spec: EmbeddingModelSpec) {
        probingModelID = spec.modelId
        probeBanner = tr("正在探测 \(spec.modelId) 的真实输出维度与连通性…", en: "Probing \(spec.modelId) dimensions and connectivity...", fr: "Vérification de \(spec.modelId)…", es: "Probando \(spec.modelId)…", pt: "Verificando dimensões e conexão de \(spec.modelId)…", in: s.lang)
        Task {
            defer { probingModelID = nil }
            do {
                let dims = try await coordinator.probeModelDimensions(spec: spec, settings: s.settings)
                var verified = spec
                verified.dimensions = dims
                if verified.backend != .localGGUF { s.settings.ragCustomLocalEmbeddingPath = "" }
                s.settings.ragEmbeddingModel = verified
                probeBanner = tr("已选定 \(verified.modelId)（实测 \(dims) 维）", en: "Selected \(verified.modelId) (verified \(dims)d)", fr: "Sélectionné : \(verified.modelId) (\(dims)d)", es: "Seleccionado: \(verified.modelId) (\(dims)d)", pt: "Modelo selecionado · \(verified.modelId) (\(dims) dimensões verificadas)", in: s.lang)
            } catch {
                probeBanner = tr("探测失败：", en: "Probe failed: ", fr: "Échec du test : ", es: "Error de prueba: ", pt: "Falha na verificação: ", in: s.lang) + error.localizedDescription
            }
        }
    }

    private func pickGGUFFile() -> String? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        if s.settings.stealth {
            panel.title = ""
            panel.sharingType = .none
            panel.isExcludedFromWindowsMenu = true
            panel.collectionBehavior.insert([.transient, .ignoresCycle])
        }
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return url.path
    }
}

// MARK: - Compact Pre-Meeting Bar on Home Page

struct MeetingRAGSetupBar: View {
    @ObservedObject var s: Session
    @ObservedObject var coordinator: RAGCoordinator

    init(s: Session) {
        self.s = s
        self.coordinator = s.rag
    }

    var body: some View {
        let l = s.lang
        HStack(spacing: 12) {
            Image(systemName: "books.vertical").foregroundStyle(Color.jade)
            Toggle(tr("开会默认启用 RAG", en: "Enable RAG by Default", fr: "Activer RAG par défaut", es: "Activar RAG por defecto", pt: "Ativar RAG por padrão", in: l), isOn: $s.settings.ragDefaultOnInMeeting)
                .toggleStyle(.switch)
            Picker(tr("项目", en: "Project", fr: "Projet", es: "Proyecto", pt: "Projeto", in: l), selection: $s.settings.ragSelectedProjectID) {
                Text(tr("不选项目", en: "No Project", fr: "Aucun projet", es: "Sin proyecto", pt: "Nenhum projeto", in: l)).tag(UUID?.none)
                ForEach(coordinator.projects) { p in
                    let st = coordinator.statuses[p.id]
                    let suffix = (st?.chunkCount ?? 0) > 0 ? " (\(st?.chunkCount ?? 0))" : " · " + tr("未建库", en: "unindexed", fr: "non indexé", es: "sin índice", pt: "sem índice", in: l)
                    Text(p.name + suffix).tag(UUID?.some(p.id))
                }
            }
            .frame(maxWidth: 230)
            Toggle(tr("历史会议", en: "Past Meetings", fr: "Réunions passées", es: "Reuniones pasadas", pt: "Reuniões anteriores", in: l), isOn: $s.settings.ragIncludePastMeetings)
            Spacer()
            Button(tr("管理文档", en: "Manage", fr: "Gérer", es: "Gestionar", pt: "Gerenciar", in: l)) { s.page = .documents }
                .buttonStyle(.link).font(.caption)
        }
        .font(.callout)
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(Color.jade.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
        .onAppear { coordinator.refresh(settings: s.settings) }
    }
}

// MARK: - Stealth-Protected Floating Panel Quick Switcher

struct RAGQuickMenu: View {
    @ObservedObject var s: Session
    @ObservedObject var coordinator: RAGCoordinator

    init(s: Session) {
        self.s = s
        self.coordinator = s.rag
    }

    var body: some View {
        let l = s.lang
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(tr("知识库 RAG 目标", en: "RAG Knowledge Target", fr: "Cible RAG", es: "Objetivo RAG", pt: "Fonte da busca RAG", in: l))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button { s.windows?.closePanelMenu() } label: {
                    Image(systemName: "xmark").font(.caption)
                }.buttonStyle(.plain).keyboardShortcut(.escape, modifiers: [])
            }
            Divider()
            Toggle(tr("同时参考历史会议", en: "Include Past Meetings", fr: "Inclure réunions passées", es: "Incluir reuniones pasadas", pt: "Incluir reuniões anteriores", in: l), isOn: $s.settings.ragIncludePastMeetings)
                .font(.caption)
            Divider()
            let listHeight = min(220, CGFloat(max(1, coordinator.projects.count + 1)) * 34)
            ScrollView {
                VStack(alignment: .leading, spacing: 3) {
                    projectRow(title: tr("不使用项目（仅历史会议）", en: "No Project (Meetings only)", fr: "Aucun projet", es: "Sin proyecto", pt: "Nenhum projeto (só reuniões)", in: l), subtitle: "", id: nil)
                    ForEach(coordinator.projects) { p in
                        let st = coordinator.statuses[p.id]
                        let sub = (st?.chunkCount ?? 0) > 0
                            ? "\(st?.readyFileCount ?? 0) files · \(st?.chunkCount ?? 0) chunks"
                            : tr("当前模型未建库", en: "Not indexed for active model", fr: "Non indexé", es: "Sin índice", pt: "Sem índice para o modelo ativo", in: l)
                        projectRow(title: p.name, subtitle: sub, id: p.id)
                    }
                }
            }.frame(height: listHeight)
        }
        .padding(12)
        .frame(width: 268)
        .background(.white, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(.black.opacity(0.15)))
        .foregroundStyle(.black).tint(.black).environment(\.colorScheme, .light)
    }

    private func projectRow(title: String, subtitle: String, id: UUID?) -> some View {
        let active = s.settings.ragSelectedProjectID == id
        return Button {
            s.settings.ragSelectedProjectID = id
            s.windows?.closePanelMenu()
        } label: {
            HStack(spacing: 7) {
                Image(systemName: active ? "checkmark" : "folder")
                    .font(.caption)
                    .foregroundStyle(active ? Color.jade : .secondary)
                    .frame(width: 14)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.caption.weight(.semibold)).lineLimit(1)
                    if !subtitle.isEmpty {
                        Text(subtitle).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(active ? Color.jade.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

// MARK: - Compact Collapsible Citations Pill Below Answers

struct RAGCitationsBadge: View {
    let citations: [String]
    var lang: AppLanguage = L10n.current
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                expanded.toggle()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "paperclip")
                    Text(tr("参考了 \(citations.count) 处知识库资料", en: "Cited \(citations.count) knowledge excerpts", fr: "\(citations.count) sources RAG citées", es: "\(citations.count) fuentes RAG citadas", pt: "\(citations.count) trechos da base de conhecimento citados", in: lang))
                    Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.caption2)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }.buttonStyle(.plain)

            if expanded {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(citations.enumerated()), id: \.offset) { idx, label in
                        Text("\(idx + 1). \(label)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
                .padding(.leading, 12)
            }
        }
    }
}
