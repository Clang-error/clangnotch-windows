// Signs installers for the app's updater (`UpdateSignature` checks them), on a Mac.
//
//   swift tools/sign-update.swift --new-key      makes the key, once, and prints its public half
//   swift tools/sign-update.swift --public-key   prints the public half again
//   swift tools/sign-update.swift dist/*.exe     writes <installer>.sig beside each installer
//
// The key is an ECDSA P-256 key in the login keychain. It never leaves this Mac: back the keychain
// item up, since copies already installed accept only installers it signed.
// What is signed is the installer's file name, a line feed, then its bytes, so a signed installer
// can't be passed off under another version's name.
import CryptoKit
import Foundation
import Security

let service = "ClangNotch Windows update key"

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

func storedKey() -> P256.Signing.PrivateKey {
    let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecReturnData as String: true]
    var item: CFTypeRef?
    guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data,
          let key = try? P256.Signing.PrivateKey(rawRepresentation: data) else {
        fail("No key in the keychain (\(service)). Make one with --new-key.")
    }
    return key
}

let arguments = Array(CommandLine.arguments.dropFirst())
switch arguments.first {
case "--new-key":
    let key = P256.Signing.PrivateKey()
    let add: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                              kSecAttrAccount as String: "signing", kSecValueData as String: key.rawRepresentation]
    let status = SecItemAdd(add as CFDictionary, nil)
    guard status == errSecSuccess else {
        fail(status == errSecDuplicateItem ? "A key is already in the keychain; it is kept." : "Keychain error \(status).")
    }
    print(key.publicKey.rawRepresentation.base64EncodedString())
case "--public-key":
    print(storedKey().publicKey.rawRepresentation.base64EncodedString())
case nil:
    fail("Usage: swift tools/sign-update.swift --new-key | --public-key | <installer>...")
default:
    let key = storedKey()
    for path in arguments {
        let url = URL(fileURLWithPath: path)
        guard let bytes = try? Data(contentsOf: url) else { fail("Can't read \(path).") }
        let signature = try key.signature(for: Data((url.lastPathComponent + "\n").utf8) + bytes)
        let out = url.appendingPathExtension("sig")
        try Data(signature.rawRepresentation.base64EncodedString().utf8).write(to: out)
        print(out.path)
    }
}
