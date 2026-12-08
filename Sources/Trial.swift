import AppKit
import SwiftUI

private enum TrialLaunch {
    static let isVerification = Bundle.main.bundleIdentifier?.hasSuffix(".qa") == true
    static let title = isVerification ? "顺手拼音 · 验收版" : "顺手拼音"

    static func openStore() throws -> WordStore {
        if isVerification {
            let path = ProcessInfo.processInfo.environment["SHUNSHOU_TEST_DATABASE"] ?? ":memory:"
            return try WordStore(path: path)
        }
        return try WordStore.local()
    }
}

private enum Screen: String, CaseIterable {
    case trial = "试打"
    case memory = "个人词库"
    case diagnostics = "输入诊断"

    var symbol: String {
        switch self {
        case .trial: "keyboard"
        case .memory: "text.book.closed"
        case .diagnostics: "chart.bar.xaxis"
        }
    }
}

private final class TrialModel: ObservableObject {
    let store: WordStore?
    let session: Composition?
    weak var editor: TrialEditor?

    @Published var screen: Screen = .trial
    @Published var profile = "我的词库"
    @Published var profiles: [String] = []
    @Published var recent: [RememberedWord] = []
    @Published var learning = true
    @Published var font = 28.0
    @Published var raw = ""
    @Published private(set) var language: InputLanguage = .chinese
    @Published var selectionLabel = ""
    @Published var canChooseCharacters = false
    @Published var choosingCharacters = false
    @Published var candidates: [Candidate] = []
    @Published var spellingSuggestion: SpellingSuggestion?
    @Published var selection = 0
    @Published var page = 1
    @Published var pages = 1
    @Published var hasText = false
    var draft = ""
    @Published var installed = InputInstaller.isInstalled
    @Published var notice = ""
    @Published var phraseConfirmation: String?
    @Published var diagnostic: DiagnosticRun?

    init() {
        let loaded = try? TrialLaunch.openStore()
        store = loaded
        let engine = try? PinyinEngine.bundled()
        if let loaded, let engine {
            session = Composition(engine: engine, store: loaded)
        } else {
            session = nil
            notice = "无法加载词库，请重新打开试打工具。"
        }
        profile = loaded?.profile ?? profile
        font = loaded?.fontSize ?? font
        reload()
        if CommandLine.arguments.contains("--dictionary") {
            screen = .memory
        } else if CommandLine.arguments.contains("--diagnostics") {
            screen = .diagnostics
            refreshDiagnostics()
        }
    }

    func reload() {
        guard let store else { return }
        profile = store.profile
        profiles = store.profiles()
        recent = store.allWords(profile: profile)
        learning = store.learning(profile)
    }

    func sync() {
        guard let session else { return }
        raw = session.raw
        selectionLabel = session.selectionLabel
        canChooseCharacters = session.canEnterCharacterSelection
        choosingCharacters = session.choosingCharacters
        candidates = session.visible
        spellingSuggestion = session.spellingSuggestion
        selection = session.selectionInPage
        page = session.page + 1
        pages = session.pageCount
        hasText = !(editor?.string.isEmpty ?? true)
    }

    func apply(_ result: KeyResult) {
        if let text = result.text, let editor {
            editor.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
            session?.setTailPosition(editor.selectedRange())
        }
        if !result.saved { notice = "此项选词暂时无法写入，请稍后重试。" }
        sync()
    }

    func choose(_ choice: Candidate) {
        guard let session else { return }
        apply(session.commit(choice))
        editor?.window?.makeFirstResponder(editor)
    }

    func respondToSpelling(_ hint: SpellingSuggestion, accept: Bool) {
        guard let session else { return }
        apply(session.respondToSpelling(hint, accept: accept))
        editor?.window?.makeFirstResponder(editor)
    }

    func startChoosingCharacters() {
        if session?.enterCharacterSelection() == true {
            sync()
            editor?.window?.makeFirstResponder(editor)
        }
    }

    func toggleLanguage() {
        guard let session else { return }
        language = language.other
        apply(session.finishForLanguageSwitch())
        editor?.window?.makeFirstResponder(editor)
    }

    func tryCode(_ code: String, after previous: String? = nil) {
        guard let session, let editor else { return }
        editor.window?.makeFirstResponder(editor)
        session.cancel(resetContext: true)
        language = .chinese
        if let previous {
            editor.insertText(previous, replacementRange: NSRange(location: NSNotFound, length: 0))
        }
        for (index, character) in code.enumerated() {
            session.append(String(character))
            if index == 0, let previous { session.seedContext(previous) }
        }
        session.refresh()
        sync()
    }

    func clearEditor() {
        editor?.string = ""
        draft = ""
        session?.cancel(resetContext: true)
        sync()
        editor?.window?.makeFirstResponder(editor)
    }

    func updateStore(_ operation: () throws -> Void) {
        do {
            try operation()
            reload()
        } catch {
            notice = error.localizedDescription
        }
    }

    func addPhrase(_ entry: PhraseEntry, to destination: String) throws {
        guard let store else { throw WordStore.StoreError.database }
        try store.addCustom(input: entry.input, text: entry.text, profile: destination)
        reload()
        let scope = TrialLaunch.isVerification ? "验收词库" : "「\(destination)」"
        phraseConfirmation = "已保存到\(scope)。输入 \(entry.input)，可选「\(entry.text)」。"
    }

    func changeProfile(_ next: String) {
        guard let store else { return }
        updateStore { try store.setPreference("profile", next) }
        phraseConfirmation = nil
        session?.cancel(resetContext: true)
        sync()
    }

    func changeFont(_ size: Double) {
        guard let store else { return }
        font = size
        updateStore { try store.setPreference("fontSize", String(size)) }
    }

    func refreshDiagnostics() {
        diagnostic = store?.diagnostics()
    }

    func changeDiagnostics(_ operation: (WordStore) throws -> Void) {
        guard let store else { return }
        do {
            try operation(store)
            notice = ""
        } catch {
            notice = "暂时无法更新诊断。\(error.localizedDescription)"
        }
        refreshDiagnostics()
    }

    func copyDiagnostic() {
        guard let diagnostic else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(diagnostic.counts.report, forType: .string)
        notice = "已复制汇总。"
    }

    func install() {
        do {
            notice = try InputInstaller.install()
        } catch {
            notice = "安装时无法复制输入法。\(error.localizedDescription)"
        }
        installed = InputInstaller.isInstalled
    }
}

private final class TrialEditor: NSTextView {
    weak var model: TrialModel?
    private var shiftTap = ShiftTap()

    override func flagsChanged(with event: NSEvent) {
        if shiftTap.modifiersChanged(keyCode: event.keyCode, flags: event.modifierFlags, at: event.timestamp) {
            model?.toggleLanguage()
        }
        super.flagsChanged(with: event)
    }

    override func resignFirstResponder() -> Bool {
        shiftTap = ShiftTap()
        return super.resignFirstResponder()
    }

    override func keyDown(with event: NSEvent) {
        shiftTap.cancel(while: event.modifierFlags)
        guard let model, model.language == .chinese, let session = model.session else {
            super.keyDown(with: event)
            return
        }
        if session.shouldCheckPreviousCaret {
            session.checkTailPosition(selectedRange())
        }
        let result = session.handleKey(event, fullWidth: true)
        model.apply(result)
        if !result.handled { super.keyDown(with: event) }
    }

    override func mouseDown(with event: NSEvent) {
        shiftTap.cancel(while: event.modifierFlags)
        if let model, let session = model.session {
            if session.isActive {
                insertText(session.raw, replacementRange: NSRange(location: NSNotFound, length: 0))
            }
            session.cancel(resetContext: true)
            model.sync()
        }
        super.mouseDown(with: event)
    }
}

private struct EditorView: NSViewRepresentable {
    let model: TrialModel

    class Coordinator: NSObject, NSTextViewDelegate {
        var model: TrialModel?
        func textDidChange(_ notification: Notification) {
            guard let model else { return }
            model.draft = model.editor?.string ?? ""
            model.hasText = !model.draft.isEmpty
        }
    }

    func makeCoordinator() -> Coordinator {
        let value = Coordinator()
        value.model = model
        return value
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        let editor = TrialEditor(frame: scroll.contentView.bounds)
        editor.model = model
        editor.delegate = context.coordinator
        editor.autoresizingMask = [.width]
        editor.isVerticallyResizable = true
        editor.isHorizontallyResizable = false
        editor.textContainer?.widthTracksTextView = true
        editor.textContainerInset = NSSize(width: 5, height: 12)
        editor.isRichText = false
        editor.allowsUndo = true
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.string = model.draft
        editor.font = .systemFont(ofSize: 32, weight: .regular)
        editor.textColor = NSColor(Ink.primary)
        editor.insertionPointColor = NSColor(Ink.accent)
        editor.drawsBackground = false
        editor.setAccessibilityLabel("试打区")
        scroll.documentView = editor
        model.editor = editor
        DispatchQueue.main.async { [weak editor] in editor?.window?.makeFirstResponder(editor) }
        return scroll
    }

    func updateNSView(_ view: NSScrollView, context: Context) {}
}

private struct TrialWindow: View {
    @StateObject private var model = TrialModel()
    @State private var profileName = ""
    @State private var addProfile = false
    @State private var confirmClear = false
    @State private var addPhrase = false
    @State private var clearDiagnostic = false
    private let diagnosticRefresh = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(Ink.border)
            HStack(alignment: .top, spacing: 0) {
                sidebar.frame(width: 210)
                Divider().overlay(Ink.border)
                Group {
                    switch model.screen {
                    case .trial: trial
                    case .memory: memory
                    case .diagnostics: diagnostics
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .background(Ink.paper)
        .foregroundStyle(Ink.primary)
        .tint(Ink.accent)
        .preferredColorScheme(.light)
        .frame(minWidth: 850, minHeight: 590)
        .onReceive(diagnosticRefresh) { _ in
            if model.screen == .diagnostics { model.refreshDiagnostics() }
        }
        .alert("清除诊断汇总？", isPresented: $clearDiagnostic) {
            Button("取消", role: .cancel) {}
            Button("清除", role: .destructive) { model.changeDiagnostics { try $0.clearDiagnostics() } }
        } message: {
            Text("诊断计数会被清除。")
        }
        .alert("新建词库", isPresented: $addProfile) {
            TextField("词库名称", text: $profileName)
            Button("取消", role: .cancel) {}
            Button("创建") {
                model.updateStore { try model.store?.addProfile(profileName) }
                model.session?.cancel(resetContext: true)
                model.sync()
            }
            .disabled(profileName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || profileName.count > 24)
        } message: {
            Text("各词库分别保存选词次数和联想习惯。")
        }
        .sheet(isPresented: $addPhrase) {
            let destination = model.profile
            PhraseEditor(profile: destination, isVerification: TrialLaunch.isVerification) { entry in
                try model.addPhrase(entry, to: destination)
            }
        }
        .alert("清空「\(model.profile)」？", isPresented: $confirmClear) {
            Button("取消", role: .cancel) {}
            Button("清空", role: .destructive) {
                model.updateStore { try model.store?.clear(profile: model.profile) }
                model.session?.cancel(resetContext: true)
                model.sync()
            }
        } message: {
            Text("这个词库的选词记录和联想记录会被删除。")
        }
    }

    private var header: some View {
        HStack(spacing: 13) {
            if let logo = Bundle.main.image(forResource: "ShunshouMark") {
                Image(nsImage: logo)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 47, height: 47)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(TrialLaunch.isVerification ? "顺手 AI · 验收版" : "顺手 AI")
                    .font(.system(size: 30, weight: .heavy, design: .rounded))
                Text("拼音输入法")
                    .font(.system(size: 14, weight: .semibold))
                    .tracking(2)
            }
            Spacer()
            if model.installed {
                Button("键盘设置", action: InputInstaller.openKeyboardSettings).buttonStyle(.bordered)
            }
            Button(model.installed ? "注册输入法" : "添加到 macOS", action: model.install)
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 27)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Screen.allCases, id: \.self) { item in
                Button {
                    model.screen = item
                    if item != .trial {
                        model.session?.cancel(resetContext: true)
                        model.sync()
                    }
                    if item == .memory { model.reload() }
                    if item == .diagnostics { model.refreshDiagnostics() }
                } label: {
                    Label(item.rawValue, systemImage: item.symbol)
                        .font(.system(size: 15, weight: model.screen == item ? .semibold : .medium))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 11)
                        .background(model.screen == item ? Ink.tile : .clear, in: RoundedRectangle(cornerRadius: 9))
                }
                .buttonStyle(.plain)
            }
            Divider().padding(.vertical, 13)
            Text("当前词库").font(.system(size: 12, weight: .medium)).foregroundStyle(Ink.muted)
            Menu {
                ForEach(model.profiles, id: \.self) { profile in
                    Button(profile) { model.changeProfile(profile) }
                }
                Divider()
                Button("新建词库…") {
                    profileName = ""
                    addProfile = true
                }
            } label: {
                Text(model.profile).font(.system(size: 14, weight: .medium))
            }
            .accessibilityLabel("当前词库")
            Spacer()
            Toggle("自动学习", isOn: Binding(get: { model.learning }, set: { enabled in
                model.updateStore { try model.store?.setLearning(enabled, profile: model.profile) }
                if model.session?.isActive == true { model.session?.refresh(); model.sync() }
            }))
            .toggleStyle(.switch)
            .controlSize(.small)
            .font(.system(size: 13))
            .help("从明确选词、改字和反复分段输入中学习。")
            Text(TrialLaunch.isVerification ? "此窗口使用独立验收词库" : "词库保存在本机")
                .font(.system(size: 12))
                .foregroundStyle(Ink.muted)
        }
        .padding(18)
        .padding(.top, 6)
        .frame(maxHeight: .infinity)
    }

    private var trial: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                Text("试打").font(.system(size: 37, weight: .semibold))
                Spacer()
                HStack(spacing: 9) {
                    Text("候选字号").font(.system(size: 12)).foregroundStyle(Ink.muted)
                    Slider(value: Binding(get: { model.font }, set: model.changeFont), in: 20...42, step: 1)
                        .labelsHidden()
                        .accessibilityLabel("候选字号")
                        .frame(width: 88)
                    Text("\(Int(model.font))").font(.system(.caption, design: .monospaced)).frame(width: 22)
                }
            }
            HStack(spacing: 8) {
                Button("试打 huibao") { model.tryCode("huibao") }
                Button("试打「检测」后的 yiqi") { model.tryCode("yiqi", after: "检测") }
                Spacer()
                Button(model.language.title, action: model.toggleLanguage)
                    .help("单按 Shift 切换中英文")
                Button("清空试打区", action: model.clearEditor).disabled(!model.hasText && model.raw.isEmpty)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            VStack(alignment: .leading, spacing: 0) {
                ZStack(alignment: .topLeading) {
                    EditorView(model: model)
                    if !model.hasText {
                        Text(model.language == .chinese ? "在这里输入拼音" : "在这里输入英文")
                            .font(.system(size: 30))
                            .foregroundStyle(Ink.muted.opacity(0.65))
                            .padding(.top, 12)
                            .padding(.leading, 10)
                            .allowsHitTesting(false)
                    }
                }
                .frame(maxHeight: .infinity)
                .padding(.horizontal, 15)
                .padding(.vertical, 8)
                Divider().overlay(Ink.border)
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(model.raw.isEmpty ? (model.candidates.isEmpty ? "候选词" : "接着输入") : model.selectionLabel)
                            .font(.system(size: 13, weight: .medium, design: .monospaced))
                            .lineLimit(1)
                            .foregroundStyle(Ink.muted)
                        Spacer()
                        if model.canChooseCharacters {
                            Button("逐字选 ⇥", action: model.startChoosingCharacters)
                                .buttonStyle(.borderless)
                                .font(.system(size: 13, weight: .medium))
                        } else if model.choosingCharacters {
                            Text("逐字选").font(.system(size: 12)).foregroundStyle(Ink.muted)
                        }
                        if model.pages > 1 {
                            Text("\(model.page) / \(model.pages)").font(.system(size: 11, design: .monospaced))
                        }
                    }
                    if let spellingSuggestion = model.spellingSuggestion {
                        SpellingPrompt(hint: spellingSuggestion) { accept in
                            model.respondToSpelling(spellingSuggestion, accept: accept)
                        }
                    }
                    CandidateRow(words: model.candidates, active: !model.raw.isEmpty,
                                 selection: model.selection, font: model.font, select: model.choose)
                        .frame(height: 66, alignment: .center)
                }
                .padding(.horizontal, 13)
                .padding(.vertical, 8)
            }
            .background(.white, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Ink.border))
            .clipShape(RoundedRectangle(cornerRadius: 14))
            HStack(spacing: 16) {
                Text("空格选首词")
                Text("1–5 选词")
                Text("↑ ↓ 翻页")
                Text("回车保留拼音")
                Text("Esc 取消")
                Spacer()
            }
            .font(.system(size: 12))
            .foregroundStyle(Ink.muted)
            if !model.notice.isEmpty { Text(model.notice).font(.system(size: 13)).foregroundStyle(Ink.accent) }
        }
        .padding(25)
    }

    private var diagnostics: some View {
        let run = model.diagnostic
        let active = run?.isActive() == true
        return VStack(alignment: .leading, spacing: 15) {
            HStack {
                Text("输入诊断").font(.system(size: 37, weight: .semibold))
                Spacer()
                if active, let run {
                    let minutes = max(1, Int(ceil((run.expiresAt - Date().timeIntervalSince1970) / 60)))
                    Label("记录中 · 约 \(minutes) 分钟后停止", systemImage: "circle.fill")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Ink.accent)
                } else {
                    Text(run == nil ? "已关闭" : "已停止")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Ink.muted)
                }
            }
            Text("记录系统输入法里的首选、翻页、退格、取消及选词耗时，20 分钟后自动停止。")
                .font(.system(size: 15))
            Text("汇总保存在本机。诊断不读取输入文本、应用名称或网页地址。")
                .font(.system(size: 13))
                .foregroundStyle(Ink.muted)
            HStack(spacing: 10) {
                if active {
                    Button("停止诊断") { model.changeDiagnostics { try $0.stopDiagnostics() } }
                        .buttonStyle(.borderedProminent)
                } else {
                    Button(run == nil ? "开始 20 分钟诊断" : "重新开始 20 分钟诊断") {
                        model.changeDiagnostics { try $0.beginDiagnostics() }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.store == nil)
                }
                if run != nil {
                    Button("复制汇总", action: model.copyDiagnostic).buttonStyle(.bordered)
                    Button("清除汇总", role: .destructive) { clearDiagnostic = true }.buttonStyle(.bordered)
                }
            }
            if let run {
                ScrollView {
                    Text(run.counts.report)
                        .font(.system(size: 15))
                        .lineSpacing(5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .padding(16)
                }
                .background(.white, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Ink.border))
                if !active {
                    Text("下一次诊断将替换当前汇总。").font(.system(size: 12)).foregroundStyle(Ink.muted)
                }
            } else {
                Spacer(minLength: 0)
            }
            if !model.notice.isEmpty { Text(model.notice).font(.system(size: 13)).foregroundStyle(Ink.accent) }
        }
        .padding(25)
    }

    private func wordOrigin(_ word: RememberedWord) -> String {
        if word.custom { return "手动添加 · \(word.count) 次" }
        if word.characterSelections > 0 { return "逐字选 · \(word.characterSelections) 次" }
        if word.corrections > 0 { return "改字学习 · \(word.count) 次" }
        if word.joins >= 2 { return "分段学习 · \(word.joins) 次" }
        return "\(word.count) 次"
    }

    private var memory: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("个人词库").font(.system(size: 37, weight: .semibold))
                Spacer()
                Button("添加常用词") {
                    model.reload()
                    model.phraseConfirmation = nil
                    addPhrase = true
                }
                .buttonStyle(.borderedProminent)
                Button("清空当前词库", role: .destructive) { confirmClear = true }
                    .buttonStyle(.bordered)
            }
            if let confirmation = model.phraseConfirmation {
                Text(confirmation)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Ink.accent)
            } else {
                Text("自动学习会根据选词、改字和反复分段输入调整候选。")
                    .font(.system(size: 14))
                    .foregroundStyle(Ink.muted)
            }
            if model.recent.isEmpty {
                VStack(alignment: .leading, spacing: 7) {
                    Text("还没有选词记录").font(.system(size: 24, weight: .medium))
                    Text("回到试打区，选一个你常用的词。").font(.system(size: 14)).foregroundStyle(Ink.muted)
                    Button("去试打") { model.screen = .trial }.buttonStyle(.borderedProminent)
                        .padding(.top, 4)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(model.recent) { word in
                            HStack(spacing: 13) {
                                Text(word.text).font(.system(size: 22, weight: .medium))
                                Text(word.input).font(.system(size: 13, design: .monospaced)).foregroundStyle(Ink.muted)
                                Spacer()
                                Text(wordOrigin(word)).font(.system(size: 13)).foregroundStyle(Ink.muted)
                                Button("忘记") { model.updateStore { try model.store?.forget(word, profile: model.profile) } }
                                    .buttonStyle(.bordered)
                            }
                            .padding(12)
                            Divider()
                        }
                    }
                }
                .background(.white, in: RoundedRectangle(cornerRadius: 12))
            }
            if !model.notice.isEmpty { Text(model.notice).font(.system(size: 13)).foregroundStyle(Ink.accent) }
        }
        .padding(25)
    }
}

@main
struct ShunshouTrialApp: App {
    @AppStorage(UpdatePreferences.automaticKey, store: UpdatePreferences.defaults) private var automaticUpdates = true

    var body: some Scene {
        Window(TrialLaunch.title, id: "main") {
            TrialWindow()
        }
        .defaultSize(width: 910, height: 630)
        .windowResizability(.contentMinSize)
        .commands {
            if !TrialLaunch.isVerification {
                CommandGroup(after: .appInfo) {
                    Button("检查更新…") { UpdateController.shared.check(manually: true) }
                    Toggle("自动检查更新", isOn: $automaticUpdates)
                }
            }
        }
    }
}
