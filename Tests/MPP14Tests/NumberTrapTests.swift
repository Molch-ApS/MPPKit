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
import MPPCFB
import MPPKit
@testable import MPPModel
@testable import MPP14

/// Numbers no plan should have, which stopped the program or kept it busy.
final class NumberTrapTests: XCTestCase {

    private func mpx(settings: String = "480,2400,20", task: String) throws -> Project {
        try MPX.project(from: Data("""
        MPX,MPPKit MPX test,1.0,1252
        2,2,0,2,0,08:00,17:00,\(settings)
        3,0,/,0,:
        4,Standard,,0,1,1,1,1,1,0
        7,Numbers,01/05/2026 08:00,01/09/2026 17:00,0,Standard
        10,1,2,3,4,5,16
        11,\(task)
        """.utf8))
    }

    func testMPXPercentTooLargeForAnInt() throws {
        XCTAssertEqual(try mpx(task: "1,Design,5d,01/05/2026 08:00,01/09/2026 17:00,1e30").tasks.first?.percentComplete, 100)
        XCTAssertEqual(try mpx(task: "1,Design,5d,01/05/2026 08:00,01/09/2026 17:00,-1e30").tasks.first?.percentComplete, 0)
    }

    func testMPXDaysInAMonthNoMonthHas() throws {
        let p = try mpx(settings: "480,99999999999999999999,99999999999999999999", task: "1,Design,1mo,01/05/2026 08:00,01/09/2026 17:00,0")
        XCTAssertEqual(p.minutesPerWeek, 2_400)
        XCTAssertEqual(p.daysPerMonth, 20)
        XCTAssertEqual(p.tasks.first?.durationDays, 20)
    }

    func testMPXYearNoCalendarHas() throws {
        XCTAssertNoThrow(try mpx(task: "1,Design,5d,01/05/9223372036854775807 08:00,01/09/2026 17:00,0"))
    }

    /// An amount in Project XML, past what an Int of 32 bits holds in cents (21 million) and past 64 bits.
    func testAmountsOfAnySize() {
        XCTAssertEqual(MSPDI.fixed2(30_000_000.55), "30000000.55")
        XCTAssertEqual(MSPDI.fixed2(-0.125), "-0.12")
        XCTAssertEqual(MSPDI.fixed2(2.675), "2.67")
        XCTAssertEqual(MSPDI.fixed2(1e15), "1000000000000000.00")
        XCTAssertEqual(MSPDI.fixed2(1e300), "92000000000000000.00")
    }

    /// A task whose parent isn't in the plan is scheduled on its own.
    func testAParentThatIsNotThere() throws {
        var p = Project(title: "Orphan", start: MPPTime.date(2026, 11, 2, 8))
        p.tasks = [ProjectTask(uid: 1, name: "First"), ProjectTask(uid: 2, name: "Orphan")]
        p.tasks[1].parentUID = 77
        try Scheduler.schedule(&p)
        XCTAssertEqual(p.tasks[1].start, p.tasks[0].start)
    }

    /// The names of custom fields: a count past the section, and definitions of no size.
    func testFieldNamesWithAMadeUpCount() throws {
        let path = "\(MPP.projectStorage)/TBkndTask/Props"
        func le(_ v: UInt32) -> [UInt8] { (0..<4).map { UInt8(truncatingIfNeeded: v >> ($0 * 8)) } }
        let empty = le(8) + le(8) + le(0)
        let damaged = [
            le(8) + le(8) + le(0xFFFF_FFFF) + empty + empty + le(1) + le(88) + [UInt8](repeating: 0, count: 88),
            empty + empty + empty + le(0xFFFF_FFF0) + le(0),
        ]
        var p = SampleProject.make()
        try Scheduler.schedule(&p)
        p.fieldAliases = ["text1": "Timeframe"]
        for entry in damaged {
            let file = try MPP14File(bytes: try MPP14Template.neutralized(try Fixture.bytes()))
            let root = file.root
            var props = MPP.parseProps(try root.stream(path: path))
            props.values[MPP14Template.fieldDefinitionsKey] = entry
            root.setStream(path: path, MPP.buildProps(props))
            let started = Date()
            let read = try MPP14File(bytes: try MPP14Writer(template: try CFBWriter.write(root: root, rootCLSID: file.rootCLSID)).build(p)).readProject()
            XCTAssertEqual(read.fieldAliases, ["text1": "Timeframe"])
            XCTAssertLessThan(Date().timeIntervalSince(started), 30)
        }
    }

    /// The load in spans adds up as before, and thousands of assignments don't take minutes.
    func testLoadSpansOfAVeryBusyResource() {
        func plan(_ tasks: [(start: Int, days: Int, units: Double)]) -> Project {
            var p = Project(title: "Load", start: MPPTime.date(2020, 1, 1, 8))
            p.resources = [Resource(uid: 1, name: "Crew")]
            p.tasks = tasks.enumerated().map { i, t in
                let day = MPPTime.adding(days: t.start, to: MPPTime.date(2020, 1, 1, 8))
                return ProjectTask(uid: i + 1, name: "T", start: day, finish: MPPTime.adding(days: t.days, to: day).addingTimeInterval(9 * 3_600))
            }
            p.assignments = tasks.enumerated().map { Assignment(taskUID: $0 + 1, resourceUID: 1, units: $1.units) }
            return p
        }
        let few = plan([(0, 0, 0.5), (0, 1, 0.25), (1, 0, 1)])
        XCTAssertEqual(few.loadSpans(of: few.resources[0]).filter { $0.start < MPPTime.date(2020, 1, 3) }.map(\.units).max(), 1.25)

        let many = plan((0..<4_000).map { ($0 % 2_000, 1, 0.5) })
        let started = Date()
        XCTAssertFalse(many.loadSpans(of: many.resources[0]).isEmpty)
        XCTAssertLessThan(Date().timeIntervalSince(started), 30)
    }
}
