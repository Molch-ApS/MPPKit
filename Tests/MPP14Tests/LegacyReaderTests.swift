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
import MPPModel
import MPP14

/// Reads the Project 2007 (MPP12) and Project 2000–2003 (MPP9) files MPXJ
/// keeps beside their MPP14 equivalents. The pairs carry the same plan, so the
/// MPP14 reader's result is the expected one.
final class LegacyReaderTests: XCTestCase {
    private func corpus(_ name: String) throws -> MPP14File {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let url = root.appendingPathComponent("Corpus").appendingPathComponent("\(name).mpp")
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw XCTSkip("no \(name).mpp in Corpus — fetch the corpus to run this test")
        }
        return try MPP14File(contentsOf: url)
    }

    private func compare(_ legacy: Project, _ expected: Project,
                         file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(legacy.title, expected.title, file: file, line: line)
        XCTAssertEqual(legacy.start, expected.start, file: file, line: line)
        XCTAssertEqual(legacy.finish, expected.finish, file: file, line: line)
        XCTAssertEqual(legacy.minutesPerDay, expected.minutesPerDay, file: file, line: line)
        XCTAssertEqual(legacy.minutesPerWeek, expected.minutesPerWeek, file: file, line: line)
        XCTAssertEqual(legacy.daysPerMonth, expected.daysPerMonth, file: file, line: line)
        XCTAssertEqual(legacy.defaultStartTime, expected.defaultStartTime, file: file, line: line)
        XCTAssertEqual(legacy.defaultFinishTime, expected.defaultFinishTime, file: file, line: line)
        XCTAssertEqual(legacy.defaultCalendar, expected.defaultCalendar, file: file, line: line)
        XCTAssertEqual(legacy.tasks.count, expected.tasks.count, file: file, line: line)

        for (a, b) in zip(legacy.tasks, expected.tasks) {
            XCTAssertEqual(a.uid, b.uid, file: file, line: line)
            XCTAssertEqual(a.rowID, b.rowID, file: file, line: line)
            XCTAssertEqual(a.name, b.name, file: file, line: line)
            XCTAssertEqual(a.outlineLevel, b.outlineLevel, file: file, line: line)
            XCTAssertEqual(a.parentUID, b.parentUID, file: file, line: line)
            XCTAssertEqual(a.durationDays, b.durationDays, file: file, line: line)
            XCTAssertEqual(a.durationUnits, b.durationUnits, file: file, line: line)
            XCTAssertEqual(a.start, b.start, file: file, line: line)
            XCTAssertEqual(a.finish, b.finish, file: file, line: line)
            XCTAssertEqual(a.percentComplete, b.percentComplete, file: file, line: line)
            XCTAssertEqual(a.priority, b.priority, file: file, line: line)
            XCTAssertEqual(a.summary, b.summary, file: file, line: line)
            XCTAssertEqual(a.milestone, b.milestone, file: file, line: line)
            XCTAssertEqual(a.estimated, b.estimated, file: file, line: line)
            XCTAssertEqual(a.constraint, b.constraint, file: file, line: line)
            XCTAssertEqual(a.constraintDate, b.constraintDate, file: file, line: line)
            XCTAssertEqual(a.deadline, b.deadline, file: file, line: line)
            XCTAssertEqual(a.workHours, b.workHours, file: file, line: line)
            XCTAssertEqual(a.taskType, b.taskType, file: file, line: line)
            XCTAssertEqual(a.effortDriven, b.effortDriven, file: file, line: line)
            XCTAssertEqual(a.notes, b.notes, file: file, line: line)
            XCTAssertEqual(a.text, b.text, file: file, line: line)
            XCTAssertEqual(a.numbers, b.numbers, file: file, line: line)
            XCTAssertEqual(a.dateFields, b.dateFields, file: file, line: line)
            XCTAssertEqual(a.flags, b.flags, file: file, line: line)
        }
    }

    func testProject2007ReadsLike2010() throws {
        let legacy = try corpus("mpp12task")
        let expected = try corpus("mpp14task")
        XCTAssertEqual(legacy.format, .mpp12)
        compare(try legacy.readProject(), try expected.readProject())
    }

    func testProject2003ReadsLike2010() throws {
        let legacy = try corpus("mpp9task")
        let expected = try corpus("mpp14task")
        XCTAssertEqual(legacy.format, .mpp9)
        compare(try legacy.readProject(), try expected.readProject())
    }

    func testProject2007ResourcesAndAssignments() throws {
        let legacy = try corpus("mpp12resource").readProject()
        let expected = try corpus("mpp14resource").readProject()
        XCTAssertEqual(legacy.resources.count, expected.resources.count)
        for (a, b) in zip(legacy.resources, expected.resources) {
            XCTAssertEqual(a.uid, b.uid)
            XCTAssertEqual(a.name, b.name)
            XCTAssertEqual(a.initials, b.initials)
            XCTAssertEqual(a.email, b.email)
            XCTAssertEqual(a.maxUnits, b.maxUnits)
            XCTAssertEqual(a.type, b.type)
            XCTAssertEqual(a.calendarUID, b.calendarUID)
            XCTAssertEqual(a.text, b.text)
            XCTAssertEqual(a.numbers, b.numbers)
            XCTAssertEqual(a.dateFields, b.dateFields)
        }
        XCTAssertEqual(legacy.assignments.count, expected.assignments.count)
        for (a, b) in zip(legacy.assignments, expected.assignments) {
            XCTAssertEqual(a.taskUID, b.taskUID)
            XCTAssertEqual(a.resourceUID, b.resourceUID)
            XCTAssertEqual(a.units, b.units)
            XCTAssertEqual(a.workHours, b.workHours)
            XCTAssertEqual(a.start, b.start)
            XCTAssertEqual(a.finish, b.finish)
        }
    }

    func testProject2003ResourcesAndAssignments() throws {
        let legacy = try corpus("mpp9resource").readProject()
        let expected = try corpus("mpp14resource").readProject()
        XCTAssertEqual(legacy.resources.count, expected.resources.count)
        for (a, b) in zip(legacy.resources, expected.resources) {
            XCTAssertEqual(a.uid, b.uid)
            XCTAssertEqual(a.name, b.name)
            XCTAssertEqual(a.initials, b.initials)
            XCTAssertEqual(a.email, b.email)
            XCTAssertEqual(a.maxUnits, b.maxUnits)
            XCTAssertEqual(a.type, b.type)
            XCTAssertEqual(a.calendarUID, b.calendarUID)
            XCTAssertEqual(a.text, b.text)
            XCTAssertEqual(a.numbers, b.numbers)
            XCTAssertEqual(a.dateFields, b.dateFields)
        }
        XCTAssertEqual(legacy.assignments.count, expected.assignments.count)
        for (a, b) in zip(legacy.assignments, expected.assignments) {
            XCTAssertEqual(a.taskUID, b.taskUID)
            XCTAssertEqual(a.resourceUID, b.resourceUID)
            XCTAssertEqual(a.units, b.units)
            XCTAssertEqual(a.workHours, b.workHours)
            XCTAssertEqual(a.start, b.start)
            XCTAssertEqual(a.finish, b.finish)
        }
    }

    private func compareCalendars(_ a: [ProjectCalendar], _ b: [ProjectCalendar],
                                  file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(a.count, b.count, file: file, line: line)
        for (x, y) in zip(a, b) {
            XCTAssertEqual(x.uid, y.uid, file: file, line: line)
            XCTAssertEqual(x.name, y.name, file: file, line: line)
            XCTAssertEqual(x.week, y.week, "calendar \(x.name)", file: file, line: line)
            XCTAssertEqual(x.exceptions, y.exceptions, "calendar \(x.name)", file: file, line: line)
            XCTAssertEqual(x.resourceUID, y.resourceUID, file: file, line: line)
            XCTAssertEqual(x.baseCalendarUID, y.baseCalendarUID, file: file, line: line)
        }
    }

    func testProject2007CalendarsMatch2010() throws {
        let legacy = try corpus("mpp12calendar").readProject()
        let expected = try corpus("mpp14calendar").readProject()
        XCTAssertEqual(legacy.calendar?.name, expected.calendar?.name)
        XCTAssertEqual(legacy.calendar?.week, expected.calendar?.week)
        compareCalendars(legacy.calendars, expected.calendars)
        compareCalendars(legacy.resourceCalendars, expected.resourceCalendars)
    }

    func testProject2003CalendarNamesAndWeeks() throws {
        let legacy = try corpus("mpp9calendar").readProject()
        let expected = try corpus("mpp14calendar").readProject()
        XCTAssertEqual(legacy.calendar?.name, expected.calendar?.name)
        XCTAssertEqual(legacy.calendars.map(\.uid), expected.calendars.map(\.uid))
        XCTAssertEqual(legacy.calendars.map(\.name), expected.calendars.map(\.name))
        // MPP9's simple week blobs (a four-byte header before the same seven
        // day blocks) carry the "24 Hours" and "Night Shift" weeks.
        for uid in [6, 7] {
            XCTAssertEqual(legacy.calendars.first { $0.uid == uid }?.week,
                           expected.calendars.first { $0.uid == uid }?.week,
                           "calendar uid \(uid)")
        }
    }

    func testProject2003AssignmentFields() throws {
        let legacy = try corpus("mpp9assignmentfields").readProject()
        let expected = try corpus("mpp14assignmentfields").readProject()
        XCTAssertEqual(legacy.assignments.count, expected.assignments.count)
        for (a, b) in zip(legacy.assignments, expected.assignments) {
            XCTAssertEqual(a.taskUID, b.taskUID)
            XCTAssertEqual(a.resourceUID, b.resourceUID)
            XCTAssertEqual(a.units, b.units)
            XCTAssertEqual(a.workHours, b.workHours)
            XCTAssertEqual(a.overtimeWork, b.overtimeWork)
            XCTAssertEqual(a.start, b.start)
            XCTAssertEqual(a.finish, b.finish)
            XCTAssertEqual(a.cost, b.cost)
            XCTAssertEqual(a.actualCost, b.actualCost)
        }
    }

    func testLinksReadInEveryFormat() throws {
        let expected = try corpus("mpp14relations").readProject()
        for name in ["mpp12relations", "mpp9relations"] {
            let legacy = try corpus(name).readProject()
            XCTAssertEqual(legacy.relations.count, expected.relations.count, name)
            for (a, b) in zip(legacy.relations, expected.relations) {
                XCTAssertEqual(a.predUID, b.predUID, name)
                XCTAssertEqual(a.succUID, b.succUID, name)
                XCTAssertEqual(a.type, b.type, name)
                XCTAssertEqual(a.lagDays, b.lagDays, name)
                XCTAssertEqual(a.lagUnits, b.lagUnits, name)
            }
        }
    }
}
