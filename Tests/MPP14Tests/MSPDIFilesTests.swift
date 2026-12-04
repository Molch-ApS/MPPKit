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

/// The plans Microsoft Project opened from MPPKit's XML in #1140 and saved
/// again as `.mpp`. `project-results.txt` in the same folder is Project's
/// object model's answer, which every check below follows.
final class MSPDIFilesTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private func saved(_ name: String) throws -> Project {
        let url = Self.root.appendingPathComponent("Tests/Files/MSPDI/\(name)-saved.mpp")
        return try MPP14File(bytes: [UInt8](try Data(contentsOf: url))).readProject()
    }

    /// The full plan as Project read and saved it. The XML came from the old
    /// writer, so the values it encoded wrongly appear here as Project made of
    /// them; the fixed writer's own encodings are checked by `MSPDITests`.
    func testProjectSavedFullPlan() throws {
        let p = try saved("mspdi-full")
        XCTAssertEqual(p.title, "Options")
        XCTAssertTrue(p.honorsConstraintDates)   // XML wrote 0 = honour; Project inverted it.
        XCTAssertFalse(p.splitsInProgressTasks)
        XCTAssertTrue(p.multipleCriticalPaths)
        XCTAssertEqual(p.criticalSlackDays, 3)

        XCTAssertEqual(p.options.schedulesFromStart, false)
        XCTAssertEqual(p.options.firstWeekday, 1)
        XCTAssertEqual(p.options.fiscalYearStartMonth, 8)   // XML wrote a date; Project read month 8.
        XCTAssertEqual(p.options.fiscalYearNamedByStart, true)
        XCTAssertEqual(p.options.currencyPosition, .after)
        XCTAssertEqual(p.options.currencyDigits, 0)
        XCTAssertEqual(p.options.defaultTaskType, .fixedDuration)
        XCTAssertEqual(p.options.newTasksEffortDriven, true)
        XCTAssertEqual(p.options.newTasksEstimated, false)
        XCTAssertEqual(p.options.newTasksManual, false)
        XCTAssertEqual(p.options.durationUnit, .weeks)
        XCTAssertEqual(p.options.workUnit, .days)   // XML WorkFormat 3 = days, not minutes.
        XCTAssertEqual(p.options.autolinksTasks, false)
        XCTAssertEqual(p.options.earnedValueMethod, .percentComplete)   // EarnedValueMethod was ignored.
        XCTAssertEqual(p.options.earnedValueBaseline, 2)
        XCTAssertEqual(p.options.calculatesActualCosts, true)
        XCTAssertEqual(p.options.spreadsActualCostToStatusDate, true)
        XCTAssertEqual(p.options.showsProjectSummaryTask, false)   // Not an MSPDI setting.

        let t = try XCTUnwrap(p.task(uid: 1))
        XCTAssertEqual(t.name, "Task 1")
        XCTAssertFalse(t.active)
        XCTAssertEqual(t.taskType, "fixed_units")
        XCTAssertFalse(t.effortDriven)
        XCTAssertEqual(t.durationDays, 5)
        XCTAssertEqual(t.durationUnits, "d")
        XCTAssertFalse(t.estimated)
        XCTAssertEqual(t.priority, 500)
        XCTAssertFalse(t.levelAssignments)
        XCTAssertFalse(t.levelingCanSplit)
        XCTAssertEqual(t.levelingDelay, 0)   // The old XML's tenths were too large to keep.
        XCTAssertEqual(t.levelingDelayUnits, "ed")
        XCTAssertEqual(t.preleveledStart, MPPTime.date(2026, 2, 25, 8))
        XCTAssertEqual(t.preleveledFinish, MPPTime.date(2026, 3, 3, 17))
        XCTAssertEqual(t.earlyStart, MPPTime.date(2026, 12, 7, 8))
        XCTAssertEqual(t.earlyFinish, MPPTime.date(2026, 12, 11, 17))
        XCTAssertEqual(t.start, MPPTime.date(2026, 11, 30, 8))
        XCTAssertEqual(t.finish, MPPTime.date(2026, 12, 4, 17))

        let r = try XCTUnwrap(p.resource(uid: 1))
        XCTAssertEqual(r.name, "Worker")
        XCTAssertFalse(r.canLevel)
        XCTAssertEqual(r.bookingType, .proposed)

        let a = try XCTUnwrap(p.assignments.first { $0.taskUID == 1 && $0.resourceUID == 1 })
        XCTAssertEqual(a.levelingDelay, 0)
        XCTAssertEqual(a.units, 1)
        XCTAssertEqual(a.workHours, 40)
    }

    /// The blank plan: the defaults Project wrote back, including the ones it
    /// had to fill in where the XML was silent.
    func testProjectSavedBlankPlan() throws {
        let p = try saved("mspdi-none")
        XCTAssertEqual(p.title, "Blank")
        XCTAssertFalse(p.honorsConstraintDates)   // XML wrote 1 = ignore.
        XCTAssertTrue(p.splitsInProgressTasks)
        XCTAssertFalse(p.multipleCriticalPaths)
        XCTAssertEqual(p.criticalSlackDays, 0)

        XCTAssertEqual(p.options.schedulesFromStart, true)
        XCTAssertEqual(p.options.firstWeekday, 2)
        XCTAssertEqual(p.options.fiscalYearStartMonth, 1)
        XCTAssertEqual(p.options.fiscalYearNamedByStart, false)
        XCTAssertEqual(p.options.currencyPosition, .afterWithSpace)
        XCTAssertEqual(p.options.currencyDigits, 2)
        XCTAssertEqual(p.options.defaultTaskType, .fixedUnits)
        XCTAssertEqual(p.options.newTasksEffortDriven, false)
        XCTAssertEqual(p.options.newTasksEstimated, true)
        XCTAssertEqual(p.options.newTasksManual, true)   // Absent NewTasksAreManual opens as manual.
        XCTAssertEqual(p.options.durationUnit, .days)
        XCTAssertEqual(p.options.workUnit, .hours)
        XCTAssertEqual(p.options.autolinksTasks, false)
        XCTAssertEqual(p.options.earnedValueMethod, .percentComplete)
        XCTAssertEqual(p.options.earnedValueBaseline, 0)
        XCTAssertEqual(p.options.calculatesActualCosts, true)
        XCTAssertEqual(p.options.spreadsActualCostToStatusDate, false)
        XCTAssertEqual(p.options.showsProjectSummaryTask, false)

        let t = try XCTUnwrap(p.task(uid: 1))
        XCTAssertEqual(t.name, "Task 1")
        XCTAssertTrue(t.active)
        XCTAssertEqual(t.taskType, "fixed_units")
        XCTAssertFalse(t.effortDriven)
        XCTAssertEqual(t.durationDays, 1)
        XCTAssertEqual(t.durationUnits, "d")
        XCTAssertFalse(t.estimated)
        XCTAssertTrue(t.levelAssignments)
        XCTAssertTrue(t.levelingCanSplit)
        XCTAssertEqual(t.levelingDelay, 0)
        XCTAssertEqual(t.levelingDelayUnits, "ed")
        XCTAssertNil(t.preleveledStart)
        XCTAssertNil(t.preleveledFinish)
        XCTAssertEqual(t.earlyStart, MPPTime.date(2026, 3, 2, 8))
        XCTAssertEqual(t.earlyFinish, MPPTime.date(2026, 3, 2, 17))
        XCTAssertEqual(t.start, MPPTime.date(2026, 3, 2, 8))
        XCTAssertEqual(t.finish, MPPTime.date(2026, 3, 2, 17))

        let r = try XCTUnwrap(p.resource(uid: 1))
        XCTAssertEqual(r.name, "Worker")
        XCTAssertTrue(r.canLevel)
        XCTAssertEqual(r.bookingType, .committed)

        let a = try XCTUnwrap(p.assignments.first { $0.taskUID == 1 && $0.resourceUID == 1 })
        XCTAssertEqual(a.levelingDelay, 0)
        XCTAssertEqual(a.units, 1)
        XCTAssertEqual(a.workHours, 8)
    }
}
