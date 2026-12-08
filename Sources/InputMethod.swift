import AppKit
import Carbon
import InputMethodKit
import SwiftUI

private final class InputMethodState {
    static let shared = InputMethodState()
    let store: WordStore?
    let engine: PinyinEngine?
    var language: InputLanguage = .chinese

    private init() {
        do {
            store = try WordStore.local()
        } catch {
            store = try? WordStore(path: ":memory:")
            NSLog("Shunshou Pinyin: personal dictionary unavailable")
        }
        engine = try? PinyinEngine.bundled()
    }

    func session() -> Composition? {
        guard let store, let engine else { return nil }
        return Composition(engine: engine, store: store, usesDiagnostics: true)
    }
}

@objc(ShunshouInputController)
final class ShunshouInputController: IMKInputController {
    private lazy var composition = InputMethodState.shared.session()
    private let noRange = NSRange(location: NSNotFound, length: NSNotFound)
    private var panel: NSPanel?
    private var languageIndicatorDismissal: DispatchWorkItem?
    private weak var activeClient: AnyObject?
    private var caret = NSRect.zero
    private var shiftTap = ShiftTap()

    override func recognizedEvents(_ sender: Any!) -> Int {
        // Handle clicks outside marked text as well, since the default mouse behavior is key-down-only.
        let events: NSEvent.EventTypeMask = [.keyDown, .flagsChanged, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        return Int(events.rawValue)
    }

    override func handle(_ event: NSEvent!, client sender: Any!) -> Bool {
        guard let event, let client = sender as? IMKTextInput else { return false }
        activeClient = sender as AnyObject
        if IsSecureEventInputEnabled() {
            shiftTap = ShiftTap()
            hideLanguageIndicator()
            if composition?.isActive == true { client.insertText("", replacementRange: noRange) }
            composition?.cancel(resetContext: true, outcome: nil)
            panel?.orderOut(nil)
            return false
        }
        if event.type == .flagsChanged {
            if shiftTap.modifiersChanged(keyCode: event.keyCode, flags: event.modifierFlags, at: event.timestamp) {
                setLanguage(InputMethodState.shared.language.other, for: client)
            }
            return false
        }
        shiftTap.cancel(while: event.modifierFlags)
        hideLanguageIndicator()
        guard InputMethodState.shared.language == .chinese, let composition else { return false }
        guard event.type == .keyDown else {
            if composition.isActive {
                var inMarkedRange: ObjCBool = false
                _ = client.characterIndex(for: NSEvent.mouseLocation, tracking: kIMKNearestBoundaryMode,
                                          inMarkedRange: &inMarkedRange)
                if !inMarkedRange.boolValue { commitComposition(sender) }
            }
            return false
        }
        let wasComposing = composition.isActive
        if composition.shouldCheckPreviousCaret {
            composition.checkTailPosition(client.selectedRange())
        }
        let result = composition.handleKey(event, fullWidth: true, language: InputMethodState.shared.language)
        apply(result, wasComposing: wasComposing, to: client)
        return result.handled
    }

    override func activateServer(_ sender: Any!) {
        super.activateServer(sender)
        Task { @MainActor in UpdateController.shared.scheduleAutomaticChecks() }
        hideLanguageIndicator()
        (sender as? IMKTextInput)?.overrideKeyboard(withKeyboardNamed: "com.apple.keylayout.ABC")
        activeClient = sender as? AnyObject
        shiftTap = ShiftTap()
        composition?.cancel(resetContext: true)
        caret = .zero
    }

    override func deactivateServer(_ sender: Any!) {
        commitComposition(sender)
        activeClient = nil
        shiftTap = ShiftTap()
        super.deactivateServer(sender)
    }

    override func commitComposition(_ sender: Any!) {
        hideLanguageIndicator()
        guard let composition else { return }
        let raw = composition.raw
        let secure = IsSecureEventInputEnabled()
        composition.cancel(resetContext: true, outcome: secure ? nil : .interrupted)
        panel?.orderOut(nil)
        if !raw.isEmpty, let client = sender as? IMKTextInput {
            client.insertText(secure ? "" : raw, replacementRange: noRange)
        }
    }

    override func menu() -> NSMenu! {
        let menu = NSMenu()
        for language in InputLanguage.allCases {
            let action = language == .chinese ? #selector(useChinese(_:)) : #selector(useEnglish(_:))
            let item = NSMenuItem(title: language.title, action: action, keyEquivalent: "")
            item.target = self
            item.state = language == InputMethodState.shared.language ? .on : .off
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let settings = NSMenuItem(title: "打开顺手拼音设置…", action: #selector(openSettings), keyEquivalent: "")
        settings.target = self
        menu.addItem(settings)
        let update = NSMenuItem(title: UpdatePreferences.menuTitle, action: #selector(checkForUpdates), keyEquivalent: "")
        update.target = self
        menu.addItem(update)
        return menu
    }

    @objc private func useChinese(_ info: NSDictionary) { setLanguage(.chinese, for: menuClient(info)) }
    @objc private func useEnglish(_ info: NSDictionary) { setLanguage(.english, for: menuClient(info)) }

    private func menuClient(_ info: NSDictionary) -> IMKTextInput? {
        info[kIMKCommandClientName] as? IMKTextInput ?? activeClient as? IMKTextInput
    }

    private func setLanguage(_ language: InputLanguage, for client: IMKTextInput?) {
        let state = InputMethodState.shared
        guard state.language != language, !IsSecureEventInputEnabled() else { return }
        hideLanguageIndicator()
        state.language = language
        shiftTap.cancel()
        if let composition {
            let wasComposing = composition.isActive
            let result = composition.finishForLanguageSwitch()
            if let client { apply(result, wasComposing: wasComposing, to: client) }
        }
        panel?.orderOut(nil)
        if let client { showLanguageIndicator(language, near: client) }
    }

    @objc private func openSettings(_ sender: NSMenuItem) {
        let preferred = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Applications/顺手拼音.app", isDirectory: true)
        let workspace = NSWorkspace.shared
        let selected = FileManager.default.fileExists(atPath: preferred.path)
            ? preferred : workspace.urlForApplication(withBundleIdentifier: "com.shunshou.pinyin")
        guard let selected else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.arguments = ["--diagnostics"]
        workspace.openApplication(at: selected, configuration: configuration, completionHandler: nil)
    }

    @objc private func checkForUpdates(_ sender: NSMenuItem) {
        Task { @MainActor in UpdateController.shared.check(manually: true) }
    }

    private func apply(_ result: KeyResult, wasComposing: Bool, to client: IMKTextInput) {
        guard let composition else { return }
        if let text = result.text {
            let mark = composition.waitsForTailPosition ? client.markedRange() : noRange
            client.insertText(text, replacementRange: noRange)
            if composition.waitsForTailPosition {
                let selection = mark.location == NSNotFound ? client.selectedRange()
                    : NSRange(location: mark.location + text.utf16.count, length: 0)
                composition.setTailPosition(selection)
            }
            if !result.saved { NSLog("Shunshou Pinyin: could not save a selection") }
        } else if composition.isActive {
            let text = composition.markedText
            let span = NSRange(location: 0, length: text.utf16.count)
            let attributes = mark(forStyle: kTSMHiliteSelectedRawText, at: span) as? [NSAttributedString.Key: Any]
            let marked = NSMutableAttributedString(string: text, attributes: attributes)
            if composition.markedPrefixLength > 0 {
                let prefix = NSRange(location: 0, length: composition.markedPrefixLength)
                if let converted = mark(forStyle: kTSMHiliteConvertedText, at: prefix) as? [NSAttributedString.Key: Any] {
                    marked.setAttributes(converted, range: prefix)
                }
            }
            client.setMarkedText(marked, selectionRange: NSRange(location: span.length, length: 0), replacementRange: noRange)
        } else if wasComposing {
            client.insertText("", replacementRange: noRange)
        }
        if result.handled {
            display(near: client)
        } else {
            panel?.orderOut(nil)
        }
    }

    private func display(near client: IMKTextInput) {
        guard let composition else { return }
        let canEnter = composition.canEnterCharacterSelection
        let spellingSuggestion = composition.spellingSuggestion
        guard !composition.visible.isEmpty || canEnter || spellingSuggestion != nil else {
            panel?.orderOut(nil)
            return
        }
        let font = InputMethodState.shared.store?.fontSize ?? 28
        let label = composition.selectionLabel
        let page = composition.page + 1
        let pageCount = composition.pageCount
        let view = VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(label.isEmpty ? "接着输入" : label)
                    .font(.system(size: 13, weight: .medium, design: .monospaced))
                    .lineLimit(1)
                Spacer(minLength: 8)
                if canEnter {
                    Button("逐字选 ⇥") { [weak self] in
                        guard let self, let activeClient = self.activeClient as? IMKTextInput,
                              !IsSecureEventInputEnabled(), composition.enterCharacterSelection() else { return }
                        self.apply(.redraw, wasComposing: true, to: activeClient)
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Ink.accent)
                } else if composition.choosingCharacters {
                    Text("逐字选").font(.system(size: 12, weight: .medium))
                }
                if pageCount > 1 {
                    Text("\(page) / \(pageCount)").font(.system(size: 11, design: .monospaced))
                }
            }
            .foregroundStyle(Ink.muted)
            if let spellingSuggestion {
                SpellingPrompt(hint: spellingSuggestion) { [weak self] accept in
                    guard let self, let activeClient = self.activeClient as? IMKTextInput,
                          !IsSecureEventInputEnabled() else { return }
                    let result = composition.respondToSpelling(spellingSuggestion, accept: accept)
                    self.apply(result, wasComposing: true, to: activeClient)
                }
            }
            CandidateRow(words: composition.visible, active: composition.isActive,
                         selection: composition.selectionInPage, font: font, compact: true) { [weak self] choice in
                guard let self, let activeClient = self.activeClient as? IMKTextInput,
                      !IsSecureEventInputEnabled() else { return }
                let marked = composition.isActive
                self.apply(composition.commit(choice), wasComposing: marked, to: activeClient)
            }
        }
        .padding(9)
        .background(Ink.paper)
        .environment(\.colorScheme, .light)

        showPanel(view, near: client)
    }

    private func showLanguageIndicator(_ language: InputLanguage, near client: IMKTextInput) {
        let indicator = Text(language == .chinese ? "中" : "英")
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 34, height: 30)
            .background(Ink.accent, in: RoundedRectangle(cornerRadius: 6))
            .accessibilityLabel(language.title)
        guard showPanel(indicator, near: client, minimumWidth: 34, acceptsClicks: false) else { return }
        let dismissal = DispatchWorkItem { [weak self] in self?.hideLanguageIndicator() }
        languageIndicatorDismissal = dismissal
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: dismissal)
    }

    private func hideLanguageIndicator() {
        guard let dismissal = languageIndicatorDismissal else { return }
        dismissal.cancel()
        languageIndicatorDismissal = nil
        panel?.orderOut(nil)
    }

    @discardableResult
    private func showPanel<Content: View>(_ view: Content, near client: IMKTextInput,
                                          minimumWidth: CGFloat = 100, acceptsClicks: Bool = true) -> Bool {
        var rectangle = NSRect.zero
        _ = client.attributes(forCharacterIndex: 0, lineHeightRectangle: &rectangle)
        if rectangle.height > 0, rectangle.origin.x.isFinite, rectangle.origin.y.isFinite { caret = rectangle }
        guard caret.height > 0,
              let frame = (NSScreen.screens.first { $0.frame.intersects(caret) } ?? NSScreen.main)?.visibleFrame else {
            panel?.orderOut(nil)
            return false
        }
        let host = NSHostingView(rootView: view)
        var size = host.fittingSize
        size.width = max(minimumWidth, min(size.width, frame.width - 12))
        let window = panel ?? makeWindow()
        window.ignoresMouseEvents = !acceptsClicks
        window.contentView = host
        let x = min(max(frame.minX + 6, caret.minX), frame.maxX - size.width - 6)
        let below = caret.minY - size.height - 5
        let y = below < frame.minY ? min(caret.maxY + 5, frame.maxY - size.height) : below
        window.setFrame(NSRect(origin: NSPoint(x: x, y: y), size: size), display: true)
        window.orderFrontRegardless()
        return true
    }

    private func makeWindow() -> NSPanel {
        let window = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.isFloatingPanel = true
        window.level = .popUpMenu
        window.hasShadow = true
        panel = window
        return window
    }
}

@main
struct ShunshouInputMethod {
    static func main() {
        let bundle = Bundle.main
        guard let connection = bundle.object(forInfoDictionaryKey: "InputMethodConnectionName") as? String,
              let identifier = bundle.bundleIdentifier else { return }
        _ = ShunshouInputController.self
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let server = IMKServer(name: connection, bundleIdentifier: identifier)
        withExtendedLifetime(server) { app.run() }
    }
}
