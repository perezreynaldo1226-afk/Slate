import Foundation

for count in 0...4 {
    for selected in -1...4 {
        for limit in 0...5 {
            let actual = PlaybackPolicy.allowed(count: count, selected: selected, limit: limit)
            if count == 0 || selected < 0 || selected >= count || limit == 0 {
                precondition(actual.isEmpty)
            } else {
                precondition(actual.count == min(count, limit))
                precondition(actual.contains(selected))
                precondition(actual.allSatisfy { (0..<count).contains($0) })
            }
        }
    }
}
print("Playback allocation: 180 cases passed")

func request(_ head: String, _ body: String = "") -> LinkHTTP.Request? {
    LinkHTTP.parse(Data((head + "\r\n\r\n" + body).utf8))
}
precondition(request("GET /hello HTTP/1.1")?.path == "/hello")
precondition(request("GET /now?x=1 HTTP/1.1")?.path == "/now")
precondition(request("POST /pair HTTP/1.1\r\nContent-Length: 2", "{}") != nil)
for invalid in [
    "PUT /hello HTTP/1.1",
    "GET /hello HTTP/2",
    "GET hello HTTP/1.1",
    "POST /pair HTTP/1.1\r\nContent-Length: -1",
    "POST /pair HTTP/1.1\r\nContent-Length: abc",
    "POST /pair HTTP/1.1\r\nContent-Length: 65537",
    "POST /pair HTTP/1.1\r\nContent-Length: 2\r\ncontent-length: 2",
    "POST /pair HTTP/1.1\r\nTransfer-Encoding: chunked",
    "GET /hello HTTP/1.1\r\nMalformed",
    "GET /hello HTTP/1.1\r\nX-Test: " + String(repeating: "a", count: 16384)
] { precondition(request(invalid) == nil) }
precondition(request("POST /pair HTTP/1.1\r\nContent-Length: 2", "xx") == nil)
precondition(request("POST /pair HTTP/1.1\r\nContent-Length: 2", "{") == nil)
print("HTTP parser: 15 cases passed")

var enrollment = LinkEnrollment()
let epoch = Date(timeIntervalSince1970: 1000)
guard let firstSecret = enrollment.issue(now: epoch) else { fatalError("Secure random generation failed") }
precondition(Data(base64Encoded: firstSecret)?.count == 32)
precondition(!enrollment.consume("invalid", now: epoch))
precondition(!enrollment.consume(Data(repeating: 0, count: 32).base64EncodedString(), now: epoch))
precondition(enrollment.consume(firstSecret, now: epoch.addingTimeInterval(119)))
precondition(!enrollment.consume(firstSecret, now: epoch.addingTimeInterval(119)))
guard let expired = enrollment.issue(now: epoch) else { fatalError("Enrollment generation failed") }
precondition(!enrollment.consume(expired, now: epoch.addingTimeInterval(120)))
guard let revoked = enrollment.issue(now: epoch) else { fatalError("Enrollment generation failed") }
enrollment.revoke()
precondition(!enrollment.consume(revoked, now: epoch))
guard let old = enrollment.issue(now: epoch), let replacement = enrollment.issue(now: epoch) else { fatalError("Enrollment generation failed") }
precondition(old != replacement)
precondition(!enrollment.consume(old, now: epoch))
precondition(enrollment.consume(replacement, now: epoch))
print("Secure enrollment: 10 checks passed")

import Security
let identityAttributes: [String: Any] = [
    kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
    kSecAttrKeySizeInBits as String: 256
]
guard let signingKey = SecKeyCreateRandomKey(identityAttributes as CFDictionary, nil),
      let otherKey = SecKeyCreateRandomKey(identityAttributes as CFDictionary, nil),
      let publicKey = SecKeyCopyPublicKey(signingKey),
      let otherPublicKey = SecKeyCopyPublicKey(otherKey) else { fatalError("Identity test key generation failed") }
let challenge = Data("Slate identity test".utf8)
let signature = try LinkIdentity.sign(challenge, using: signingKey)
let fingerprint = try LinkIdentity.fingerprint(signingKey)
let repeatedFingerprint = try LinkIdentity.fingerprint(signingKey)
let otherFingerprint = try LinkIdentity.fingerprint(otherKey)
precondition(fingerprint.count == 64)
precondition(fingerprint == repeatedFingerprint)
precondition(fingerprint != otherFingerprint)
precondition(LinkIdentity.verify(challenge, signature: signature, publicKey: publicKey))
precondition(!LinkIdentity.verify(Data("changed".utf8), signature: signature, publicKey: publicKey))
precondition(!LinkIdentity.verify(challenge, signature: signature, publicKey: otherPublicKey))
precondition(!LinkIdentity.verify(challenge, signature: Data(), publicKey: publicKey))
print("Device identity: 7 checks passed")

let payload = LinkPairingPayload(fingerprint: String(repeating: "a", count: 64), secret: Data(repeating: 42, count: 32).base64EncodedString())
guard let encodedPayload = payload.encode(), let decodedPayload = LinkPairingPayload.decode(encodedPayload) else { fatalError("Pairing payload round trip failed") }
precondition(decodedPayload.fingerprint == payload.fingerprint && decodedPayload.secret == payload.secret)
precondition(LinkPairingPayload.decode("https://example.com") == nil)
precondition(LinkPairingPayload.decode("slate-pair:" + String(repeating: "A", count: 1024)) == nil)
precondition(LinkPairingPayload(fingerprint: "bad", secret: payload.secret).encode() == nil)
precondition(LinkPairingPayload(fingerprint: payload.fingerprint, secret: "bad").encode() == nil)
print("Pairing payload: 5 checks passed")

precondition(LinkTrust.fingerprint(publicKey) == fingerprint)
precondition(LinkTrust.matches(publicKey, expected: fingerprint))
precondition(!LinkTrust.matches(otherPublicKey, expected: fingerprint))
precondition(!LinkTrust.matches(publicKey, expected: "invalid"))
precondition(!LinkTrust.matches(signingKey, expected: fingerprint))
print("Public key pinning: 5 checks passed")

let certificate = try LinkCertificate.make(key: signingKey)
precondition(LinkTrust.matches(certificate, expected: fingerprint))
precondition(!LinkTrust.matches(certificate, expected: otherFingerprint))
let renewed = try LinkCertificate.make(key: signingKey)
precondition(LinkTrust.matches(renewed, expected: fingerprint))
precondition(SecCertificateCopyData(certificate) as Data != SecCertificateCopyData(renewed) as Data)
print("Certificate generation: 4 checks passed")
