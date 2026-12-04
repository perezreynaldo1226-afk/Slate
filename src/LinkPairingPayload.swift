import Foundation

struct LinkPairingPayload: Codable {
    let version: Int
    let fingerprint: String
    let secret: String

    init(fingerprint: String, secret: String) {
        self.version = 2
        self.fingerprint = fingerprint
        self.secret = secret
    }

    var valid: Bool {
        version == 2 &&
        fingerprint.utf8.count == 64 &&
        fingerprint.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) } &&
        Data(base64Encoded: secret)?.count == 32
    }

    func encode() -> String? {
        guard valid, let data = try? JSONEncoder().encode(self) else { return nil }
        return "slate-pair:" + data.base64EncodedString()
    }

    static func decode(_ value: String) -> Self? {
        let prefix = "slate-pair:"
        guard value.utf8.count <= 1024, value.hasPrefix(prefix),
              let data = Data(base64Encoded: String(value.dropFirst(prefix.count))),
              let payload = try? JSONDecoder().decode(Self.self, from: data),
              payload.valid else { return nil }
        return payload
    }
}
