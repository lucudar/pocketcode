import SwiftUI

/// Lightweight regex-based highlighter. Good enough for reading code on a phone.
enum SyntaxHighlighter {
    private static let keywords: [String] = [
        // shared / C-family
        "if", "else", "for", "while", "do", "switch", "case", "default", "break", "continue", "return",
        "func", "function", "fn", "def", "class", "struct", "enum", "interface", "protocol", "extension",
        "import", "from", "export", "package", "module", "use", "using", "namespace", "include",
        "let", "var", "const", "val", "static", "final", "public", "private", "protected", "internal", "open",
        "fileprivate", "override", "mutating", "async", "await", "throws", "throw", "try", "catch", "finally",
        "guard", "defer", "in", "is", "as", "new", "delete", "this", "self", "Self", "super", "init", "deinit",
        "true", "false", "nil", "null", "None", "True", "False", "undefined", "void",
        "typeof", "instanceof", "extends", "implements", "where", "lambda", "yield", "with", "pass", "raise",
        "except", "elif", "and", "or", "not", "async", "match", "impl", "trait", "pub", "mut", "ref",
        "type", "typealias", "associatedtype", "some", "any", "go", "chan", "select", "map", "range",
        "abstract", "sealed", "data", "object", "companion", "when", "fun", "inline", "suspend",
        "int", "float", "double", "bool", "char", "string", "long", "short", "unsigned", "signed",
    ]

    private static let hashCommentLanguages: Set<String> = [
        "py", "python", "rb", "ruby", "sh", "bash", "zsh", "shell", "yaml", "yml", "toml", "r",
        "pl", "perl", "make", "makefile", "dockerfile", "conf", "ini", "ex", "exs", "elixir", "gitignore", "env",
    ]

    private static func regex(_ pattern: String, _ options: NSRegularExpression.Options = []) -> NSRegularExpression? {
        try? NSRegularExpression(pattern: pattern, options: options)
    }

    private static let keywordRegex = regex("\\b(?:" + keywords.joined(separator: "|") + ")\\b")
    private static let typeRegex = regex("\\b[A-Z][A-Za-z0-9_]*\\b")
    private static let numberRegex = regex("\\b(?:0x[0-9a-fA-F]+|\\d+(?:\\.\\d+)?)\\b")
    private static let attributeRegex = regex("(?:@|#)[A-Za-z_][A-Za-z0-9_]*")
    private static let stringRegex = regex(#""(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*'|`(?:\\.|[^`\\])*`"#)
    private static let slashCommentRegex = regex(#"//[^\n]*|/\*[\s\S]*?\*/|<!--[\s\S]*?-->"#)
    private static let hashCommentRegex = regex(#"(?m)(?:^|\s)#[^\n]*"#)

    static func language(forFile name: String) -> String {
        let lower = name.lowercased()
        if lower == "makefile" || lower == "dockerfile" { return lower }
        return (name as NSString).pathExtension.lowercased()
    }

    static func highlight(_ code: String, language: String) -> AttributedString {
        var out = AttributedString(code)
        guard code.utf16.count < 80_000 else { return out }

        let lang = language.lowercased()
        if ["md", "markdown", "txt", "text", "plain", ""].contains(lang) && !code.contains("{") {
            return out
        }

        let nsRange = NSRange(code.startIndex..., in: code)

        func paint(_ regex: NSRegularExpression?, _ color: Color) {
            guard let regex else { return }
            regex.enumerateMatches(in: code, options: [], range: nsRange) { match, _, _ in
                guard let match,
                      let r = Range(match.range, in: code),
                      let ar = Range(r, in: out) else { return }
                out[ar].foregroundColor = color
            }
        }

        paint(numberRegex, Palette.number)
        paint(typeRegex, Palette.type)
        paint(keywordRegex, Palette.keyword)
        if !hashCommentLanguages.contains(lang) {
            paint(attributeRegex, Palette.attribute)
        }
        paint(stringRegex, Palette.string)
        if hashCommentLanguages.contains(lang) {
            paint(hashCommentRegex, Palette.comment)
        } else {
            paint(slashCommentRegex, Palette.comment)
        }
        return out
    }
}
