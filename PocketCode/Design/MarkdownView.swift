import SwiftUI

/// Renders assistant Markdown: paragraphs, headings, lists, quotes, tables and code blocks.
struct MarkdownView: View {
    let text: String
    var codeFontSize: CGFloat = 13
    @Environment(\.ui) private var ui

    var body: some View {
        let blocks = MarkdownParser.parse(text)
        VStack(alignment: .leading, spacing: ui.density.blockSpacing) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                view(for: block)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func view(for block: MDBlock) -> some View {
        switch block {
        case .paragraph(let s):
            Text(MarkdownParser.inline(s))
                .font(Typo.reading(.body, font: ui.replyFont))
                .lineSpacing(ui.lineSpacing.points)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        case .heading(let level, let s):
            Text(MarkdownParser.inline(s))
                .font(Typo.reading(level == 1 ? .title2 : (level == 2 ? .title3 : .headline), font: ui.replyFont).weight(.semibold))
                .padding(.top, 4)
                .textSelection(.enabled)
        case .bullet(let marker, let s, let indent):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(marker)
                    .font(.body.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 14, alignment: .trailing)
                Text(MarkdownParser.inline(s))
                    .font(Typo.reading(.body, font: ui.replyFont))
                    .lineSpacing(ui.lineSpacing.points)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, CGFloat(indent) * 16)
        case .quote(let s):
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(Color.secondary.opacity(0.4))
                    .frame(width: 3)
                Text(MarkdownParser.inline(s))
                    .font(Typo.reading(.body, font: ui.replyFont))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            .fixedSize(horizontal: false, vertical: true)
        case .code(let lang, let code):
            CodeBlockView(language: lang, code: code, fontSize: codeFontSize)
        case .table(let rows):
            TableBlockView(rows: rows)
        case .rule:
            Divider().padding(.vertical, 4)
        }
    }
}

enum MDBlock: Hashable {
    case paragraph(String)
    case heading(Int, String)
    case bullet(String, String, Int)
    case quote(String)
    case code(String, String)
    case table([[String]])
    case rule
}

enum MarkdownParser {
    static func inline(_ s: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        guard var result = try? AttributedString(markdown: s, options: options) else { return AttributedString(s) }
        // `src/app.js` in inline code becomes a tappable link to the file.
        for run in result.runs where run.link == nil {
            guard let intent = run.inlinePresentationIntent, intent.contains(.code) else { continue }
            let text = String(result[run.range].characters)
            if let url = fileLink(text) {
                result[run.range].link = url
            }
        }
        return result
    }

    private static let pathRegex = try? NSRegularExpression(pattern: "^[A-Za-z0-9_./@+-]+\\.[A-Za-z0-9]{1,8}$")

    static func fileLink(_ text: String) -> URL? {
        guard text.count <= 160, !text.contains("://"), !text.hasPrefix("."),
              text.contains("/") || text.split(separator: ".").count == 2,
              let regex = pathRegex,
              regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil,
              let first = text.first, !first.isNumber else { return nil }
        let ext = (text as NSString).pathExtension.lowercased()
        // Avoid turning things like `obj.method` or `v1.2` into links.
        let known: Set<String> = ["html", "htm", "css", "js", "mjs", "ts", "tsx", "jsx", "json", "md", "txt", "py", "swift",
                                  "go", "rs", "rb", "php", "java", "kt", "c", "h", "cpp", "hpp", "cs", "sh", "yml", "yaml",
                                  "toml", "xml", "svg", "png", "jpg", "jpeg", "gif", "webp", "pdf", "csv", "sql", "vue",
                                  "svelte", "scss", "sass", "lua", "dart", "ini", "conf", "env", "lock", "gradle", "m", "mm"]
        guard known.contains(ext) else { return nil }
        guard let encoded = text.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return nil }
        return URL(string: encoded)
    }

    private static let orderedRegex = try? NSRegularExpression(pattern: "^(\\d+)[.)]\\s+(.*)$")

    /// A closing fence repeats the opening character at least as many times and has nothing after it,
    /// so a line such as "```swift" inside the block (or inside a longer fence) doesn't end it.
    static func isClosingFence(_ line: String, mark: Character, length: Int) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        let run = trimmed.prefix { $0 == mark }.count
        return run >= length && run == trimmed.count
    }

    static func parse(_ text: String) -> [MDBlock] {
        var blocks: [MDBlock] = []
        var paragraph: [String] = []
        let lines = text.components(separatedBy: "\n")
        var i = 0

        func flush() {
            if !paragraph.isEmpty {
                blocks.append(.paragraph(paragraph.joined(separator: "\n")))
                paragraph = []
            }
        }

        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let indent = (line.prefix { $0 == " " }.count) / 2

            // Fenced code
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                flush()
                let mark: Character = trimmed.hasPrefix("~") ? "~" : "`"
                let length = trimmed.prefix { $0 == mark }.count
                let lang = String(trimmed.dropFirst(length)).trimmingCharacters(in: .whitespaces)
                var code: [String] = []
                i += 1
                while i < lines.count && !isClosingFence(lines[i], mark: mark, length: length) {
                    code.append(lines[i])
                    i += 1
                }
                blocks.append(.code(lang, code.joined(separator: "\n")))
                i += 1
                continue
            }

            if trimmed.isEmpty {
                flush()
                i += 1
                continue
            }

            // Headings
            if trimmed.hasPrefix("#") {
                let hashes = trimmed.prefix { $0 == "#" }.count
                if hashes <= 6, trimmed.dropFirst(hashes).hasPrefix(" ") {
                    flush()
                    blocks.append(.heading(hashes, String(trimmed.dropFirst(hashes)).trimmingCharacters(in: .whitespaces)))
                    i += 1
                    continue
                }
            }

            // Horizontal rule
            if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                flush()
                blocks.append(.rule)
                i += 1
                continue
            }

            // Bullets
            if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("+ ") {
                flush()
                var content = String(trimmed.dropFirst(2))
                var marker = "•"
                if content.hasPrefix("[ ] ") { marker = "☐"; content = String(content.dropFirst(4)) }
                else if content.hasPrefix("[x] ") || content.hasPrefix("[X] ") { marker = "☑︎"; content = String(content.dropFirst(4)) }
                blocks.append(.bullet(marker, content, indent))
                i += 1
                continue
            }

            // Ordered list
            if let regex = orderedRegex,
               let m = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
               let numRange = Range(m.range(at: 1), in: trimmed),
               let restRange = Range(m.range(at: 2), in: trimmed) {
                flush()
                blocks.append(.bullet(String(trimmed[numRange]) + ".", String(trimmed[restRange]), indent))
                i += 1
                continue
            }

            // Quote
            if trimmed.hasPrefix(">") {
                flush()
                var quote: [String] = []
                while i < lines.count {
                    let t = lines[i].trimmingCharacters(in: .whitespaces)
                    guard t.hasPrefix(">") else { break }
                    quote.append(String(t.dropFirst()).trimmingCharacters(in: .whitespaces))
                    i += 1
                }
                blocks.append(.quote(quote.joined(separator: "\n")))
                continue
            }

            // Table
            if trimmed.hasPrefix("|") {
                flush()
                var rows: [[String]] = []
                while i < lines.count {
                    let t = lines[i].trimmingCharacters(in: .whitespaces)
                    guard t.hasPrefix("|") else { break }
                    var cells = t.split(separator: "|", omittingEmptySubsequences: false)
                        .map { $0.trimmingCharacters(in: .whitespaces) }
                    if cells.first == "" { cells.removeFirst() }
                    if cells.last == "" { cells.removeLast() }
                    let isSeparator = cells.allSatisfy { cell in
                        !cell.isEmpty && cell.allSatisfy { $0 == "-" || $0 == ":" }
                    }
                    if !isSeparator { rows.append(cells) }
                    i += 1
                }
                blocks.append(.table(rows))
                continue
            }

            paragraph.append(line)
            i += 1
        }
        flush()
        return blocks
    }
}

struct CodeBlockView: View {
    let language: String
    let code: String
    var fontSize: CGFloat = 13

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(language.isEmpty ? "code" : language)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                CopyButton(text: code)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            Divider().opacity(0.6)

            ScrollView(.horizontal, showsIndicators: false) {
                Text(SyntaxHighlighter.highlight(code, language: language))
                    .font(.system(size: fontSize, design: .monospaced))
                    .lineSpacing(2)
                    .textSelection(.enabled)
                    .padding(12)
            }
        }
        .background(Color.codeBackground, in: RoundedRectangle(cornerRadius: Radius.surface))
        .overlay(
            RoundedRectangle(cornerRadius: Radius.surface)
                .stroke(Color.primary.opacity(0.07), lineWidth: 0.5)
        )
    }
}

struct TableBlockView: View {
    let rows: [[String]]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    GridRow {
                        ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                            Text(MarkdownParser.inline(cell))
                                .font(index == 0 ? .subheadline.weight(.semibold) : .subheadline)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .frame(minWidth: 60, alignment: .leading)
                        }
                    }
                    .background(index == 0 ? Color.secondary.opacity(0.12) : (index % 2 == 0 ? Color.secondary.opacity(0.05) : Color.clear))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: Radius.surface))
            .overlay(RoundedRectangle(cornerRadius: Radius.surface).stroke(Color.secondary.opacity(0.2), lineWidth: 0.5))
        }
    }
}
