import Foundation
import Security
import CryptoKit

/// Enrollment primitive for the future authenticated TLS transport.
/// Not exposed by the legacy HTTP server.
struct LinkEnrollment {
    private var digest: SHA256.Digest?
    private var expires: Date = .distantPast

    mutating func issue(now: Date = Date()) -> String? {
        digest = nil
        expires = .distantPast
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = bytes.withUnsafeMutableBytes { buffer in
            SecRandomCopyBytes(kSecRandomDefault, buffer.count, buffer.baseAddress!)
        }
        guard status == errSecSuccess else { return nil }
        let secret = Data(bytes)
        digest = SHA256.hash(data: secret)
        expires = now.addingTimeInterval(120)
        return secret.base64EncodedString()
    }

    mutating func consume(_ value: String, now: Date = Date()) -> Bool {
        guard now < expires, let expected = digest else { revoke(); return false }
        guard let bytes = Data(base64Encoded: value), bytes.count == 32 else { return false }
        let actual = SHA256.hash(data: bytes)
        var difference: UInt8 = 0
        for (a, b) in zip(expected, actual) { difference |= a ^ b }
        guard difference == 0 else { return false }
        revoke()
        return true
    }

    mutating func revoke() {
        digest = nil
        expires = .distantPast
    }
}
