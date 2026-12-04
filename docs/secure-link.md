# Secure device link — implementation contract

Current protocol v1 uses plaintext HTTP and bearer tokens. It is not safe against a hostile LAN. File permissions and PIN rate limiting do not fix transport security.

## Protocol v2
- Use TLS 1.3 via Apple networking APIs, with a persistent Mac server identity.
- Authenticate the initial Mac identity using an out-of-band QR code containing the certificate public-key fingerprint and a cryptographically random, single-use enrollment secret (at least 128 bits).
- Pin the authenticated identity on iOS. Reject mismatches and require explicit re-enrollment. Never accept arbitrary self-signed certificates.
- Store enrollment credentials and private keys in platform Keychain. Use random revocable device tokens only inside authenticated TLS.
- Expire enrollment secrets after two minutes, consume them once, and rate-limit requests.
- Advertise v2 separately from v1. Do not automatically downgrade after a TLS or identity failure.
- Keep setup transfer, now-playing, remote commands, unlink and handoff behind authentication.
- Do not log stream URLs, pairing secrets, bearer tokens or certificate private keys.

## Migration
Existing v1 pairings cannot establish trust in a new certificate over plaintext. Require explicit re-pairing. Provide a clearly labeled temporary legacy mode only if needed, with a trusted-network warning. Default new enrollments to v2 once both clients support it.

## Acceptance tests
- Successful enrollment and reconnect after both apps restart.
- Reject wrong fingerprint, expired/reused enrollment secret, invalid token, revoked token and impersonating Bonjour service.
- No plaintext credentials in packet capture; no automatic fallback on TLS failure.
- Confirm setup, remote commands, handoff, unlink, and multiple devices.
- Confirm certificate rotation requires explicit re-enrollment.
- Compile on supported iOS and macOS targets; exercise on physical devices.

This document is a design contract, not an implemented or audited security protocol.
