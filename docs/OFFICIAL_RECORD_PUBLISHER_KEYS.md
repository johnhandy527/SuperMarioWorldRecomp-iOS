# Official record publisher-key provisioning

The iOS importer now delegates SOF1 Ed25519 verification to Apple CryptoKit.
It intentionally ships with **no trusted publisher keys**. Until a real publisher
key is authenticated and provisioned, every official-record import and lookup
fails closed.

## Trust-store format

The signed app's `Info.plist` contains:

- `SMWOfficialRecordPublisherKeys`: dictionary
- key: the publisher-supplied 32-byte key ID, encoded as 64 lowercase hex characters
- value: the publisher's raw 32-byte Ed25519 public key, Base64 encoded

Add an entry only after the publisher's key ID and public key have been
authenticated through a legitimate publisher-controlled channel and approved
for inclusion in an application release. Ship the entry inside the code-signed
app bundle. Never learn or trust a key from the record package being imported,
an unsigned file, a user preference, or an unauthenticated network response.
Do not invent a Nintendo key or label a record as Nintendo-authenticated
without Nintendo's actual authenticated key.

## Signed SOF1 v1 message

The signature is Ed25519 over the exact 120-byte v1 header followed by the
complete packed sample array. The 64-byte `signature` field in the header is
zeroed for canonicalization. Header integers and sample fields use the existing
little-endian wire representation. The verifier also checks the package
checksum and structural limits before cryptographic verification.

The C importer installs the Apple verifier at app launch. The platform verifier
matches the package key ID against the app-bundled trust store, constructs an
Ed25519 public key with CryptoKit, and verifies the signature. Unknown keys,
malformed keys, malformed packages, and invalid signatures are rejected.
The existing generic verifier callback remains fail-closed when no platform
verifier is installed.

## Release gate

No publisher key is currently provisioned. Therefore this change enables the
native verification path but does **not** make any existing or future package
a verified Official Nintendo record by itself. Do not show that designation
until a package has passed this verifier against a legitimately authenticated
Nintendo publisher key. Build and device verification are still required
before release.
