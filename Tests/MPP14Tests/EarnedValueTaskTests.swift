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

/// A task's two earned value inputs — its earned value method and its
/// Physical % Complete — round-tripped through the committed blank template
/// (#1128).
final class EarnedValueTaskTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private func blankTemplate() throws -> [UInt8] {
        [UInt8](try Data(contentsOf: Self.root.appendingPathComponent("Samples/Blank-Template.mpp")))
    }

    /// Three leaf tasks, scheduled so they have valid dates.
    private func plan() throws -> Project {
        var p = Project(title: "Earned Value", start: MPPTime.date(2026, 3, 2, 8))
        p.calendar = ProjectCalendar(name: "Standard")
        func task(_ uid: Int, _ days: Double) -> ProjectTask {
            var t = ProjectTask(uid: uid, name: "Task \(uid)")
            t.durationDays = days
            return t
        }
        p.tasks = [task(1, 2), task(2, 3), task(3, 1)]
        try Scheduler.schedule(&p)
        return p
    }

    /// Each earned value input, set on a plan in code, is written to a file in
    /// a temporary folder and read back unchanged, and a task with neither
    /// still has neither.
    func testEarnedValueFieldsRoundTrip() throws {
        var p = try plan()
        // Task 1: on Physical % Complete, at 40 %.
        p.tasks[0].earnedValueMethod = .physicalPercentComplete
        p.tasks[0].physicalPercentComplete = 40
        // Task 2: set back to % Complete (an explicit 0), Physical % Complete 25.
        p.tasks[1].earnedValueMethod = .percentComplete
        p.tasks[1].physicalPercentComplete = 25
        // Task 3: neither.

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("earned-value-task.mpp")
        try MPP14Writer(template: try blankTemplate()).write(p, to: url)
        let back = try MPP14File(path: url.path).readProject()

        let physical = try XCTUnwrap(back.task(uid: 1))
        XCTAssertEqual(physical.earnedValueMethod, .physicalPercentComplete)
        XCTAssertEqual(physical.physicalPercentComplete, 40)

        let complete = try XCTUnwrap(back.task(uid: 2))
        XCTAssertEqual(complete.earnedValueMethod, .percentComplete)
        XCTAssertEqual(complete.physicalPercentComplete, 25)

        let neither = try XCTUnwrap(back.task(uid: 3))
        XCTAssertNil(neither.earnedValueMethod)
        XCTAssertNil(neither.physicalPercentComplete)
    }

    /// A file that never had these items (the blank template) reads none, and
    /// is written again with none.
    func testDefaultsAreNilAndUnchanged() throws {
        let blank = try blankTemplate()
        let p = try MPP14File(bytes: blank).readProject()
        for t in p.tasks {
            XCTAssertNil(t.earnedValueMethod)
            XCTAssertNil(t.physicalPercentComplete)
        }
        let back = try MPP14File(bytes: try MPP14Writer(template: blank).build(p)).readProject()
        for t in back.tasks {
            XCTAssertNil(t.earnedValueMethod)
            XCTAssertNil(t.physicalPercentComplete)
        }
    }
}
