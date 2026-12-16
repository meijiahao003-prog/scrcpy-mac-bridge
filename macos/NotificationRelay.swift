import Foundation
import CryptoKit
import Darwin

final class NotificationRelay {
    private let worker = DispatchQueue(label:"local.scrcpy.notifications")
    private let lock = NSLock()
    private var ended = false
    private var fd: Int32 = -1
    private var running: Bool { lock.lock(); defer { lock.unlock() }; return !ended }
    private static let target = "localabstract:local.scrcpy.phone.alerts.v1"
    private enum RelayError: Error { case closed, invalid }
    func stop() {
        lock.lock()
        ended = true
        if fd >= 0 { _ = shutdown(fd,SHUT_RDWR) }
        lock.unlock()
    }

    func start(_ id: String, status: @escaping (String) -> Void, receive: @escaping (PhoneNotice) -> Void) {
        worker.async {
            let file = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support/local.scrcpy.mirror.wifi/pair.p256")
            guard let raw = try? Data(contentsOf:file), raw.count == 32,
                  let privateKey = try? P256.KeyAgreement.PrivateKey(rawRepresentation:raw)
            else { status("找不到本机配对密钥"); return }
            var delay = 2
            while self.running {
                // The app owns TLS reconnection. The relay can retry its own socket
                // or temporarily use the verified cable, never create a second TLS pipe.
                let current: String?
                if id.hasPrefix("127.0.0.1:") {
                    current = SecureLink.shared.ready(id) ? id : verifiedCable()
                } else {
                    current = verifiedCable() == id ? id : nil
                }
                if let current = current, self.running {
                    self.open(current, privateKey, { message in
                        delay = 2
                        status(current == id ? message : message + (current.hasPrefix("127.0.0.1:") ? " · 加密 Wi-Fi" : " · USB"))
                    }, receive)
                }
                guard self.running else { break }
                status("等待手机重新连接")
                for _ in 0..<(delay*4) {
                    guard self.running else { return }
                    Thread.sleep(forTimeInterval:0.25)
                }
                delay = min(30,delay*2)
            }
        }
    }
    private func open(_ id: String,_ privateKey: P256.KeyAgreement.PrivateKey,
                      _ status:(String)->Void,_ receive:(PhoneNotice)->Void) {
        let output = adb("-s",id,"forward","tcp:0",Self.target)
        guard let port = UInt16(output), port > 0 else { return }
        let local = "tcp:\(port)"
        defer {
            // Remove only this session's dynamically allocated adb forward.
            adb("-s",id,"forward","--remove",local)
        }
        guard running else { return }
        let sock = socket(AF_INET,SOCK_STREAM,0)
        guard sock >= 0 else { return }
        lock.lock()
        fd = sock
        lock.unlock()
        defer {
            lock.lock()
            fd = -1
            Darwin.close(sock)
            lock.unlock()
        }
        guard running else { return }
        var flag: Int32 = 1
        setsockopt(sock,SOL_SOCKET,SO_NOSIGPIPE,&flag,socklen_t(MemoryLayout.size(ofValue:flag)))
        var timeout = timeval(tv_sec:14,tv_usec:0)
        setsockopt(sock,SOL_SOCKET,SO_RCVTIMEO,&timeout,socklen_t(MemoryLayout.size(ofValue:timeout)))
        setsockopt(sock,SOL_SOCKET,SO_SNDTIMEO,&timeout,socklen_t(MemoryLayout.size(ofValue:timeout)))
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let result = withUnsafePointer(to:&address) {
            $0.withMemoryRebound(to:sockaddr.self,capacity:1) { Darwin.connect(sock,$0,socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard result == 0 else { return }
        do {
            var input = Data()
            let head = try line(sock,&input)
            guard head.hasPrefix("HELLO "), let pub = Data(base64Encoded:String(head.dropFirst(6))) else { return }
            let ephemeral = try P256.KeyAgreement.PublicKey(derRepresentation:pub)
            let secret = try privateKey.sharedSecretFromKeyAgreement(with:ephemeral)
            let key = secret.hkdfDerivedSymmetricKey(using:SHA256.self,salt:Data("local.scrcpy.alerts.v1".utf8),
                                                   sharedInfo:Data("notify".utf8),outputByteCount:32)
            let proof = Data(HMAC<SHA256>.authenticationCode(for:pub,using:key))
            let sent = proof.withUnsafeBytes { Darwin.send(sock,$0.baseAddress!,proof.count,0) }
            guard sent == proof.count else { return }
            var ready = false
            var idle = false
            var recent = [Data]()
            while running {
                // Android may defer timers during sleep. A verified, idle stream
                // gets a bounded grace period, never applied to an incomplete packet.
                let encrypted = try line(sock,&input) {
                    guard ready && id.hasPrefix("127.0.0.1:") && SecureLink.shared.ready(id) else { return false }
                    if !idle { idle = true; status("通道在线 · 等待手机心跳") }
                    return true
                }
                guard let packet = Data(base64Encoded:encrypted),packet.count >= 28 else { return }
                let nonce = Data(packet.prefix(12))
                guard !recent.contains(nonce) else { return }
                let message = try AES.GCM.open(AES.GCM.SealedBox(combined:packet),using:key)
                recent.append(nonce)
                if recent.count > 256 { recent.removeFirst() }
                if idle { idle = false; status("同步中") }
                if !ready {
                    guard message == Data("ready".utf8) else { return }
                    ready = true
                    status("同步中")
                } else if message != Data("ping".utf8), running {
                    let alert = try JSONDecoder().decode(PhoneNotice.self,from:message)
                    guard alert.key.utf8.count <= 128, !alert.key.isEmpty else { continue }
                    receive(alert)
                }
            }
        } catch { return }
    }
    private func line(_ sock: Int32,_ data: inout Data,canWait: ()->Bool = { false }) throws -> String {
        let started = ProcessInfo.processInfo.systemUptime
        var chunk = [UInt8](repeating:0,count:4096)
        while running {
            if let eol = data.firstIndex(of:10) {
                guard let text = String(data:data[..<eol],encoding:.utf8) else { throw RelayError.invalid }
                data.removeSubrange(...eol)
                return text
            }
            if data.count > 16384 { throw RelayError.invalid }
            let count = Darwin.recv(sock,&chunk,chunk.count,0)
            if count < 0 && errno == EINTR { continue }
            if count < 0 && (errno == EAGAIN || errno == EWOULDBLOCK) && data.isEmpty && running &&
                ProcessInfo.processInfo.systemUptime - started < 75 && canWait() { continue }
            if count <= 0 { throw RelayError.closed }
            data.append(contentsOf:chunk.prefix(count))
        }
        throw RelayError.closed
    }
}
