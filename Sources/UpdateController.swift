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

private final class DownloadProgress: ObservableObject {
    @Published var fraction = 0.0
}

private struct DownloadProgressView: View {
    @ObservedObject var progress: DownloadProgress

    var body: some View {
        ProgressView(value: progress.fraction) {
            Text(progress.fraction == 0 ? "正在连接 GitHub…" : "已下载 \(Int(progress.fraction * 100))%")
                .foregroundStyle(.secondary)
        }
    }
}

@MainActor
final class UpdateController {
    static let shared = UpdateController(version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
                                         defaults: UpdatePreferences.defaults)

    private let installed: ReleaseVersion?
    private let defaults: UserDefaults
    private let downloadDirectory: URL?
    private let interval: TimeInterval = 24 * 60 * 60
    private var timer: Timer?
    private var checking = false
    private var manualRequested = false
    private var lastAttempt: Date?
    private var panel: NSPanel?
    private var dismissWork: DispatchWorkItem?
    private var downloadTask: URLSessionDownloadTask?

    init(version: String?, defaults: UserDefaults, downloadDirectory: URL? = nil) {
        installed = version.flatMap(ReleaseVersion.init)
        self.defaults = defaults
        self.downloadDirectory = downloadDirectory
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
        guard downloadTask == nil else { return }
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
             seconds: 15) {
            Text("下载完成后，可在 Finder 中找到安装包。").foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("稍后") { [weak self] in self?.dismiss() }
                Button("发布说明") { NSWorkspace.shared.open(update.page) }
                Button("下载安装包") { [weak self] in self?.download(update) }
                    .buttonStyle(.borderedProminent)
            }
        }
    }

    private func download(_ update: ReleaseUpdate) {
        guard downloadTask == nil else { return }
        let progress = DownloadProgress()
        show(title: "正在下载 v\(update.version)") {
            DownloadProgressView(progress: progress)
            HStack {
                Spacer()
                Button("取消下载") { [weak self] in self?.downloadTask?.cancel() }
            }
        }
        downloadTask = UpdateDownload(update: update, directory: downloadDirectory, progress: { fraction in
            Task { @MainActor in progress.fraction = fraction }
        }, completion: { [weak self] result in
            Task { @MainActor in self?.downloadFinished(result, update: update) }
        }).start()
    }

    private func downloadFinished(_ result: Result<URL, Error>, update: ReleaseUpdate) {
        downloadTask = nil
        switch result {
        case let .success(file):
            show(title: "安装包已下载") {
                Text(file.lastPathComponent).foregroundStyle(.secondary)
                HStack {
                    Spacer()
                    Button("关闭") { [weak self] in self?.dismiss() }
                    Button("在 Finder 中显示") { [weak self] in
                        NSWorkspace.shared.activateFileViewerSelecting([file])
                        self?.dismiss()
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        case let .failure(error as URLError) where error.code == .cancelled:
            showAvailable(update)
        case .failure:
            show(title: "安装包下载失败") {
                Text("可以重试，或打开 GitHub 发布页下载。").foregroundStyle(.secondary)
                HStack {
                    Spacer()
                    Button("关闭") { [weak self] in self?.dismiss() }
                    Button("发布页") { NSWorkspace.shared.open(update.page) }
                    Button("重试下载") { [weak self] in self?.download(update) }
                        .buttonStyle(.borderedProminent)
                }
            }
        }
    }

    private func isDue(since date: Date?, interval: TimeInterval, at now: Date) -> Bool {
        guard let date, date <= now else { return true }
        return now.timeIntervalSince(date) >= interval
    }

    @discardableResult
    private func show(title: String, message: String) -> Bool {
        show(title: title, seconds: 8) {
            Text(message).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("关闭") { [weak self] in self?.dismiss() }
            }
        }
    }

    @discardableResult
    private func show<Content: View>(title: String, seconds: TimeInterval? = nil,
                                     @ViewBuilder content: () -> Content) -> Bool {
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main else { return false }
        dismiss()
        let content = NSHostingView(rootView: VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            content()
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
        if let seconds {
            let dismissal = DispatchWorkItem { [weak self] in self?.dismiss() }
            dismissWork = dismissal
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: dismissal)
        }
        return notice.isVisible
    }

    private func dismiss() {
        dismissWork?.cancel()
        dismissWork = nil
        panel?.orderOut(nil)
        panel = nil
    }
}
