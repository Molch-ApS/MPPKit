// MPPKit: Microsoft Project (.mpp) files in Swift
// Copyright (C) 2026 Henrik Petersen
//
// This program is free software: you can redistribute it and/or modify it
// under the terms of the GNU Affero General Public License version 3 as
// published by the Free Software Foundation. It is distributed WITHOUT ANY
// WARRANTY; see the LICENSE file for details. https://mppstudio.com
//
// SPDX-License-Identifier: AGPL-3.0-only

import XCTest
import Foundation
@testable import MPP14
import MPPCFB
import MPPModel

/// Password protection. `Tests/Files/Protected-Plan.mpp` was saved by Project for
/// Microsoft 365 with the protection password `pass` and the write reservation
/// password `write`: three tasks (Design, Build, Test) and one resource, Ana.
final class ProtectionTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    /// A sample, or a test file (`Tests/Files`): one an outside reader can't
    /// open, so it stays out of `Samples`, which CI checks against one.
    private func sample(_ name: String) throws -> [UInt8] {
        let sample = Self.root.appendingPathComponent("Samples/\(name).mpp")
        let url = FileManager.default.fileExists(atPath: sample.path) ? sample
            : Self.root.appendingPathComponent("Tests/Files/\(name).mpp")
        return [UInt8](try Data(contentsOf: url))
    }

    private func hex(_ s: String) -> [UInt8] {
        let digits = Array(s.filter { !$0.isWhitespace })
        return stride(from: 0, to: digits.count, by: 2).map { UInt8(String(digits[$0...$0 + 1]), radix: 16)! }
    }

    // MARK: - The building blocks, against published test vectors

    func testHashes() {
        XCTAssertEqual(Crypto.sha1([]), hex("da39a3ee5e6b4b0d3255bfef95601890afd80709"))
        XCTAssertEqual(Crypto.sha1(Array("abc".utf8)), hex("a9993e364706816aba3e25717850c26c9cd0d89d"))
        XCTAssertEqual(Crypto.sha1(Array("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq".utf8)),
                       hex("84983e441c3bd26ebaae4aa1f95129e5e54670f1"))
        XCTAssertEqual(Crypto.sha512(Array("abc".utf8)), hex("""
            ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a
            2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f
            """))
        XCTAssertEqual(Crypto.sha512(Array(("abcdefghbcdefghicdefghijdefghijkefghijklfghijklmghijklmn"
                                            + "hijklmnoijklmnopjklmnopqklmnopqrlmnopqrsmnopqrstnopqrstu").utf8)), hex("""
            8e959b75dae313da8cf4f72814fc143f8f7779c6eb9f7fa17299aeadb6889018
            501d289e4900f7e4331b99dec4b5433ac7d329eeb6dd26545e96e55b874be909
            """))
    }

    /// Apple platforms hash and encrypt with the system's library, the others with
    /// ours: both must give these bytes, at every length around a block's end.
    func testHashesOfLongAndOddLengths() {
        let message = (0..<10_007).map { UInt8(truncatingIfNeeded: $0 * 7 + 3) }
        XCTAssertEqual(Crypto.sha1(message), hex("0f14e5aa64266720b4cf2ddd47c083b3e16ed927"))
        XCTAssertEqual(Crypto.sha512(message), hex("0a7f08ab43d314c2c821ab43698a0d6d56131f0185b981bba0ae361c3e891e93"
                                                   + "88412130c12a700ab05948d0b062c045ff58b1158ca8f5e8aafdff87a81043d1"))
        var sha1: [UInt8] = [], sha512: [UInt8] = []
        for n in 0...260 { sha1 = Crypto.sha1(sha1 + message[..<n]); sha512 = Crypto.sha512(sha512 + message[..<n]) }
        XCTAssertEqual(sha1, hex("fe7d2ad78d6d603b177045553dabad8f93eb79ba"))
        XCTAssertEqual(sha512, hex("6cea28ec4af7d8fe028ed5cf118fd547cbd38c48e4fc7ba290e353142dc8c893"
                                   + "2f6e43f23ec954e8d8289099dec762c6ad26586df60b90f462527210d93e248a"))
    }

    func testCBCOfManyBlocks() {
        let data = (0..<4096).map { UInt8(truncatingIfNeeded: $0 * 11 + 5) }, iv = Array(data[100..<116])
        for size in [16, 24, 32] {
            let aes = Crypto.AES(key: Array(data[..<size]))
            let secret = aes.encryptCBC(data, iv: iv)
            XCTAssertEqual(aes.decryptCBC(secret, iv: iv), data)
            // The same, a block at a time.
            var chained: [UInt8] = [], last = iv
            for at in stride(from: 0, to: data.count, by: 16) {
                last = zip(last, data[at..<at + 16]).map { $0 ^ $1 }
                aes.encrypt(&last)
                chained += last
            }
            XCTAssertEqual(secret, chained)
        }
        XCTAssertEqual(Crypto.AES(key: Array(data[..<32])).encryptCBC([], iv: iv), [])
    }

    func testAES() {
        // FIPS 197, appendix C.1 and C.3.
        let plain = hex("00112233445566778899aabbccddeeff")
        for (key, cipher) in [("000102030405060708090a0b0c0d0e0f", "69c4e0d86a7b0430d8cdb78070b4c55a"),
                              ("000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f",
                               "8ea2b7ca516745bfeafc49904b496089")] {
            let aes = Crypto.AES(key: hex(key))
            var block = plain
            aes.encrypt(&block)
            XCTAssertEqual(block, hex(cipher))
            aes.decrypt(&block)
            XCTAssertEqual(block, plain)
        }
        // SP 800-38A, F.2.5: CBC with AES-256.
        let aes = Crypto.AES(key: hex("603deb1015ca71be2b73aef0857d77811f352c073b6108d72d9810a30914dff4"))
        let iv = hex("000102030405060708090a0b0c0d0e0f")
        let text = hex("6bc1bee22e409f96e93d7e117393172aae2d8a571e03ac9c9eb76fac45af8e51")
        let expected = hex("f58c4c04d6e5f1ba779eabfb5f7bfbd69cfc4e967edb808d679f777bc6702c7d")
        XCTAssertEqual(aes.encryptCBC(text, iv: iv), expected)
        XCTAssertEqual(aes.decryptCBC(expected, iv: iv), text)
    }

    // MARK: - Against Project's own files

    /// Write reservations Project saved: `write`, and `øłßé`.
    func testWriteReservationVerifier() {
        let write = hex("f0b501f61aeeda20efe069906ac6ca49 f63888aa8c6d57bbeb088dac59587d1fa2477a2c")
        XCTAssertEqual(MPP14Protection.writeReservationVerifier("write", salt: Array(write[0..<16])), Array(write[16...]))
        XCTAssertNotEqual(MPP14Protection.writeReservationVerifier("Write", salt: Array(write[0..<16])), Array(write[16...]))
        let unicode = hex("04da774a85b4a7b0f01708fffceea03c 1085b2e554a013df7299e5a64e48e7567a3a4570")
        XCTAssertEqual(MPP14Protection.writeReservationVerifier("øłßé", salt: Array(unicode[0..<16])), Array(unicode[16...]))
    }

    /// The description Project saved with the protection password `øłßé`: the
    /// password is plain UTF-16LE, nothing normalised.
    func testUnicodeProtectionPassword() throws {
        let xml = #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?>"# + "\r\n"
            + #"<encryption xmlns="http://schemas.microsoft.com/office/2006/encryption" xmlns:p="http://schemas.microsoft.com/office/2006/keyEncryptor/password" xmlns:c="http://schemas.microsoft.com/office/2006/keyEncryptor/certificate"><keyData saltSize="16" blockSize="16" keyBits="256" hashSize="64" cipherAlgorithm="AES" cipherChaining="ChainingModeCBC" hashAlgorithm="SHA512" saltValue="d9wc+uLP6VN5Nc0Skj0qeQ=="/><keyEncryptors><keyEncryptor uri="http://schemas.microsoft.com/office/2006/keyEncryptor/password"><p:encryptedKey spinCount="100000" saltSize="16" blockSize="16" keyBits="256" hashSize="64" cipherAlgorithm="AES" cipherChaining="ChainingModeCBC" hashAlgorithm="SHA512" saltValue="PZYFVqz/m7cfrTlj5z2NCw==" encryptedVerifierHashInput="ls2Uwp8OHUU1iXJYxx0Vqg==" encryptedVerifierHashValue="evPCf7jyywDmHnZ+zkgPIukjGurAngvlMfE5L1FM+LiBtdsYiM2514k/EbWCgEC9+sjIY/JuJBq0XXC5Jf97Pw==" encryptedKeyValue="Witaz97zsAasx27/tO4s7GOlD2l/k6IEJlkHC439Fuo="/></keyEncryptor></keyEncryptors></encryption>"#
        let description = try EncryptionDescription(EncryptionDescription.header + Array(xml.utf8))
        XCTAssertEqual(try description.secretKey(password: "øłßé").count, 32)
        XCTAssertThrowsError(try description.secretKey(password: "oslo"))
    }

    func testProjectsProtectedPlan() throws {
        let bytes = try sample("Protected-Plan")
        XCTAssertEqual(try MPP14Protection.state(of: bytes),
                       MPP14Protection.State(openPassword: true, writeReservation: true))
        XCTAssertThrowsError(try MPP14File(bytes: bytes)) { XCTAssertEqual("\($0)", "\(MPPError.passwordProtected)") }
        XCTAssertThrowsError(try MPP14Protection.unlock(bytes, password: "Pass")) {
            XCTAssertEqual("\($0)", "\(MPPError.wrongPassword)")
        }
        XCTAssertTrue(try MPP14Protection.checkWriteReservation(bytes, password: "write"))
        XCTAssertFalse(try MPP14Protection.checkWriteReservation(bytes, password: "pass"))

        let plain = try MPP14Protection.unlock(bytes, password: "pass")
        XCTAssertEqual(try MPP14Protection.state(of: plain), MPP14Protection.State(writeReservation: true))
        XCTAssertTrue(try MPP14Protection.checkWriteReservation(plain, password: "write"))
        let project = try MPP14File(bytes: plain).readProject()
        XCTAssertEqual(project.tasks.map(\.name), ["Design", "Build", "Test"])
        XCTAssertEqual(project.resources.map(\.name), ["Ana"])
        XCTAssertEqual(project.assignments.count, 2)
    }

    // MARK: - Round trips

    /// Every protection on, then off again: the streams come back exactly.
    func testProtectAndUnlock() throws {
        let original = try sample("MPPKit-Feature-Sample")
        let settings = MPP14Protection.Settings(openPassword: "øłßé", writeReservation: .password("write"),
                                                readOnlyRecommended: true)
        let locked = try MPP14Protection.protect(original, settings)
        XCTAssertEqual(try MPP14Protection.state(of: locked),
                       MPP14Protection.State(openPassword: true, writeReservation: true, readOnlyRecommended: true))
        XCTAssertEqual(summarySecurity(locked), 3)
        XCTAssertThrowsError(try MPP14File(bytes: locked))
        XCTAssertThrowsError(try MPP14Protection.unlock(locked, password: "oslo"))
        XCTAssertTrue(try MPP14Protection.checkWriteReservation(locked, password: "write"))
        XCTAssertFalse(try MPP14Protection.checkWriteReservation(locked, password: "writ"))

        // Encrypted streams are no longer the plain ones.
        let before = streams(original), during = streams(locked)
        XCTAssertNotEqual(before["   114/TBkndTask/FixedData"], during["   114/TBkndTask/FixedData"])
        XCTAssertNotEqual(before["   114/Props"], during["   114/Props"])
        XCTAssertEqual(before["   114/TBkndTask/FixedMeta"], during["   114/TBkndTask/FixedMeta"])

        let unlocked = try MPP14Protection.unlock(locked, password: "øłßé")
        XCTAssertEqual(try MPP14Protection.state(of: unlocked),
                       MPP14Protection.State(writeReservation: true, readOnlyRecommended: true))
        XCTAssertEqual(summarySecurity(unlocked), 2)
        let after = streams(unlocked)
        XCTAssertEqual(Set(before.keys), Set(after.keys))
        for (path, data) in before where !["Props14", "\u{5}SummaryInformation"].contains(path) {
            XCTAssertEqual(after[path], data, path)
        }
        let expected = try MPP14File(bytes: original).readProject()
        let read = try MPP14File(bytes: unlocked).readProject()
        XCTAssertEqual(read.tasks.map(\.name), expected.tasks.map(\.name))
        XCTAssertEqual(read.tasks.map(\.start), expected.tasks.map(\.start))

        // Removing everything leaves a plain file.
        let plain = try MPP14Protection.protect(unlocked, MPP14Protection.Settings())
        XCTAssertEqual(try MPP14Protection.state(of: plain), MPP14Protection.State())
        XCTAssertEqual(summarySecurity(plain), 0)
        XCTAssertTrue(try MPP14Protection.checkWriteReservation(plain, password: "anything"))
    }

    /// A write reservation kept as it is, or changed, on a plan Project protected.
    func testWriteReservationKeptOrChanged() throws {
        let plain = try MPP14Protection.unlock(try sample("Protected-Plan"), password: "pass")
        let kept = try MPP14Protection.protect(plain, .init(openPassword: "neu", writeReservation: .keep))
        XCTAssertTrue(try MPP14Protection.checkWriteReservation(kept, password: "write"))
        XCTAssertNoThrow(try MPP14Protection.unlock(kept, password: "neu"))
        let changed = try MPP14Protection.protect(plain, .init(writeReservation: .password("neu")))
        XCTAssertEqual(try MPP14Protection.state(of: changed), MPP14Protection.State(writeReservation: true))
        XCTAssertTrue(try MPP14Protection.checkWriteReservation(changed, password: "neu"))
        XCTAssertFalse(try MPP14Protection.checkWriteReservation(changed, password: "write"))
    }

    func testPasswordsProjectCannotSave() throws {
        let bytes = try sample("Blank-Template")
        let long = String(repeating: "a", count: MPP14Protection.maximumPasswordLength + 1)
        XCTAssertThrowsError(try MPP14Protection.protect(bytes, .init(openPassword: long)))
        XCTAssertThrowsError(try MPP14Protection.protect(bytes, .init(writeReservation: .password(""))))
        XCTAssertNoThrow(try MPP14Protection.protect(bytes, .init(writeReservation: .password(String(long.dropLast())))))
    }

    // MARK: - Helpers

    private func streams(_ bytes: [UInt8]) -> [String: [UInt8]] {
        guard let file = try? CFBFile(bytes: bytes) else { return [:] }
        return Dictionary(file.root.walk().compactMap { e in e.node.streamBytes.map { (e.path, $0) } },
                          uniquingKeysWith: { a, _ in a })
    }

    private func summarySecurity(_ bytes: [UInt8]) -> Int {
        guard let si = streams(bytes)["\u{5}SummaryInformation"] else { return -1 }
        return OLEPropertySet.parse(si)[0]?[0x13]?.intValue ?? 0
    }
}
