import Foundation
import Security

// Minimal DER encoding for a fixed-profile X.509 certificate.
enum LinkCertificate {
    private static func der(_ tag: UInt8, _ body: Data) -> Data {
        var result = Data([tag])
        if body.count < 128 { result.append(UInt8(body.count)) }
        else {
            var length = body.count
            var bytes: [UInt8] = []
            while length > 0 { bytes.insert(UInt8(length & 255), at: 0); length >>= 8 }
            result.append(UInt8(128 + bytes.count)); result.append(contentsOf: bytes)
        }
        result.append(body)
        return result
    }
    private static func seq(_ parts: Data...) -> Data { der(0x30, parts.reduce(Data(), +)) }
    private static func oid(_ bytes: [UInt8]) -> Data { der(0x06, Data(bytes)) }
    private static func bits(_ bytes: Data) -> Data { der(0x03, Data([0]) + bytes) }
    private static func time(_ date: Date) -> Data {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "yyyyMMddHHmmss'Z'"
        let year = Calendar(identifier: .gregorian).component(.year, from: date)
        if (1950...2049).contains(year) {
            f.dateFormat = "yyMMddHHmmss\u0027Z\u0027"
            return der(0x17, Data(f.string(from: date).utf8))
        }
        return der(0x18, Data(f.string(from: date).utf8))
    }

    static func make(key: SecKey, now: Date = Date()) throws -> SecCertificate {
        guard let pub = SecKeyCopyPublicKey(key),
              let bytes = SecKeyCopyExternalRepresentation(pub, nil) as Data?,
              bytes.count == 65, bytes.first == 4 else { throw failure() }
        var serial = [UInt8](repeating: 0, count: 16)
        guard serial.withUnsafeMutableBytes({ SecRandomCopyBytes(kSecRandomDefault, $0.count, $0.baseAddress!) }) == errSecSuccess else { throw failure() }
        serial[0] = (serial[0] & 0x7f) | 1
        let algorithm = seq(oid([0x2a,0x86,0x48,0xce,0x3d,0x04,0x03,0x02]))
        let name = seq(der(0x31, seq(oid([0x55,0x04,0x03]), der(0x0c, Data("Slate Local Link".utf8)))))
        let spki = seq(seq(oid([0x2a,0x86,0x48,0xce,0x3d,0x02,0x01]), oid([0x2a,0x86,0x48,0xce,0x3d,0x03,0x01,0x07])), bits(bytes))
        let tbs = seq(der(0xa0, der(0x02, Data([2]))), der(0x02, Data(serial)), algorithm, name,
                      seq(time(now.addingTimeInterval(-300)), time(now.addingTimeInterval(365 * 86400))), name, spki)
        let signature = try LinkIdentity.sign(tbs, using: key)
        guard let cert = SecCertificateCreateWithData(nil, seq(tbs, algorithm, bits(signature)) as CFData) else { throw failure() }
        return cert
    }
    private static func failure() -> NSError { NSError(domain: "Slate.LinkCertificate", code: 1) }
}
