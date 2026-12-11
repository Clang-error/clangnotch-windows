import Foundation
import WinSDK

/// Checks an update's installer against the key `tools/sign-update.swift` signs with: an ECDSA
/// P-256 signature, raw r and s in base64, over the installer's file name, a line feed and its
/// bytes. The name ties the bytes to their version and architecture.
enum UpdateSignature {
    /// The key's public half, X then Y.
    private static let publicKey = Data(base64Encoded: "0gyOzRupWpkx6AW6o1OfBJlX59Z6N0JIF5AdCaLFPZg37/qq8QtBpTAmuKceSVLZ6Texrix7RjLVtVZUfvkzXA==")!

    static func verify(name: String, installer: Data, signature base64: String) -> Bool {
        guard var signature = Data(base64Encoded: base64.trimmingCharacters(in: .whitespacesAndNewlines)).map([UInt8].init),
              signature.count == 64, var hash = sha256(Data((name + "\n").utf8) + installer) else { return false }
        var algorithm: BCRYPT_ALG_HANDLE?
        guard BCryptOpenAlgorithmProvider(&algorithm, Array("ECDSA_P256".utf16) + [0], nil, 0) == 0, let algorithm else { return false }
        defer { BCryptCloseAlgorithmProvider(algorithm, 0) }
        // BCRYPT_ECCKEY_BLOB: the P-256 public magic ("ECS1"), the coordinates' length, X, Y.
        var blob = [UInt8]()
        for value: UInt32 in [0x3153_4345, 32] { withUnsafeBytes(of: value.littleEndian) { blob += $0 } }
        blob += publicKey
        var key: BCRYPT_KEY_HANDLE?
        guard BCryptImportKeyPair(algorithm, nil, Array("ECCPUBLICBLOB".utf16) + [0], &key, &blob, ULONG(blob.count), 0) == 0,
              let key else { return false }
        defer { BCryptDestroyKey(key) }
        return BCryptVerifySignature(key, nil, &hash, ULONG(hash.count), &signature, ULONG(signature.count), 0) == 0
    }

    private static func sha256(_ data: Data) -> [UInt8]? {
        var algorithm: BCRYPT_ALG_HANDLE?
        guard BCryptOpenAlgorithmProvider(&algorithm, Array("SHA256".utf16) + [0], nil, 0) == 0, let algorithm else { return nil }
        defer { BCryptCloseAlgorithmProvider(algorithm, 0) }
        var input = [UInt8](data), hash = [UInt8](repeating: 0, count: 32)
        guard BCryptHash(algorithm, nil, 0, &input, ULONG(input.count), &hash, ULONG(hash.count)) == 0 else { return nil }
        return hash
    }
}
