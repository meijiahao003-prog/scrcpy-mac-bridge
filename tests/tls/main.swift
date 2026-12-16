import Foundation

// Optional, explicit integration check against the operator's own paired phone.
func verify() -> Int32 {
    let args = CommandLine.arguments
    guard args.count == 2 || (args.count == 3 && args[2] == "reject") else {
        print("Usage: verify <paired-phone-private-IPv4> [reject]")
        return 2
    }
    guard let id = TunnelTrust.identity(), let original = TunnelTrust.phonePin() else {
        print("Local identity or USB enrollment missing")
        return 3
    }
    let reject = args.count == 3
    let pin = reject ? String(repeating: "0", count: 64) : original
    guard let tunnel = SecurePipe(address: args[1], identity: id, phonePin: pin) else {
        print("Could not initialize local listener")
        return 4
    }
    let adb = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Applications/scrcpy 无线投屏.app/Contents/MacOS/adb")
    func call(_ arguments: String...) -> String? {
        let task = Process(), out = Pipe()
        task.executableURL = adb
        task.arguments = arguments
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = out
        task.standardError = FileHandle.nullDevice
        var env = ProcessInfo.processInfo.environment
        for key in ["ANDROID_SERIAL","ADB_SERVER_SOCKET","ANDROID_ADB_SERVER_PORT","ANDROID_ADB_SERVER_ADDRESS"] {
            env.removeValue(forKey: key)
        }
        task.environment = env
        do { try task.run() } catch { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        return task.terminationStatus == 0 ? String(decoding:data, as:UTF8.self)
            .trimmingCharacters(in:.whitespacesAndNewlines) : nil
    }
    defer {
        tunnel.stop()
        _ = call("disconnect", tunnel.endpoint)
    }
    guard call("version") != nil else { print("Installed adb unavailable"); return 5 }
    _ = call("connect",tunnel.endpoint)
    Thread.sleep(forTimeInterval:1)
    if reject {
        print(tunnel.active ? "Unexpected connection" : "No usable channel. Confirm the positive control too.")
        return tunnel.active ? 1 : 0
    }
    guard tunnel.active, let sdk = call("-s",tunnel.endpoint,"shell","getprop","ro.build.version.sdk"),
          Int(sdk) != nil, tunnel.active else { print("Connection failed"); return 1 }
    print("Paired channel verified. Android API \(sdk).")
    return 0
}

exit(verify())
