import Foundation
import CryptoKit
import Citadel
import NIOCore
import NIOSSH

/// Trust-on-first-use host keys: the first key a server presents is remembered,
/// and a different key later is refused (it could be someone in the middle).
enum SSHKnownHosts {
    private static func storageKey(_ id: String) -> String { "ssh.knownhost.\(id)" }

    static func key(_ id: String) -> String? { UserDefaults.standard.string(forKey: storageKey(id)) }
    static func trust(_ id: String, key: String) { UserDefaults.standard.set(key, forKey: storageKey(id)) }
    static func forget(_ id: String) { UserDefaults.standard.removeObject(forKey: storageKey(id)) }

    /// SHA256 fingerprint in the same form `ssh-keygen -lf` prints.
    static func fingerprint(_ openSSHKey: String) -> String {
        let parts = openSSHKey.split(separator: " ")
        guard parts.count >= 2, let data = Data(base64Encoded: String(parts[1])) else { return openSSHKey }
        let digest = SHA256.hash(data: data)
        let b64 = Data(digest).base64EncodedString().replacingOccurrences(of: "=", with: "")
        return "SHA256:\(b64)"
    }
}

struct HostKeyMismatch: LocalizedError {
    var errorDescription: String? {
        "Ключ сервера изменился с прошлого подключения. Если вы переустанавливали сервер, сбросьте ключ в настройках хоста; иначе соединение может быть перехвачено."
    }
}

private final class TOFUValidator: NIOSSHClientServerAuthenticationDelegate, @unchecked Sendable {
    let hostID: String
    init(hostID: String) { self.hostID = hostID }

    func validateHostKey(hostKey: NIOSSHPublicKey, validationCompletePromise: EventLoopPromise<Void>) {
        let presented = String(openSSHPublicKey: hostKey)
        if let known = SSHKnownHosts.key(hostID) {
            if known == presented {
                validationCompletePromise.succeed(())
            } else {
                validationCompletePromise.fail(HostKeyMismatch())
            }
        } else {
            SSHKnownHosts.trust(hostID, key: presented)
            validationCompletePromise.succeed(())
        }
    }
}

struct ShellResult {
    var output: String
    var exitCode: Int
    var cwd: String
}

/// One SSH connection with a remembered working directory. Commands run non-interactively.
actor SSHTerminal {
    let host: SSHHostConfig
    private let secret: String?
    private let passphrase: String?
    private var client: SSHClient?
    private(set) var cwd: String?

    init(host: SSHHostConfig, secret: String?, passphrase: String?) {
        self.host = host
        self.secret = secret
        self.passphrase = passphrase
    }

    private func authMethod() throws -> SSHAuthenticationMethod {
        guard let secret, !secret.isEmpty else {
            throw LLMError(message: host.auth == .password ? "Не задан пароль для \(host.name)" : "Не задан ключ для \(host.name)")
        }
        switch host.auth {
        case .password:
            return .passwordBased(username: host.username, password: secret)
        case .key:
            let pass = passphrase.flatMap { $0.isEmpty ? nil : Data($0.utf8) }
            if let key = try? Curve25519.Signing.PrivateKey(sshEd25519: secret, decryptionKey: pass) {
                return .ed25519(username: host.username, privateKey: key)
            }
            if let key = try? Insecure.RSA.PrivateKey(sshRsa: secret, decryptionKey: pass) {
                return .rsa(username: host.username, privateKey: key)
            }
            throw LLMError(message: "Не удалось прочитать ключ. Поддерживаются ключи OpenSSH: ed25519 и RSA.")
        }
    }

    func connect() async throws {
        if client != nil { return }
        do {
            client = try await SSHClient.connect(
                host: host.host,
                port: host.port,
                authenticationMethod: try authMethod(),
                hostKeyValidator: .custom(TOFUValidator(hostID: host.id)),
                reconnect: .never
            )
        } catch let e as HostKeyMismatch {
            throw e
        } catch let e as LLMError {
            throw e
        } catch {
            throw LLMError(message: "Не удалось подключиться к \(host.address): \(Self.describe(error))")
        }
        if cwd == nil {
            cwd = try? await run("pwd", timeout: 15).cwd
        }
    }

    func disconnect() async {
        try? await client?.close()
        client = nil
    }

    func run(_ command: String, timeout: Int = 120) async throws -> ShellResult {
        try await connect()
        guard let client else { throw LLMError(message: "Нет соединения") }
        let marker = "__PC_" + UUID().uuidString.prefix(8) + "__"
        let script = Self.makeScript(command, cwd: cwd, marker: marker)

        let buffer: ByteBuffer
        do {
            buffer = try await withThrowingTaskGroup(of: ByteBuffer.self) { group in
                group.addTask { try await client.executeCommand(script, maxResponseSize: 4_000_000) }
                group.addTask {
                    try await Task.sleep(nanoseconds: UInt64(max(5, timeout)) * 1_000_000_000)
                    throw LLMError(message: "Команда не завершилась за \(timeout) с (она может продолжать работать на сервере)")
                }
                defer { group.cancelAll() }
                guard let first = try await group.next() else { throw LLMError(message: "Нет ответа") }
                return first
            }
        } catch let e as LLMError {
            throw e
        } catch {
            // The connection probably dropped: reconnect on the next command.
            try? await client.close()
            self.client = nil
            throw LLMError(message: "Соединение с \(host.address) прервано: \(Self.describe(error))")
        }

        let result = Self.parseResult(String(buffer: buffer), marker: marker, cwd: cwd)
        cwd = result.cwd
        return result
    }

    /// Plain sh, kept separate so its safety guard can be tested without an SSH server.
    static func makeScript(_ command: String, cwd: String?, marker: String) -> String {
        var script = ""
        if let cwd {
            // Abort only this command; the marker resets cwd to the login directory
            // so both the agent and the human terminal can explicitly cd elsewhere next.
            let error = "Не удалось перейти в папку \(cwd). Команда не выполнена. Текущая папка сброшена на:"
            script += "if ! cd \(Self.quote(cwd)) 2>/dev/null; then\nprintf '%s\\n' \(Self.quote(error)) \"$(pwd)\"\nprintf '\\n\(marker)%s|%s\\n' '1' \"$(pwd)\"\nexit 1\nfi\n"
        }
        script += "{\n\(command)\n} 2>&1 </dev/null\n__pc=$?\nprintf '\\n\(marker)%s|%s\\n' \"$__pc\" \"$(pwd)\"\n"
        return script
    }

    static func parseResult(_ response: String, marker: String, cwd: String?) -> ShellResult {
        var text = response
        var exitCode = 0
        var newCwd = cwd ?? "~"
        if let range = text.range(of: "\n" + marker, options: .backwards) {
            let tail = text[range.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
            let parts = tail.split(separator: "|", maxSplits: 1)
            exitCode = Int(parts.first ?? "0") ?? 0
            if parts.count > 1 { newCwd = String(parts[1]) }
            text = String(text[..<range.lowerBound])
        }
        return ShellResult(output: text, exitCode: exitCode, cwd: newCwd)
    }

    private static func quote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func describe(_ error: Error) -> String {
        let text = String(describing: error)
        if text.lowercased().contains("auth") { return "неверный логин, пароль или ключ" }
        return text.count > 200 ? String(text.prefix(200)) : text
    }
}
