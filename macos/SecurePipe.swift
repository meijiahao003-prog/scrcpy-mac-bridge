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
        private final class PinResult: @unchecked Sendable { var accepted = false }
        private let pinResult = PinResult()
        private var directions: UInt8 = 0
        var active: Bool { queue.sync { !closed && directions == 3 } }
        func stop() { queue.sync { close() } }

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
                    if self.inbound == nil { self.close(); signal.signal() }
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
                self.close()
            }
            return port
        }

        private func start(_ connection: NWConnection, tls: Bool) {
            connection.stateUpdateHandler = { [weak self] state in
                guard let self, !self.closed else { return }
                switch state {
                case .ready:
                    if tls {
                        guard self.pinResult.accepted,
                              let meta = self.outbound.metadata(definition: NWProtocolTLS.definition)
                                as? NWProtocolTLS.Metadata,
                              sec_protocol_metadata_get_negotiated_tls_protocol_version(
                                  meta.securityProtocolMetadata) == .TLSv13 else {
                            self.close()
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
                case .failed, .cancelled, .waiting: self.close()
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
                guard error == nil, let data, !data.isEmpty else { self.close(); return }
                to.send(content: data, completion: .contentProcessed { [weak self] failure in
                    guard let self, !self.closed else { return }
                    guard failure == nil, !eof else { self.close(); return }
                    self.directions |= bit
                    self.pump(from, to, bit: bit)
                })
            }
        }

        private func close() {
            guard !closed else { return }
            closed = true
            listener.cancel()
            inbound?.forceCancel()
            outbound.forceCancel()
            inbound = nil
        }
    }
}
