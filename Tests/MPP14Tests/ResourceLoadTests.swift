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
@testable import MPPModel

/// How much a resource is booked: the peak is the highest load at one time,
/// held against Max Units, and the tasks under way then are the ones marked.
final class ResourceLoadTests: XCTestCase {
    private func d(_ day: Int, _ h: Int = 8) -> Date { MPPTime.date(2026, 11, day, h, 0) }

    /// Tasks as (uid, start day, finish day, units), all for resource 1.
    private func plan(maxUnits: Double, _ tasks: [(Int, Int, Int, Double)]) -> Project {
        var p = Project(title: "Load", start: d(2))
        var r = Resource(uid: 1, name: "Crew")
        r.maxUnits = maxUnits
        p.resources = [r, Resource(uid: 2, name: "Idle")]
        p.tasks = tasks.map { ProjectTask(uid: $0.0, name: "Task \($0.0)", start: d($0.1), finish: d($0.2, 17)) }
        p.assignments = tasks.map { Assignment(taskUID: $0.0, resourceUID: 1, units: $0.3) }
        return p
    }

    /// The week a resource's load is counted in follows the first weekday asked for
    /// (MPP Studio #1120): Monday by default, Sunday when the person chose it.
    func testWeeklyLoadStartsOnTheChosenWeekday() {
        // 2 Nov 2026 was a Monday. A task Sunday 8 to Saturday 14 Nov at 100%.
        var p = plan(maxUnits: 1, [])
        p.tasks = [ProjectTask(uid: 1, name: "Sun to Sat", start: d(8), finish: d(14, 17))]
        p.assignments = [Assignment(taskUID: 1, resourceUID: 1, units: 1)]
        let crew = p.resources[0]
        let monday = p.weeklyLoad(of: crew), sunday = p.weeklyLoad(of: crew, firstWeekday: 1)
        XCTAssertEqual(monday.count, 2, "Monday weeks: the Sunday in one, the rest in the next")
        XCTAssertEqual(sunday.count, 1, "Sunday weeks: all in one")
        XCTAssertEqual(p.weeklyLoad(of: crew, firstWeekday: 9), monday, "a weekday that doesn't exist is Monday")
    }

    /// An assignment to a resource or task the plan doesn't have is dropped, the rest kept
    /// (MPP Studio #1125: the writer refuses one).
    func testStrayAssignmentsAreDropped() {
        var p = plan(maxUnits: 1, [(1, 2, 4, 1)])
        p.assignments += [Assignment(taskUID: 1, resourceUID: 4, units: 1), Assignment(taskUID: 99, resourceUID: 1, units: 1)]
        p.dropStrayAssignments()
        XCTAssertEqual(p.assignments.map { "\($0.taskUID):\($0.resourceUID)" }, ["1:1"])
    }

    func testOneTaskAboveMaxUnitsIsOverAllocated() {
        // 300% for three days of a week: the week's average is under 200%, the days are not.
        let p = plan(maxUnits: 2, [(1, 2, 4, 3)])
        let crew = p.resources[0]
        XCTAssertEqual(p.peakLoad(of: crew), 3, accuracy: 0.0001)
        XCTAssertLessThan(p.weeklyLoad(of: crew).max() ?? 0, 2)
        XCTAssertTrue(p.isOverAllocated(crew))
        XCTAssertEqual(p.overAllocatedTasks(), [1])
        XCTAssertEqual(p.allocationSummary().over, 1)
        XCTAssertEqual(p.allocationSummary().peak, 1.5, accuracy: 0.0001)
    }

    func testTasksThatOverlapAddUp() {
        // 1 and 2 share Wednesday; 3 comes after both.
        let p = plan(maxUnits: 1, [(1, 2, 4, 0.6), (2, 4, 6, 0.6), (3, 9, 10, 1)])
        let crew = p.resources[0]
        XCTAssertEqual(p.peakLoad(of: crew), 1.2, accuracy: 0.0001)
        XCTAssertEqual(p.overAllocatedTasks(of: crew), [1, 2])
        XCTAssertFalse(p.isOverAllocated(p.resources[1]))
        XCTAssertEqual(p.peakLoad(of: p.resources[1]), 0)
    }

    func testTasksThatMeetDoNotOverlap() {
        var p = plan(maxUnits: 1, [(1, 2, 3, 1), (2, 3, 4, 1)])
        p.tasks[0].finish = d(3, 12)
        p.tasks[1].start = d(3, 12)
        XCTAssertEqual(p.peakLoad(of: p.resources[0]), 1, accuracy: 0.0001)
        XCTAssertFalse(p.isOverAllocated(p.resources[0]))
        XCTAssertTrue(p.overAllocatedTasks().isEmpty)
    }

    func testAMilestoneCarriesNoLoad() {
        var p = plan(maxUnits: 1, [(1, 2, 4, 1), (2, 3, 3, 1)])
        p.tasks[1].finish = p.tasks[1].start
        XCTAssertEqual(p.peakLoad(of: p.resources[0]), 1, accuracy: 0.0001)
        XCTAssertTrue(p.overAllocatedTasks().isEmpty)
    }

    func testFullButNotOver() {
        let p = plan(maxUnits: 0.5, [(1, 2, 4, 0.5), (2, 5, 6, 0.5)])
        XCTAssertFalse(p.isOverAllocated(p.resources[0]))
        XCTAssertEqual(p.allocationSummary().over, 0)
    }
}
