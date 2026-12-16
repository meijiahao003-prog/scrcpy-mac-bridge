import CryptoKit
import Foundation
guard CommandLine.arguments.count == 2 else { exit(2) }
let base = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at:base,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
let f = base.appendingPathComponent("pair.p256")
if !FileManager.default.fileExists(atPath:f.path) {
    try P256.KeyAgreement.PrivateKey().rawRepresentation.write(to:f,options:.withoutOverwriting)
    try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:f.path)
}
let pub = try P256.KeyAgreement.PrivateKey(rawRepresentation:Data(contentsOf:f)).publicKey.derRepresentation
print("package local.scrcpy.phone; final class MacIdentity { static final String PUBLIC=\"\(pub.base64EncodedString())\"; }")
