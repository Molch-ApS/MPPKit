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
import MPPModel
@testable import MPP14

/// A resource's own calendar, its working week and exceptions, is saved
/// with the resource.
final class ResourceCalendarTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    func testOwnExceptionsAndWeekAreSaved() throws {
        let bytes = [UInt8](try Data(contentsOf: Self.root.appendingPathComponent("Samples/Blank-Template.mpp")))
        var p = try MPP14File(bytes: bytes).readProject()
        var r = Resource(uid: 1, name: "Crew")
        r.calendarUID = 900
        p.resources = [r]
        var own = ProjectCalendar(name: "Crew")
        own.uid = 900
        own.resourceUID = 1
        own.baseCalendarUID = p.calendar?.uid
        own.week = [7: [480...720]]
        own.exceptions = [CalendarException(start: MPPTime.date(2026, 2, 16), name: "Course")]
        p.resourceCalendars = [own]

        let back = try MPP14File(bytes: try MPP14Writer(template: bytes).build(p)).readProject()
        let crew = try XCTUnwrap(back.resources.first { $0.uid == 1 })
        let cal = try XCTUnwrap(back.resourceCalendars.first { $0.uid == crew.calendarUID })
        XCTAssertEqual(cal.week, own.week)
        XCTAssertEqual(cal.exceptions.map(\.start), own.exceptions.map(\.start))
        XCTAssertEqual(cal.exceptions.map(\.working), [[]])
    }

    /// A leave in a new file built from the blank template round-trips, and
    /// the calendar's blob is flagged where Microsoft 365 reads it: byte 8
    /// bit 0x40, not the byte 9 bit Project 2010/2013 files use. Project
    /// otherwise ignores the leave (#1256).
    func testLeaveInANewFileIsFlaggedAsProjectReadsIt() throws {
        let template = [UInt8](try Data(contentsOf: Self.root.appendingPathComponent("Samples/Blank-Template.mpp")))
        var p = Project(title: "Leave", start: MPPTime.date(2027, 1, 4, 8))
        p.calendar = ProjectCalendar(name: "Standard")
        p.calendar?.uid = 1
        var lea = Resource(uid: 1, name: "Lea")
        lea.calendarUID = 10
        p.resources = [lea]
        var cal = ProjectCalendar(name: "Lea")
        cal.uid = 10
        cal.resourceUID = 1
        cal.baseCalendarUID = 1
        cal.exceptions = [CalendarException(start: MPPTime.date(2027, 1, 6), name: "Leave")]
        p.resourceCalendars = [cal]
        var task = ProjectTask(uid: 1, name: "Pour")
        task.durationDays = 3
        task.rowID = 1
        task.outlineLevel = 1
        task.taskType = TaskType.fixedUnits.rawValue
        p.tasks = [task]
        p.assignments = [Assignment(taskUID: 1, resourceUID: 1)]
        try Scheduler.schedule(&p)
        XCTAssertEqual(p.tasks[0].finish, MPPTime.date(2027, 1, 7, 17), "the leave moves the finish")

        let bytes = try MPP14Writer(template: template).build(p)
        let back = try MPP14File(bytes: bytes).readProject()
        let saved = try XCTUnwrap(back.resources.first { $0.uid == 1 })
        let savedCal = try XCTUnwrap(back.resourceCalendars.first { $0.uid == saved.calendarUID })
        XCTAssertEqual(savedCal.exceptions.map(\.start), [MPPTime.date(2027, 1, 6)])
        XCTAssertEqual(savedCal.exceptions.map(\.working), [[]])

        let table = CalendarTable(root: try MPP14File(bytes: bytes).root)
        let row = try XCTUnwrap(table.rows.first { table.uid(of: $0) == saved.calendarUID })
        XCTAssertEqual(row.meta[8] & 0x40, 0x40)
        XCTAssertEqual(row.meta[9] & 0x01, 0)
    }

    // MARK: - Scheduling in the resource's calendar

    private func d(_ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        MPPTime.date(2026, month, day, hour, minute)
    }

    /// Monday 2 Nov 2026. "Crew" works the project's week unless `week` says
    /// otherwise, and has a holiday on each day in `leave`.
    private func plan(days: Double = 3, week: [Int: [ClosedRange<Int>]] = [:],
                      leave: [Int] = []) -> Project {
        var p = Project(title: "Calendars", start: d(11, 2, 8))
        p.calendar = ProjectCalendar(name: "Standard")
        p.calendar?.uid = 1
        var crew = Resource(uid: 1, name: "Crew")
        crew.calendarUID = 10
        p.resources = [crew]
        var calendar = ProjectCalendar(name: "Crew")
        calendar.uid = 10
        calendar.resourceUID = 1
        calendar.baseCalendarUID = 1
        for (weekday, ranges) in week { calendar.week[weekday] = ranges }
        calendar.exceptions = leave.map { CalendarException(start: d(11, $0), name: "Leave") }
        p.resourceCalendars = [calendar]
        var t = ProjectTask(uid: 1, name: "Pour")
        t.durationDays = days
        t.rowID = 1
        t.outlineLevel = 1
        t.taskType = TaskType.fixedUnits.rawValue
        p.tasks = [t]
        p.assignments = [Assignment(taskUID: 1, resourceUID: 1)]
        return p
    }

    /// A fixed-units task is worked in its resource's calendar, so a day of
    /// leave inside it moves the finish and leaves the duration alone.
    func testLeaveMovesAFixedUnitsTaskFinish() throws {
        var p = plan(leave: [4])
        p.tasks[0].taskType = TaskType.fixedUnits.rawValue
        try Scheduler.schedule(&p)
        XCTAssertEqual(p.tasks[0].start, d(11, 2, 8))
        XCTAssertEqual(p.tasks[0].finish, d(11, 5, 17))
        XCTAssertEqual(p.tasks[0].durationDays, 3)
    }

    /// An effort-driven task keeps its work, and its resource's leave moves
    /// when that work is done in the same way.
    func testLeaveMovesAnEffortDrivenTaskFinish() throws {
        var p = plan(leave: [4])
        p.tasks[0].taskType = TaskType.fixedUnits.rawValue
        p.tasks[0].effortDriven = true
        p.tasks[0].workHours = 24
        try Scheduler.schedule(&p)
        XCTAssertEqual(p.tasks[0].start, d(11, 2, 8))
        XCTAssertEqual(p.tasks[0].finish, d(11, 5, 17))
        XCTAssertEqual(p.tasks[0].durationDays, 3)
    }

    /// A task with its own calendar works where that calendar and the
    /// resource's overlap: two hours a day here, and none on the leave day.
    func testTaskCalendarUsesTheIntersection() throws {
        var p = plan(days: 1, week: Dictionary(uniqueKeysWithValues: (2...6).map { ($0, [480...960]) }),
                     leave: [4])
        var short = ProjectCalendar(name: "Short")
        short.uid = 2
        for weekday in 2...6 { short.week[weekday] = [600...720] }
        p.calendars = [short]
        p.tasks[0].calendar = "Short"
        try Scheduler.schedule(&p)
        // Four two-hour working days: Monday, Tuesday, Thursday and Friday.
        XCTAssertEqual(p.tasks[0].start, d(11, 2, 10))
        XCTAssertEqual(p.tasks[0].finish, d(11, 6, 12))
    }

    /// A resource with no calendar of its own works the project calendar, so a
    /// wider task calendar is still narrowed to the resource's day.
    func testTaskCalendarIsNarrowedByTheProjectCalendar() throws {
        var p = plan(days: 1)
        p.resources[0].calendarUID = nil
        p.resourceCalendars = []
        var allHours = ProjectCalendar(name: "All Hours")
        allHours.uid = 2
        for weekday in 1...7 { allHours.week[weekday] = [0...1_440] }
        p.calendars = [allHours]
        p.tasks[0].calendar = "All Hours"
        try Scheduler.schedule(&p)
        XCTAssertEqual(p.tasks[0].start, d(11, 2, 8))
        XCTAssertEqual(p.tasks[0].finish, d(11, 2, 17))
    }

    /// "Scheduling ignores resource calendars" makes the task follow its own
    /// calendar, so a part-time resource's week no longer stretches it.
    func testIgnoreResourceCalendarsUsesTheTaskCalendar() throws {
        let week = Dictionary(uniqueKeysWithValues: (2...6).map { ($0, [480...720]) })
        var p = plan(week: week)
        try Scheduler.schedule(&p)
        XCTAssertEqual(p.tasks[0].finish, d(11, 9, 12), "six four-hour days")

        p.tasks[0].ignoreResourceCalendars = true
        try Scheduler.schedule(&p)
        XCTAssertEqual(p.tasks[0].start, d(11, 2, 8))
        XCTAssertEqual(p.tasks[0].finish, d(11, 4, 17))
    }

    /// The flag is read and written with the task, as Project saves it.
    func testIgnoreResourceCalendarsRoundTrips() throws {
        let template = [UInt8](try Data(contentsOf: Self.root.appendingPathComponent("Samples/Blank-Template.mpp")))
        var p = plan(week: Dictionary(uniqueKeysWithValues: (2...6).map { ($0, [480...720]) }))
        p.tasks[0].ignoreResourceCalendars = true
        try Scheduler.schedule(&p)
        let back = try MPP14File(bytes: try MPP14Writer(template: template).build(p)).readProject()
        XCTAssertEqual(back.task(uid: 1)?.ignoreResourceCalendars, true)

        // Setting it back to Project's default clears the bit.
        var cleared = back
        cleared.tasks[0].ignoreResourceCalendars = false
        let again = try MPP14File(bytes: try MPP14Writer(template: template).build(cleared)).readProject()
        XCTAssertEqual(again.task(uid: 1)?.ignoreResourceCalendars, false)
    }

    /// Changing the flag makes a recalculation necessary, as changing a
    /// calendar does.
    func testIgnoreResourceCalendarsIsASchedulingInput() {
        let p = plan()
        var q = p
        q.tasks[0].ignoreResourceCalendars = true
        XCTAssertFalse(p.hasSameSchedulingInputs(as: q))
    }

    // MARK: - Resource load and levelling

    /// A resource on a four-hour week does four hours of work a day, weekend
    /// days carrying none, and a three-day task finishes on the sixth.
    func testResourceLoadUsesTheResourceWorkingTimePerDay() throws {
        var p = plan(week: Dictionary(uniqueKeysWithValues: (2...6).map { ($0, [480...720]) }))
        try Scheduler.schedule(&p)
        XCTAssertEqual(p.tasks[0].finish, d(11, 9, 12))
        let crew = p.resources[0]
        let days = p.dailyLoad(of: crew)
        XCTAssertEqual(days.map(\.date), [2, 3, 4, 5, 6, 7, 8, 9].map { d(11, $0) })
        XCTAssertEqual(days.map(\.workMinutes), [240, 240, 240, 240, 240, 0, 0, 240])
        XCTAssertEqual(days.map(\.workingMinutes), [240, 240, 240, 240, 240, 0, 0, 240])
        XCTAssertEqual(p.peakUnits(of: crew), 1, accuracy: 0.0001)
        XCTAssertFalse(p.isOverAllocated(crew))
    }

    /// Two half-day tasks fill one eight-hour day, so Project's Day by Day
    /// levelling leaves both where they are rather than delaying one a day.
    func testLevellingUsesTheResourceWorkingTimePerDay() throws {
        var p = plan(days: 0.5)
        var second = ProjectTask(uid: 2, name: "Finish")
        second.durationDays = 0.5
        second.rowID = 2
        second.outlineLevel = 1
        p.tasks.append(second)
        p.assignments.append(Assignment(taskUID: 2, resourceUID: 1))
        try p.levelResources()
        XCTAssertEqual(p.task(uid: 1)?.levelingDelay, 0)
        XCTAssertEqual(p.task(uid: 2)?.levelingDelay, 0)
        XCTAssertEqual(p.task(uid: 1)?.start, d(11, 2, 8))
        XCTAssertEqual(p.task(uid: 1)?.finish, d(11, 2, 12))
        XCTAssertEqual(p.task(uid: 2)?.start, d(11, 2, 8))
        XCTAssertEqual(p.task(uid: 2)?.finish, d(11, 2, 12))
        XCTAssertFalse(p.isOverAllocated(p.resources[0]))
    }

    /// A resource's day off carries no work for levelling either: the delayed
    /// task is placed on the days the resource is there.
    func testLevellingKeepsWorkOffAResourceDayOff() throws {
        var p = plan(leave: [4])
        var second = ProjectTask(uid: 2, name: "Finish")
        second.durationDays = 3
        second.rowID = 2
        second.outlineLevel = 1
        p.tasks.append(second)
        p.assignments.append(Assignment(taskUID: 2, resourceUID: 1))
        try p.levelResources()
        let crew = p.resources[0]
        XCTAssertFalse(p.isOverAllocated(crew))
        let leaveDay = p.dailyLoad(of: crew).first { $0.date == d(11, 4) }
        XCTAssertEqual(leaveDay?.workMinutes, 0)
        XCTAssertEqual(p.task(uid: 1)?.levelingDelay, 0)
        XCTAssertGreaterThan(p.task(uid: 2)?.levelingDelay ?? 0, 0)
    }

    /// MPXJ's corpus (`Tools/ci/fetch-corpus.sh`): resources with days off
    /// and extra working days of their own, saved over themselves.
    func testCorpusResourceCalendarsAreKept() throws {
        let dir = ProcessInfo.processInfo.environment["MPP_CORPUS"].map { URL(fileURLWithPath: $0) }
            ?? Self.root.appendingPathComponent("Corpus")
        var checked = 0
        for name in ["mpp14timephased2.mpp", "mpp14timephasedsegments.mpp", "mpp14timephasedsegmentsmanual.mpp"] {
            guard let data = try? Data(contentsOf: dir.appendingPathComponent(name)) else { continue }
            let bytes = [UInt8](data)
            let read = try MPP14File(bytes: bytes).readProject()
            let back = try MPP14File(bytes: try MPP14Writer(template: bytes).build(read)).readProject()
            func own(_ p: Project) -> [Int: ProjectCalendar] {
                Dictionary(uniqueKeysWithValues: p.resources.compactMap { r in
                    p.resourceCalendars.first { $0.uid == r.calendarUID }.map { (r.uid, $0) } })
            }
            let a = own(read), b = own(back)
            XCTAssertEqual(a.keys.sorted(), b.keys.sorted(), name)
            XCTAssertFalse(a.values.allSatisfy { $0.exceptions.isEmpty }, "\(name) has resource exceptions")
            for (uid, cal) in a {
                XCTAssertEqual(b[uid]?.week, cal.week, "\(name) resource \(uid)")
                XCTAssertEqual(b[uid]?.exceptions, cal.exceptions, "\(name) resource \(uid)")
                XCTAssertEqual(b[uid]?.name, cal.name, "\(name) resource \(uid)")
            }
            checked += 1
        }
        if checked == 0 { throw XCTSkip("no corpus in \(dir.path) — run Tools/ci/fetch-corpus.sh") }
    }
}
