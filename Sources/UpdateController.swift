import AppKit
import SwiftUI

enum UpdatePreferences {
    static let defaults = UserDefaults(suiteName: "com.shunshou.pinyin.updates") ?? .standard
    static let automaticKey = "automaticallyChecksForUpdates"
    static let availableKey = "availableVersion"

    static var menuTitle: String {
        guard let value = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              let installed = ReleaseVersion(value), let candidate = defaults.string(forKey: availableKey),
              let available = ReleaseVersion(candidate), available > installed else { return "检查更新…" }
        return "有新版本 v\(available) · 检查更新…"
    }
}

@MainActor
final class UpdateController {
    static let shared = UpdateController(version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
                                         defaults: UpdatePreferences.defaults)

    private let installed: ReleaseVersion?
    private let defaults: UserDefaults
    private let interval: TimeInterval = 24 * 60 * 60
    private var timer: Timer?
    private var checking = false
    private var manualRequested = false
    private var lastAttempt: Date?
    private var panel: NSPanel?
    private var dismissWork: DispatchWorkItem?

    init(version: String?, defaults: UserDefaults) {
        installed = version.flatMap(ReleaseVersion.init)
        self.defaults = defaults
        defaults.register(defaults: [UpdatePreferences.automaticKey: true])
    }

    func scheduleAutomaticChecks() {
        if timer == nil {
            let hourlyCheck = Timer(timeInterval: 60 * 60, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.check() }
            }
            hourlyCheck.tolerance = 60
            RunLoop.main.add(hourlyCheck, forMode: .common)
            timer = hourlyCheck
        }
        check()
    }

    func check(manually: Bool = false) {
        if manually {
            manualRequested = true
            show(title: "正在检查更新…", message: "正在连接 GitHub。")
        } else {
            let now = Date()
            guard defaults.bool(forKey: UpdatePreferences.automaticKey),
                  isDue(since: defaults.object(forKey: "lastSuccessfulCheck") as? Date, interval: interval, at: now),
                  isDue(since: lastAttempt, interval: 60 * 60, at: now) else { return }
        }
        guard !checking else { return }
        guard let installed else {
            if manually { show(title: "暂时无法检查更新", message: "无法读取当前安装版本。") }
            manualRequested = false
            return
        }
        checking = true
        lastAttempt = Date()
        Task {
            defer {
                checking = false
                manualRequested = false
            }
            do {
                let update = try await ReleaseUpdate.check(after: installed)
                defaults.set(update?.version.description, forKey: UpdatePreferences.availableKey)
                defaults.set(Date(), forKey: "lastSuccessfulCheck")
                if let update {
                    let lastNotice = defaults.string(forKey: "lastRemindedVersion").flatMap(ReleaseVersion.init)
                    if manualRequested || (defaults.bool(forKey: UpdatePreferences.automaticKey)
                                            && lastNotice.map({ $0 < update.version }) != false) {
                        if showAvailable(update) { defaults.set(update.version.description, forKey: "lastRemindedVersion") }
                    }
                } else if manualRequested {
                    show(title: "已是最新版本", message: "当前版本 v\(installed)。")
                }
            } catch {
                if manualRequested {
                    show(title: "暂时无法检查更新", message: "无法连接 GitHub 或读取发布信息，请稍后再试。")
                }
            }
        }
    }

    @discardableResult
    private func showAvailable(_ update: ReleaseUpdate) -> Bool {
        show(title: "顺手拼音 v\(update.version) 可用",
             message: "前往 GitHub 查看更新说明并下载安装包。", page: update.page)
    }

    private func isDue(since date: Date?, interval: TimeInterval, at now: Date) -> Bool {
        guard let date, date <= now else { return true }
        return now.timeIntervalSince(date) >= interval
    }

    @discardableResult
    private func show(title: String, message: String, page: URL? = nil) -> Bool {
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main else { return false }
        dismiss()
        let content = NSHostingView(rootView: VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            Text(message).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button(page == nil ? "关闭" : "稍后") { [weak self] in self?.dismiss() }
                if let page {
                    Button("前往 GitHub") { [weak self] in
                        NSWorkspace.shared.open(page)
                        self?.dismiss()
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        }
        .frame(width: 308, alignment: .leading)
        .padding(16))
        let size = content.fittingSize
        let frame = screen.visibleFrame
        let bounds = NSRect(x: frame.maxX - size.width - 12, y: frame.maxY - size.height - 12,
                            width: size.width, height: size.height)
        let notice = NSPanel(contentRect: bounds, styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        notice.title = title
        notice.isFloatingPanel = true
        notice.hidesOnDeactivate = false
        notice.level = .floating
        notice.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        notice.hasShadow = true
        notice.contentView = content
        notice.orderFrontRegardless()
        panel = notice
        let dismissal = DispatchWorkItem { [weak self] in self?.dismiss() }
        dismissWork = dismissal
        DispatchQueue.main.asyncAfter(deadline: .now() + (page == nil ? 8 : 15), execute: dismissal)
        return notice.isVisible
    }

    private func dismiss() {
        dismissWork?.cancel()
        dismissWork = nil
        panel?.orderOut(nil)
        panel = nil
    }
}
