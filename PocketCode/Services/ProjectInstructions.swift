import Foundation

/// A loaded instructions file. Failed reads/saves never become an empty or "saved" document.
struct ProjectInstructions {
    let url: URL
    private(set) var text: String
    private(set) var encoding: String.Encoding
    private var savedData: Data?

    static func load(_ url: URL) throws -> ProjectInstructions {
        let data = try dataIfPresent(url)
        let file = try data.map(TextFile.decode) ?? TextFile(text: "", encoding: .utf8)
        return ProjectInstructions(url: url, text: file.text, encoding: file.encoding, savedData: data)
    }

    mutating func save(_ newText: String) throws {
        // The agent or Files app can edit AGENTS.md while this screen is open.
        guard try Self.dataIfPresent(url) == savedData else {
            throw TextFile.Failure("AGENTS.md изменён вне редактора. Закройте и откройте инструкции заново, чтобы не затереть изменения.")
        }
        let newData: Data?
        if newText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if savedData != nil { try FileManager.default.removeItem(at: url) }
            newData = nil
        } else {
            let data = try TextFile.encode(newText, encoding: encoding)
            try data.write(to: url, options: .atomic)
            newData = data
        }
        // Advance the saved state only after the filesystem operation succeeded.
        text = newText
        savedData = newData
    }

    private static func dataIfPresent(_ url: URL) throws -> Data? {
        do {
            return try Data(contentsOf: url)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        }
    }
}
