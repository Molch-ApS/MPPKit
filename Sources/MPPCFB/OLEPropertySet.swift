// MPPKit: Microsoft Project (.mpp) files in Swift
// Copyright (C) 2026 Henrik Petersen
//
// Portions are ported from pymppwriter, Copyright (c) Kevin McAleer,
// under the MIT License; see THIRD_PARTY_NOTICES.md.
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

/// Reader for OLE property sets ([MS-OLEPS]), the format behind a compound
/// file's `\x05SummaryInformation` and `\x05DocumentSummaryInformation` streams.
///
/// These carry the document metadata Project writes alongside the project data
/// — title, author, manager, company and so on. They are entirely independent of
/// the MPP14 block structures, which is why they are parsed separately.
///
/// Layout:
///   header       28 bytes: byte order, version, system id, CLSID, section count
///   section list 20 bytes each: FMTID (16) + offset to the section
///   section      8 bytes: size + property count, then count x (id, offset)
///   property     type (4 bytes) + value
///
/// Property offsets are relative to the start of their section.
public enum OLEPropertySet {

    public enum Value: Equatable, Sendable {
        case string(String)
        case int(Int32)
        case uint(UInt32)
        case double(Double)
        case boolean(Bool)
        case null
        case unsupported(UInt32)

        public var stringValue: String? {
            if case .string(let s) = self { return s }
            return nil
        }

        public var intValue: Int? {
            switch self {
            case .int(let v): return Int(v)
            case .uint(let v): return Int(v)
            default: return nil
            }
        }
    }

    /// One section: property id -> value, plus the section's FMTID.
    public struct Section: Sendable {
        public var formatID: [UInt8]
        public var properties: [UInt32: Value]

        public subscript(id: UInt32) -> Value? { properties[id] }
        public func string(_ id: UInt32) -> String? {
            guard let s = properties[id]?.stringValue, !s.isEmpty else { return nil }
            return s
        }
    }

    public struct Document: Sendable {
        public var sections: [Section]
        public subscript(index: Int) -> Section? {
            index < sections.count ? sections[index] : nil
        }
    }

    // MARK: - Variant type tags ([MS-OLEPS] 2.15)

    private enum VT {
        static let i2: UInt32 = 2
        static let i4: UInt32 = 3
        static let r4: UInt32 = 4
        static let r8: UInt32 = 5
        static let bool: UInt32 = 11
        static let i1: UInt32 = 16
        static let ui1: UInt32 = 17
        static let ui2: UInt32 = 18
        static let ui4: UInt32 = 19
        static let i8: UInt32 = 20
        static let ui8: UInt32 = 21
        static let lpstr: UInt32 = 30
        static let lpwstr: UInt32 = 31
        static let filetime: UInt32 = 64
        static let blob: UInt32 = 65
        static let cf: UInt32 = 71
        static let clsid: UInt32 = 72
        static let vector: UInt32 = 0x1000
        static let variant: UInt32 = 12
    }

    public static func parse(_ bytes: [UInt8]) -> Document {
        let r = BinaryReader(bytes)
        guard bytes.count >= 28 else { return Document(sections: []) }
        let sectionCount = Int(r.u32(at: 24) ?? 0)
        guard sectionCount > 0, sectionCount < 64 else { return Document(sections: []) }

        var sections: [Section] = []
        for s in 0..<sectionCount {
            let entry = 28 + s * 20
            guard entry + 20 <= bytes.count else { break }
            let fmtid = Array(bytes[entry..<entry + 16])
            guard let sectionOffset = r.u32(at: entry + 16) else { break }

            guard let size = r.u32(at: Int(sectionOffset)),
                  let count = r.u32(at: Int(sectionOffset) + 4) else { break }
            let sectionEnd = min(Int(sectionOffset) + Int(size), bytes.count)
            guard count < 4096 else { break }

            // Property 1 is the code page that LPSTR values are encoded in.
            var codePage: UInt32 = 1252
            for i in 0..<Int(count) {
                let e = Int(sectionOffset) + 8 + i * 8
                guard e + 8 <= bytes.count else { break }
                // A VT_I2: the type, then the value (65001 reads as -535).
                if r.u32(at: e) == 1, let off = r.u32(at: e + 4),
                   let v = r.u16(at: Int(sectionOffset) + Int(off) + 4) {
                    codePage = UInt32(v)
                }
            }

            var props: [UInt32: Value] = [:]
            for i in 0..<Int(count) {
                let e = Int(sectionOffset) + 8 + i * 8
                guard e + 8 <= bytes.count else { break }
                guard let id = r.u32(at: e), let off = r.u32(at: e + 4) else { break }
                let pos = Int(sectionOffset) + Int(off)
                guard pos >= 0, pos + 4 <= sectionEnd, pos + 4 <= bytes.count else { continue }
                props[id] = decode(bytes, at: pos, codePage: codePage)
            }
            sections.append(Section(formatID: fmtid, properties: props))
        }
        return Document(sections: sections)
    }

    private static func decode(_ bytes: [UInt8], at pos: Int, codePage: UInt32) -> Value {
        let r = BinaryReader(bytes)
        guard let vtype = r.u32(at: pos) else { return .null }
        // Vector types and VT_VARIANT are not used by the properties Project
        // writes; report rather than guess.
        if vtype & VT.vector != 0 || vtype == VT.variant { return .unsupported(vtype) }

        switch vtype {
        case VT.lpstr:
            guard let len = r.u32(at: pos + 4) else { return .null }
            let start = pos + 8
            let end = min(start + Int(len), bytes.count)
            guard start <= end else { return .null }
            var raw = Array(bytes[start..<end])
            while raw.last == 0 { raw.removeLast() }
            return .string(decodeString(raw, codePage: codePage))
        case VT.lpwstr:
            guard let len = r.u32(at: pos + 4) else { return .null }
            let start = pos + 8
            let end = min(start + Int(len) * 2, bytes.count)
            guard start <= end else { return .null }
            var raw = Array(bytes[start..<end])
            while raw.count >= 2, raw.suffix(2) == [0, 0] { raw.removeLast(2) }
            return .string(decodeUTF16LE(raw))
        case VT.i1:
            guard let v = r.u8(at: pos + 4) else { return .null }
            return .int(Int32(Int8(bitPattern: v)))
        case VT.ui1:
            guard let v = r.u8(at: pos + 4) else { return .null }
            return .uint(UInt32(v))
        case VT.i2:
            guard let v = r.u16(at: pos + 4) else { return .null }
            return .int(Int32(Int16(bitPattern: v)))
        case VT.ui2:
            guard let v = r.u16(at: pos + 4) else { return .null }
            return .uint(UInt32(v))
        case VT.i4:
            return r.i32(at: pos + 4).map { .int($0) } ?? .null
        case VT.ui4:
            return r.u32(at: pos + 4).map { .uint($0) } ?? .null
        case VT.i8:
            guard let v = r.u64(at: pos + 4) else { return .null }
            // Value.int is 32-bit; Project's own properties never exceed that,
            // and truncating keeps the low-order value rather than throwing.
            return .int(Int32(truncatingIfNeeded: v))
        case VT.ui8:
            return r.u64(at: pos + 4).map { .uint(UInt32(truncatingIfNeeded: $0)) } ?? .null
        case VT.r4:
            guard let v = r.u32(at: pos + 4) else { return .null }
            return .double(Double(Float(bitPattern: v)))
        case VT.r8:
            return r.f64(at: pos + 4).map { .double($0) } ?? .null
        case VT.bool:
            guard let v = r.u16(at: pos + 4) else { return .null }
            return .boolean(v != 0)
        case VT.filetime:
            guard let v = r.u64(at: pos + 4) else { return .null }
            return .double(filetimeToInterval(v))
        default:
            return .unsupported(vtype)
        }
    }

    // MARK: - Writing

    /// Replace or add string properties in one section of a property set,
    /// keeping every other property byte-for-byte.
    ///
    /// Values are written as `VT_LPSTR` in the section's own code page
    /// (property 1), which is how Project writes them. Ported from
    /// pymppwriter's `update_property_set_strings` (MIT).
    public static func updatingStrings(_ bytes: [UInt8], _ updates: [UInt32: String],
                                       section target: Int = 0) -> [UInt8] {
        guard var sections = rawSections(bytes), target < sections.count else { return bytes }
        let codePage = sections[target].codePage
        for (pid, value) in updates { sections[target].set(pid, lpstr(value, codePage: codePage)) }
        return build(bytes, sections)
    }

    /// Set a `VT_I4` property in one section, keeping every other property
    /// byte-for-byte; `nil` removes it.
    public static func updatingInt32(_ bytes: [UInt8], _ pid: UInt32, _ value: Int32?,
                                     section target: Int = 0) -> [UInt8] {
        guard var sections = rawSections(bytes), target < sections.count else { return bytes }
        if let value {
            var w = BinaryWriter()
            w.u32(VT.i4)
            w.u32(UInt32(bitPattern: value))
            sections[target].set(pid, w.bytes)
        } else {
            sections[target].remove(pid)
        }
        return build(bytes, sections)
    }

    // MARK: - User-defined properties

    /// The FMTID of the user-defined section of `DocumentSummaryInformation`,
    /// where Project keeps File > Properties > Custom.
    public static let userDefinedFormatID: [UInt8] = [0x05, 0xD5, 0xCD, 0xD5, 0x9C, 0x2E, 0x1B, 0x10,
                                                      0x93, 0x97, 0x08, 0x00, 0x2B, 0x2C, 0xF9, 0xAE]

    /// A property linked to content ("Link to content" in File > Properties
    /// > Custom) has a second property at its id plus this, naming its
    /// source. Project fills in its value on every save.
    public static let linkFlag: UInt32 = 0x0100_0000

    /// The user-defined properties, by name, in the order the file lists
    /// them. Their names come from the section's dictionary (property 0).
    /// Properties linked to content are left out: their values are Project's.
    public static func userProperties(_ bytes: [UInt8]) -> [(name: String, value: Value)] {
        guard let sections = rawSections(bytes),
              let i = sections.firstIndex(where: { $0.formatID == userDefinedFormatID }) else { return [] }
        let section = sections[i]
        let names = dictionary(section)
        let doc = parse(bytes)
        guard i < doc.sections.count else { return [] }
        return section.order.compactMap { pid in
            // A name on an id with the link flag is a value MPPKit before
            // 0.5.4 numbered there; Project names only the values.
            guard pid > 1, pid & linkFlag != 0 || section.raw[pid | linkFlag] == nil,
                  let name = names.first(where: { $0.pid == pid })?.name,
                  let value = doc.sections[i][pid] else { return nil }
            return (name, value)
        }
    }

    /// Set user-defined string properties by name, or remove them (nil),
    /// keeping every other property byte-for-byte. Names compare without
    /// regard to case, as in Project. A new value is written as `VT_LPSTR`
    /// in the section's code page; a stream without the section gets one in
    /// UTF-8 (code page 65001), as Project writes it.
    ///
    /// Microsoft Project drops a single value over about 41.5 KB, and every
    /// file property once they pass about 512 KB together, without a word.
    /// Callers keep well under both.
    public static func updatingUserProperties(_ bytes: [UInt8], _ updates: [String: String?]) -> [UInt8] {
        guard var sections = rawSections(bytes) else { return bytes }
        let i: Int
        if let found = sections.firstIndex(where: { $0.formatID == userDefinedFormatID }) {
            i = found
        } else {
            guard updates.values.contains(where: { $0 != nil }) else { return bytes }
            var section = RawSection(formatID: userDefinedFormatID, order: [], raw: [:])
            section.set(1, [0x02, 0, 0, 0, 0xE9, 0xFD, 0, 0])      // VT_I2 65001
            sections.append(section)
            i = sections.count - 1
        }
        var names = dictionary(sections[i])
        var codePage = sections[i].codePage
        // Text the section's code page can't hold (Greek, Polish, Chinese in
        // a 1252 section) would turn to "?": the section becomes UTF-8, as
        // Project writes new files, its other text kept.
        let texts = updates.keys.map { $0 } + updates.values.compactMap { $0 }
        if !texts.allSatisfy({ fits($0, codePage: codePage) }) {
            toUTF8(&sections[i])
            codePage = 65001
        }
        // MPPKit before 0.5.4 numbered new values after the highest id, often
        // a link's: Project took them for links and dropped them on save.
        // They move to values' ids, their bytes unchanged.
        var renumbered = false
        for (n, entry) in names.enumerated() where entry.pid & linkFlag != 0 {
            let pid = nextValueID(sections[i], names)
            if let raw = sections[i].raw[entry.pid] {
                sections[i].remove(entry.pid)
                sections[i].set(pid, raw)
            }
            names[n].pid = pid
            renumbered = true
        }
        guard renumbered || !updates.isEmpty else { return bytes }
        for (name, value) in updates.sorted(by: { $0.key < $1.key }) {
            // Names match regardless of case, as in Project; `lowercased()`
            // because the WebAssembly Foundation has no caseInsensitiveCompare.
            let key = name.lowercased()
            let existing = names.first { $0.name.lowercased() == key }?.pid
            // A property linked to content stays Project's.
            if let pid = existing, sections[i].raw[pid | linkFlag] != nil { continue }
            if let value {
                let pid = existing ?? nextValueID(sections[i], names)
                if existing == nil { names.append((pid, name)) }
                sections[i].set(pid, lpstr(value, codePage: codePage))
            } else if let pid = existing {
                names.removeAll { $0.pid == pid }
                sections[i].remove(pid)
            }
        }
        sections[i].set(0, dictionaryBytes(names, codePage: codePage), first: true)
        return build(bytes, sections)
    }

    /// The next free id for a value: past every id in the section with the
    /// link flag taken off. Never one with the flag, which Project reads as a
    /// link's source, and never one a link is left for, which would make the
    /// value linked.
    private static func nextValueID(_ section: RawSection, _ names: [(pid: UInt32, name: String)]) -> UInt32 {
        let ids = (section.order + names.map(\.pid)).map { $0 & ~linkFlag }
        return max(1, ids.max() ?? 1) + 1
    }

    // MARK: - Raw sections

    /// A section as raw property values, in the file's order.
    private struct RawSection {
        var formatID: [UInt8]
        var order: [UInt32]
        var raw: [UInt32: [UInt8]]

        /// The code page LPSTR values are encoded in (property 1).
        var codePage: UInt32 {
            guard let cp = raw[1], cp.count >= 6, let v = BinaryReader(cp).u16(at: 4) else { return 1252 }
            return UInt32(v)
        }

        mutating func set(_ pid: UInt32, _ bytes: [UInt8], first: Bool = false) {
            raw[pid] = bytes
            guard !order.contains(pid) else { return }
            if first { order.insert(pid, at: 0) } else { order.append(pid) }
        }

        mutating func remove(_ pid: UInt32) {
            raw[pid] = nil
            order.removeAll { $0 == pid }
        }
    }

    private static func rawSections(_ bytes: [UInt8]) -> [RawSection]? {
        let r = BinaryReader(bytes)
        guard bytes.count >= 28, let sectionCount = r.u32(at: 24), sectionCount > 0,
              sectionCount < 64 else { return nil }
        var sections: [RawSection] = []
        for s in 0..<Int(sectionCount) {
            let entry = 28 + s * 20
            guard entry + 20 <= bytes.count, let offset = r.u32(at: entry + 16).map(Int.init),
                  let size = r.u32(at: offset).map(Int.init),
                  let count = r.u32(at: offset + 4).map(Int.init), count < 4096 else { return nil }
            var entries: [(UInt32, Int)] = []
            for i in 0..<count {
                guard let pid = r.u32(at: offset + 8 + i * 8),
                      let poff = r.u32(at: offset + 12 + i * 8) else { return nil }
                entries.append((pid, Int(poff)))
            }
            let bounds = entries.map(\.1).sorted() + [size]
            var raw: [UInt32: [UInt8]] = [:]
            for (pid, poff) in entries {
                let next = bounds.first { $0 > poff } ?? size
                let lo = offset + poff, hi = min(offset + next, bytes.count)
                guard lo <= hi else { return nil }
                raw[pid] = Array(bytes[lo..<hi])
            }
            sections.append(RawSection(formatID: Array(bytes[entry..<entry + 16]),
                                       order: entries.map(\.0), raw: raw))
        }
        return sections
    }

    /// The property set with these sections, under the original header.
    private static func build(_ original: [UInt8], _ sections: [RawSection]) -> [UInt8] {
        var built: [(formatID: [UInt8], body: [UInt8])] = []
        for section in sections {
            let base = 8 + section.order.count * 8
            var body = BinaryWriter()
            var table = BinaryWriter()
            for pid in section.order {
                table.u32(pid)
                table.u32(UInt32(base + body.count))
                body.append(section.raw[pid] ?? [])
                body.pad(toMultipleOf: 4)
            }
            var out = BinaryWriter()
            out.u32(UInt32(base + body.count))
            out.u32(UInt32(section.order.count))
            out.append(table.bytes)
            out.append(body.bytes)
            built.append((section.formatID, out.bytes))
        }
        var out = BinaryWriter()
        out.append(Array(original.prefix(24)))
        out.u32(UInt32(built.count))
        var position = 28 + built.count * 20
        for section in built {
            out.append(section.formatID)
            out.u32(UInt32(position))
            position += section.body.count
        }
        for section in built { out.append(section.body) }
        return out.bytes
    }

    /// A `VT_LPSTR` value: type, byte count with the terminator, the text.
    private static func lpstr(_ value: String, codePage: UInt32) -> [UInt8] {
        var encoded = encodeString(value, codePage: codePage)
        encoded.append(0)
        var w = BinaryWriter()
        w.u32(VT.lpstr)
        w.u32(UInt32(encoded.count))
        w.append(encoded)
        w.pad(toMultipleOf: 4)
        return w.bytes
    }

    /// The dictionary (property 0): `u32` count, then per entry the property
    /// id, the name's length with its terminator and the name. In code page
    /// 1200 the length counts UTF-16 units and each entry is padded to 4
    /// bytes; otherwise it counts bytes in the section's code page.
    private static func dictionary(_ section: RawSection) -> [(pid: UInt32, name: String)] {
        guard let d = section.raw[0] else { return [] }
        let r = BinaryReader(d)
        let utf16 = section.codePage == 1200
        var out: [(UInt32, String)] = []
        var p = 4
        for _ in 0..<min(Int(r.u32(at: 0) ?? 0), 4096) {
            guard let pid = r.u32(at: p), let len = r.u32(at: p + 4).map(Int.init) else { break }
            p += 8
            let size = utf16 ? len * 2 : len
            guard p + size <= d.count else { break }
            var raw = Array(d[p..<p + size])
            if utf16 {
                while raw.count >= 2, raw.suffix(2) == [0, 0] { raw.removeLast(2) }
                out.append((pid, decodeUTF16LE(raw)))
                p = (p + size + 3) & ~3
            } else {
                while raw.last == 0 { raw.removeLast() }
                out.append((pid, decodeString(raw, codePage: section.codePage)))
                p += size
            }
        }
        return out
    }

    private static func dictionaryBytes(_ names: [(pid: UInt32, name: String)], codePage: UInt32) -> [UInt8] {
        var w = BinaryWriter()
        w.u32(UInt32(names.count))
        for (pid, name) in names {
            w.u32(pid)
            if codePage == 1200 {
                let units = Array(name.utf16) + [0]
                w.u32(UInt32(units.count))
                for u in units { w.u8(UInt8(u & 0xFF)); w.u8(UInt8(u >> 8)) }
                w.pad(toMultipleOf: 4)
            } else {
                let encoded = encodeString(name, codePage: codePage) + [0]
                w.u32(UInt32(encoded.count))
                w.append(encoded)
            }
        }
        w.pad(toMultipleOf: 4)
        return w.bytes
    }

    /// Whether `s` is written in `codePage` without loss.
    private static func fits(_ s: String, codePage: UInt32) -> Bool {
        if codePage == 65001 || codePage == 1200 { return true }
        #if !canImport(Darwin)
        if let encoded = WindowsCodePage.encode(s, codePage: codePage) { return encoded.fits }
        #endif
        guard let encoding = stringEncoding(codePage: codePage) else { return true }
        return s.data(using: encoding, allowLossyConversion: false) != nil
    }

    /// The section in UTF-8 (code page 65001): its code page, every `VT_LPSTR`
    /// value decoded in the old code page and written again. The dictionary is
    /// written by the caller, in the new code page.
    private static func toUTF8(_ section: inout RawSection) {
        let old = section.codePage
        for pid in section.order where pid > 1 {
            guard let raw = section.raw[pid], let type = BinaryReader(raw).u32(at: 0), type == VT.lpstr,
                  let length = BinaryReader(raw).u32(at: 4).map(Int.init), 8 + length <= raw.count else { continue }
            var text = Array(raw[8..<8 + length])
            while text.last == 0 { text.removeLast() }
            section.raw[pid] = lpstr(decodeString(text, codePage: old), codePage: 65001)
        }
        section.set(1, [0x02, 0, 0, 0, 0xE9, 0xFD, 0, 0])      // VT_I2 65001
    }

    private static func encodeString(_ s: String, codePage: UInt32) -> [UInt8] {
        switch codePage {
        case 65001: return Array(s.utf8)
        default:
            #if !canImport(Darwin)
            if let encoded = WindowsCodePage.encode(s, codePage: codePage) { return encoded.bytes }
            #endif
            let encoding = stringEncoding(codePage: codePage) ?? .windowsCP1252
            return s.data(using: encoding, allowLossyConversion: true).map { [UInt8]($0) }
                ?? Array(s.utf8)
        }
    }

    /// The Foundation encoding for a Windows code page number, as property 1
    /// of a section declares it (1252, 1250, 932, ...).
    public static func stringEncoding(codePage: UInt32) -> String.Encoding? {
        #if canImport(Darwin)
        let cf = CFStringConvertWindowsCodepageToEncoding(codePage)
        guard cf != kCFStringEncodingInvalidId else { return nil }
        return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))
        #else
        // swift-corelibs-foundation has no CFString code-page table.
        switch codePage {
        case 1250: return .windowsCP1250
        case 1251: return .windowsCP1251
        case 1252: return .windowsCP1252
        case 1253: return .windowsCP1253
        case 1254: return .windowsCP1254
        case 932: return .shiftJIS
        case 65001: return .utf8
        default: return nil
        }
        #endif
    }

    /// FILETIME is 100-nanosecond ticks since 1601-01-01; `Date` counts seconds
    /// from 1970-01-01.
    private static func filetimeToInterval(_ ticks: UInt64) -> Double {
        let secondsBetweenEpochs: Double = 11_644_473_600
        return Double(ticks) / 10_000_000 - secondsBetweenEpochs
    }

    /// Decode a single-byte-coded string using the section's declared code page,
    /// falling back to Latin-1 so no byte is ever lost.
    private static func decodeString(_ raw: [UInt8], codePage: UInt32) -> String {
        switch codePage {
        case 1200: return decodeUTF16LE(raw)
        case 65001: return String(decoding: raw, as: UTF8.self)
        default: return decode(raw, codePage: codePage) ?? latin1(raw)
        }
    }

    /// `bytes` in a Windows code page as text, on every platform; nil when the
    /// code page isn't known or the bytes aren't valid in it.
    public static func decode(_ bytes: [UInt8], codePage: UInt32) -> String? {
        #if !canImport(Darwin)
        if let s = WindowsCodePage.decode(bytes, codePage: codePage) { return s }
        #endif
        return stringEncoding(codePage: codePage).flatMap { String(bytes: bytes, encoding: $0) }
    }

    /// Latin-1 cannot fail, and preserves every byte value.
    private static func latin1(_ bytes: [UInt8]) -> String {
        String(bytes.map { Character(Unicode.Scalar($0)) })
    }
}
