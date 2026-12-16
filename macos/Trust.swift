import Foundation
import CryptoKit
import Security

enum TunnelTrust {
    static let home = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/local.scrcpy.mirror.wifi", isDirectory:true)
    static func identity() -> SecIdentity? {
        let keyURL = home.appendingPathComponent("link-client.pem")
        guard let mode = try? FileManager.default.attributesOfItem(atPath:keyURL.path)[.posixPermissions] as? NSNumber,
              mode.intValue & 0o077 == 0,
              let pem = try? String(contentsOf:keyURL,encoding:.utf8),
              let ec = try? P256.Signing.PrivateKey(pemRepresentation:pem),
              let der = try? Data(contentsOf:home.appendingPathComponent("link-client.der")),
              let cert = SecCertificateCreateWithData(nil,der as CFData),
              let key = SecKeyCreateWithData(ec.x963Representation as CFData,[
                kSecAttrKeyType:kSecAttrKeyTypeECSECPrimeRandom,
                kSecAttrKeyClass:kSecAttrKeyClassPrivate,
                kSecAttrKeySizeInBits:256
              ] as CFDictionary,nil) else { return nil }
        return SecIdentityCreate(nil,cert,key)
    }
    static func phonePin() -> String? {
        guard let text = try? String(contentsOf:home.appendingPathComponent("link-phone.sha256"),encoding:.utf8) else { return nil }
        let pin = text.trimmingCharacters(in:.whitespacesAndNewlines)
        return pin.count == 64 && pin.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) ? pin : nil
    }
}
