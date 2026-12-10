import Foundation
import CryptoKit

private let officialRecordKeyIDBytes = 32
private let officialRecordSignatureBytes = 64
private let officialRecordHeaderBytes = 120
private let officialRecordSignatureOffset = 52
private let officialRecordSignatureEnd = officialRecordSignatureOffset + officialRecordSignatureBytes
private let officialRecordSampleBytes = 20
private let officialRecordMaximumFrames = 60 * 60 * 30

private func hexKeyID(_ bytes: UnsafePointer<UInt8>) -> String {
    return (0..<officialRecordKeyIDBytes)
        .map { String(format: "%02x", bytes[$0]) }
        .joined()
}

/*
 * Trust provisioning contract:
 *   Info.plist / SMWOfficialRecordPublisherKeys:
 *     <64-character lowercase key-id hex> -> <base64 raw 32-byte Ed25519 key>
 *
 * This dictionary is part of the code-signed application bundle. Add an entry
 * only after the publisher's key and key ID have been authenticated out of
 * band and approved for inclusion in a signed app release. Do not populate it
 * from an imported record, network response, user preference, or unsigned file.
 *
 * Wire v1 signs exactly: the 120-byte little-endian header with signature[]
 * zeroed, followed by sample_count packed 20-byte samples.
 */
@_cdecl("SmwOfficialRecordAppleVerify")
public func SmwOfficialRecordAppleVerify(
    _ keyID: UnsafePointer<UInt8>?,
    _ canonicalHeader: UnsafeRawPointer?,
    _ signature: UnsafePointer<UInt8>?,
    _ samples: UnsafeRawPointer?,
    _ sampleCount: Int,
    _ context: UnsafeMutableRawPointer?
) -> Bool {
    _ = context
    guard let keyID, let canonicalHeader, let signature, let samples,
          sampleCount > 0, sampleCount <= officialRecordMaximumFrames else {
        return false
    }

    guard let keyMap = Bundle.main.infoDictionary?["SMWOfficialRecordPublisherKeys"] as? [String: String],
          let encodedKey = keyMap[hexKeyID(keyID)],
          let publicKeyData = Data(base64Encoded: encodedKey),
          publicKeyData.count == 32 else {
        return false
    }

    let (sampleByteCount, overflow) = sampleCount.multipliedReportingOverflow(by: officialRecordSampleBytes)
    guard !overflow else { return false }

    do {
        let publicKey = try Curve25519.Signing.PublicKey(rawRepresentation: publicKeyData)
        var signedMessage = Data(bytes: canonicalHeader, count: officialRecordHeaderBytes)
        // Never trust caller-provided signature bytes inside the canonical header.
        signedMessage.replaceSubrange(
            officialRecordSignatureOffset..<officialRecordSignatureEnd,
            with: Data(repeating: 0, count: officialRecordSignatureBytes)
        )
        signedMessage.append(Data(bytes: samples, count: sampleByteCount))
        let signatureData = Data(bytes: signature, count: officialRecordSignatureBytes)
        return publicKey.isValidSignature(signatureData, for: signedMessage)
    } catch {
        return false
    }
}
