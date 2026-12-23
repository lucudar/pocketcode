import SwiftUI
import UIKit

// MARK: - Diff

struct DiffLine: Hashable {
    enum Kind { case context, added, removed }
    let kind: Kind
    let text: String

    static func compute(old: String, new: String) -> [DiffLine] {
        let a = old.components(separatedBy: "\n")
        let b = new.components(separatedBy: "\n")
        if a.count * b.count > 400_000 {
            return a.map { DiffLine(kind: .removed, text: $0) } + b.map { DiffLine(kind: .added, text: $0) }
        }
        let diff = b.difference(from: a)
        var removed = Set<Int>()
        var inserted = Set<Int>()
        for change in diff {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): inserted.insert(offset)
            }
        }
        var out: [DiffLine] = []
        var i = 0, j = 0
        while i < a.count || j < b.count {
            if i < a.count && removed.contains(i) {
                out.append(DiffLine(kind: .removed, text: a[i])); i += 1
            } else if j < b.count && inserted.contains(j) {
                out.append(DiffLine(kind: .added, text: b[j])); j += 1
            } else if i < a.count && j < b.count {
                out.append(DiffLine(kind: .context, text: a[i])); i += 1; j += 1
            } else if i < a.count {
                out.append(DiffLine(kind: .removed, text: a[i])); i += 1
            } else {
                out.append(DiffLine(kind: .added, text: b[j])); j += 1
            }
        }
        return out
    }

    static func stats(_ lines: [DiffLine]) -> (added: Int, removed: Int) {
        (lines.filter { $0.kind == .added }.count, lines.filter { $0.kind == .removed }.count)
    }
}

struct DiffView: View {
    let lines: [DiffLine]
    var fontSize: CGFloat = 12
    var maxLines = 300

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(lines.prefix(maxLines).enumerated()), id: \.offset) { _, line in
                    HStack(spacing: 0) {
                        Text(symbol(line.kind))
                            .foregroundStyle(color(line.kind))
                            .frame(width: 18, alignment: .center)
                        Text(line.text.isEmpty ? " " : line.text)
                            .foregroundStyle(line.kind == .context ? Color.secondary : Color.primary)
                            .padding(.trailing, 12)
                    }
                    .font(.system(size: fontSize, design: .monospaced))
                    .padding(.vertical, 1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(background(line.kind))
                }
                if lines.count > maxLines {
                    Text("… ещё \(lines.count - maxLines) строк")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(8)
                }
            }
            .padding(.vertical, 6)
        }
        .background(Color.codeBackground, in: RoundedRectangle(cornerRadius: Radius.surface))
    }

    private func symbol(_ k: DiffLine.Kind) -> String {
        switch k {
        case .added: return "+"
        case .removed: return "−"
        case .context: return " "
        }
    }

    private func color(_ k: DiffLine.Kind) -> Color {
        switch k {
        case .added: return .green
        case .removed: return .red
        case .context: return .secondary
        }
    }

    private func background(_ k: DiffLine.Kind) -> Color {
        switch k {
        case .added: return Color.statusLive.opacity(0.14)
        case .removed: return Color.statusDanger.opacity(0.13)
        case .context: return .clear
        }
    }
}

// MARK: - Mono output box

struct MonoBox: View {
    let text: String
    var fontSize: CGFloat = 12
    var maxChars = 6000

    var body: some View {
        let shown = text.count > maxChars ? String(text.prefix(maxChars)) + "\n…" : text
        ScrollView(.horizontal, showsIndicators: false) {
            Text(shown.isEmpty ? "(пусто)" : shown)
                .font(.system(size: fontSize, design: .monospaced))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .padding(10)
        }
        .frame(maxHeight: 320)
        .background(Color.codeBackground, in: RoundedRectangle(cornerRadius: Radius.surface))
    }
}

// MARK: - File viewer with line numbers

struct CodeFileView: View {
    let text: String
    let language: String
    var fontSize: CGFloat = 13

    @State private var highlighted: AttributedString?

    var body: some View {
        let lineCount = max(1, text.components(separatedBy: "\n").count)
        let numbers = (1...lineCount).map { String($0) }.joined(separator: "\n")
        GeometryReader { viewport in
            ScrollView([.vertical, .horizontal]) {
                HStack(alignment: .top, spacing: 14) {
                    Text(numbers)
                        .foregroundStyle(.tertiary)
                        .multilineTextAlignment(.trailing)
                    Text(highlighted ?? AttributedString(text))
                        .textSelection(.enabled)
                }
                .font(.system(size: fontSize, design: .monospaced))
                .lineSpacing(3)
                .fixedSize(horizontal: true, vertical: true)
                .padding(16)
                // Fill a small file's viewport without constraining a large file.
                .frame(minWidth: viewport.size.width, minHeight: viewport.size.height,
                       alignment: .topLeading)
            }
        }
        .background(Color.codeBackground)
        .task(id: text) {
            let source = text
            let lang = language
            let result = await Task.detached(priority: .userInitiated) {
                SyntaxHighlighter.highlight(source, language: lang)
            }.value
            highlighted = result
        }
    }
}

// MARK: - Code editor (UITextView without smart quotes + symbol bar)

struct CodeTextEditor: UIViewRepresentable {
    @Binding var text: String
    var fontSize: CGFloat

    static let keys = ["⇥", "{", "}", "(", ")", "[", "]", "<", ">", "=", ";", ":", "\"", "'", "/", "\\", "_", "-", "+", "*", "&", "|", "!", "?", "#", "$", "`", "~"]

    func makeUIView(context: Context) -> UITextView {
        let tv = UITextView()
        tv.font = .monospacedSystemFont(ofSize: fontSize, weight: .regular)
        tv.autocorrectionType = .no
        tv.autocapitalizationType = .none
        tv.smartQuotesType = .no
        tv.smartDashesType = .no
        tv.smartInsertDeleteType = .no
        tv.spellCheckingType = .no
        tv.backgroundColor = .clear
        tv.textContainerInset = UIEdgeInsets(top: 14, left: 10, bottom: 14, right: 10)
        tv.alwaysBounceVertical = true
        tv.keyboardDismissMode = .interactive
        tv.delegate = context.coordinator
        tv.text = text
        tv.inputAccessoryView = Self.makeAccessory(for: tv)
        return tv
    }

    func updateUIView(_ tv: UITextView, context: Context) {
        if tv.text != text { tv.text = text }
        let font = UIFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        if tv.font != font { tv.font = font }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: CodeTextEditor
        init(_ parent: CodeTextEditor) { self.parent = parent }

        func textViewDidChange(_ textView: UITextView) {
            parent.text = textView.text
        }
    }

    private static func makeAccessory(for tv: UITextView) -> UIView {
        let bar = UIInputView(frame: CGRect(x: 0, y: 0, width: 320, height: 46), inputViewStyle: .keyboard)
        bar.autoresizingMask = [.flexibleWidth]

        let scroll = UIScrollView()
        scroll.showsHorizontalScrollIndicator = false
        scroll.translatesAutoresizingMaskIntoConstraints = false

        let stack = UIStackView()
        stack.axis = .horizontal
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false

        for key in keys {
            var config = UIButton.Configuration.gray()
            config.title = key
            config.cornerStyle = .medium
            config.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 12)
            let button = UIButton(configuration: config, primaryAction: UIAction { [weak tv] _ in
                guard let tv else { return }
                UIDevice.current.playInputClick()
                tv.insertText(key == "⇥" ? "    " : key)
            })
            stack.addArrangedSubview(button)
        }

        var hideConfig = UIButton.Configuration.plain()
        hideConfig.image = UIImage(systemName: "keyboard.chevron.compact.down")
        let hide = UIButton(configuration: hideConfig, primaryAction: UIAction { [weak tv] _ in
            tv?.resignFirstResponder()
        })
        hide.translatesAutoresizingMaskIntoConstraints = false

        bar.addSubview(scroll)
        bar.addSubview(hide)
        scroll.addSubview(stack)

        NSLayoutConstraint.activate([
            hide.trailingAnchor.constraint(equalTo: bar.trailingAnchor, constant: -4),
            hide.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            hide.widthAnchor.constraint(equalToConstant: 44),

            scroll.leadingAnchor.constraint(equalTo: bar.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: hide.leadingAnchor, constant: -4),
            scroll.topAnchor.constraint(equalTo: bar.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: bar.bottomAnchor),

            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -8),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 6),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -6),
            stack.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor, constant: -12),
        ])
        return bar
    }
}
