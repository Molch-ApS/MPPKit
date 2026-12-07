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
@testable import MPPModel

/// Views and tables (#1140): the View bar's entries and the tables they show.
final class ViewsTablesTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private func corpus(_ name: String) throws -> URL? {
        let dir = ProcessInfo.processInfo.environment["MPP_CORPUS"].map { URL(fileURLWithPath: $0) }
            ?? Self.root.appendingPathComponent("Corpus")
        let url = dir.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    private func project(_ name: String) throws -> Project? {
        guard let url = try corpus(name) else { return nil }
        return try MPP14File(contentsOf: url).readProject()
    }

    private func task(_ field: UInt32) -> UInt32 {
        UInt32(MPP.FieldClass.task) << 16 | field
    }

    private func resource(_ field: UInt32) -> UInt32 {
        UInt32(MPP.FieldClass.resource) << 16 | field
    }

    /// The six default views and three tables of a Project 2013 file.
    ///
    /// `CV_iew/FixedData` is 828 bytes: six 138-byte records, ids 1...6, names
    /// "Gantt &with Timeline", "&Gantt Chart", "Time&line", "Tas&k Usage",
    /// "Task Form", "Resource &Sheet", kind words at +112 = 1, 1, 16, 14, 4, 7.
    /// Their definitions are `CV_iew/Var2Data` field 6: uid 1 at offset 0 has
    /// Props key 0x2240002A "Gantt Chart with Timeline" and key 0x22400009 +20
    /// = 20; uid 2 +20 = 2, uid 3 = 15, uid 4 = 13, uid 5 = 5, uid 6 = 11.
    /// `CTable/FixedData` is 690 bytes: three 230-byte records, names Entry,
    /// Usage, Entry, kind at +108 = 0, 0, 1. Table 1's columns are
    /// `CTable/Var2Data` uid 1 field 6 at offset 0: header count-1 = 8 at +4,
    /// then 115-byte records.
    func testCorpusDefaultViewsAndTables() throws {
        guard let project = try project("mpp14timephasedsegmentsmanualoffsets.mpp") else {
            throw XCTSkip("no mpp14timephasedsegmentsmanualoffsets.mpp in Corpus")
        }
        XCTAssertEqual(project.views.map(\.name),
                       ["Gantt Chart with Timeline", "Gantt Chart", "Timeline",
                        "Task Usage", "Task Form", "Resource Sheet"])
        XCTAssertEqual(project.views.map(\.kind),
                       [.ganttChart, .ganttChart, .timeline, .taskUsage, .taskForm, .resourceSheet])
        XCTAssertEqual(project.views.map(\.screenType),
                       [.ganttChartWithTimeline, .ganttChart, .timeline,
                        .taskUsage, .taskForm, .resourceSheet])
        XCTAssertEqual(project.views.map(\.table), ["Entry", "Entry", nil, "Usage", nil, "Entry"])

        XCTAssertEqual(project.tables.map(\.name), ["Entry", "Usage", "Entry"])
        XCTAssertEqual(project.tables.map(\.kind), [.task, .task, .resource])

        // Task Entry, 115 bytes each from offset 12: +0 field id, +4 width,
        // +7 alignment (1 centre, 0 left, 2 right), +13 heading.
        let entry = project.tables[0]
        XCTAssertEqual(entry.columns.count, 9)
        XCTAssertEqual(entry.columns[0].field, task(MPP.TaskField.id))          // 17 00 40 0b
        XCTAssertEqual(entry.columns[0].width, 6)                              // byte 4 = 06
        XCTAssertEqual(entry.columns[0].alignment, .center)                    // byte 7 = 01
        XCTAssertNil(entry.columns[0].title)
        XCTAssertEqual(entry.columns[3].field, task(MPP.TaskField.name))       // 0e 00 40 0b
        XCTAssertEqual(entry.columns[3].width, 24)                             // byte 4 = 18
        XCTAssertEqual(entry.columns[3].alignment, .left)                      // byte 7 = 00
        XCTAssertEqual(entry.columns[3].title, "Task Name")                    // bytes 13... "Task Name"
        XCTAssertEqual(entry.columns[4].field, task(0x0507))                   // Entry table's Duration
        XCTAssertEqual(entry.columns[4].width, 13)                             // byte 4 = 0d

        // Resource Entry: the same record shape, field class 0x0C40.
        let resources = project.tables[2]
        XCTAssertEqual(resources.columns.count, 14)
        XCTAssertEqual(resources.columns[0].field, resource(MPP.ResourceField.id))
        XCTAssertEqual(resources.columns[2].field, resource(MPP.ResourceField.name))
        XCTAssertEqual(resources.columns[2].title, "Resource Name")
        XCTAssertEqual(resources.columns[7].field, resource(MPP.ResourceField.maxUnits))
        XCTAssertEqual(resources.columns[7].alignment, .right)                 // byte 7 = 02
        XCTAssertEqual(resources.columns[7].title, "Max. Units")
    }

    /// Project 2010 numbers the screen of Gantt Chart with Timeline 19, where
    /// 2013 and later use 20. In `mpp14timephased2.mpp` the view definition
    /// (CV_iew Var2Data uid 1 field 6 at offset 0, Props key 0x22400009) has
    /// byte +20 = 0x13; uid 3, Timeline, has 0x0F (15) as today.
    func testCorpusProject2010GanttWithTimelineScreen() throws {
        guard let project = try project("mpp14timephased2.mpp") else {
            throw XCTSkip("no mpp14timephased2.mpp in Corpus")
        }
        XCTAssertEqual(project.views.map(\.name),
                       ["Gantt Chart with Timeline", "Gantt Chart", "Timeline",
                        "Task Usage", "Resource Sheet"])
        XCTAssertEqual(project.views.map(\.screenType),
                       [.ganttChartWithTimeline, .ganttChart, .timeline,
                        .taskUsage, .resourceSheet])
        XCTAssertEqual(project.views.map(\.kind),
                       [.ganttChart, .ganttChart, .timeline, .taskUsage, .resourceSheet])
        XCTAssertEqual(project.views.map(\.table), ["Entry", "Entry", nil, "Usage", "Entry"])
    }

    /// A file with the enterprise views and tables: 25 view records in
    /// `CV_iew/FixedData` (3450 bytes) and 28 table records in
    /// `CTable/FixedData` (6440 bytes), including tables with names and
    /// headings Project only stores when they differ.
    ///
    /// Bytes checked below: the Calendar view's kind at +112 is 13 and it has
    /// no table key in its definition; Enterprise Gantt Chart's kind is 1 and
    /// its definition key 0x2240000A is "Enterprise Entry"; Resource
    /// Allocation's kind is 15 and its definition key 0x2240000A is "Resource
    /// Usage"; Task Entry's kind is 1 and its key 0x2240000A is "Gantt Chart",
    /// the view whose own table Entry it shows. CTable records: the resource
    /// Entry at id 2 has +108 = 1 and 31 columns; the task Enterprise Entry at
    /// id 3 has +108 = 0 and 8; the Variance table at id 5 has 8 columns, its
    /// last two 0x0B40002D/0x0B40002E with headings "Start Var."/"Finish Var.".
    func testCorpusEnterpriseViewsAndTables() throws {
        guard let project = try project("mpp14enterprise.mpp") else {
            throw XCTSkip("no mpp14enterprise.mpp in Corpus")
        }
        XCTAssertEqual(project.views.count, 25)
        XCTAssertEqual(project.tables.count, 28)

        let calendar = try XCTUnwrap(project.views.first { $0.name == "Calendar" })
        XCTAssertEqual(calendar.kind, .calendar)
        XCTAssertEqual(calendar.screenType, .calendar)
        XCTAssertNil(calendar.table)

        let gantt = try XCTUnwrap(project.views.first { $0.name == "Enterprise Gantt Chart" })
        XCTAssertEqual(gantt.kind, .ganttChart)
        XCTAssertEqual(gantt.screenType, .ganttChart)
        XCTAssertEqual(gantt.table, "Enterprise Entry")

        let allocation = try XCTUnwrap(project.views.first { $0.name == "Resource Allocation" })
        XCTAssertEqual(allocation.kind, .resourceUsage)
        XCTAssertEqual(allocation.screenType, .resourceAllocation)   // 2010's code 16
        XCTAssertEqual(allocation.table, "Usage")

        // Detail Gantt names the Delay table. Task Entry is a split view whose
        // definition names its top view "Gantt Chart", which shows Entry.
        let detail = try XCTUnwrap(project.views.first { $0.name == "Detail Gantt" })
        XCTAssertEqual(detail.kind, .ganttChart)
        XCTAssertEqual(detail.table, "Delay")
        let taskEntry = try XCTUnwrap(project.views.first { $0.name == "Task Entry" })
        XCTAssertEqual(taskEntry.kind, .ganttChart)
        XCTAssertEqual(taskEntry.table, "Entry")

        let network = try XCTUnwrap(project.views.first { $0.name == "Network Diagram" })
        XCTAssertEqual(network.kind, .networkDiagram)
        XCTAssertEqual(network.screenType, .networkDiagram)

        XCTAssertEqual(project.tables.first { $0.name == "Entry" }?.kind, .resource)  // id 2, +108 = 1
        XCTAssertEqual(project.tables.first { $0.name == "Enterprise Entry" }?.kind, .task)
        XCTAssertEqual(project.tables.first { $0.name == "Entry - Work Resources" }?.kind, .resource)
        XCTAssertEqual(project.tables.first { $0.name == "Entry - Work Resources" }?.columns.count, 13)
        XCTAssertEqual(project.tables.first { $0.name == "Rollup Table" }?.columns.count, 9)
        XCTAssertFalse(project.tables.contains { $0.name.contains("&") })

        let variance = try XCTUnwrap(project.tables.first { $0.name == "Variance" })
        XCTAssertEqual(variance.kind, .task)
        XCTAssertEqual(variance.columns.count, 8)
        XCTAssertEqual(variance.columns[0].field, task(MPP.TaskField.id))
        XCTAssertEqual(variance.columns[1].field, task(MPP.TaskField.name))
        XCTAssertEqual(variance.columns[1].width, 20)
        XCTAssertEqual(variance.columns[1].alignment, .left)
        XCTAssertEqual(variance.columns[1].title, "Task Name")
        XCTAssertEqual(variance.columns[2].field, task(0x0505))       // Start
        XCTAssertEqual(variance.columns[2].alignment, .right)
        XCTAssertEqual(variance.columns[6].field, task(0x002d))       // Start Variance
        XCTAssertEqual(variance.columns[6].width, 11)
        XCTAssertEqual(variance.columns[6].title, "Start Var.")
        XCTAssertEqual(variance.columns[7].field, task(0x002e))       // Finish Variance
        XCTAssertEqual(variance.columns[7].title, "Finish Var.")

        // Every column's field class agrees with its table's kind.
        for table in project.tables {
            let fieldClass = table.kind == .task
                ? UInt32(MPP.FieldClass.task) : UInt32(MPP.FieldClass.resource)
            for column in table.columns {
                XCTAssertEqual(column.field >> 16, fieldClass, "\(table.name)")
            }
        }
    }
}
