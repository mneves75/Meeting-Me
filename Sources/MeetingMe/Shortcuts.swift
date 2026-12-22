import AppKit
import Carbon.HIToolbox
import SwiftUI

struct KeyBinding: Codable, Equatable {
    let key: Int
    let modifiers: Int
    let name: String
    static let disabled = Self(key: -1, modifiers: 0, name: "")
    var enabled: Bool { (0...127).contains(key) }
    var label: String { label(in: L10n.current) }
    func label(in lang: AppLanguage) -> String {
        guard enabled else { return tr("未设置", en: "Not set", fr: "Non défini", es: "Sin asignar", pt: "Não definido", in: lang) }
        let keyName = key == kVK_Space ? tr("空格", en: "Space", fr: "Espace", es: "Espacio", pt: "Espaço", in: lang) : name
        return [(controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘")]
            .filter { modifiers & $0.0 != 0 }.map { $0.1 }.joined() + keyName
    }
    func matches(_ other: Self) -> Bool { key == other.key && modifiers == other.modifiers }
    static func recorded(_ event: NSEvent) -> Self? {
        let key = Int(event.keyCode)
        let flags = event.modifierFlags
        let mods =
            (flags.contains(.control) ? controlKey : 0) | (flags.contains(.option) ? optionKey : 0)
            | (flags.contains(.shift) ? shiftKey : 0) | (flags.contains(.command) ? cmdKey : 0)
        let functions = [
            kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10, kVK_F11, kVK_F12,
            kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20,
        ]
        if let i = functions.firstIndex(of: key) { return Self(key: key, modifiers: mods, name: "F\(i+1)") }
        guard mods != 0 else { return nil }
        let names = [
            kVK_Escape: "Esc", kVK_Space: "空格", kVK_Return: "↩", kVK_Tab: "Tab", kVK_Delete: "⌫",
            kVK_ForwardDelete: "⌦", kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
            kVK_Home: "Home", kVK_End: "End", kVK_PageUp: "Page Up", kVK_PageDown: "Page Down",
            kVK_ANSI_KeypadEnter: "⌤",
        ]
        let typed = event.characters(byApplyingModifiers: [])?.uppercased().clean ?? ""
        let name = names[key] ?? (typed.isEmpty && key == kVK_ANSI_Grave ? "`" : typed)
        guard !name.isEmpty else { return nil }
        return Self(key: key, modifiers: mods, name: name)
    }
    var isHeld: Bool {
        guard enabled, CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(key)) else { return false }
        let flags = CGEventSource.flagsState(.combinedSessionState)
        return [
            (controlKey, CGEventFlags.maskControl), (optionKey, .maskAlternate), (shiftKey, .maskShift),
            (cmdKey, .maskCommand),
        ]
        .allSatisfy { modifiers & $0.0 == 0 || flags.contains($0.1) }
    }
}

enum Shortcut {
    static let actions = Action.meeting + Action.pictures
    static let ids = Array(1...7) + actions.indices.map { 10 + $0 }
    static func title(_ id: Int, in lang: AppLanguage = L10n.current) -> String {
        switch id {
        case 1:
            return tr(
                "共享前隐藏或共享后恢复", en: "Hide for Sharing or Restore", fr: "Masquer pour le partage ou réafficher",
                es: "Ocultar para compartir o restaurar", pt: "Ocultar para compartilhar ou restaurar", in: lang)
        case 2: return tr("切换鼠标直通", en: "Toggle Click-Through", fr: "Basculer le clic traversant", es: "Alternar paso de clic", pt: "Alternar clique atravessante", in: lang)
        case 3: return tr("框选并立即发送", en: "Capture Region & Send", fr: "Capturer une zone et envoyer", es: "Capturar área y enviar", pt: "Capturar área e enviar", in: lang)
        case 4: return tr("限时隐藏", en: "Hide Briefly", fr: "Masquer brièvement", es: "Ocultar brevemente", pt: "Ocultar brevemente", in: lang)
        case 5: return tr("按住反转鼠标直通", en: "Hold to Invert Click-Through", fr: "Maintenir pour inverser le clic", es: "Mantener para invertir paso de clic", pt: "Segurar para inverter clique atravessante", in: lang)
        case 6: return tr("切换零焦点模式", en: "Toggle Zero-Focus", fr: "Basculer Zero-Focus", es: "Alternar Zero-Focus", pt: "Alternar Zero-Focus", in: lang)
        case 7: return tr("切换屏幕观察助手", en: "Toggle Screen Watch", fr: "Basculer la veille d'écran", es: "Alternar vigilancia de pantalla", pt: "Alternar observação de tela", in: lang)
        default: return actions[id - 10].title(in: lang)
        }
    }
    static func sharingAdvice(_ settings: Settings, in lang: AppLanguage) -> String {
        let shortcut = binding(1, settings)
        guard shortcut.enabled else {
            return tr(
                "共享前请先设置隐藏快捷键。", en: "Assign a hide shortcut before sharing.",
                fr: "Définissez un raccourci pour masquer les fenêtres avant le partage.",
                es: "Configura un atajo para ocultar las ventanas antes de compartir.",
                pt: "Configure um atalho para ocultar as janelas antes de compartilhar.", in: lang)
        }
        let key = shortcut.label(in: lang)
        return tr(
            "隐身模式下窗口仍可能被捕获。共享前按 \(key) 并确认窗口已隐藏。停止共享后再按同一快捷键恢复。"
                + "建议只共享标签页或窗口，并使用局域网 Companion。",
            en: "Even in Stealth, visible windows can be captured. "
                + "Before sharing, press \(key) and check they disappear. Press again after sharing. "
                + "Share only a tab or window and follow along with LAN Companion.",
            fr: "Même en mode discret, les fenêtres visibles peuvent être capturées. "
                + "Avant de partager, appuyez sur \(key) et vérifiez qu’elles disparaissent. "
                + "Réutilisez ce raccourci après le partage. "
                + "Partagez un onglet ou une fenêtre et suivez la réunion avec Companion en réseau local.",
            es: "Las ventanas visibles pueden capturarse incluso en modo oculto. "
                + "Pulsa \(key) y comprueba que desaparezcan antes de compartir. Usa el mismo atajo al terminar. "
                + "Comparte una pestaña o ventana y sigue la reunión con Companion en la red local.",
            pt: "Janelas visíveis podem aparecer até no modo discreto. "
                + "Pressione \(key) e confirme que sumiram antes de compartilhar. "
                + "Use o mesmo atalho após encerrar o compartilhamento. "
                + "Compartilhe só uma aba ou janela e acompanhe pelo Companion na rede local.",
            in: lang)
    }
    static func binding(_ id: Int, _ s: Settings) -> KeyBinding {
        if let custom = s.bindings[String(id)] { return custom }
        // Retain the previous numeric assignments until the user replaces them.
        let standard = controlKey | optionKey
        func legacy(_ style: Int) -> Int {
            style == 1 ? cmdKey | shiftKey : style == 2 ? controlKey | cmdKey : standard
        }
        switch id {
        case 1: return .init(key: kVK_ANSI_M, modifiers: standard, name: "M")
        case 2: return .init(key: kVK_ANSI_P, modifiers: standard, name: "P")
        case 3: return .init(key: kVK_ANSI_R, modifiers: standard, name: "R")
        case 4:
            let keys = [kVK_ANSI_H, kVK_ANSI_T, kVK_ANSI_S, kVK_ANSI_B, kVK_ANSI_G, kVK_Space]
            guard keys.indices.contains(s.hideKey) else { return .disabled }
            return .init(
                key: keys[s.hideKey], modifiers: legacy(s.hideModifiers),
                name: ["H", "T", "S", "B", "G", "空格"][s.hideKey])
        case 5: return .init(key: kVK_Escape, modifiers: shiftKey, name: "Esc")
        case 6: return .init(key: kVK_ANSI_F, modifiers: standard, name: "F")
        case 7: return .init(key: kVK_ANSI_W, modifiers: standard, name: "W")
        default:
            let keys = [
                kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8,
                kVK_ANSI_9, kVK_ANSI_0,
            ]
            guard actions.indices.contains(id - 10) else { return .disabled }
            if let explicit = s.hotkeys[actions[id - 10].rawValue] {
                guard keys.indices.contains(explicit) else { return .disabled }
                return .init(key: keys[explicit], modifiers: legacy(s.shortcutStyle), name: String((explicit + 1) % 10))
            }
            let i = id - 10
            if keys.indices.contains(i) {
                return .init(key: keys[i], modifiers: legacy(s.shortcutStyle), name: String((i + 1) % 10))
            }
            if actions[i] == .explainSlide {
                return .init(key: kVK_ANSI_E, modifiers: legacy(s.shortcutStyle), name: "E")
            }
            return .disabled
        }
    }
    static func label(_ a: Action, _ s: Settings, in lang: AppLanguage = L10n.current) -> String {
        guard let i = actions.firstIndex(of: a) else { return "" }
        return binding(10 + i, s).label(in: lang)
    }
    static func duplicate(_ candidate: KeyBinding, for id: Int, in settings: Settings) -> Int? {
        guard candidate.enabled else { return nil }
        return ids.first { $0 != id && candidate.matches(binding($0, settings)) }
    }
}

@MainActor final class HotKeys: ObservableObject {
    @Published private(set) var issues = [Int: String]()
    @Published private(set) var editing: Int?
    @Published private(set) var feedback = ""
    private var monitor: Any?
    private var handler: EventHandlerRef?
    private var refs = [Int: (ref: EventHotKeyRef, token: UInt32, key: KeyBinding)]()
    private var serial: UInt32 = 0
    private static let signature: OSType = 0x4d454554
    init() {
        var events = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, _ in
                var key = EventHotKeyID()
                guard let event,
                    GetEventParameter(
                        event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                        MemoryLayout<EventHotKeyID>.size, nil, &key) == noErr, key.signature == 0x4d454554
                else { return OSStatus(eventNotHandledErr) }
                let token = key.id, down = GetEventKind(event) == kEventHotKeyPressed
                MainActor.assumeIsolated {
                    guard let w = NSApp.delegate as? Windows,
                        let id = w.keys.refs.first(where: { $0.value.token == token })?.key
                    else { return }
                    w.shortcut(id, down: down)
                }
                return noErr
            }, 2, &events, nil, &handler)
    }
    #if DEBUG
        func simulate(_ id: Int, down: Bool) {
            guard let token = refs[id]?.token else { return }
            var key = EventHotKeyID(signature: Self.signature, id: token)
            var event: EventRef?
            guard
                CreateEvent(
                    nil, OSType(kEventClassKeyboard), UInt32(down ? kEventHotKeyPressed : kEventHotKeyReleased),
                    GetCurrentEventTime(), 0, &event) == noErr, let event
            else { return }
            defer { ReleaseEvent(event) }
            guard
                SetEventParameter(
                    event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                    MemoryLayout<EventHotKeyID>.size, &key) == noErr
            else { return }
            SendEventToEventTarget(event, GetApplicationEventTarget())
        }
    #endif
    private func systemKeys() -> [KeyBinding] {
        var raw: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&raw) == noErr, let entries = raw?.takeRetainedValue() as? [[String: Any]] else {
            return []
        }
        return entries.compactMap { item in
            guard item["kHISymbolicHotKeyEnabled"] as? Bool == true,
                let code = item["kHISymbolicHotKeyCode"] as? Int,
                let mods = item["kHISymbolicHotKeyModifiers"] as? Int
            else { return nil }
            return KeyBinding(key: code, modifiers: mods, name: "")
        }
    }
    private func remove(_ id: Int) {
        if let entry = refs.removeValue(forKey: id) { UnregisterEventHotKey(entry.ref) }
    }
    // Probe idle meeting bindings by registering and immediately releasing them.
    // Never fall back to shared delivery, which could trigger two apps at once.
    func reset(_ session: Session, checkAll: Bool = false) {
        guard editing == nil else { return }
        let reserved = systemKeys()
        var errors = [Int: String]()
        // The same local key must remain available even if recording ends while hidden.
        let keepRestoreKey = session.windows?.sharingLocked == true && refs[1] != nil
        for id in Array(refs.keys)
        where (!session.recording && id != 1) || refs[id]?.key != Shortcut.binding(id, session.settings) {
            if id == 1 && keepRestoreKey { continue }
            remove(id)
        }
        let l = session.lang
        for id in Shortcut.ids {
            if id == 1 && keepRestoreKey { continue }
            let active = id == 1 || session.recording
            let key = Shortcut.binding(id, session.settings)
            guard key.enabled, active || checkAll else { continue }
            if let other = Shortcut.duplicate(key, for: id, in: session.settings) {
                errors[id] = tr(
                    "与「\(Shortcut.title(other, in: l))」重复",
                    en: "Duplicates \"\(Shortcut.title(other, in: l))\"",
                    fr: "Doublon avec « \(Shortcut.title(other, in: l)) »",
                    es: "Duplicado con «\(Shortcut.title(other, in: l))»",
                    pt: "Duplicado em “\(Shortcut.title(other, in: l))”",
                    in: l)
            } else if reserved.contains(where: { key.matches($0) }) {
                errors[id] = tr("系统快捷键已占用", en: "Reserved by macOS", fr: "Réservé par macOS", es: "Reservado por macOS", pt: "Reservado pelo macOS", in: l)
            } else if handler == nil || !(0...Int(UInt32.max)).contains(key.modifiers) {
                errors[id] = tr("无法注册", en: "Cannot register", fr: "Impossible d'enregistrer", es: "No se puede registrar", pt: "Não foi possível registrar", in: l)
            }
            if errors[id] != nil { remove(id); continue }
            if refs[id] != nil { continue }
            serial &+= 1
            var ref: EventHotKeyRef?
            let result = RegisterEventHotKey(
                UInt32(key.key), UInt32(key.modifiers), EventHotKeyID(signature: Self.signature, id: serial),
                GetApplicationEventTarget(), UInt32(kEventHotKeyExclusive), &ref)
            if result == noErr, let ref {
                if active { refs[id] = (ref, serial, key) } else { UnregisterEventHotKey(ref) }
            } else {
                errors[id] = result == eventHotKeyExistsErr
                    ? tr("已被其他快捷键占用", en: "Already in use", fr: "Déjà utilisé", es: "Ya en uso", pt: "Já está em uso", in: l)
                    : tr("注册失败（\(result)）", en: "Failed (\(result))", fr: "Échec (\(result))", es: "Error (\(result))", pt: "Falha (\(result))", in: l)
            }
        }
        if session.recording {
            for (id, error) in errors {
                session.warn(Shortcut.title(id, in: l) + " · " + error)
            }
        }
        issues = errors
    }
    func cancel(_ session: Session) {
        guard editing != nil else { return }
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        editing = nil; feedback = ""
        reset(session, checkAll: true)
    }
    func record(_ id: Int, _ session: Session) {
        let same = editing == id
        cancel(session)
        guard !same else { return }
        session.windows?.endHold()
        for key in Array(refs.keys) { remove(key) }
        editing = id
        // Only inspect key presses in our own settings window during assignment.
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self, weak session] event in
            guard let self, let session, self.editing == id else { return event }
            guard let window = NSApp.mainWindow, window.isKeyWindow, event.window == nil || event.window === window
            else { self.cancel(session); return event }
            if event.isARepeat { return nil }
            if event.keyCode == kVK_Escape
                && event.modifierFlags.intersection([.shift, .command, .option, .control]).isEmpty
            {
                self.cancel(session); return nil
            }
            let l = session.lang
            guard let key = KeyBinding.recorded(event) else {
                self.feedback = tr("请加修饰键，或使用功能键", en: "Add a modifier key or use an F-key", fr: "Ajoute une touche de modification ou une touche F", es: "Añade una tecla modificadora o usa una tecla F", pt: "Adicione uma tecla modificadora ou use uma tecla de função", in: l)
                return nil
            }
            if let other = Shortcut.duplicate(key, for: id, in: session.settings) {
                self.feedback = tr(
                    "已用于「\(Shortcut.title(other, in: l))」",
                    en: "Used by \"\(Shortcut.title(other, in: l))\"",
                    fr: "Utilisé par « \(Shortcut.title(other, in: l)) »",
                    es: "En uso por «\(Shortcut.title(other, in: l))»",
                    pt: "Em uso por “\(Shortcut.title(other, in: l))”",
                    in: l)
                return nil
            }
            session.settings.bindings[String(id)] = key
            self.cancel(session)
            return nil
        }
    }
}
struct ShortcutEditor: View {
    @ObservedObject var s: Session
    @ObservedObject var keys: HotKeys
    var body: some View {
        let l = s.lang
        Form {
            Section {
                Stepper(
                    tr("限时隐藏 \(s.settings.hideSeconds) 秒", en: "Hide briefly for \(s.settings.hideSeconds)s", fr: "Masquer pendant \(s.settings.hideSeconds) s", es: "Ocultar durante \(s.settings.hideSeconds) s", pt: "Ocultar por \(s.settings.hideSeconds) s", in: l),
                    value: $s.settings.hideSeconds, in: 1...60)
                HStack {
                    Button(tr("检查冲突", en: "Check Conflicts", fr: "Vérifier les conflits", es: "Comprobar conflictos", pt: "Verificar conflitos", in: l)) { keys.reset(s, checkAll: true) }.disabled(keys.editing != nil)
                    Text(
                        keys.issues.isEmpty
                            ? tr("未发现注册冲突", en: "No conflicts detected", fr: "Aucun conflit détecté", es: "Sin conflictos detectados", pt: "Nenhum conflito detectado", in: l)
                            : tr("\(keys.issues.count) 项不可用", en: "\(keys.issues.count) unavailable", fr: "\(keys.issues.count) indisponible(s)", es: "\(keys.issues.count) no disponible(s)", pt: "\(keys.issues.count) indisponíveis", in: l)
                    ).foregroundStyle(.secondary)
                }
            }
            Section(tr("全局", en: "Global", fr: "Global", es: "Global", pt: "Global", in: l)) { row(1, in: l) }
            Section(tr("会议期间", en: "During Meeting", fr: "Pendant la réunion", es: "Durante la reunión", pt: "Durante a apresentação", in: l)) { ForEach([2, 5, 6, 4, 3], id: \.self) { row($0, in: l) } }
            Section(tr("提问与截图", en: "Ask & Screenshots", fr: "Questions et captures", es: "Preguntas y capturas", pt: "Perguntas e capturas", in: l)) { ForEach(Shortcut.ids.filter { $0 >= 10 }, id: \.self) { row($0, in: l) } }
        }.formStyle(.grouped)
            .onAppear { keys.reset(s, checkAll: true) }
            .onDisappear { keys.cancel(s) }

    }
    func row(_ id: Int, in l: AppLanguage) -> some View {
        let key = Shortcut.binding(id, s.settings)
        return HStack {
            Text(Shortcut.title(id, in: l))
            Spacer()
            if keys.editing == id {
                Text(keys.feedback).font(.caption)
            } else if let issue = keys.issues[id] {
                Text(issue).foregroundStyle(.red).font(.caption)
            }
            Button {
                keys.record(id, s)
            } label: {
                Text(
                    keys.editing == id
                        ? tr("按组合键 · Esc 取消", en: "Press keys · Esc cancel", fr: "Touches · Esc annuler", es: "Pulsa teclas · Esc", pt: "Pressione as teclas · Esc cancela", in: l)
                        : key.label(in: l)
                ).frame(width: 165)
            }
            Button(tr("默认", en: "Default", fr: "Défaut", es: "Defecto", pt: "Padrão", in: l)) {
                keys.cancel(s); s.settings.bindings[String(id)] = Shortcut.binding(id, Settings())
                keys.reset(s, checkAll: true)
            }
            Button(tr("清除", en: "Clear", fr: "Effacer", es: "Borrar", pt: "Limpar", in: l)) {
                keys.cancel(s); s.settings.bindings[String(id)] = .disabled; keys.reset(s, checkAll: true)
            }.disabled(!key.enabled)
        }
    }
}
