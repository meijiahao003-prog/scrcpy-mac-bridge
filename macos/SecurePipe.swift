import Foundation
import Network
import Security
import CryptoKit

/// A single loopback connection to a phone with a pre-paired certificate.
/// The sender and receiver never inspect the application payload.
final class SecurePipe {
    let endpoint: String
    private let stream: StreamPair
    var active: Bool { stream.active }
    var failure: String? { stream.failure }
    var timeoutMessage: String { stream.timeoutMessage }

    // Register only after verifying the ADB device. Even a close that raced
    // with verification is delivered once, outside the network callback queue.
    func onClose(_ action: @escaping (String) -> Void) { stream.observeClose(action) }

    init?(address: String, identity: SecIdentity, phonePin: String) {
        let octets = address.split(separator: ".", omittingEmptySubsequences: false)
            .compactMap { UInt8($0) }
        guard octets.count == 4, octets.map({ String($0) }).joined(separator: ".") == address,
              octets[0] == 10 || (octets[0] == 172 && (16...31).contains(octets[1])) ||
                (octets[0] == 192 && octets[1] == 168),
              let ip = IPv4Address(address), phonePin.utf8.count == 64,
              phonePin.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              let localID = sec_identity_create(identity),
              let pair = StreamPair(phone: ip, identity: localID, pin: phonePin),
              let port = pair.listen() else { return nil }
        stream = pair
        endpoint = "127.0.0.1:\(port)"
    }

    func stop() { stream.stop() }
    deinit { stop() }

    private final class StreamPair: @unchecked Sendable {
        private let queue = DispatchQueue(label: "local.scrcpy.secure-pipe", qos: .userInitiated)
        private let listener: NWListener
        private let outbound: NWConnection
        private var inbound: NWConnection?
        // Only the serial queue mutates state. Public access is synchronous.
        private var closed = false
        private var localReady = false
        private var tlsReady = false
        private var forwarding = false
        // Verification and connection callbacks run on the same private queue.
        private final class PinResult: @unchecked Sendable {
            var accepted = false
            var refused = false
        }
        private let pinResult = PinResult()
        private var directions: UInt8 = 0
        private var terminal: String?
        private var waiting: NWError?
        private var observer: ((String) -> Void)?
        var active: Bool { queue.sync { !closed && directions == 3 } }
        var failure: String? { queue.sync { terminal } }
        var timeoutMessage: String { queue.sync { terminal ?? timeout() } }
        func stop() { queue.sync { close() } }

        func observeClose(_ action: @escaping (String) -> Void) {
            queue.async {
                self.observer = action
                self.notifyIfClosed()
            }
        }
        private func notifyIfClosed() {
            guard let callback = observer, let message = terminal else { return }
            observer = nil
            DispatchQueue.global(qos: .utility).async { callback(message) }
        }

        // Report only observed stages. TLS ready alone does not prove the
        // phone accepted the Mac certificate or that its local adbd is up.
        private func timeout() -> String {
            if pinResult.refused { return describe(nil, remote: true) }
            if let waiting { return describe(waiting, remote: true) }
            if !localReady { return "本机 ADB 未接入回环端口，请重试或重启 Mac 助手" }
            if !tlsReady { return "连接手机加密服务超时，请唤醒手机并核对 Wi-Fi 地址" }
            if directions & 1 == 0 { return "本机 ADB 未完成请求，请重试或重启 Mac 助手" }
            if directions & 2 == 0 { return "未收到手机调试响应，请核对加密服务和 ADB 端口" }
            return "ADB 设备未就绪，请在手机上检查调试授权"
        }
        private func describe(_ error: NWError?, remote: Bool) -> String {
            if pinResult.refused { return "手机证书校验失败，请核对设备、两端时间和 USB 绑定" }
            guard remote else { return "本机 ADB 连接中断，请重试或重启 Mac 助手" }
            switch error {
            case .posix(.ECONNREFUSED):
                return "加密端口拒绝连接，请核对手机地址并启动「投屏加密连接」"
            case .posix(.ENETUNREACH), .posix(.EHOSTUNREACH), .posix(.ENETDOWN), .posix(.EHOSTDOWN):
                return "手机网络地址不可达，请检查 Wi-Fi、路由和手机地址"
            case .posix(.EPERM), .posix(.EACCES):
                return "网络访问受限，请检查 Mac 的「本地网络」权限"
            case .posix(.ETIMEDOUT):
                return "加密连接超时，请唤醒手机并核对 Wi-Fi 地址"
            case .tls:
                return "TLS 通信失败，请检查两端时间、加密服务和配对状态"
            default:
                if directions == 3 { return "加密连接已中断，请检查 Wi-Fi 和手机服务" }
                if tlsReady { return "调试握手中断，请核对手机加密服务和 ADB 端口" }
                return "未完成加密连接，请核对手机地址和加密服务"
            }
        }

        private static func valid(_ cert: SecCertificate, at now: Date) -> Bool {
            if #available(macOS 15.0, *) {
                guard let start = SecCertificateCopyNotValidBeforeDate(cert) as Date?,
                      let end = SecCertificateCopyNotValidAfterDate(cert) as Date? else { return false }
                return start <= now && now < end
            }
            let before = kSecOIDX509V1ValidityNotBefore as String
            let after = kSecOIDX509V1ValidityNotAfter as String
            guard let values = SecCertificateCopyValues(cert, [before, after] as CFArray, nil)
                    as? [String: [String: Any]] else { return false }
            func date(_ key: String) -> Date? {
                let obj = values[key]?[kSecPropertyKeyValue as String]
                if let date = obj as? Date { return date }
                guard let seconds = obj as? NSNumber else { return nil }
                return Date(timeIntervalSinceReferenceDate: seconds.doubleValue)
            }
            guard let start = date(before), let end = date(after) else { return false }
            return start <= now && now < end
        }

        // The exact DER certificate provisioned for this phone is the trust anchor.
        private static func verify(_ trust: sec_trust_t, pin: String) -> Bool {
            let ref = sec_trust_copy_ref(trust).takeRetainedValue()
            guard SecTrustSetNetworkFetchAllowed(ref, false) == errSecSuccess,
                  let chain = SecTrustCopyCertificateChain(ref) as? [SecCertificate],
                  let leaf = chain.first, valid(leaf, at: Date()) else { return false }
            return SHA256.hash(data: SecCertificateCopyData(leaf) as Data)
                .map { String(format: "%02x", $0) }.joined() == pin
        }

        private static func tcp() -> NWProtocolTCP.Options {
            let options = NWProtocolTCP.Options()
            options.noDelay = true
            options.enableKeepalive = true
            options.keepaliveIdle = 15
            options.keepaliveInterval = 5
            options.keepaliveCount = 3
            return options
        }

        init?(phone: IPv4Address, identity: sec_identity_t, pin: String) {
            let local = NWParameters(tls: nil, tcp: Self.tcp())
            local.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
            guard let server = try? NWListener(using: local) else { return nil }
            server.newConnectionLimit = 1
            listener = server

            let tls = NWProtocolTLS.Options()
            let options = tls.securityProtocolOptions
            sec_protocol_options_set_min_tls_protocol_version(options, .TLSv13)
            sec_protocol_options_set_max_tls_protocol_version(options, .TLSv13)
            sec_protocol_options_set_peer_authentication_required(options, true)
            sec_protocol_options_set_local_identity(options, identity)
            sec_protocol_options_set_tls_resumption_enabled(options, false)
            sec_protocol_options_set_tls_tickets_enabled(options, false)
            sec_protocol_options_set_tls_false_start_enabled(options, false)
            sec_protocol_options_set_verify_block(options, { [pinResult] _, trust, complete in
                pinResult.accepted = Self.verify(trust, pin: pin)
                pinResult.refused = !pinResult.accepted
                complete(pinResult.accepted)
            }, queue)
            let remote = NWParameters(tls: tls, tcp: Self.tcp())
            remote.preferNoProxies = true
            outbound = NWConnection(host: .ipv4(phone), port: 38673, using: remote)
        }

        func listen() -> UInt16? {
            let signal = DispatchSemaphore(value: 0)
            listener.stateUpdateHandler = { [weak self] state in
                guard let self, !self.closed else { return }
                switch state {
                case .ready: signal.signal()
                case .failed, .waiting, .cancelled:
                    if self.inbound == nil {
                        self.close("本机回环监听不可用，请重启 Mac 助手")
                        signal.signal()
                    }
                default: break
                }
            }
            listener.newConnectionHandler = { [weak self] client in
                guard let self, !self.closed, self.inbound == nil,
                      case let .hostPort(.ipv4(ip), _) = client.endpoint,
                      ip.rawValue == IPv4Address.loopback.rawValue else {
                    client.forceCancel()
                    return
                }
                self.inbound = client
                self.listener.cancel()
                self.start(client, tls: false)
                self.start(self.outbound, tls: true)
            }
            listener.start(queue: queue)
            guard signal.wait(timeout: .now() + 4) == .success,
                  let port = listener.port?.rawValue, port > 0 else { stop(); return nil }
            queue.asyncAfter(deadline: .now() + 15) { [weak self] in
                guard let self, self.directions != 3 else { return }
                self.close(self.timeout())
            }
            return port
        }

        private func start(_ connection: NWConnection, tls: Bool) {
            connection.stateUpdateHandler = { [weak self] state in
                guard let self, !self.closed else { return }
                switch state {
                case .ready:
                    if tls {
                        self.waiting = nil
                        guard self.pinResult.accepted,
                              let meta = self.outbound.metadata(definition: NWProtocolTLS.definition)
                                as? NWProtocolTLS.Metadata,
                              sec_protocol_metadata_get_negotiated_tls_protocol_version(
                                  meta.securityProtocolMetadata) == .TLSv13 else {
                            self.close("未确认手机证书和 TLS 1.3，请检查加密服务及 USB 绑定")
                            return
                        }
                        self.tlsReady = true
                    } else {
                        self.localReady = true
                    }
                    guard self.localReady, self.tlsReady, !self.forwarding,
                          let client = self.inbound else { return }
                    self.forwarding = true
                    self.pump(client, self.outbound, bit: 1)
                    self.pump(self.outbound, client, bit: 2)
                case .waiting(let error):
                    // Network.framework can recover while Wi-Fi is returning.
                    // Only allow this during establishment, under the deadline.
                    switch error {
                    case .posix(.ECONNREFUSED), .posix(.EPERM), .posix(.EACCES), .tls:
                        self.close(self.describe(error, remote: tls))
                    default:
                        if tls && !self.tlsReady { self.waiting = error }
                        else { self.close(self.describe(error, remote: tls)) }
                    }
                case .preparing:
                    if tls { self.waiting = nil }
                case .failed(let error): self.close(self.describe(error, remote: tls))
                case .cancelled: self.close(self.describe(nil, remote: tls))
                default: break
                }
            }
            connection.start(queue: queue)
        }

        // One bounded read per direction, rearmed only after its write completes.
        // TLS 1.3 can report ready before client authentication is accepted. Wait
        // for actual bidirectional traffic before exposing the session as active.
        private func pump(_ from: NWConnection, _ to: NWConnection, bit: UInt8) {
            from.receive(minimumIncompleteLength: 1, maximumLength: 128 * 1024) {
                [weak self] data, _, eof, error in
                guard let self, !self.closed else { return }
                guard error == nil, let data, !data.isEmpty else {
                    self.close(self.describe(error, remote: bit == 2))
                    return
                }
                to.send(content: data, completion: .contentProcessed { [weak self] failure in
                    guard let self, !self.closed else { return }
                    guard failure == nil, !eof else {
                        self.close(self.describe(failure, remote: failure == nil ? bit == 2 : bit == 1))
                        return
                    }
                    self.directions |= bit
                    self.pump(from, to, bit: bit)
                })
            }
        }

        private func close(_ message: String = "加密连接已关闭") {
            guard !closed else { return }
            closed = true
            terminal = message
            listener.cancel()
            inbound?.forceCancel()
            outbound.forceCancel()
            inbound = nil
            notifyIfClosed()
        }
    }
}
