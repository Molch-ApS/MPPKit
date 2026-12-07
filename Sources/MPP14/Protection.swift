// MPPKit: Microsoft Project (.mpp) files in Swift
// Copyright (C) 2026 Henrik Petersen
//
// This program is free software: you can redistribute it and/or modify it
// under the terms of the GNU Affero General Public License version 3 as
// published by the Free Software Foundation. It is distributed WITHOUT ANY
// WARRANTY; see the LICENSE file for details. https://mppstudio.com
//
// SPDX-License-Identifier: AGPL-3.0-only

#if os(WASI)
import FoundationEssentials
#else
import Foundation
#endif
import MPPCFB

/// The three protections Project offers in Save Options:
///
/// - the **protection password**, needed to open the plan: its streams are encrypted
///   ([MS-OFFCRYPTO] agile encryption, with Project's own stream layout);
/// - the **write reservation password**, needed to save changes: a salted verifier,
///   nothing encrypted;
/// - **read-only recommended**: one bit.
///
/// A protected file is unlocked into a plain one before `MPP14File` reads it, and
/// a plain file the writer built is protected afterwards. Passwords are never kept.
public enum MPP14Protection {

    /// Which protections a file has. `Props14` is never encrypted, so this can be
    /// read without a password.
    public struct State: Equatable, Sendable {
        public var openPassword = false
        public var writeReservation = false
        public var readOnlyRecommended = false

        public init(openPassword: Bool = false, writeReservation: Bool = false, readOnlyRecommended: Bool = false) {
            self.openPassword = openPassword
            self.writeReservation = writeReservation
            self.readOnlyRecommended = readOnlyRecommended
        }

        public var isProtected: Bool { openPassword || writeReservation || readOnlyRecommended }
    }

    /// The write reservation a protected file gets.
    public enum WriteReservation: Equatable, Sendable {
        /// None: the file opens for editing.
        case none
        /// The plain file's own, unchanged (it can only be kept, not read back).
        case keep
        /// A new verifier for this password, with a new salt.
        case password(String)
    }

    /// What `protect` puts on a plain file.
    public struct Settings: Equatable, Sendable {
        public var openPassword: String?
        public var writeReservation: WriteReservation
        public var readOnlyRecommended: Bool

        public init(openPassword: String? = nil, writeReservation: WriteReservation = .none,
                    readOnlyRecommended: Bool = false) {
            self.openPassword = openPassword
            self.writeReservation = writeReservation
            self.readOnlyRecommended = readOnlyRecommended
        }
    }

    /// The longest password Project saves, of either kind: with 32 characters or
    /// more, its save fails.
    public static let maximumPasswordLength = 31

    // MARK: - Reading

    public static func state(of bytes: [UInt8]) throws -> State {
        state(MPP.parseProps(try CFBFile(bytes: bytes).root.stream(Key.stream)))
    }

    /// Opens a file protected with a protection password: the same file with its
    /// streams decrypted, the password's description dropped and bit 0 cleared.
    /// The write reservation and read-only recommended stay. A file without a
    /// protection password comes back unchanged.
    public static func unlock(_ bytes: [UInt8], password: String) throws -> [UInt8] {
        let file = try CFBFile(bytes: bytes)
        let root = file.root
        var props14 = MPP.parseProps(try root.stream(Key.stream))
        guard state(props14).openPassword else { return bytes }
        guard let info = props14.values[Key.encryption] else {
            throw MPPError.malformed("protected, without an encryption description")
        }
        let description = try EncryptionDescription(info)
        let secret = try description.secretKey(password: password)
        let mask = 0xFF ^ (props14.values[Key.xorKey]?.first ?? 1)
        try transformStreams(root) { data, storage, stream in
            switch stream {
            case "Props": return data.map { $0 ^ mask }
            default:
                guard !data.isEmpty, let streamNumber = Number.streams[stream] else { return data }
                guard let storageNumber = Number.storages[storage] else {
                    throw MPPError.unsupported("protected data in \(storage), a storage no protected plan has shown")
                }
                let r = BinaryReader(data)
                guard let length = r.u32(at: 0).map(Int.init), (data.count - 8) % 16 == 0, length <= data.count - 8 else {
                    throw MPPError.malformed("encrypted \(storage)/\(stream) has a bad length")
                }
                var plain = segments(Array(data[8...]), key: secret, salt: description.keySalt,
                                     storage: storageNumber, stream: streamNumber, encrypt: false)
                plain.removeLast(plain.count - length)
                return stream == "Var2Data" ? plain : plain.map { $0 ^ mask }
            }
        }
        setState(&props14) { $0 &= ~Bit.openPassword }
        removeItems(&props14, [Key.encryption, Key.xorKey])
        root.addStream(Key.stream, MPP.buildProps(props14))
        setSummarySecurity(root, clear: Security.openPassword, set: 0)
        return try CFBWriter.write(root: root, rootCLSID: file.rootCLSID)
    }

    /// Whether `password` is the file's write reservation password. A file
    /// without one accepts any password, as Project does.
    public static func checkWriteReservation(_ bytes: [UInt8], password: String) throws -> Bool {
        let props14 = MPP.parseProps(try CFBFile(bytes: bytes).root.stream(Key.stream))
        guard state(props14).writeReservation, let item = props14.values[Key.writeReservation] else { return true }
        guard item.count == 40 else { throw MPPError.unsupported("a write reservation of \(item.count) bytes") }
        return writeReservationVerifier(password, salt: Array(item[0..<16])) == Array(item[16..<36])
    }

    // MARK: - Writing

    /// Puts `settings` on a plain file, replacing whatever protection the plain
    /// file carried (a file with a protection password is unlocked first).
    public static func protect(_ bytes: [UInt8], _ settings: Settings) throws -> [UInt8] {
        for case let password? in [settings.openPassword, settings.writeReservation.password] {
            guard !password.isEmpty else { throw MPPError.invalidProject("an empty password") }
            guard password.utf16.count <= maximumPasswordLength else {
                throw MPPError.invalidProject("a password longer than \(maximumPasswordLength) characters")
            }
        }
        let file = try CFBFile(bytes: bytes)
        let root = file.root
        var props14 = MPP.parseProps(try root.stream(Key.stream))
        let before = state(props14)
        guard !before.openPassword else { throw MPPError.invalidProject("the file is still encrypted") }
        if !before.isProtected, settings == Settings() { return bytes }

        removeItems(&props14, [Key.encryption, Key.xorKey])
        var bits: UInt8 = settings.readOnlyRecommended ? Bit.readOnlyRecommended : 0
        switch settings.writeReservation {
        case .none:
            removeItems(&props14, [Key.writeReservation])
        case .keep:
            bits |= before.writeReservation ? Bit.writeReservation : 0
        case .password(let password):
            removeItems(&props14, [Key.writeReservation])
            let salt = Crypto.random(16)
            addItem(&props14, Key.writeReservation, salt + writeReservationVerifier(password, salt: salt) + [0, 0, 0, 0])
            bits |= Bit.writeReservation
        }

        if let password = settings.openPassword {
            let description = EncryptionDescription.new()
            let secret = Crypto.random(32)
            try transformStreams(root) { data, storage, stream in
                switch stream {
                case "Props": return data.map { $0 ^ 0xFE }
                default:
                    guard !data.isEmpty, let streamNumber = Number.streams[stream] else { return data }
                    guard let storageNumber = Number.storages[storage] else {
                        throw MPPError.unsupported("protecting \(storage), a storage no protected plan has shown")
                    }
                    var plain = stream == "Var2Data" ? data : data.map { $0 ^ 0xFE }
                    plain += Crypto.random((16 - plain.count % 16) % 16)    // Project pads with random bytes
                    let cipher = segments(plain, key: secret, salt: description.keySalt,
                                          storage: storageNumber, stream: streamNumber, encrypt: true)
                    var out = BinaryWriter()
                    out.u32(UInt32(data.count))
                    out.u32(0)
                    out.append(cipher)
                    return out.bytes
                }
            }
            // The description goes before the write reservation, as Project lists them.
            let reservation = props14.values[Key.writeReservation]
            removeItems(&props14, [Key.writeReservation])
            addItem(&props14, Key.encryption, try description.item(password: password, secret: secret))
            if let reservation { addItem(&props14, Key.writeReservation, reservation) }
            bits |= Bit.openPassword
        }

        setState(&props14) { $0 = $0 & ~(Bit.openPassword | Bit.writeReservation | Bit.readOnlyRecommended) | bits }
        root.addStream(Key.stream, MPP.buildProps(props14))
        setSummarySecurity(root, clear: Security.openPassword | Security.readOnlyRecommended,
                           set: (settings.openPassword != nil ? Security.openPassword : 0)
                                | (settings.readOnlyRecommended ? Security.readOnlyRecommended : 0))
        return try CFBWriter.write(root: root, rootCLSID: file.rootCLSID)
    }

    // MARK: - The write reservation verifier

    /// SHA-1 of the UTF-16LE password, spun 10,000 times as [MS-OFFCRYPTO]'s agile
    /// method spins (`H = SHA-1(n ‖ H)`, n from 0), then SHA-1 of the salt and that.
    static func writeReservationVerifier(_ password: String, salt: [UInt8]) -> [UInt8] {
        var h = Crypto.sha1(utf16LE(password))
        for n in 0..<10_000 { h = Crypto.sha1(littleEndian(UInt32(n)) + h) }
        return Crypto.sha1(salt + h)
    }

    // MARK: - Where things are

    private enum Key {
        static let stream = "Props14"
        /// One byte: bit 0 protection password, bit 1 write reservation, bit 2 read-only recommended.
        static let state: UInt32 = 0x3540_0000
        static let encryption: UInt32 = 0x3540_0004
        static let writeReservation: UInt32 = 0x3540_0005
        /// One byte; the XOR mask is 0xFF ^ it, 0xFE when the item is absent.
        static let xorKey: UInt32 = 0x3540_0007
    }

    private enum Bit {
        static let openPassword: UInt8 = 1, writeReservation: UInt8 = 2, readOnlyRecommended: UInt8 = 4
    }

    /// `SummaryInformation` property 0x13. A write reservation adds nothing to it.
    private enum Security {
        static let pid: UInt32 = 0x13
        static let openPassword: Int32 = 1, readOnlyRecommended: Int32 = 2
    }

    /// The numbers that go into each encrypted stream's IVs. Only storages shown
    /// in Project's own protected files are here: a plan with data in any other
    /// is refused rather than guessed at.
    enum Number {
        static let streams: [String: UInt16] = ["FixedData": 1, "Var2Data": 3, "Fixed2Data": 4]
        static let storages: [String: UInt16] = [
            "TBkndTask": 20, "TBkndRsc": 21, "TBkndCal": 22, "TBkndAssn": 23, "TBkndCons": 24, "TBkndOutlCode": 25,
            "CV_iew": 35, "CTable": 36, "CFilter": 38, "CEdl": 64, "CGrouping": 162, "CDrawing": 208,
            "TBkndBoardColumn": 217, "TBkndSprint": 219,
        ]
    }

    private static func state(_ props14: MPP.PropsStream) -> State {
        let b = props14.values[Key.state]?.first ?? 0
        return State(openPassword: b & Bit.openPassword != 0, writeReservation: b & Bit.writeReservation != 0,
                     readOnlyRecommended: b & Bit.readOnlyRecommended != 0)
    }

    private static func setState(_ props14: inout MPP.PropsStream, _ change: (inout UInt8) -> Void) {
        var value = props14.values[Key.state] ?? [0]
        if value.isEmpty { value = [0] }
        change(&value[0])
        if props14.values[Key.state] == nil {
            props14.order.insert(Key.state, at: 0)
            props14.typeCodes[Key.state] = 0
        }
        props14.values[Key.state] = value
    }

    private static func addItem(_ props14: inout MPP.PropsStream, _ key: UInt32, _ value: [UInt8]) {
        props14.order.append(key)
        props14.values[key] = value
        props14.typeCodes[key] = 0
    }

    private static func removeItems(_ props14: inout MPP.PropsStream, _ keys: [UInt32]) {
        props14.order.removeAll { keys.contains($0) }
        for key in keys { props14.values[key] = nil; props14.typeCodes[key] = nil }
    }

    private static func setSummarySecurity(_ root: CFBStorage, clear: Int32, set: Int32) {
        let name = "\u{5}SummaryInformation"
        guard let si = try? root.stream(name) else { return }
        let old = OLEPropertySet.parse(si)[0]?[Security.pid]?.intValue.map { Int32(truncatingIfNeeded: $0) } ?? 0
        let new = old & ~clear | set
        guard new != old else { return }
        root.addStream(name, OLEPropertySet.updatingInt32(si, Security.pid, new))
    }

    /// Runs `change` over the protected streams: the `Props` of each project
    /// folder (`   114`, `   214`) and every stream of the storages inside them.
    private static func transformStreams(_ root: CFBStorage,
                                         _ change: (_ data: [UInt8], _ storage: String, _ stream: String) throws -> [UInt8]) throws {
        for name in root.order where !name.isEmpty && name.allSatisfy({ $0 == " " || $0.isASCII && $0.isNumber })
            && name.contains(where: \.isNumber) {
            guard let folder = root.child(name) else { continue }
            for child in folder.order {
                if let props = folder.node(child)?.streamBytes, child == "Props" {
                    folder.addStream(child, try change(props, name, child))
                } else if let storage = folder.child(child) {
                    for stream in storage.order {
                        guard let data = storage.node(stream)?.streamBytes else { continue }
                        storage.addStream(stream, try change(data, child, stream))
                    }
                }
            }
        }
    }

    /// The 4,096-byte segments of one stream, each its own CBC chain whose IV is
    /// SHA-512(salt ‖ segment number ‖ storage number ‖ stream number), cut to 16 bytes.
    private static func segments(_ data: [UInt8], key: [UInt8], salt: [UInt8], storage: UInt16, stream: UInt16,
                                 encrypt: Bool) -> [UInt8] {
        let aes = Crypto.AES(key: key)
        var out: [UInt8] = []
        out.reserveCapacity(data.count)
        for (n, at) in stride(from: 0, to: data.count, by: 4096).enumerated() {
            let iv = Array(Crypto.sha512(salt + littleEndian(UInt32(n)) + littleEndian16(storage) + littleEndian16(stream))[0..<16])
            let segment = Array(data[at..<min(at + 4096, data.count)])
            out += encrypt ? aes.encryptCBC(segment, iv: iv) : aes.decryptCBC(segment, iv: iv)
        }
        return out
    }

    static func utf16LE(_ s: String) -> [UInt8] { s.utf16.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] } }
    static func littleEndian(_ v: UInt32) -> [UInt8] { (0..<4).map { UInt8(truncatingIfNeeded: v >> (8 * UInt32($0))) } }
    private static func littleEndian16(_ v: UInt16) -> [UInt8] { [UInt8(v & 0xFF), UInt8(v >> 8)] }
}

private extension MPP14Protection.WriteReservation {
    var password: String? { if case .password(let p) = self { return p }; return nil }
}

// MARK: - MPP9's protection

/// Project 2000–2003's protection, kept in the root `Props9` stream (the
/// project's own `   19/Props` is the encrypted one):
///
/// - key 0x35400000: one byte. Bit 0 is the read password, bit 1 the write
///   reservation.
/// - keys 0x35400004 and 0x35400005: a 64-byte password block. Its bytes are
///   XORed with the file's code, then the characters at `passwordIndices` are
///   the password, zero ending it. The indices are all even: Project writes
///   UTF-16, and these are each character's low byte.
/// - key 0x35400007: one byte; with a read password, the code is `0xFF ^ it`.
///   Then every `Props` and every `FixedData` stream under `   19` and `   29`
///   is XORed with that byte. `VarMeta`, `Var2Data` and `FixedMeta` stay
///   plain: they carry offsets, not project data. No sample has a non-empty
///   `Fixed2Data`, so it is left alone.
/// - `password-protected-mpp9.mpp` has 0x35400007 = 0xAA, so its code is
///   0x55: its `   19/Props` starts `EF 22 55 55 …` where the same header
///   plain is `02 77 00 00 …`, and its block at 0x35400004 decodes to
///   "password". The read and both blocks decode to "password1^2`h/Ti" with
///   codes 0xE1 and 0xE2.
/// - `writepassword9.mpp` has bit 1 only, leaves every stream plain, and its
///   0x35400007 is zero; its password block decodes to "password2^2`h/Ti"
///   with 0xFA. What picks 0xFA when there is no read password is not
///   settled, so a write-only file's password is not checked and the file
///   opens read-only. `bothpassword9.mpp` has a read password and a different
///   write one; there both blocks use the read code (0xE2).
public enum MPP9Protection {
    public static let stream = "Props9"

    public struct State: Equatable, Sendable {
        public var openPassword = false
        public var writeReservation = false

        public init(openPassword: Bool = false, writeReservation: Bool = false) {
            self.openPassword = openPassword
            self.writeReservation = writeReservation
        }

        public var isProtected: Bool { openPassword || writeReservation }
    }

    private enum Key {
        static let state: UInt32 = 0x3540_0000
        static let readPassword: UInt32 = 0x3540_0004
        static let writePassword: UInt32 = 0x3540_0005
        /// One byte; the read password's XOR code is 0xFF ^ it.
        static let xorKey: UInt32 = 0x3540_0007
    }

    /// Where the 16 password characters sit in the 64-byte block, in order.
    static let passwordIndices = [60, 30, 48, 2, 6, 14, 8, 22, 44, 12, 38, 10, 62, 16, 34, 24]

    /// Each protection `bytes` carries, or nil when this is not an MPP9 file.
    public static func state(of bytes: [UInt8]) -> State? {
        guard let file = try? CFBFile(bytes: bytes),
              let raw = try? file.root.stream(stream) else { return nil }
        return state(MPP.parseProps(raw))
    }

    /// Opens a file protected with a read password: the same file with its
    /// `Props` and `FixedData` streams XORed back, and bit 0 cleared. A file
    /// without a read password comes back unchanged.
    public static func unlock(_ bytes: [UInt8], password: String) throws -> [UInt8] {
        let file = try CFBFile(bytes: bytes)
        guard let raw = try? file.root.stream(stream) else { return bytes }
        let props = MPP.parseProps(raw)
        guard state(props).openPassword else { return bytes }
        let code = encryptionCode(props)
        if let block = props.values[Key.readPassword], !block.isEmpty {
            let expected = MPP9Protection.password(in: block, code: code)
            guard expected.isEmpty || expected == password else { throw MPPError.wrongPassword }
        }
        let root = file.root
        for (path, node) in root.walk() {
            guard let data = node.streamBytes,
                  let name = path.split(separator: "/").last.map(String.init),
                  name == "Props" || name == "FixedData" else { continue }
            root.setStream(path: path, data.map { $0 ^ code })
        }
        var unlocked = props
        if let flags = unlocked.values[Key.state]?.first {
            unlocked.values[Key.state] = [flags & ~UInt8(1)]
        }
        remove(&unlocked, Key.readPassword)
        if !state(unlocked).writeReservation { remove(&unlocked, Key.xorKey) }
        root.addStream(stream, MPP.buildProps(unlocked))
        return try CFBWriter.write(root: root, rootCLSID: file.rootCLSID)
    }

    /// Whether `password` is the file's write reservation password. A file
    /// without one accepts any password.
    public static func checkWriteReservation(_ bytes: [UInt8], password: String) throws -> Bool {
        guard let file = try? CFBFile(bytes: bytes),
              let raw = try? file.root.stream(stream) else { return true }
        let props = MPP.parseProps(raw)
        guard state(props).writeReservation, let block = props.values[Key.writePassword], !block.isEmpty else {
            return true
        }
        // A read-protected file's code decodes both blocks. A write-only file's
        // block uses a code that is not settled (`writepassword9.mpp` has 0xFA
        // where its key 0x35400007 says 0x00), so its check does not match and
        // the file stays read-only.
        return MPP9Protection.password(in: block, code: encryptionCode(props)) == password
    }

    /// The password in a 64-byte block, decoded with the file's XOR code.
    static func password(in block: [UInt8], code: UInt8) -> String {
        var bytes: [UInt8] = []
        for index in passwordIndices {
            guard index < block.count else { break }
            let character = block[index] ^ code
            if character == 0 { break }
            bytes.append(character)
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    private static func state(_ props: MPP.PropsStream) -> State {
        let bits = props.values[Key.state]?.first ?? 0
        return State(openPassword: bits & 1 != 0, writeReservation: bits & 2 != 0)
    }

    private static func encryptionCode(_ props: MPP.PropsStream) -> UInt8 {
        0xFF ^ (props.values[Key.xorKey]?.first ?? 0)
    }

    private static func remove(_ props: inout MPP.PropsStream, _ key: UInt32) {
        props.order.removeAll { $0 == key }
        props.values[key] = nil
        props.typeCodes[key] = nil
    }
}

// MARK: - The encryption description

/// `Props14` item 0x35400004: eight bytes (version 4.4, flags 0x40), then
/// [MS-OFFCRYPTO]'s agile `<encryption>` XML, with nothing after it. Only the
/// settings Project's own files use are accepted: AES-256 in CBC mode, SHA-512.
struct EncryptionDescription {
    static let header: [UInt8] = [0x04, 0x00, 0x04, 0x00, 0x40, 0x00, 0x00, 0x00]
    /// [MS-OFFCRYPTO] 2.3.4.13: the block keys of the verifier input, the verifier hash and the key.
    static let verifierInputBlock: [UInt8] = [0xFE, 0xA7, 0xD2, 0x76, 0x3B, 0x4B, 0x9E, 0x79]
    static let verifierHashBlock: [UInt8] = [0xD7, 0xAA, 0x0F, 0x6D, 0x30, 0x61, 0x34, 0x4E]
    static let keyBlock: [UInt8] = [0x14, 0x6E, 0x0B, 0xE7, 0xAB, 0xAC, 0xD0, 0xD6]
    static let spinCount = 100_000

    /// `keyData`'s salt: it goes into every stream's IVs.
    var keySalt: [UInt8]
    /// The password key encryptor's salt and spin count, and its three encrypted values.
    var passwordSalt: [UInt8]
    var spinCount: Int
    var verifierInput: [UInt8] = []
    var verifierHash: [UInt8] = []
    var encryptedKey: [UInt8] = []

    private init(keySalt: [UInt8], passwordSalt: [UInt8], spinCount: Int) {
        self.keySalt = keySalt
        self.passwordSalt = passwordSalt
        self.spinCount = spinCount
    }

    static func new() -> EncryptionDescription {
        EncryptionDescription(keySalt: Crypto.random(16), passwordSalt: Crypto.random(16), spinCount: spinCount)
    }

    init(_ item: [UInt8]) throws {
        guard item.count > 8, Array(item[0..<4]) == Array(Self.header[0..<4]) else {
            throw MPPError.unsupported("an encryption description other than version 4.4 (agile)")
        }
        let xml = String(decoding: item[8...], as: UTF8.self)
        let elements = Self.elements(xml)
        guard let keyData = elements["keyData"], let key = elements["encryptedKey"] else {
            throw MPPError.malformed("an encryption description without keyData or a password key")
        }
        for attributes in [keyData, key] {
            let settings = [attributes["cipherAlgorithm"], attributes["cipherChaining"], attributes["hashAlgorithm"],
                            attributes["keyBits"], attributes["blockSize"]]
            guard settings == ["AES", "ChainingModeCBC", "SHA512", "256", "16"] else {
                throw MPPError.unsupported("encryption \(settings.map { $0 ?? "?" }.joined(separator: " "))")
            }
        }
        func bytes(_ attributes: [String: String], _ name: String) throws -> [UInt8] {
            guard let text = attributes[name], let data = Data(base64Encoded: text) else {
                throw MPPError.malformed("encryption description: no \(name)")
            }
            return [UInt8](data)
        }
        guard let spins = key["spinCount"].flatMap(Int.init), (0...10_000_000).contains(spins) else {
            throw MPPError.malformed("encryption description: a bad spin count")
        }
        self.init(keySalt: try bytes(keyData, "saltValue"), passwordSalt: try bytes(key, "saltValue"), spinCount: spins)
        verifierInput = try bytes(key, "encryptedVerifierHashInput")
        verifierHash = try bytes(key, "encryptedVerifierHashValue")
        encryptedKey = try bytes(key, "encryptedKeyValue")
        guard keySalt.count == 16, passwordSalt.count == 16, verifierInput.count % 16 == 0,
              verifierHash.count % 16 == 0, encryptedKey.count % 16 == 0, encryptedKey.count >= 32 else {
            throw MPPError.malformed("encryption description: bad sizes")
        }
    }

    /// [MS-OFFCRYPTO] 2.3.4.11: H = SHA-512(salt ‖ password), spun; each block's
    /// key is SHA-512(H ‖ block key), cut to 32 bytes.
    private func blockKeys(_ password: String) -> (input: Crypto.AES, hash: Crypto.AES, key: Crypto.AES) {
        var h = Crypto.sha512(passwordSalt + MPP14Protection.utf16LE(password))
        for n in 0..<spinCount { h = Crypto.sha512(MPP14Protection.littleEndian(UInt32(n)) + h) }
        func aes(_ block: [UInt8]) -> Crypto.AES { Crypto.AES(key: Array(Crypto.sha512(h + block)[0..<32])) }
        return (aes(Self.verifierInputBlock), aes(Self.verifierHashBlock), aes(Self.keyBlock))
    }

    /// The streams' AES key, or `MPPError.wrongPassword`.
    func secretKey(password: String) throws -> [UInt8] {
        let keys = blockKeys(password)
        let input = keys.input.decryptCBC(verifierInput, iv: passwordSalt).prefix(16)
        let hash = keys.hash.decryptCBC(verifierHash, iv: passwordSalt).prefix(64)
        guard input.count == 16, hash.count == 64, Crypto.sha512(Array(input)) == Array(hash) else {
            throw MPPError.wrongPassword
        }
        return Array(keys.key.decryptCBC(encryptedKey, iv: passwordSalt).prefix(32))
    }

    /// The item for a new description: a new verifier, and `secret` encrypted with the password.
    func item(password: String, secret: [UInt8]) throws -> [UInt8] {
        let keys = blockKeys(password)
        let verifier = Crypto.random(16)
        let b64 = { (b: [UInt8]) in Data(b).base64EncodedString() }
        let common = "saltSize=\"16\" blockSize=\"16\" keyBits=\"256\" hashSize=\"64\" cipherAlgorithm=\"AES\" "
            + "cipherChaining=\"ChainingModeCBC\" hashAlgorithm=\"SHA512\""
        let xml = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\r\n"
            + "<encryption xmlns=\"http://schemas.microsoft.com/office/2006/encryption\" "
            + "xmlns:p=\"http://schemas.microsoft.com/office/2006/keyEncryptor/password\" "
            + "xmlns:c=\"http://schemas.microsoft.com/office/2006/keyEncryptor/certificate\">"
            + "<keyData \(common) saltValue=\"\(b64(keySalt))\"/>"
            + "<keyEncryptors><keyEncryptor uri=\"http://schemas.microsoft.com/office/2006/keyEncryptor/password\">"
            + "<p:encryptedKey spinCount=\"\(spinCount)\" \(common) saltValue=\"\(b64(passwordSalt))\" "
            + "encryptedVerifierHashInput=\"\(b64(keys.input.encryptCBC(verifier, iv: passwordSalt)))\" "
            + "encryptedVerifierHashValue=\"\(b64(keys.hash.encryptCBC(Crypto.sha512(verifier), iv: passwordSalt)))\" "
            + "encryptedKeyValue=\"\(b64(keys.key.encryptCBC(secret, iv: passwordSalt)))\"/>"
            + "</keyEncryptor></keyEncryptors></encryption>"
        // No NUL after the XML: Project refuses a description that has one.
        return Self.header + Array(xml.utf8)
    }

    /// The attributes of each element, by local name (`p:encryptedKey` → `encryptedKey`).
    private static func elements(_ xml: String) -> [String: [String: String]] {
        var out: [String: [String: String]] = [:]
        for tag in xml.split(separator: "<").dropFirst() {
            guard let close = tag.firstIndex(of: ">") else { continue }
            let body = tag[..<close]
            guard let first = body.first, first != "/", first != "?" else { continue }
            let name = body.prefix { $0 != " " && $0 != "/" && $0 != "\r" && $0 != "\n" }
            let local = String(name.split(separator: ":").last ?? name)
            var attributes: [String: String] = [:]
            var rest = body.dropFirst(name.count)
            while let eq = rest.firstIndex(of: "=") {
                let key = rest[..<eq].trimmingCharacters(in: .whitespacesAndNewlines)
                let afterEq = rest[rest.index(after: eq)...]
                guard let open = afterEq.firstIndex(of: "\""),
                      let end = afterEq[afterEq.index(after: open)...].firstIndex(of: "\"") else { break }
                attributes[key] = String(afterEq[afterEq.index(after: open)..<end])
                rest = afterEq[afterEq.index(after: end)...]
            }
            if out[local] == nil { out[local] = attributes }
        }
        return out
    }
}
