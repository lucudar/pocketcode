import Foundation

/// Lossless text codec shared by file editors and workspace tools.
/// Single-byte detection is intentionally conservative; saves never silently replace characters.
struct TextFile {
    let text: String
    let encoding: String.Encoding

    struct Failure: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }

    static func encode(_ text: String, encoding: String.Encoding) throws -> Data {
        guard let data = text.data(using: encoding, allowLossyConversion: false),
              let decoded = String(data: data, encoding: encoding),
              // Foundation strips a UTF-8 BOM; compare using Swift's byte-preserving decoder.
              (encoding == .utf8 ? String(decoding: data, as: UTF8.self) : decoded)
                .unicodeScalars.elementsEqual(text.unicodeScalars) else {
            throw Failure("Текст нельзя сохранить без потерь в исходной кодировке. Файл не изменён.")
        }
        return data
    }

    static func read(_ url: URL) throws -> TextFile {
        try decode(Data(contentsOf: url))
    }

    static func decode(_ data: Data) throws -> TextFile {
        if data.count > 8_000_000 { throw Failure("Файл слишком большой (\(data.count / 1024) КБ)") }
        if data.prefix(8000).contains(0) { throw Failure("Это бинарный файл, его нельзя открыть как текст.") }
        let file: TextFile
        if String(data: data, encoding: .utf8) != nil {
            // Unlike Foundation's initializer, this retains a BOM for edits and undo.
            file = TextFile(text: String(decoding: data, as: UTF8.self), encoding: .utf8)
        } else {
            // 0x98 is undefined in CP1251. Never silently reinterpret damaged Cyrillic
            // as Latin-1 or accept a decoder's replacement character.
            guard !data.contains(0x98) else {
                throw Failure("Не удалось определить кодировку: недопустимый байт 0x98. Файл не изменён.")
            }
            // These single-byte encodings overlap. Require a whole Cyrillic word,
            // not a lone accented character (e.g. Latin-1 café would become cafй).
            let cp1251 = String(data: data, encoding: .windowsCP1251)
            let word = #"(?<![A-Za-zА-Яа-яЁё])[А-Яа-яЁё]{2,}(?![A-Za-zА-Яа-яЁё])"#
            let encoding: String.Encoding = cp1251?.range(of: word, options: .regularExpression) != nil
                ? .windowsCP1251 : .isoLatin1
            guard let text = String(data: data, encoding: encoding) else {
                throw Failure("Не удалось прочитать файл без потерь в исходной кодировке.")
            }
            file = TextFile(text: text, encoding: encoding)
        }
        guard try Self.encode(file.text, encoding: file.encoding) == data else {
            throw Failure("Декодирование в исходной кодировке изменяет байты. Файл не изменён.")
        }
        return file
    }
}
