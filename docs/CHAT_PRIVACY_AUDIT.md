# Privacidade do chat durante uma reunião

Avaliação local de 20 de dezembro de 2026. Base pública `v2.6.0`, build 18, commit `3d4368155091f5b31d8e08e22cc1c03201752c79`. A versão 2.6.1, build 19, inclui as correções.

## O que foi comparado

A simulação utilizou uma linha de transcrição inventada, uma pergunta diferente e uma resposta local. O teste desenhou a janela com AppKit e SwiftUI. A simulação dispensou o microfone, a captura do desktop e uma chamada com participantes.

| Controle | Evidência anterior | Resultado observado após a mudança |
| --- | --- | --- |
| P1 · Sessão ativa | A troca de painel mantinha a gravação e removia os controles da reunião da vista | “Gravando” continua visível após a resposta. O clique em “Encerrar reunião” desativa a sessão e preserva a resposta |
| P2 · Nova conversa | Depois de digitar e apagar tudo, Desfazer restaurava o marcador sintético | O editor descarta o histórico de edição ao mudar a conversa, inclusive com o campo vazio |
| P3 · Cancelamento | O servidor de teste recebia o pedido e ficava ativo sem confirmar um identificador | O cliente encerra o processo sem identificador, remove o JPEG e consegue consultar modelos novamente. Com identificador, solicita interrupção |
| P4 · Contexto | O aviso de envio desaparecia após a primeira pergunta | O aviso fica junto ao editor. O teste verifica o limite de dez trocas, o orçamento em bytes e o início sem histórico |

Uma confirmação tardia já podia gerar uma interrupção na versão anterior. A falha reproduzida foi a ausência total de resposta ao início. Não há evidência de invasão de conta nem de transmissão indevida a terceiros.

## Reprodução

Use um Mac com sessão gráfica e Xcode compatível. Crie um diretório vazio exclusivo e defina a variável de ambiente `MEETING_ME_PREVIEW` com seu caminho absoluto. O código de depuração usa a subpasta `sandbox` para as preferências e reuniões. Não use uma pasta com dados pessoais.

```sh
MEETING_ME_CHAT_PREVIEW="$MEETING_ME_PREVIEW/chat.png" swift test --filter ChatTests
swift test --filter 'LiveScreenAndCLITests.test.*Codex'
```

O primeiro comando ignora a integração real por padrão. O teste de reunião usa o Vision para ler o painel, localiza o botão pelo texto, envia os eventos de pressionar e soltar ao próprio painel e verifica a mudança de estado. Inspecione os arquivos `chat.png.active.png` e `chat.png.idle.png`. A versão do reconhecimento de texto pode afetar o teste. Descarte o diretório temporário após a inspeção.

Para incluir o provedor real, com acesso autorizado ao Codex e ao modelo, mantenha a variável de isolamento e execute `MEETING_ME_CHAT_LIVE=1 swift test`. O caso externo envia ao Codex uma imagem vermelha sintética e pede a cor em inglês e depois em português. O ensaio de reunião usa uma função local. A suíte em Xcode 27.3 passou com 109 testes, nove opcionais ignorados e nenhuma falha. Os opcionais dependem de pacotes de voz, tradução, modelos, dados de áudio ou integrações adicionais.

## Limites e próximos critérios

O Companion de depuração em loopback recusou o estado sem sessão e o token inválido com HTTP 401. Autenticação e leitura com sessão de teste retornaram HTTP 200. Isso cobre as rotas exercitadas. A simulação não mede captura física, retenção do provedor, gravação por outro aplicativo ou exposição em uma videoconferência externa. Não presume invisibilidade. Valide com conteúdo descartável e participantes informados antes de usar o aplicativo em uma reunião real.

A [diretriz 2.5.14 da Apple](https://developer.apple.com/app-store/review/guidelines/#software-requirements) serve como referência de consentimento e indicação de gravação. As permissões de [microfone](https://support.apple.com/en-gw/guide/mac-help/mchla1b1e1fe/mac) e [tela e áudio](https://support.apple.com/en-euro/guide/mac-help/mchld6aa7d23/27/mac/27) são controles separados. A validação de `turn/interrupt` usou o esquema gerado pelo Codex CLI 0.179.0 com `codex app-server generate-json-schema`, em especial `v2/TurnInterruptParams.json`. Repita essa conferência ao atualizar o cliente.
