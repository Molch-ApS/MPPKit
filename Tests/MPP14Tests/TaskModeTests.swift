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
@testable import MPP14
import MPPModel
import MPPCFB

/// Task Mode in Project 2010 files (#1140): field 1280 is the task's manual
/// flag in files whose field map has no field 1408. Its bit is at the field's
/// place among the second block's entries, so Project's per-file field-map
/// order decides it, not the Fixed2Meta item size.
final class TaskModeTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private func corpus(_ name: String) -> [UInt8]? {
        let dir = ProcessInfo.processInfo.environment["MPP_CORPUS"].map { URL(fileURLWithPath: $0) }
            ?? Self.root.appendingPathComponent("Corpus")
        return (try? Data(contentsOf: dir.appendingPathComponent(name))).map { [UInt8]($0) }
    }

    private func taskClass(_ file: MPP14File) -> MPP14File.EntityClass {
        MPP14File.EntityClass(root: file.root, storage: "\(MPP.projectStorage)/TBkndTask",
                              metaSize: MPP.taskMetaSize, meta2Size: MPP.taskMeta2Size,
                              propsKey: MPP.PropsKey.taskFieldMap, props: file.props)
    }

    /// Tasks Project was told to save manual and automatic in the generated
    /// corpus, plus the manual task in `mpp14columns.mpp`: all follow field
    /// 1280 in the files whose field map has no 1408.
    func testCorpusTaskModeComesFromField1280() throws {
        var checked = 0
        let cases: [(String, Int)] = [
            ("mpp14columns.mpp", 1),
            ("generated/task-textvalues/task-textvalues-project2010-mpp14.mpp", 3),
            ("generated/data-links/data-links-project2010-mpp14.mpp", 0),
            ("generated/task-outlinecodes/task-outlinecodes-project2010-mpp14.mpp", 0),
            ("generated/task-outlinecodes/task-outlinecodes-project2013-mpp14.mpp", 20),
        ]
        for (name, expected) in cases {
            guard let bytes = corpus(name) else { continue }
            let file = try MPP14File(bytes: bytes)
            let tasks = taskClass(file)
            let project = try file.readProject()
            let byUID = Dictionary(project.tasks.map { ($0.uid, $0) }, uniquingKeysWith: { a, _ in a })
            let manual = project.tasks.filter { !$0.summary && $0.manual }
            XCTAssertEqual(manual.count, expected, name)
            guard let mode = tasks.bitIndex[MPP.TaskField.taskMode] else {
                XCTFail("\(name) has no Task Mode field")
                continue
            }
            // Every leaf's own Task Mode bit agrees with what was read.
            for i in tasks.records.indices where tasks.records[i].count > 100 {
                let bit = MPP.blockOrderBit(meta: tasks.metas[i], meta2: tasks.metas2[i], mode) ?? 0
                let uid = Int(tasks.u32(i, MPP.TaskField.uniqueID) ?? 0)
                if let task = byUID[uid], !task.summary {
                    XCTAssertEqual(bit != 0, task.manual, "\(name) task \(uid)")
                }
            }
            checked += 1
        }
        if checked == 0 { throw XCTSkip("no corpus — run Tools/ci/fetch-corpus.sh") }
    }

    /// Project 2010's Task Mode field is the fourth entry of the second block
    /// in `mpp14columns.mpp` (bit 0x08); the 2013 file's is the eighth (0x80).
    /// Neither has field 1408.
    func testTaskModeFieldPlaceIsTheFilesOwn() throws {
        var checked = 0
        for (name, index) in [("mpp14columns.mpp", 3),
                              ("generated/task-outlinecodes/task-outlinecodes-project2010-mpp14.mpp", 3),
                              ("generated/task-outlinecodes/task-outlinecodes-project2013-mpp14.mpp", 7)] {
            guard let bytes = corpus(name) else { continue }
            let tasks = taskClass(try MPP14File(bytes: bytes))
            XCTAssertNil(tasks.bitIndex[MPP.TaskField.manuallyScheduled], name)
            let mode = try XCTUnwrap(tasks.bitIndex[MPP.TaskField.taskMode], name)
            XCTAssertEqual(mode.block, 1, name)
            XCTAssertEqual(mode.index, index, name)
            checked += 1
        }
        if checked == 0 { throw XCTSkip("no corpus — run Tools/ci/fetch-corpus.sh") }
    }

    /// Moving Task Mode in the field map and its bit with it keeps the mode:
    /// the reader takes the bit from the field map, not from the item size.
    func testTaskModeFollowsAReorderedFieldMap() throws {
        guard let bytes = corpus("mpp14columns.mpp") else {
            throw XCTSkip("no corpus — run Tools/ci/fetch-corpus.sh")
        }
        let file = try MPP14File(bytes: bytes)
        var props = file.props
        guard let raw = props[MPP.PropsKey.taskFieldMap] else { throw XCTSkip("no task field map") }
        var items = MPP.parseFieldMap(raw)
        let mode = try XCTUnwrap(items.firstIndex { $0.nativeID == MPP.TaskField.taskMode })
        // The field after Task Mode is another boolean in the same block:
        // 1293 in this file.
        let neighbour = try XCTUnwrap(items.firstIndex { $0.nativeID == 1293 })
        guard items[mode].block == 1, items[neighbour].block == 1 else {
            throw XCTSkip("Task Mode is not in the second block")
        }
        let oldBits = MPP.metaBits(items)
        let oldMode = try XCTUnwrap(oldBits[MPP.TaskField.taskMode]).index
        let oldNeighbour = try XCTUnwrap(oldBits[1293]).index

        items.swapAt(mode, neighbour)
        props.values[MPP.PropsKey.taskFieldMap] = items.flatMap(\.raw)
        file.root.setStream(path: "\(MPP.projectStorage)/Props", MPP.buildProps(props))
        let newBits = MPP.metaBits(items)
        let newMode = try XCTUnwrap(newBits[MPP.TaskField.taskMode]).index
        let newNeighbour = try XCTUnwrap(newBits[1293]).index

        let before = try MPP.parseFixedMetaAuto(
            try file.root.stream(path: "\(MPP.projectStorage)/TBkndTask/Fixed2Meta"),
            defaultItemSize: MPP.taskMeta2Size)
        var metas = before.items
        for n in metas.indices {
            func bit(_ i: Int) -> Bool {
                metas[n][8 + i / 8] & (UInt8(1) << UInt8(i % 8)) != 0
            }
            func set(_ i: Int, _ value: Bool) {
                let byte = 8 + i / 8, mask = UInt8(1) << UInt8(i % 8)
                if value { metas[n][byte] |= mask } else { metas[n][byte] &= ~mask }
            }
            let wasMode = bit(oldMode), wasNeighbour = bit(oldNeighbour)
            set(newMode, wasMode)
            set(newNeighbour, wasNeighbour)
        }
        file.root.setStream(path: "\(MPP.projectStorage)/TBkndTask/Fixed2Meta",
                            MPP.buildFixedMeta(header: before.header, items: metas))
        let reread = try MPP14File(bytes: try CFBWriter.write(root: file.root)).readProject()
        XCTAssertEqual(reread.tasks.filter { !$0.summary && $0.manual }.count, 1)
    }
}
