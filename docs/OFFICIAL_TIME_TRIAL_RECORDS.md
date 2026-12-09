# Official Time Trial Record Package (SOF1)

This format is an import boundary, not an assertion that Nintendo has published
or signed any records for this project. The Official Nintendo category must
remain empty until a rights-authorized publisher supplies records and the
application is configured with that publisher's independently authenticated
Ed25519 public key.

## Binary layout

A package is a fixed v1 header followed by exactly `sample_count` samples.
All integers are little-endian. The C ABI structures in
`src/mods/time_trial/official_records.h` define the layout; producers must
serialize fields explicitly and must not depend on compiler padding.

- Header magic: `SOF1` (uint32 value `0x31464f53`)
- Version: 1
- Level: 0..255
- Players: 1 or 2
- Reserved: zero
- Elapsed frames: nonzero
- Sample count: must equal elapsed frames; max 108,000
- Key ID: 32 bytes identifying a pretrusted Ed25519 public key
- Signature: 64-byte Ed25519 signature
- Payload checksum: FNV-1a 32-bit corruption check, not authentication
- Samples: each contains P1/P2 uint16 input masks and P1/P2 int32 x/y positions

The signature is over the complete header with the signature field zeroed,
followed by the complete sample payload. The verifier callback receives that
canonical header, key ID, and payload. It must enforce an allowlist of trusted
key IDs and cryptographically verify Ed25519; returning true for an unknown
key, self-supplied key, checksum-only match, or unsigned package defeats the
trust model. The runtime deliberately has no permissive default verifier:
imports and official playback fail closed until a real trust root is installed.

The package is installed under the app save root in a level/roster-specific
file and atomically replaced. Invalid or untrusted input is never persisted.
Personal-best and in-house staff records use different files and APIs.
