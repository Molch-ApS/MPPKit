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
import MPPKit
import MPPCFB
import MPPModel

/// Opening password-protected plans. `Tests/Files/Protected-Plan.mpp` was
/// saved by Project with the protection password `pass` and the write
/// reservation password `write`; the lab samples named here are read when
/// present and skipped otherwise.
final class PasswordTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private func sample(_ name: String) throws -> [UInt8] {
        [UInt8](try Data(contentsOf: Self.root.appendingPathComponent(name)))
    }

    /// A file from the uncompressed corpus, or a lab sample on this machine.
    private func lab(_ name: String) throws -> [UInt8] {
        var candidates = [Self.root.appendingPathComponent("Corpus/\(name)"),
                          Self.root.appendingPathComponent("Fixtures/\(name)")]
        if let corpus = ProcessInfo.processInfo.environment["MPP_CORPUS"] {
            candidates.insert(URL(fileURLWithPath: corpus).appendingPathComponent(name), at: 0)
        }
        if let found = candidates.first(where: { FileManager.default.fileExists(atPath: $0.path) }) {
            return [UInt8](try Data(contentsOf: found))
        }
        // The uncommitted sample tree on this machine: find the file by name
        // without depending on where it is filed.
        let samples = URL(fileURLWithPath: "/samples")
        if let walk = FileManager.default.enumerator(at: samples, includingPropertiesForKeys: nil) {
            for case let url as URL in walk where url.lastPathComponent == name {
                return [UInt8](try Data(contentsOf: url))
            }
        }
        throw XCTSkip("no \(name)")
    }

    private func hex(_ s: String) -> [UInt8] {
        let digits = Array(s.filter { !$0.isWhitespace })
        return stride(from: 0, to: digits.count, by: 2).map { UInt8(String(digits[$0...$0 + 1]), radix: 16)! }
    }

    // MARK: - Opening

    func testPlainFileOpens() throws {
        let project = try Project.open(data: Data(try sample("Samples/Blank-Template.mpp")))
        XCTAssertFalse(project.isReadOnly)
        XCTAssertFalse(project.tasks.isEmpty)
    }

    /// Project for Microsoft 365: the read password is needed, and the write
    /// password is a separate, still-unopened protection.
    func testReadPassword() throws {
        let bytes = try sample("Tests/Files/Protected-Plan.mpp")
        let project = try Project.open(data: Data(bytes), password: "pass")
        XCTAssertEqual(project.tasks.map(\.name), ["Design", "Build", "Test"])
        XCTAssertEqual(project.resources.map(\.name), ["Ana"])
        XCTAssertTrue(project.isReadOnly)

        XCTAssertThrowsError(try Project.open(data: Data(bytes))) {
            XCTAssertEqual("\($0)", "\(MPPError.passwordProtected)")
        }
        XCTAssertThrowsError(try Project.open(data: Data(bytes), password: "Pass")) {
            XCTAssertEqual("\($0)", "\(MPPError.wrongPassword)")
        }
    }

    /// A file Project 2019 saved: the same agile description and stream
    /// layout as the fixture above, from another Project version.
    func testProject2019ProtectedFile() throws {
        let bytes = try lab("PasswordProtected.mpp")
        let project = try Project.open(data: Data(bytes), password: "pass")
        XCTAssertEqual(project.title, "Project2019")
        XCTAssertEqual(project.tasks.map(\.name), ["t"])
        XCTAssertFalse(project.isReadOnly)
    }

    func testWriteReservationOnlyOpensReadOnly() throws {
        let plain = try sample("Samples/Blank-Template.mpp")
        let reserved = try MPP14Protection.protect(plain, .init(writeReservation: .password("write")))
        let without = try Project.open(data: Data(reserved))
        XCTAssertTrue(without.isReadOnly)
        XCTAssertFalse(without.tasks.isEmpty)

        let with = try Project.open(data: Data(reserved), password: "write")
        XCTAssertFalse(with.isReadOnly)
        XCTAssertEqual(with.tasks.count, without.tasks.count)
    }

    /// After the read password, the write reservation still leaves it
    /// read-only until its own password is given.
    func testReadPasswordLeavesWriteReservation() throws {
        let plain = try MPP14Protection.unlock(try sample("Tests/Files/Protected-Plan.mpp"), password: "pass")
        XCTAssertTrue(try Project.open(data: Data(plain)).isReadOnly)
        XCTAssertFalse(try Project.open(data: Data(plain), password: "write").isReadOnly)
    }

    // MARK: - MPP9

    /// Project 2000–2003 scatters the password through a 64-byte block, XORed
    /// with the file's code. These blocks are from the four lab samples.
    func testMPP9PasswordBlock() {
        let read = hex("""
            d4549200c232960093008126bf758e00ce3f1e00984a85008825d67b93688000
            cd35b561e100d320cb7aa760d000943b9200de6db979ab518969c43791008957
            """)
        XCTAssertEqual(MPP9Protection.password(in: read, code: 0xE1), "password1^2`h/Ti")

        let both = hex("""
            d7549100c132950090008226bc758d00cd3f1d009b4a86008b25d57b90688300
            ce35b661e200d020c87aa460d300973b9100dd6dba79a8518a69c73792008a57
            """)
        XCTAssertEqual(MPP9Protection.password(in: both, code: 0xE2), "password1^2`h/Ti")

        let write = hex("""
            cf548900d9328d0088009a26a4759500d53f0500834a9e009325cd7b88689b00
            d635ae61fa00c820d07abc60c8008f3b8900c56da279b0519269df378a009257
            """)
        XCTAssertEqual(MPP9Protection.password(in: write, code: 0xFA), "password2^2`h/Ti")
    }

    /// The XOR and password-block round trip without needing a lab file.
    func testMPP9UnlockInPlace() throws {
        let code: UInt8 = 0xE1
        let root = CFBStorage()
        root.addStream("Props9", mpp9Props(flags: 3, password: "secret", code: code))
        let plainProps = hex("0277000002770000") + [0, 0, 0, 0, 0, 0, 0, 0]
        let plainFixed = hex("0000ffff00000000")
        let project = root.addStorage("   19")
        project.addStream("Props", plainProps.map { $0 ^ code })
        project.addStorage("TBkndTask").addStream("FixedData", plainFixed.map { $0 ^ code })
        let file = try CFBWriter.write(root: root, rootCLSID: CFBFile.projectRootCLSID)

        XCTAssertThrowsError(try MPP9Protection.unlock(file, password: "wrong")) {
            XCTAssertEqual("\($0)", "\(MPPError.wrongPassword)")
        }
        let unlocked = try MPP9Protection.unlock(file, password: "secret")
        let cfb = try CFBFile(bytes: unlocked)
        XCTAssertEqual(try cfb.root.stream(path: "   19/Props"), plainProps)
        XCTAssertEqual(try cfb.root.stream(path: "   19/TBkndTask/FixedData"), plainFixed)
        XCTAssertEqual(MPP9Protection.state(of: unlocked), .init(writeReservation: true))
    }

    private func mpp9Props(flags: UInt8, password: String, code: UInt8) -> [UInt8] {
        var props = MPP.PropsStream()
        func add(_ key: UInt32, _ value: [UInt8]) {
            props.order.append(key)
            props.values[key] = value
            props.typeCodes[key] = 0
        }
        var block = [UInt8](repeating: code, count: 64)
        for (i, character) in Array(password.utf8).enumerated() {
            block[MPP9Protection.passwordIndices[i]] = character ^ code
        }
        add(0x3540_0000, [flags])
        add(0x3540_0004, block)
        add(0x3540_0007, [0xFF ^ code])
        return MPP.buildProps(props)
    }

    func testMPP9ReadPassword() throws {
        let bytes = try lab("password-protected-mpp9.mpp")
        XCTAssertEqual(MPP9Protection.state(of: bytes), .init(openPassword: true))
        XCTAssertThrowsError(try Project.open(data: Data(bytes))) {
            XCTAssertEqual("\($0)", "\(MPPError.passwordProtected)")
        }
        XCTAssertThrowsError(try Project.open(data: Data(bytes), password: "Password")) {
            XCTAssertEqual("\($0)", "\(MPPError.wrongPassword)")
        }
        let project = try Project.open(data: Data(bytes), password: "password")
        XCTAssertEqual(project.tasks.map(\.name), ["Task from a password protected file"])
        XCTAssertFalse(project.isReadOnly)
    }

    func testMPP9BothPasswords() throws {
        let bytes = try lab("bothpassword9.mpp")
        XCTAssertEqual(MPP9Protection.state(of: bytes), .init(openPassword: true, writeReservation: true))
        XCTAssertTrue(try MPP9Protection.checkWriteReservation(bytes, password: "password2^2`h/Ti"))
        XCTAssertFalse(try MPP9Protection.checkWriteReservation(bytes, password: "password1^2`h/Ti"))
        let project = try Project.open(data: Data(bytes), password: "password1^2`h/Ti")
        XCTAssertEqual(project.tasks.map(\.name), ["Task One"])
        // Only the read password was given; the write reservation stays.
        XCTAssertTrue(project.isReadOnly)
        XCTAssertThrowsError(try Project.open(data: Data(bytes)))
    }

    func testMPP9WritePasswordOnly() throws {
        let bytes = try lab("writepassword9.mpp")
        XCTAssertEqual(MPP9Protection.state(of: bytes), .init(writeReservation: true))
        let project = try Project.open(data: Data(bytes))
        XCTAssertEqual(project.title, "writepassword")
        XCTAssertTrue(project.isReadOnly)
        XCTAssertEqual(project.tasks.map(\.name), ["Task One"])
    }
}
