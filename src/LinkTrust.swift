import Foundation
import Security
import CryptoKit

enum LinkTrust {
    static func fingerprint(_ key: SecKey) -> String? {
        guard let attributes = SecKeyCopyAttributes(key) as? [String: Any],
              attributes[kSecAttrKeyType as String] as? String == (kSecAttrKeyTypeECSECPrimeRandom as String),
              attributes[kSecAttrKeySizeInBits as String] as? Int == 256,
              let bytes = SecKeyCopyExternalRepresentation(key, nil) as Data?,
              bytes.count == 65, bytes.first == 4 else { return nil }
        return SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }

    /// Exact public-key pin match. TLS must independently prove possession of this key.
    static func matches(_ key: SecKey, expected: String) -> Bool {
        guard let actual = fingerprint(key), expected.utf8.count == 64 else { return false }
        var difference: UInt8 = 0
        for (a, b) in zip(actual.utf8, expected.utf8) { difference |= a ^ b }
        return difference == 0
    }

    static func matches(_ certificate: SecCertificate, expected: String) -> Bool {
        guard let key = SecCertificateCopyKey(certificate) else { return false }
        return matches(key, expected: expected)
    }
}
