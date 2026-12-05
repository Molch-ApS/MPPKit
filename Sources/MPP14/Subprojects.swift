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

extension MPP {
    /// The `Props` entry that ties an inserted subproject, or an external task,
    /// to its file. Project stores a small directory here rather than the path
    /// on the task row: task unique IDs point into string blocks, by item.
    ///
    /// The layout is the one Project writes and MPXJ reads: a header holding
    /// the byte offset of the item-offset list, then one 20-byte item header
    /// (16-byte GUID, type byte, flags) and its blocks. The type byte selects
    /// how many offsets follow; type 1, which Project writes for an inserted
    /// subproject, is `unique IDs, path, file name`. Only the path is needed
    /// here, and the offsets are masked to 17 bits as Project and MPXJ do.
    public enum SubprojectData {
        /// Task unique ID -> the other plan's path.
        public static func parse(_ data: [UInt8]) -> [Int: String] {
            guard data.count >= 12, let limit = BinaryReader(data).u32(at: 8) else { return [:] }
            let end = min(Int(limit), data.count)
            var out: [Int: String] = [:]
            func u32(_ at: Int) -> UInt32? {
                at >= 0 && at + 4 <= data.count ? BinaryReader(data).u32(at: at) : nil
            }
            func u16(_ at: Int) -> UInt16? {
                at >= 0 && at + 2 <= data.count ? BinaryReader(data).u16(at: at) : nil
            }
            func cString(_ at: Int) -> (text: String, next: Int)? {
                guard at >= 0, at <= data.count else { return nil }
                var i = at
                while i < data.count, data[i] != 0 { i += 1 }
                guard i < data.count else { return nil }
                return (String(decoding: data[at..<i], as: UTF8.self), i + 1)
            }
            func unicode(_ at: Int, size: Int) -> String? {
                guard at >= 0, at + size <= data.count else { return nil }
                return MPP.decodeUnicode(Array(data[at..<at + size]))
            }
            /// The path from the block a subproject item points at.
            func path(_ fileAt: Int) -> String? {
                // The block before the path is a header, a zero word and a
                // narrow (DOS) copy of the same path. A unicode copy follows,
                // and that is the one Project shows.
                var i = fileAt + 18 + 4
                guard let dos = cString(i) else { return nil }
                i = dos.next + 24
                guard let size = u32(i) else { return nil }
                i += 4
                if size == 0 { return dos.text }
                guard let chars = u32(i) else { return nil }
                i += 6
                return unicode(i, size: Int(chars)) ?? dos.text
            }
            func read(header: Int, uidAt: Int, fileAt: Int) {
                guard uidAt >= 0, let uid = u32(uidAt), uid > 0, uid <= 0x7FFF_FFFF,
                      let file = path(fileAt) else { return }
                // Project reads the path at the task's unique ID, and the word
                // after it is a type, not part of the path.
                out[Int(uid)] = file
            }
            func readMany(header: Int, uidAt: Int, fileAt: Int) {
                var at = uidAt
                while at < fileAt {
                    read(header: header, uidAt: at, fileAt: fileAt)
                    at += 4
                }
            }

            var offset = 12
            while offset + 4 <= end {
                guard let word = u32(offset) else { break }
                let header = Int(word & 0x1FFFF)
                offset += 4
                guard header >= 0, header + 17 <= data.count else { continue }
                switch data[header + 16] {
                case 0x00, 0x10:
                    offset += 8
                case 0x0B, 0x99, 0x09, 0x0D:
                    guard let uid = u32(offset), let file = u32(offset + 8),
                          let _ = u32(offset + 12) else { break }
                    offset += 16
                    readMany(header: header, uidAt: Int(uid & 0x1FFFF), fileAt: Int(file & 0x1FFFF))
                case 0x03, 0x11, 0x91:
                    guard let uid = u32(offset), let file = u32(offset + 4) else { break }
                    offset += 16
                    readMany(header: header, uidAt: Int(uid & 0x1FFFF), fileAt: Int(file & 0x1FFFF))
                case 0x81, 0x83, 0x41:
                    guard let uid = u32(offset), let file = u32(offset + 4) else { break }
                    offset += 16
                    readMany(header: header, uidAt: Int(uid & 0x1FFFF), fileAt: Int(file & 0x1FFFF))
                case 0x01, 0x08:
                    guard let uid = u32(offset), let file = u32(offset + 4) else { break }
                    offset += 12
                    readMany(header: header, uidAt: Int(uid & 0x1FFFF), fileAt: Int(file & 0x1FFFF))
                case 0xC0:
                    guard let file = u32(offset) else { break }
                    offset += 16
                    readMany(header: header, uidAt: header, fileAt: Int(file & 0x1FFFF))
                case 0x05:
                    guard let uid = u32(offset), let file = u32(offset + 4) else { break }
                    offset += 12
                    read(header: header, uidAt: Int(uid & 0x1FFFF), fileAt: Int(file & 0x1FFFF))
                case 0x45:
                    guard let uid = u32(offset), let file = u32(offset + 4) else { break }
                    offset += 16
                    read(header: header, uidAt: Int(uid & 0x1FFFF), fileAt: Int(file & 0x1FFFF))
                case 0x02:
                    offset += 8
                case 0x04:
                    guard let file = u32(offset) else { break }
                    offset += 8
                    read(header: header, uidAt: -1, fileAt: Int(file & 0x1FFFF))
                case 0x89, 0x8D:
                    guard let uid = u16(offset), let file = u16(offset + 8) else { break }
                    offset += 20
                    readMany(header: header, uidAt: Int(uid), fileAt: Int(file))
                case 0x0A:
                    guard let uid = u16(offset), let file = u16(offset + 4) else { break }
                    offset += 12
                    readMany(header: header, uidAt: Int(uid), fileAt: Int(file))
                case 0x44:
                    guard let file = u32(offset) else { break }
                    offset += 12
                    read(header: header, uidAt: -1, fileAt: Int(file & 0x1FFFF))
                case 0x80:
                    offset += 12
                default:
                    offset += 12
                }
            }
            return out
        }

        /// The `Props` entry for `entries` (task unique ID and path), grouped by
        /// path as Project groups them. An empty list gives the 16-byte header
        /// Project's blank template carries.
        public static func build(_ entries: [(uid: Int, file: String)]) -> [UInt8] {
            var paths: [String] = []
            var uids: [String: [Int]] = [:]
            for entry in entries where entry.uid > 0 && !entry.file.isEmpty {
                if uids[entry.file] == nil { paths.append(entry.file) }
                uids[entry.file, default: []].append(entry.uid)
            }
            if paths.isEmpty {
                var empty = BinaryWriter()
                empty.u32(16)
                empty.u32(1)
                empty.u32(12)
                empty.u32(0)
                return empty.bytes
            }

            // 20-byte item header, its unique-ID records, then the path block
            // and the file-name block. The header's words are interleaved with
            // the item data offsets, four per type-1 item: Project reads the
            // header, then the three offsets that follow it.
            let headerSize = 12 + 16 * paths.count
            var items: [[UInt8]] = []
            var words: [[Int]] = []
            var cursor = headerSize
            for path in paths {
                let itemUIDs = uids[path] ?? []
                let header = cursor
                let uidAt = header + 20
                let pathBlock = stringBlock(path)
                let pathAt = uidAt + 8 * itemUIDs.count
                let nameBlock = stringBlock(fileName(path))
                let nameAt = pathAt + pathBlock.count
                words.append([header, uidAt, pathAt, nameAt])

                var item = BinaryWriter()
                item.append([UInt8](repeating: 0, count: 16))
                item.u8(1)                       // type: unique IDs, path, file name
                item.u8(0); item.u8(1); item.u8(0)
                for uid in itemUIDs {
                    item.u32(UInt32(clamping: uid))
                    item.u32(0x067D_0000)        // Project's own type word
                }
                item.append(pathBlock)
                item.append(nameBlock)
                items.append(item.bytes)
                cursor = nameAt + nameBlock.count
            }

            var out = BinaryWriter()
            out.u32(UInt32(cursor))
            out.u32(UInt32(paths.count + 1))
            out.u32(UInt32(headerSize))
            for item in words { for offset in item { out.u32(UInt32(offset)) } }
            for item in items { out.append(item) }
            return out.bytes
        }

        /// One path block: header, zero word, the narrow path, a 24-byte block,
        /// then the UTF-16 path with its length words. The first and last are
        /// what Project and MPXJ read; the middle keeps the same shape.
        private static func stringBlock(_ text: String) -> [UInt8] {
            var out = BinaryWriter()
            out.append([UInt8](repeating: 0, count: 18))
            out.u32(0)
            out.append(Array(text.utf8))
            out.u8(0)
            out.append([0xFF, 0xFF, 0xAD, 0xDE])
            out.append([UInt8](repeating: 0, count: 20))
            let unicode = MPP.encodeUnicode(text)
            out.u32(UInt32(6 + unicode.count))      // the record's own byte count
            out.u32(UInt32(unicode.count))
            out.u16(3)
            out.append(unicode)
            return out.bytes
        }

        /// The file name at the end of a path, either separator.
        private static func fileName(_ path: String) -> String {
            if let name = path.split(whereSeparator: { $0 == "\\" || $0 == "/" }).last.map(String.init),
               !name.isEmpty {
                return name
            }
            return path
        }
    }
}
