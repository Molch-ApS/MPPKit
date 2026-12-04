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
import MPPCFB
import MPPModel

/// Resource levelling fields on tasks, assignments, resources and the plan,
/// round-tripped through the committed blank template (#1140).
final class LevelingFieldsTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private func blankTemplate() throws -> [UInt8] {
        [UInt8](try Data(contentsOf: Self.root.appendingPathComponent("Samples/Blank-Template.mpp")))
    }

    /// One leaf task on one work resource, scheduled so it has valid dates.
    private func plan() throws -> Project {
        var p = Project(title: "Levelling", start: MPPTime.date(2026, 3, 2, 8))
        p.calendar = ProjectCalendar(name: "Standard")
        p.resources = [Resource(uid: 1, name: "Worker")]
        var t = ProjectTask(uid: 1, name: "Task 1")
        t.durationDays = 5
        p.tasks = [t]
        p.assignments = [Assignment(taskUID: 1, resourceUID: 1)]
        try Scheduler.schedule(&p)
        return p
    }

    /// Every levelling field, set on a plan in code, is written to a file in a
    /// temporary folder and read back unchanged.
    func testLevellingFieldsRoundTrip() throws {
        var p = try plan()
        // Task: 3 elapsed days (4320 minutes) of levelling delay, split off,
        // individually off, with preleveled dates.
        p.tasks[0].levelingDelay = 4320
        p.tasks[0].levelingDelayUnits = "ed"
        p.tasks[0].levelingCanSplit = false
        p.tasks[0].levelAssignments = false
        p.tasks[0].preleveledStart = MPPTime.date(2026, 2, 25, 8)
        p.tasks[0].preleveledFinish = MPPTime.date(2026, 3, 3, 17)
        // Resource: proposed, and off-limits to levelling.
        p.resources[0].bookingType = .proposed
        p.resources[0].canLevel = false
        // Assignment: 2 days (960 minutes) of levelling delay.
        p.assignments[0].levelingDelay = 960
        // The plan's levelling window.
        p.levelFrom = MPPTime.date(2026, 3, 1, 8)
        p.levelTo = MPPTime.date(2026, 3, 31, 17)

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("levelling-fields.mpp")
        try MPP14Writer(template: try blankTemplate()).write(p, to: url)
        let back = try MPP14File(path: url.path).readProject()

        let t = try XCTUnwrap(back.task(uid: 1))
        XCTAssertEqual(t.levelingDelay, 4320)
        XCTAssertEqual(t.levelingDelayUnits, "ed")
        XCTAssertFalse(t.levelingCanSplit)
        XCTAssertFalse(t.levelAssignments)
        XCTAssertEqual(t.preleveledStart, MPPTime.date(2026, 2, 25, 8))
        XCTAssertEqual(t.preleveledFinish, MPPTime.date(2026, 3, 3, 17))

        let r = try XCTUnwrap(back.resource(uid: 1))
        XCTAssertEqual(r.bookingType, .proposed)
        XCTAssertFalse(r.canLevel)

        let a = try XCTUnwrap(back.assignments.first { $0.taskUID == 1 && $0.resourceUID == 1 })
        XCTAssertEqual(a.levelingDelay, 960)

        XCTAssertEqual(back.levelFrom, MPPTime.date(2026, 3, 1, 8))
        XCTAssertEqual(back.levelTo, MPPTime.date(2026, 3, 31, 17))
    }

    /// A delay in working days (not elapsed) round-trips its unit word too:
    /// the task's unit word is 7, the assignment's is always days.
    func testWorkingDayDelayKeepsItsUnits() throws {
        var p = try plan()
        p.tasks[0].levelingDelay = 960
        p.tasks[0].levelingDelayUnits = "d"
        p.assignments[0].levelingDelay = 480
        let back = try MPP14File(bytes: try MPP14Writer(template: try blankTemplate()).build(p)).readProject()
        XCTAssertEqual(back.task(uid: 1)?.levelingDelay, 960)
        XCTAssertEqual(back.task(uid: 1)?.levelingDelayUnits, "d")
        XCTAssertEqual(back.assignments.first?.levelingDelay, 480)
    }

    /// A written file with every levelling field set still keeps the rules
    /// Project's own files keep: each var field's presence bit matches its value.
    func testWrittenLevellingFileConforms() throws {
        var p = try plan()
        p.tasks[0].levelingDelay = 4320
        p.tasks[0].levelingDelayUnits = "ed"
        p.tasks[0].preleveledStart = MPPTime.date(2026, 2, 25, 8)
        p.tasks[0].preleveledFinish = MPPTime.date(2026, 3, 3, 17)
        p.resources[0].bookingType = .proposed
        p.resources[0].canLevel = false
        p.assignments[0].levelingDelay = 960
        p.levelFrom = MPPTime.date(2026, 3, 1, 8)
        p.levelTo = MPPTime.date(2026, 3, 31, 17)

        let file = try MPP14File(bytes: try MPP14Writer(template: try blankTemplate()).build(p))
        let issues = file.conformanceIssues()
        XCTAssert(issues.isEmpty, "levelling file has \(issues.count) issues: \(issues.prefix(5))")
    }

    /// A file Project saved with no levelling reads its defaults, and saving it
    /// again leaves every levelling field as it was.
    func testDefaultsReadAndSaveAsBefore() throws {
        let blank = try blankTemplate()
        let p = try MPP14File(bytes: blank).readProject()
        for t in p.tasks {
            XCTAssertEqual(t.levelingDelay, 0)
            XCTAssertTrue(t.levelingCanSplit)
            XCTAssertTrue(t.levelAssignments)
            XCTAssertNil(t.preleveledStart)
            XCTAssertNil(t.preleveledFinish)
        }
        XCTAssertNil(p.levelFrom)
        XCTAssertNil(p.levelTo)

        var options = MPP14Writer.Options()
        options.now = { MPPTime.date(2026, 1, 2, 9) }
        let back = try MPP14File(bytes: try MPP14Writer(template: blank, options: options).build(p)).readProject()
        XCTAssertEqual(back.tasks.map(\.levelingDelay), p.tasks.map(\.levelingDelay))
        XCTAssertEqual(back.tasks.map(\.levelingDelayUnits), p.tasks.map(\.levelingDelayUnits))
        XCTAssertEqual(back.tasks.map(\.levelingCanSplit), p.tasks.map(\.levelingCanSplit))
        XCTAssertEqual(back.tasks.map(\.levelAssignments), p.tasks.map(\.levelAssignments))
        XCTAssertEqual(back.tasks.map(\.preleveledStart), p.tasks.map(\.preleveledStart))
        XCTAssertEqual(back.tasks.map(\.preleveledFinish), p.tasks.map(\.preleveledFinish))
        XCTAssertEqual(back.levelFrom, p.levelFrom)
        XCTAssertEqual(back.levelTo, p.levelTo)

        // A plan built with defaults stays on its defaults, the resource's
        // can-level and committed booking type included.
        let q = try plan()
        let defaults = try MPP14File(bytes: try MPP14Writer(template: blank).build(q)).readProject()
        XCTAssertEqual(defaults.task(uid: 1)?.levelingDelay, 0)
        XCTAssertTrue(defaults.task(uid: 1)?.levelingCanSplit ?? false)
        XCTAssertTrue(defaults.task(uid: 1)?.levelAssignments ?? false)
        XCTAssertEqual(defaults.assignments.first?.levelingDelay, 0)
        XCTAssertTrue(defaults.resource(uid: 1)?.canLevel ?? false)
        XCTAssertEqual(defaults.resource(uid: 1)?.bookingType, .committed)
        XCTAssertNil(defaults.levelFrom)
        XCTAssertNil(defaults.levelTo)
    }

    /// `Leveling.mpp`: a plan Microsoft Project for Microsoft 365 levelled and
    /// saved (#1140). Design (3 days) and Build (5 days) both use Ana; Level Now
    /// delayed Design by 4 elapsed days. Then: level from 4 to 29 January, Ana
    /// proposed, Bo (can't level) on Test with a 2-day assignment delay, and
    /// Test's split and individually off, priority 700.
    func testProjectSavedLevelledPlan() throws {
        let bytes = [UInt8](try Data(contentsOf: Self.root.appendingPathComponent("Tests/Files/Leveling.mpp")))
        let p = try MPP14File(bytes: bytes).readProject()

        let design = try XCTUnwrap(p.task(uid: 1)), test = try XCTUnwrap(p.task(uid: 3))
        XCTAssertEqual(design.levelingDelay, 5760)
        XCTAssertEqual(design.levelingDelayUnits, "ed")
        XCTAssertEqual(design.start, MPPTime.date(2027, 1, 8, 8))
        XCTAssertTrue(design.levelingCanSplit)
        XCTAssertTrue(design.levelAssignments)
        XCTAssertEqual(test.levelingDelay, 0)
        XCTAssertFalse(test.levelingCanSplit)
        XCTAssertFalse(test.levelAssignments)
        XCTAssertEqual(test.priority, 700)
        XCTAssertEqual(p.resource(uid: 1)?.bookingType, .proposed)
        XCTAssertTrue(p.resource(uid: 1)?.canLevel ?? false)
        XCTAssertEqual(p.resource(uid: 2)?.bookingType, .committed)
        XCTAssertFalse(p.resource(uid: 2)?.canLevel ?? true)
        let delayed = try XCTUnwrap(p.assignments.first { $0.taskUID == 3 && $0.resourceUID == 2 })
        XCTAssertEqual(delayed.levelingDelay, 960)
        XCTAssertEqual(p.levelFrom, MPPTime.date(2027, 1, 4, 8))
        XCTAssertEqual(p.levelTo, MPPTime.date(2027, 1, 29, 17))

        // The scheduler keeps Project's dates and critical path: the delay
        // starts Design four calendar days on (Friday), and gives Build, which
        // doesn't follow it, nothing.
        var mine = p
        try Scheduler.schedule(&mine)
        XCTAssertEqual(mine.tasks.map(\.start), p.tasks.map(\.start))
        XCTAssertEqual(mine.tasks.map(\.finish), p.tasks.map(\.finish))
        XCTAssertEqual(mine.criticalUIDs(), p.criticalUIDs())

        // Written again (the file as its own template), every value comes back.
        let back = try MPP14File(bytes: try MPP14Writer(template: bytes).build(p)).readProject()
        XCTAssertEqual(back.tasks.map(\.levelingDelay), p.tasks.map(\.levelingDelay))
        XCTAssertEqual(back.tasks.map(\.levelingDelayUnits), p.tasks.map(\.levelingDelayUnits))
        XCTAssertEqual(back.tasks.map(\.levelingCanSplit), p.tasks.map(\.levelingCanSplit))
        XCTAssertEqual(back.tasks.map(\.levelAssignments), p.tasks.map(\.levelAssignments))
        XCTAssertEqual(back.tasks.map(\.preleveledStart), p.tasks.map(\.preleveledStart))
        XCTAssertEqual(back.resources.map(\.bookingType), p.resources.map(\.bookingType))
        XCTAssertEqual(back.resources.map(\.canLevel), p.resources.map(\.canLevel))
        XCTAssertEqual(back.assignments.map(\.levelingDelay), p.assignments.map(\.levelingDelay))
        XCTAssertEqual(back.levelFrom, p.levelFrom)
        XCTAssertEqual(back.levelTo, p.levelTo)
    }
}
