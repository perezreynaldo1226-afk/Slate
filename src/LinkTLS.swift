import Foundation
import Network
import Security

enum LinkTLS {
    static func client(expectedFingerprint: String, queue: DispatchQueue) -> NWParameters? {
        guard expectedFingerprint.utf8.count == 64,
              expectedFingerprint.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { return nil }
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv13)
        sec_protocol_options_set_verify_block(tls.securityProtocolOptions, { _, trust, complete in
            let reference = sec_trust_copy_ref(trust).takeRetainedValue()
            guard let chain = SecTrustCopyCertificateChain(reference) as? [SecCertificate],
                  let leaf = chain.first else { complete(false); return }
            complete(LinkTrust.matches(leaf, expected: expectedFingerprint))
        }, queue)
        return NWParameters(tls: tls, tcp: NWProtocolTCP.Options())
    }

    static func server(identity: SecIdentity) -> NWParameters? {
        guard let local = sec_identity_create(identity) else { return nil }
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv13)
        sec_protocol_options_set_local_identity(tls.securityProtocolOptions, local)
        return NWParameters(tls: tls, tcp: NWProtocolTCP.Options())
    }
}
