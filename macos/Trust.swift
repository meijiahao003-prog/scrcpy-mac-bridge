import Foundation
import CryptoKit
import Security

struct Binding: Codable, Equatable {
    let phone: String
    let router: String
    let certificate: String
    static func valid(_ hash: String) -> Bool {
        hash.utf8.count == 64 && hash.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
    var valid: Bool { [phone,router,certificate].allSatisfy(Self.valid) }
}

enum TunnelTrust {
    static let home = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/local.scrcpy.mirror.wifi.public", isDirectory:true)
    static let identityFolder = home.appendingPathComponent("identity",isDirectory:true)
    static func binding(in base: URL = home) -> Binding? {
        guard let data = try? Data(contentsOf:base.appendingPathComponent("binding.json")),
              let record = try? JSONDecoder().decode(Binding.self,from:data), record.valid else { return nil }
        return record
    }
    static func identity(at folder: URL = identityFolder) -> SecIdentity? {
        let keyURL = folder.appendingPathComponent("link-client.pem")
        guard let mode = try? FileManager.default.attributesOfItem(atPath:keyURL.path)[.posixPermissions] as? NSNumber,
              mode.intValue & 0o077 == 0,
              let pem = try? String(contentsOf:keyURL,encoding:.utf8),
              let ec = try? P256.Signing.PrivateKey(pemRepresentation:pem),
              let der = try? Data(contentsOf:folder.appendingPathComponent("link-client.der")),
              let cert = SecCertificateCreateWithData(nil,der as CFData),
              let publicKey = SecCertificateCopyKey(cert),
              let publicBytes = SecKeyCopyExternalRepresentation(publicKey,nil) as Data?,
              publicBytes == ec.publicKey.x963Representation,
              let key = SecKeyCreateWithData(ec.x963Representation as CFData,[
                kSecAttrKeyType:kSecAttrKeyTypeECSECPrimeRandom,
                kSecAttrKeyClass:kSecAttrKeyClassPrivate,
                kSecAttrKeySizeInBits:256
              ] as CFDictionary,nil) else { return nil }
        return SecIdentityCreate(nil,cert,key)
    }
    static func phonePin() -> String? { binding()?.certificate }
}
