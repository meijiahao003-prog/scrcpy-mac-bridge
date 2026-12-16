import Foundation

// Compile with macos/Runtime.swift alone. No phone, network, app data or signing key.
enum TunnelTrust {
    static let home = FileManager.default.temporaryDirectory
        .appendingPathComponent("mirror runtime " + UUID().uuidString, isDirectory: true)
}

let files = FileManager.default
let root = TunnelTrust.home
let folder = MirrorRuntime.folder
guard CommandLine.arguments.count == 2 else {
    print("Usage: runtime-test scrcpy-macos-aarch64-v5.1.tar.gz")
    exit(2)
}
try files.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
defer { try? files.removeItem(at: root) }
let original = URL(fileURLWithPath: CommandLine.arguments[1])
let bad = root.appendingPathComponent("damaged.tar.gz")
var damaged = try Data(contentsOf: original)
damaged[damaged.count / 2] ^= 1
try damaged.write(to: bad)

func expectFailure(_ archive: URL) {
    do { try MirrorRuntime.prepare(archive: archive) }
    catch { precondition(!error.localizedDescription.isEmpty); return }
    fatalError("Unexpected successful setup")
}

precondition(!MirrorRuntime.ready)
expectFailure(bad)
precondition(!files.fileExists(atPath: folder.path))
try MirrorRuntime.prepare(archive: original)
precondition(MirrorRuntime.ready)
let tool = folder.appendingPathComponent("scrcpy")
var bytes = try Data(contentsOf: tool)
bytes[0] ^= 1
try bytes.write(to: tool)
precondition(!MirrorRuntime.ready)
expectFailure(bad)
precondition(!MirrorRuntime.ready)
try MirrorRuntime.prepare(archive: original)
precondition(MirrorRuntime.ready)

let adb = folder.appendingPathComponent("adb")
try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: adb.path)
precondition(!MirrorRuntime.ready)
try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: adb.path)
precondition(MirrorRuntime.ready)
let other = root.appendingPathComponent("other")
try files.moveItem(at: adb, to: other)
try files.createSymbolicLink(at: adb, withDestinationURL: other)
precondition(!MirrorRuntime.ready)
try MirrorRuntime.prepare(archive: original)
precondition(MirrorRuntime.ready && files.fileExists(atPath: other.path))

let saved = root.appendingPathComponent("saved")
try files.moveItem(at: folder, to: saved)
try files.createSymbolicLink(at: folder, withDestinationURL: saved)
precondition(!MirrorRuntime.ready)
expectFailure(original)
let remaining = try files.contentsOfDirectory(atPath: root.path)
precondition(!remaining.contains { $0.hasPrefix("setup-") })
print("Runtime import, integrity, repair, permissions, symlink and cleanup checks passed.")
