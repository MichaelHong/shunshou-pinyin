import AppKit
import SwiftUI

struct PhraseEditor: View {
    let profile: String
    let isVerification: Bool
    let save: (PhraseEntry) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focusesWord: Bool
    @State private var word = ""
    @State private var code = ""
    @State private var saveError: String?

    private var proposal: Result<PhraseEntry, Error> { Result { try PhraseEntry(input: code, text: word) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("添加常用词").font(.system(size: 26, weight: .semibold))
            Text(isVerification ? "目标为验收词库，仅供此窗口试打。" : "保存到「\(profile)」")
                .font(.system(size: 13))
                .foregroundStyle(Ink.muted)
            VStack(alignment: .leading, spacing: 5) {
                Text("词语").font(.system(size: 14, weight: .medium))
                TextField("例如 常用词", text: $word)
                    .font(.system(size: 18))
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("词语")
                    .focused($focusesWord)
            }
            VStack(alignment: .leading, spacing: 5) {
                Text("拼音或简码").font(.system(size: 14, weight: .medium))
                RomanCodeField(value: $code)
                if let normalized = try? PhraseEntry.keyboardCode(code) {
                    Text("实际输入  \(normalized)")
                        .font(.system(size: 13, design: .monospaced))
                        .foregroundStyle(Ink.muted)
                        .textSelection(.enabled)
                } else if code.isEmpty {
                    Text("拼音可用空格分隔，也可填简码。").font(.system(size: 13)).foregroundStyle(Ink.muted)
                }
            }
            if let saveError {
                Text(saveError).font(.system(size: 13)).foregroundStyle(.red)
            } else if case .failure(let error) = proposal,
                      !code.isEmpty && ((!word.isEmpty) || (try? PhraseEntry.keyboardCode(code)) == nil) {
                Text(error.localizedDescription).font(.system(size: 13)).foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button("取消", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存常用词") {
                    do {
                        try save(proposal.get())
                        dismiss()
                    } catch {
                        saveError = error.localizedDescription
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled((try? proposal.get()) == nil)
            }
        }
        .padding(24)
        .frame(width: 420)
        .onAppear { focusesWord = true }
        .onChange(of: word) { _ in saveError = nil }
        .onChange(of: code) { _ in saveError = nil }
    }
}

private struct RomanCodeField: NSViewRepresentable {
    @Binding var value: String

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var value: Binding<String>

        init(value: Binding<String>) { self.value = value }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            value.wrappedValue = field.stringValue
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(value: $value) }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.placeholderString = "例如 chang yong ci"
        field.font = .monospacedSystemFont(ofSize: 17, weight: .regular)
        field.bezelStyle = .roundedBezel
        field.isBezeled = true
        field.isEditable = true
        field.isSelectable = true
        field.drawsBackground = true
        field.controlSize = .large
        field.delegate = context.coordinator
        (field.cell as? NSTextFieldCell)?.allowedInputSourceLocales = [NSAllRomanInputSourcesLocaleIdentifier]
        field.setAccessibilityLabel("拼音或简码")
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.value = $value
        if field.stringValue != value { field.stringValue = value }
    }
}
