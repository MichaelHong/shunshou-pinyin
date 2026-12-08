import AppKit
import Carbon

enum InputInstaller {
    private static let identifier = "com.shunshou.inputmethod.pinyin"
    private static let name = "ShunshouInput.app"

    private static var destination: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Input Methods", isDirectory: true)
            .appendingPathComponent(name, isDirectory: true)
    }

    static var isInstalled: Bool { FileManager.default.fileExists(atPath: destination.path) }

    static func install(from bundledSource: URL? = nil) throws -> String {
        let fm = FileManager.default
        guard let source = bundledSource ?? Bundle.main.url(forResource: "ShunshouInput", withExtension: "app"),
              let candidate = Bundle(url: source), candidate.bundleIdentifier == identifier else {
            throw CocoaError(.fileNoSuchFile)
        }
        let installed = Bundle(url: destination)
        let updating = isInstalled && installed?.bundleIdentifier == identifier
            && version(candidate).compare(version(installed), options: .numeric) == .orderedDescending
        try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !isInstalled || updating {
            let staging = destination.deletingLastPathComponent().appendingPathComponent(".shunshou-" + UUID().uuidString)
            defer { try? fm.removeItem(at: staging) }
            try fm.copyItem(at: source, to: staging)
            if updating {
                _ = try fm.replaceItemAt(destination, withItemAt: staging, options: [.usingNewMetadataOnly])
                NSRunningApplication.runningApplications(withBundleIdentifier: identifier).forEach { _ = $0.terminate() }
            } else {
                try fm.moveItem(at: staging, to: destination)
            }
        }
        let filter = [kTISPropertyBundleID as String: identifier] as CFDictionary
        let success = updating ? "已更新。切回顺手拼音后会使用新版本。" : "已添加。在菜单栏的输入法菜单中选择「顺手拼音」。"
        if installed?.bundleIdentifier == identifier,
           let enabled = TISCreateInputSourceList(filter, false)?.takeRetainedValue() as? [TISInputSource],
           !enabled.isEmpty {
            return success
        }
        let status = TISRegisterInputSource(destination as CFURL)
        let sources = TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource] ?? []
        if sources.contains(where: { TISEnableInputSource($0) == noErr }) {
            return success
        }
        if status == noErr {
            return "已注册。请在系统设置的「键盘 → 输入法 → 编辑」中添加「顺手拼音」。"
        }
        return "已复制。若系统设置里暂时找不到「顺手拼音」，请注销后重新登录。"
    }

    private static func version(_ bundle: Bundle?) -> String {
        bundle?.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
    }

    static func openKeyboardSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }
}
