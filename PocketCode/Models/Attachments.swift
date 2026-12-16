import Foundation
import UIKit
import UniformTypeIdentifiers

/// A photo or file picked in the composer, not yet sent.
struct PendingAttachment: Identifiable, Equatable {
    let id = UUID().uuidString
    var name: String
    var mime: String
    var data: Data
    var isImage: Bool
    var thumbnail: UIImage?

    static func == (a: PendingAttachment, b: PendingAttachment) -> Bool { a.id == b.id }

    /// Photos are downscaled so they stay within what vision models accept.
    static func image(_ image: UIImage, name: String = "photo.jpg") -> PendingAttachment? {
        let maxSide: CGFloat = 1568
        let size = image.size
        let scale = min(1, maxSide / max(size.width, size.height, 1))
        let target = CGSize(width: max(1, size.width * scale), height: max(1, size.height * scale))
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let resized = UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        guard let data = resized.jpegData(compressionQuality: 0.85) else { return nil }
        let thumbSide: CGFloat = 160
        let tScale = min(1, thumbSide / max(target.width, target.height))
        let tSize = CGSize(width: target.width * tScale, height: target.height * tScale)
        let thumb = UIGraphicsImageRenderer(size: tSize, format: format).image { _ in
            resized.draw(in: CGRect(origin: .zero, size: tSize))
        }
        var fileName = (name as NSString).deletingPathExtension
        if fileName.isEmpty { fileName = "photo" }
        return PendingAttachment(name: fileName + ".jpg", mime: "image/jpeg", data: data, isImage: true, thumbnail: thumb)
    }

    static func file(at url: URL) throws -> PendingAttachment {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        guard data.count <= 20_000_000 else {
            throw LLMError(message: "Файл «\(url.lastPathComponent)» больше 20 МБ")
        }
        let type = UTType(filenameExtension: url.pathExtension)
        let mime = type?.preferredMIMEType ?? "application/octet-stream"
        if let type, type.conforms(to: .image), let image = UIImage(data: data),
           let pending = PendingAttachment.image(image, name: url.lastPathComponent) {
            return pending
        }
        return PendingAttachment(name: url.lastPathComponent, mime: mime, data: data, isImage: false, thumbnail: nil)
    }
}

enum AttachmentStore {
    static let folder = ".pocketcode/attachments"

    static func save(_ pending: PendingAttachment, root: URL) throws -> Attachment {
        let dir = root.appendingPathComponent(folder, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let safe = pending.name.replacingOccurrences(of: "/", with: "_")
        let name = String(UUID().uuidString.prefix(6)) + "-" + safe
        try pending.data.write(to: dir.appendingPathComponent(name), options: .atomic)
        return Attachment(name: pending.name, mime: pending.mime, path: folder + "/" + name,
                          size: pending.data.count, isImage: pending.isImage)
    }

    static func url(_ attachment: Attachment, root: URL) -> URL {
        root.appendingPathComponent(attachment.path)
    }

    /// Text content when the file is readable as UTF-8 text and not huge.
    static func text(_ attachment: Attachment, root: URL) -> String? {
        guard !attachment.isImage, attachment.size <= 400_000,
              let data = try? Data(contentsOf: url(attachment, root: root)),
              !data.prefix(8000).contains(0) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func base64(_ attachment: Attachment, root: URL) -> String? {
        (try? Data(contentsOf: url(attachment, root: root)))?.base64EncodedString()
    }
}

/// One command in the chat's terminal, run by the user or by the agent.
struct TerminalEntry: Identifiable, Hashable {
    let id = UUID().uuidString
    var command: String
    var output: String = ""
    var exitCode: Int?
    var running = true
    var byAgent: Bool
    var cwd: String?
}
