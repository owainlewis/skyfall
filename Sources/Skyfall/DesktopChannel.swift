import CryptoKit
import Foundation

/// A pair of local FIFOs. No listener on the network, task files or transcript history.
/// Only the same login can enter the private directory. Use one desktop reader per session.
final class DesktopChannel {
    let id: UUID
    private let folder: String
    private let key: SymmetricKey
    private var lock: Int32 = -1
    private var input: Int32 = -1
    private var output: Int32 = -1
    private var buffer = Data()
    private var owner = false
    private static let invalid = Failure("Skyfall session unavailable. Pair again from Skyfall.")

    init(id: UUID = UUID(), host: Bool) throws {
        self.id = id
        let secret = Data(id.uuidString.utf8)
        key = SymmetricKey(data: SHA256.hash(data: secret))
        let name = SHA256.hash(data: Data("path".utf8) + secret).map { String(format: "%02x", $0) }.joined()
        folder =
            FileManager.default.temporaryDirectory.appendingPathComponent(
                "skyfall-" + name
            ).path
        if host {
            guard mkdir(folder, 0o700) == 0 else { throw Self.invalid }
            owner = true
        }
        var info = stat()
        guard lstat(folder, &info) == 0, info.st_uid == getuid(), info.st_mode == S_IFDIR | 0o700
        else { throw Self.invalid }
        func pipe(_ file: String) throws -> Int32 {
            let path = folder + "/" + file
            if host && mkfifo(path, 0o600) != 0 { throw Self.invalid }
            let fd = open(path, O_RDWR | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW)
            var status = stat()
            guard fd >= 0, fstat(fd, &status) == 0, status.st_uid == getuid(),
                status.st_mode == S_IFIFO | 0o600
            else {
                if fd >= 0 { close(fd) }
                throw Self.invalid
            }
            return fd
        }
        input = try pipe(host ? "in" : "out")
        output = try pipe(host ? "out" : "in")
        if !host {
            lock = open(folder, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
            guard lock >= 0, flock(lock, LOCK_EX | LOCK_NB) == 0 else { throw Self.invalid }
        }
    }

    deinit {
        if lock >= 0 { close(lock) }
        if input >= 0 { close(input) }
        if output >= 0 { close(output) }
        if owner {
            unlink(folder + "/in")
            unlink(folder + "/out")
            rmdir(folder)
        }
    }

    private func send(_ line: String) throws {
        let sealed = try AES.GCM.seal(Data(line.utf8), using: key, authenticating: Data([owner ? 1 : 0]))
        guard let encrypted = sealed.combined else { throw Self.invalid }
        let data = encrypted.base64EncodedData() + Data([10])
        guard data.count <= 4096,
            data.withUnsafeBytes({ write(output, $0.baseAddress, $0.count) }) == data.count
        else { throw Self.invalid }
    }

    private func readLine() throws -> String? {
        if !buffer.contains(10) {
            var bytes = [UInt8](repeating: 0, count: 4096)
            let count = read(input, &bytes, bytes.count)
            guard count > 0 else {
                if count < 0 && errno == EAGAIN { return nil }
                throw Self.invalid
            }
            buffer.append(contentsOf: bytes.prefix(count))
        }
        guard buffer.count <= 8192 else { throw Self.invalid }
        guard let end = buffer.firstIndex(of: 10) else { return nil }
        defer { buffer.removeSubrange(...end) }
        guard let data = Data(base64Encoded: buffer[..<end]) else { throw Self.invalid }
        let clear = try AES.GCM.open(
            AES.GCM.SealedBox(combined: data), using: key,
            authenticating: Data([owner ? 0 : 1]))
        return String(decoding: clear, as: UTF8.self)
    }

    func respond(_ handler: ([String]) -> String) throws {
        guard let line = try readLine() else { return }
        let parts = line.split(separator: " ").map(String.init)
        guard let tag = parts.first, UUID(uuidString: tag) != nil else { throw Self.invalid }
        try send(tag + " " + handler(Array(parts.dropFirst())))
    }

    static func request(_ args: [String]) throws -> String {
        guard (2...5).contains(args.count), let id = UUID(uuidString: args[0]),
            args.dropFirst().allSatisfy({ ComputerUse.validID($0) })
        else { throw invalid }
        let channel = try DesktopChannel(id: id, host: false)
        let deadline = ContinuousClock.now.advanced(by: .seconds(25))
        repeat {
            let tag = UUID().uuidString + " "
            try channel.send(tag + args.dropFirst().joined(separator: " "))
            let until = ContinuousClock.now.advanced(by: .seconds(3))
            while true {
                guard ContinuousClock.now < until else { throw invalid }
                if let line = try channel.readLine() {
                    guard line.hasPrefix(tag) else { continue }
                    let result = String(line.dropFirst(tag.count))
                    if result != "waiting" || ContinuousClock.now >= deadline { return result }
                    Thread.sleep(forTimeInterval: 0.4)
                    break
                }
                Thread.sleep(forTimeInterval: 0.04)
            }
        } while true
    }
}
