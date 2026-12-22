# Privacidade do chat durante uma reunião

Avaliação local de 20 de dezembro de 2026. Base pública `v2.6.0`, build 18, commit `3d4368155091f5b31d8e08e22cc1c03201752c79`. A versão 2.6.1, build 19, incluiu as correções de gravação, undo e cancelamento. A versão 2.7.0, build 20 (base local `d76018b`), adiciona seletor de modelos, múltiplas imagens, anexos explícitos de contexto, presets e barra compacta.

## O que foi comparado

A simulação utilizou uma linha de transcrição inventada, uma pergunta diferente e uma resposta local. O teste desenhou a janela com AppKit e SwiftUI. A simulação dispensou o microfone, a captura do desktop e uma chamada com participantes.

| Controle | Evidência anterior | Resultado observado após a mudança |
| --- | --- | --- |
| P1 · Sessão ativa | A troca de painel mantinha a gravação e removia os controles da reunião da vista | “Gravando” continua visível após a resposta. O clique em “Encerrar reunião” desativa a sessão e preserva a resposta |
| P2 · Nova conversa | Depois de digitar e apagar tudo, Desfazer restaurava o marcador sintético | O editor descarta o histórico de edição ao mudar a conversa, inclusive com o campo vazio |
| P3 · Cancelamento | O servidor de teste recebia o pedido e ficava ativo sem confirmar um identificador | O cliente encerra o processo sem identificador, remove o JPEG e consegue consultar modelos novamente. Com identificador, solicita interrupção |
| P4 · Contexto | O aviso de envio desaparecia após a primeira pergunta | O aviso fica junto ao editor. O teste verifica o limite de dez trocas, o orçamento em bytes e o início sem histórico |

Uma confirmação tardia já podia gerar uma interrupção na versão anterior. A falha reproduzida foi a ausência total de resposta ao início. Não há evidência de invasão de conta nem de transmissão indevida a terceiros.

## Extensões de contexto da v2.7.0

| Controle | Evidência observada | Resultado |
| --- | --- | --- |
| C1 · Contexto desligado por padrão | `Chat.send` só inclui RAG ou transcrição quando o carregador recebe os sinalizadores escolhidos; sem seleção, o prompt é só a pergunta | O teste de histórico verifica pergunta literal; o teste sintético confirma que `MEETING-ONLY` não aparece no prompt do chat |
| C2 · Anexos explícitos e limpeza após envio | Botões Região, Janela, RAG e Transcrição mostram selos; `testMultiImageRouteAndExplicitContext` verifica os sinalizadores, o vínculo da transcrição ao UUID da reunião, o JSON de referência, os selos e a limpeza após sucesso | Os anexos só valem para a mensagem atual; trocar de reunião invalida a transcrição; falha/cancelamento mantêm rascunho, imagens e seleções; nada é anexado automaticamente |
| C3 · Captura manual e isolada | `testWindowCaptureProducesJPEG` captura uma janela sintética própria via `ScreenShot.captureWindow`; a lista de janelas do chat é independente do Screen Watch; a seleção de região reserva o anexo antes do seletor, e `testPendingCaptureCancelledByClear` cobre cancelamento, limpeza e `RegionSelectionGate.cancel()` exatamente uma vez no encerramento externo | Captura só ocorre após ação explícita; o teste de janela real passou com permissão de gravação de tela; encerrar a reunião ou cancelar o seletor remove a reserva e resultado tardio não entra em outra conversa |
| C4 · Múltiplas imagens e ordem | Até 4 imagens por mensagem; `testMultiImageRouteAndExplicitContext` cola 2 imagens de orientações diferentes e verifica a ordem das prévias e dos JPEGs; `testLocalCompatibleProviderEndToEnd` envia 2 imagens via HTTP local; testes de contrato Pi/Codex verificam 2 imagens | Slots preservam a ordem independentemente do tempo de preparação; no Codex cada temporário usa `0600` no sandbox e é removido em `defer`; o teste verifica sandbox vazio |
| C5 · Barra compacta | `testCompactBarExpandsWhileStreaming` recolhe para 66 pt, expande durante o streaming e volta a 66 pt; o teste sintético verifica que Gravando, RAG, Transcrição e o botão de parar continuam visíveis na barra compacta | O layout não oculta estado de gravação nem contexto ativo; erro mantém o painel expandido; o painel continua podendo aparecer em capturas |
| C6 · Recorte de transcrição | `testTranscriptExcerptLimitsAndOrdering` verifica ordem cronológica, últimas 24 linhas, limite de 8.000 caracteres e truncamento seguro | Só as linhas recentes selecionadas entram no contexto explícito |
| C7 · RAG local no chat | `RAGCoordinator.retrieveForChat` recusa embeddings online e Ollama arbitrário antes de recuperar e força rerank embutido; a interface desabilita o menu RAG fora de Local GGUF; validação também ocorre no envio e na raiz do painel | O chat não envia trechos a um reranker online nem usa embedding online; o teste de contexto usa carregador injetado e o motor RAG tem 12 testes próprios |
| C8 · Codex sem ferramentas | `testCodexThatKeepsOrUsesToolsGivesNoAnswer` simula um Codex que ignora o isolamento e outro que tenta usar uma ferramenta; o teste real opcional pede ao Codex um arquivo fora do app | Nenhuma pergunta sai antes da confirmação do isolamento; qualquer ação encerra o processo e descarta a resposta; o Codex real não leu o arquivo |

## Reprodução

Use um Mac com sessão gráfica e Xcode compatível. Crie um diretório vazio exclusivo e defina a variável de ambiente `MEETING_ME_PREVIEW` com seu caminho absoluto. O código de depuração usa a subpasta `sandbox` para as preferências e reuniões. Não use uma pasta com dados pessoais.

```sh
MEETING_ME_CHAT_PREVIEW="$MEETING_ME_PREVIEW/chat.png" scripts/test.py ChatTests
scripts/test.py LiveScreenAndCLITests
MEETING_ME_CHAT_LIVE=1 swift test --filter ChatTests/testLiveChatWhenEnabled
MEETING_ME_LIVE_CLI_PROBES=1 scripts/test.py LiveScreenAndCLITests
scripts/test.py
./init.sh --tla
```

O primeiro comando foca o chat, a colagem, o contexto explícito, a barra compacta e a captura de janela (quando há permissão de gravação de tela). O teste de reunião usa o Vision para ler o painel, localiza o preset e o botão pelo texto, envia eventos de pressionar e soltar ao próprio painel e verifica a mudança de estado. Inspecione `chat.png.active.png`, `chat.png.idle.png` e `chat.png.compact.png`. A versão do reconhecimento de texto pode afetar o teste. Descarte o diretório temporário após a inspeção.

Para incluir o provedor real, com acesso autorizado ao Codex e ao modelo, mantenha a variável de isolamento e execute `MEETING_ME_CHAT_LIVE=1 swift test --filter ChatTests/testLiveChatWhenEnabled`. O caso externo envia ao Codex uma imagem vermelha sintética e pede a cor em inglês e depois em português. A suíte executou 112 testes em `MeetingMeTests` (11 opcionais ignorados) e 12 em `MeetingMeRAGTests`, sem falhas; os testes opcionais dependem de pacotes de voz, tradução, modelos, dados de áudio ou integrações adicionais. O teste de janela real, o teste HTTP local com duas imagens e o teste de captura pendente passaram na mesma execução.

## Limites e próximos critérios

O Companion de depuração em loopback recusou o estado sem sessão e o token inválido com HTTP 401. Autenticação e leitura com sessão de teste retornaram HTTP 200. Isso cobre as rotas exercitadas. A simulação não mede captura física, retenção do provedor, gravação por outro aplicativo ou exposição em uma videoconferência externa. Não presume invisibilidade. A seleção interativa do seletor de região e a recuperação de um projeto RAG real com o modelo de embedding configurado não foram automatizadas; o caminho de contexto foi testado com um carregador injetado e o motor RAG tem 12 testes próprios. O teste HTTP local cobre o envio de duas imagens a um provedor compatível com OpenAI; o teste real de Codex cobre o provedor padrão. Valide com conteúdo descartável e participantes informados antes de usar o aplicativo em uma reunião real.

A [diretriz 2.5.14 da Apple](https://developer.apple.com/app-store/review/guidelines/#software-requirements) serve como referência de consentimento e indicação de gravação. As permissões de [microfone](https://support.apple.com/en-gw/guide/mac-help/mchla1b1e1fe/mac) e [tela e áudio](https://support.apple.com/en-euro/guide/mac-help/mchld6aa7d23/27/mac/27) são controles separados. A validação de `turn/interrupt` usou o esquema gerado pelo Codex CLI 0.179.0 com `codex app-server generate-json-schema`, em especial `v2/TurnInterruptParams.json`. Repita essa conferência ao atualizar o cliente.
