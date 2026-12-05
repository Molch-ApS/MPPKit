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
import MPPModel

/// Display on Timeline, which Project keeps with its views rather than with a
/// task (#1140).
///
/// The Gantt view's own timeline data is one UTF-16 XML value:
/// `   214/CV_iew` Var2Data, field 47 (`0x2F`), in the same view as the Gantt
/// bar and filter definitions. In
/// `Corpus/mpp14timephasedsegmentsmanualoffsets.mpp` that entry starts at
/// Var2Data offset 108168 and holds a `<TLViewData …><tskSet><t …>`; each
/// `<t>` names a task's unique id in `uid` and whether it is shown with
/// `onTL="1"`. A task with no entry is not on the timeline. Milestones have
/// the same kind of entry in `<mlSet><m …>`. The samples keep both sets with
/// only their default placeholder `uid="4294967295"`.
enum MPP14Timeline {
    static let viewStorage = "   214"
    /// The timeline data's field id in `CV_iew` Var2Data.
    static let field: UInt32 = 47

    /// Task unique id -> whether the timeline shows it.
    static func flags(root: CFBStorage) -> [Int: Bool] {
        guard let xml = xml(root: root) else { return [:] }
        let bytes = Array(xml.utf8)
        var out: [Int: Bool] = [:]
        for name in ["tskSet", "mlSet"] {
            guard let set = set(named: name, in: bytes) else { continue }
            for tag in tags(in: bytes, set: set) {
                guard let raw = attribute("uid", in: tag), let uid = UInt32(raw),
                      uid != UInt32.max, uid <= UInt32(Int32.max),
                      (attribute("uidSrc", in: tag) ?? "0") == "0" else { continue }
                // A task moved between <t> and <m> can leave a stale entry in
                // one set; any "on" entry still means it is shown.
                out[Int(uid)] = (out[Int(uid)] ?? false) || attribute("onTL", in: tag) == "1"
            }
        }
        return out
    }

    /// The timeline XML value, or nil when the file has no timeline data.
    static func xml(root: CFBStorage) -> String? {
        guard let meta = root.streamIfPresent(path: "\(viewStorage)/CV_iew/VarMeta"),
              let data = root.streamIfPresent(path: "\(viewStorage)/CV_iew/Var2Data"),
              let entry = MPP.parseVarMeta(meta).entries.first(where: { $0.field & 0xFFFF == field })
        else { return nil }
        let payload = MPP.readVar(data, offset: entry.offset)
        return payload.isEmpty ? nil : MPP.decodeUnicode(payload)
    }

    /// `xml` with `<tskSet>` and `<mlSet>` made to match `tasks`: one entry for
    /// each task on the timeline, keeping the entry (and so its bar format) a
    /// task already had, and a milestone's entry in `<mlSet>`. Tasks the plan
    /// does not hold, and tasks taken off the timeline, lose their entry. Nil
    /// when the value has neither set.
    static func updated(_ xml: String, tasks: [ProjectTask]) -> String? {
        let bytes = Array(xml.utf8)
        let byUID = Dictionary(tasks.map { ($0.uid, $0) }, uniquingKeysWith: { a, _ in a })
        let sets = ["tskSet", "mlSet"].compactMap { name -> (String, SetRange)? in
            set(named: name, in: bytes).map { (name, $0) }
        }
        guard !sets.isEmpty else { return nil }
        let present = Set(sets.map(\.0))
        // Where each task's entry already is, so a real file's own choice of
        // <t> or <m> is kept rather than guessed.
        var existing: [Int: String] = [:]
        for (name, set) in sets {
            for tag in tags(in: bytes, set: set) {
                guard let raw = attribute("uid", in: tag), let uid = UInt32(raw),
                      uid != UInt32.max, uid <= UInt32(Int32.max),
                      existing[Int(uid)] == nil else { continue }
                existing[Int(uid)] = name
            }
        }
        func wantedSet(_ task: ProjectTask) -> String {
            if let name = existing[task.uid] { return name }
            if (task.milestone || task.durationDays == 0) && present.contains("mlSet") { return "mlSet" }
            return present.contains("tskSet") ? "tskSet" : "mlSet"
        }

        var seen = Set<Int>()
        var replacements: [(Range<Int>, [UInt8])] = []
        for (name, set) in sets {
            var content: [UInt8] = []
            for tag in tags(in: bytes, set: set) {
                guard let raw = attribute("uid", in: tag), let uid32 = UInt32(raw),
                      uid32 != UInt32.max, uid32 <= UInt32(Int32.max) else {
                    content += tag                         // the default entry
                    continue
                }
                let uid = Int(uid32)
                guard let task = byUID[uid], task.displayOnTimeline, wantedSet(task) == name,
                      seen.insert(uid).inserted else { continue }
                content += setAttribute("onTL", "1", in: tag)
            }
            for task in tasks where task.displayOnTimeline && !seen.contains(task.uid)
                && wantedSet(task) == name {
                content += newTag(task, set: name)
                seen.insert(task.uid)
            }
            replacements.append((set.openEnd..<set.closeStart, content))
        }

        var out = bytes
        for (range, content) in replacements.sorted(by: { $0.0.lowerBound > $1.0.lowerBound }) {
            out.replaceSubrange(range, with: content)
        }
        return String(decoding: out, as: UTF8.self)
    }

    // MARK: XML

    private struct SetRange {
        let entry: String
        /// Just past the opening tag.
        let openEnd: Int
        /// The entries between the tags.
        let content: Range<Int>
        /// The first byte of the closing tag.
        let closeStart: Int
    }

    private static func set(named name: String, in bytes: [UInt8]) -> SetRange? {
        guard let open = find(Array("<\(name)".utf8), in: bytes),
              let end = tagEnd(in: bytes, from: open),
              let close = find(Array("</\(name)>".utf8), in: bytes, from: end + 1)
        else { return nil }
        return SetRange(entry: name == "mlSet" ? "m" : "t", openEnd: end + 1,
                        content: (end + 1)..<close, closeStart: close)
    }

    private static func tags(in bytes: [UInt8], set: SetRange) -> [[UInt8]] {
        let slice = Array(bytes[set.content])
        var out: [[UInt8]] = []
        var i = 0
        while let start = find(Array("<\(set.entry)".utf8), in: slice, from: i) {
            let next = start + 1 + set.entry.utf8.count
            guard next < slice.count, slice[next] == 0x20 || slice[next] == 0x3E || slice[next] == 0x2F
            else { i = next; continue }
            guard let end = tagEnd(in: slice, from: start) else { break }
            out.append(Array(slice[start..<(end + 1)]))
            i = end + 1
        }
        return out
    }

    private static func find(_ needle: [UInt8], in bytes: [UInt8], from: Int = 0) -> Int? {
        guard !needle.isEmpty, bytes.count >= needle.count else { return nil }
        var i = max(0, from)
        while i + needle.count <= bytes.count {
            var j = 0
            while j < needle.count, bytes[i + j] == needle[j] { j += 1 }
            if j == needle.count { return i }
            i += 1
        }
        return nil
    }

    /// The `>` that ends a tag, ignoring `>` inside quoted attribute values.
    private static func tagEnd(in bytes: [UInt8], from start: Int) -> Int? {
        var quote: UInt8?
        var i = start
        while i < bytes.count {
            let c = bytes[i]
            if let q = quote {
                if c == q { quote = nil }
            } else if c == 0x22 || c == 0x27 {
                quote = c
            } else if c == 0x3E {
                return i
            }
            i += 1
        }
        return nil
    }

    private static func attribute(_ name: String, in tag: [UInt8]) -> String? {
        for (n, range) in attributes(tag) where n == name {
            return String(decoding: tag[range], as: UTF8.self)
        }
        return nil
    }

    private static func setAttribute(_ name: String, _ value: String, in tag: [UInt8]) -> [UInt8] {
        let replacement = Array(value.utf8)
        if let range = attributes(tag).first(where: { $0.0 == name })?.1 {
            var out = Array(tag[..<range.lowerBound])
            out += replacement
            out += Array(tag[range.upperBound...])
            return out
        }
        let inside = tag.count > 1 && tag[tag.count - 2] == 0x2F ? tag.count - 2 : tag.count - 1
        var out = Array(tag[..<inside])
        out += Array(" \(name)=\"".utf8)
        out += replacement
        out += Array("\"".utf8)
        out += Array(tag[inside...])
        return out
    }

    private static func attributes(_ tag: [UInt8]) -> [(String, Range<Int>)] {
        var out: [(String, Range<Int>)] = []
        var i = 1
        while i < tag.count, !space(tag[i]), tag[i] != 0x2F, tag[i] != 0x3E { i += 1 }
        while i < tag.count {
            while i < tag.count, space(tag[i]) { i += 1 }
            guard i < tag.count, tag[i] != 0x2F, tag[i] != 0x3E else { break }
            let nameStart = i
            while i < tag.count, !space(tag[i]), tag[i] != 0x3D, tag[i] != 0x2F, tag[i] != 0x3E { i += 1 }
            let name = String(decoding: tag[nameStart..<i], as: UTF8.self)
            while i < tag.count, space(tag[i]) { i += 1 }
            guard i < tag.count, tag[i] == 0x3D else { continue }
            i += 1
            while i < tag.count, space(tag[i]) { i += 1 }
            guard i < tag.count, tag[i] == 0x22 || tag[i] == 0x27 else { continue }
            let quote = tag[i]
            i += 1
            let start = i
            while i < tag.count, tag[i] != quote { i += 1 }
            out.append((name, start..<i))
            if i < tag.count { i += 1 }
        }
        return out
    }

    private static func space(_ c: UInt8) -> Bool {
        c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D
    }

    /// A timeline entry as Project writes one: the same shape as the set's
    /// default entry, with the task's unique id and GUID.
    private static func newTag(_ task: ProjectTask, set: String) -> [UInt8] {
        let id = guid(task.guid)
        let tag = set == "mlSet"
            ? "<m id=\"\(id)\" uid=\"\(task.uid)\" uidSrc=\"0\" onTL=\"1\" fmt=\"2\" x=\"0\" y=\"20\""
                + " top=\"0\" barid=\"4294967295\"/>"
            : "<t id=\"\(id)\" uid=\"\(task.uid)\" uidSrc=\"0\" onTL=\"1\" fmt=\"0\""
                + " ch=\"4294967295\" barid=\"4294967295\"/>"
        return Array(tag.utf8)
    }

    /// The task's 16 on-disk GUID bytes as Project writes them in XML: the
    /// first three fields little-endian, the last eight in order. The file's
    /// GUID bytes are the little-endian form; `   214/Props` in
    /// `Corpus/mpp14task.mpp` holds the text `{8677E811-…}` and its bytes
    /// `11 E8 77 86 …` at file offset 8964.
    private static func guid(_ bytes: [UInt8]) -> String {
        let b = bytes.count == 16 ? bytes : [UInt8](repeating: 0, count: 16)
        let order = [3, 2, 1, 0, 5, 4, 7, 6, 8, 9, 10, 11, 12, 13, 14, 15]
        let digits = Array("0123456789ABCDEF")
        func hex(_ range: Range<Int>) -> String {
            var out = ""
            for i in range {
                let byte = b[order[i]]
                out.append(digits[Int(byte >> 4)])
                out.append(digits[Int(byte & 0x0F)])
            }
            return out
        }
        return "{\(hex(0..<4))-\(hex(4..<6))-\(hex(6..<8))-\(hex(8..<10))-\(hex(10..<16))}"
    }
}
