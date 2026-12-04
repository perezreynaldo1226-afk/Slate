import Foundation
import Security
import CryptoKit

/// A persistent P-256 signing key. Never silently replace an inaccessible identity.
enum LinkIdentity {
    private static let tag = Data("Slate.link.identity.v2".utf8)
    /// Fingerprint of the uncompressed P-256 public key, not a TLS certificate fingerprint.
    static func fingerprint(_ privateKey: SecKey) throws -> String {
        guard let publicKey = SecKeyCopyPublicKey(privateKey) else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(errSecInvalidKeyRef))
        }
        var error: Unmanaged<CFError>?
        guard let bytes = SecKeyCopyExternalRepresentation(publicKey, &error) as Data? else {
            if let error { throw error.takeRetainedValue() as Error }
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(errSecInternalError))
        }
        return SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }

    static func sign(_ challenge: Data, using key: SecKey) throws -> Data {
        var error: Unmanaged<CFError>?
        guard let signature = SecKeyCreateSignature(key, .ecdsaSignatureMessageX962SHA256, challenge as CFData, &error) as Data? else {
            if let error { throw error.takeRetainedValue() as Error }
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(errSecInternalError))
        }
        return signature
    }

    static func verify(_ challenge: Data, signature: Data, publicKey: SecKey) -> Bool {
        SecKeyVerifySignature(publicKey, .ecdsaSignatureMessageX962SHA256, challenge as CFData, signature as CFData, nil)
    }

    static func loadOrCreate() throws -> SecKey {
        let query: [String: Any] = [
            kSecClass as String: kSecClassKey,
            kSecAttrApplicationTag as String: tag,
            kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeyClass as String: kSecAttrKeyClassPrivate,
            kSecReturnRef as String: true
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecSuccess, let result, CFGetTypeID(result) == SecKeyGetTypeID() {
            return result as! SecKey
        }
        guard status == errSecItemNotFound else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
        let attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeySizeInBits as String: 256,
            kSecPrivateKeyAttrs as String: [
                kSecAttrIsPermanent as String: true,
                kSecAttrApplicationTag as String: tag
            ]
        ]
        var error: Unmanaged<CFError>?
        guard let key = SecKeyCreateRandomKey(attributes as CFDictionary, &error) else {
            if let error { throw error.takeRetainedValue() as Error }
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(errSecInternalError))
        }
        return key
    }
}
