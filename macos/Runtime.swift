import CryptoKit
import Darwin
import Foundation

/// The app ships without upstream executables. Only explicit setup can use the network.
enum MirrorRuntime {
    static let folder = TunnelTrust.home.appendingPathComponent("runtime-v5.1", isDirectory: true)
    private static let source = "https://github.com/Genymobile/scrcpy/releases/download/v5.1/scrcpy-macos-aarch64-v5.1.tar.gz"
    private static let archiveBytes = 12_909_236
    private static let archiveSHA = "7b7a3323ab4936bcfee60b4312c58406a8367339f528f5d3a0b871798a8eaa26"

    // SHA-256 of the complete contents of these seven files in this order.
    // Check each size independently so the file boundaries are authenticated too.
    private static let contentsSHA = "2d423999bd1607f4f2179b517e55579974645fbbcd1be1e1fc36b982340f37c8"
    private static let layout = [
        ("LICENSE", 11_387), ("adb", 19_762_128), ("disconnected.png", 4_703),
        ("scrcpy", 9_674_104), ("scrcpy-server", 734_514), ("scrcpy.1", 25_777), ("scrcpy.png", 6_530)
    ]
    private static let files = FileManager.default
    private static let restricted: [FileAttributeKey: Any] = [.posixPermissions: 0o700]

    private enum Failure: String, LocalizedError {
        case storage = "无法写入日曜的本机工具目录。请检查可用空间和目录权限后重试。"
        case download = "下载 scrcpy 失败。请检查 GitHub 连接，或选择已下载的官方 Apple Silicon 压缩包。"
        case archive = "无法核对压缩包。请重新下载未解压的官方 scrcpy-macos-aarch64-v5.1.tar.gz。"
        case unpack = "解压或工具完整性检查失败。请检查可用空间，重新选择官方压缩包。"
        var errorDescription: String? { rawValue }
    }

    private static func ownedDirectory(_ url: URL) -> Bool {
        var info = stat()
        return lstat(url.path, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR &&
            info.st_uid == geteuid() && info.st_mode & 0o022 == 0
    }

    private static func regular(_ url: URL, bytes: Int, installed: Bool = false) -> Bool {
        var info = stat()
        guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_size == bytes else { return false }
        return !installed || (info.st_uid == geteuid() && info.st_mode & 0o022 == 0 && info.st_nlink == 1)
    }

    private static func hex(_ digest: SHA256.Digest) -> String {
        digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func verified(_ dir: URL) -> Bool {
        guard ownedDirectory(dir), let names = try? files.contentsOfDirectory(atPath: dir.path),
              Set(names) == Set(layout.map { $0.0 }) else { return false }
        var hash = SHA256()
        for (name, size) in layout {
            let url = dir.appendingPathComponent(name)
            guard regular(url, bytes: size, installed: true),
                  let data = try? Data(contentsOf: url), data.count == size else { return false }
            if (name == "adb" || name == "scrcpy") && !files.isExecutableFile(atPath: url.path) { return false }
            hash.update(data: data)
        }
        return hex(hash.finalize()) == contentsSHA
    }

    static var ready: Bool { ownedDirectory(TunnelTrust.home) && verified(folder) }

    private static func run(_ path: String, _ arguments: [String], onError failure: Failure) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.environment = ["PATH": "/usr/bin:/bin", "LC_ALL": "C"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { throw failure }
        process.waitUntilExit()
        guard process.terminationReason == .exit, process.terminationStatus == 0 else { throw failure }
    }

    /// Call on a worker queue. Only pass nil after the user agrees to download.
    static func prepare(archive: URL?) throws {
        if ready { return }
        let root = TunnelTrust.home
        let stage = root.appendingPathComponent("setup-" + UUID().uuidString, isDirectory: true)
        do {
            try files.createDirectory(at: root, withIntermediateDirectories: true, attributes: restricted)
            guard ownedDirectory(root) else { throw Failure.storage }
            try files.createDirectory(at: stage, withIntermediateDirectories: false, attributes: restricted)
        } catch { throw Failure.storage }
        defer { try? files.removeItem(at: stage) }

        // Hash and unpack the same private copy, even when importing from a removable volume.
        let input = stage.appendingPathComponent("upstream.tar.gz")
        if let archive {
            guard archive.isFileURL, regular(archive, bytes: archiveBytes) else { throw Failure.archive }
            do { try files.copyItem(at: archive, to: input) } catch { throw Failure.archive }
        } else {
            try run("/usr/bin/curl", ["--disable", "--fail", "--silent", "--location", "--max-redirs", "5",
                "--proto", "=https", "--proto-redir", "=https", "--connect-timeout", "15", "--max-time", "180",
                "--max-filesize", String(archiveBytes), "--output", input.path, source], onError: .download)
        }
        guard regular(input, bytes: archiveBytes), let data = try? Data(contentsOf: input),
              hex(SHA256.hash(data: data)) == archiveSHA else { throw Failure.archive }
        try run("/usr/bin/tar", ["-xzf", input.path, "-C", stage.path], onError: .unpack)
        let extracted = stage.appendingPathComponent("scrcpy-macos-aarch64-v5.1", isDirectory: true)
        guard verified(extracted) else { throw Failure.unpack }
        do { try files.setAttributes(restricted, ofItemAtPath: extracted.path) } catch { throw Failure.storage }

        // Stage on the same volume. Exchange only our cache and never follow a redirected target.
        let flags = ownedDirectory(folder) ? RENAME_SWAP : RENAME_EXCL
        guard renamex_np(extracted.path, folder.path, UInt32(flags)) == 0 || ready else { throw Failure.storage }
    }
}
