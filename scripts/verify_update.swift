import Foundation
import CryptoKit

let arguments = CommandLine.arguments
guard arguments.count == 4,
      let publicKey = Data(base64Encoded: arguments[2]),
      let signature = Data(base64Encoded: arguments[3]),
      let key = try? Curve25519.Signing.PublicKey(rawRepresentation: publicKey),
      let archive = try? Data(contentsOf: URL(fileURLWithPath: arguments[1])),
      key.isValidSignature(signature, for: archive) else {
    fputs("更新包 Ed25519 签名验证失败。\n", stderr)
    exit(1)
}
print("更新包签名与应用内公钥一致。")
