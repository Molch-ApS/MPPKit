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
import MPPKit

/// The resource-load figures against Microsoft Project's own answers for issue
/// #685, from the plans Project for Microsoft 365 saved in the Windows lab.
///
/// Each `.mpp` in `Tests/Files/ResourceLoad/` is the plan the matching
/// scenario in `lab.ps1` built; `project-results.txt` is what Project printed
/// for it. Work is in minutes, dates are wall-clock, and Max Units and Peak
/// Units are in units (1.0 = 100%).
final class ResourceLoadOracleTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private func project(_ name: String) throws -> Project {
        let url = Self.root.appendingPathComponent("Tests/Files/ResourceLoad/\(name).mpp")
        return try MPP14File(path: url.path).readProject()
    }

    private func d(_ day: Int, _ hour: Int = 0) -> Date { MPPTime.date(2027, 1, day, hour) }

    private func assignment(_ p: Project, task: Int) throws -> Assignment {
        try XCTUnwrap(p.assignments.first { $0.taskUID == task })
    }

    /// Two 100% tasks over 4-6 January: Project PeakUnits=2, Work=2880,
    /// Overallocated=True, and 960 minutes of work each day against 480.
    func testOverlapMatchesProject() throws {
        let p = try project("overlap")
        let ana = try XCTUnwrap(p.resource(uid: 1))
        XCTAssertEqual(ana.name, "Ana")
        XCTAssertEqual(ana.maxUnits, 1, accuracy: 0.0001)
        XCTAssertEqual(p.peakUnits(of: ana), 2, accuracy: 0.0001)
        XCTAssertTrue(p.isOverAllocated(ana))
        XCTAssertEqual(p.overAllocatedPeriods(of: ana).map(\.date), [d(4), d(5), d(6)])
        XCTAssertEqual(p.overAllocatedTasks(of: ana), [1, 2])

        let days = p.dailyLoad(of: ana)
        XCTAssertEqual(days.map(\.date), [d(4), d(5), d(6)])
        XCTAssertEqual(days.map(\.workMinutes), [960, 960, 960])
        XCTAssertEqual(days.map(\.capacityMinutes), [480, 480, 480])
        XCTAssertEqual(days.map(\.units), [2, 2, 2])
        XCTAssertEqual(days.reduce(0) { $0 + $1.workMinutes }, 2880, "Project Work=2880")

        let a = try assignment(p, task: 1), b = try assignment(p, task: 2)
        XCTAssertEqual(a.units, 1, accuracy: 0.0001)
        XCTAssertEqual(a.workHours * 60, 1440, accuracy: 0.001)
        XCTAssertEqual(a.start, d(4, 8))
        XCTAssertEqual(a.finish, d(6, 17))
        XCTAssertEqual(b.units, 1, accuracy: 0.0001)
        XCTAssertEqual(b.workHours * 60, 1440, accuracy: 0.001)
        XCTAssertEqual(b.start, d(4, 8))
        XCTAssertEqual(b.finish, d(6, 17))
    }

    /// A 50%-max resource booked at 50%: Project PeakUnits=0.5, Work=240,
    /// Overallocated=False.
    func testPartMaxMatchesProject() throws {
        let p = try project("part-max")
        let ana = try XCTUnwrap(p.resource(uid: 1))
        XCTAssertEqual(ana.maxUnits, 0.5, accuracy: 0.0001)
        XCTAssertEqual(p.peakUnits(of: ana), 0.5, accuracy: 0.0001)
        XCTAssertFalse(p.isOverAllocated(ana))
        XCTAssertTrue(p.overAllocatedPeriods(of: ana).isEmpty)

        let days = p.dailyLoad(of: ana)
        XCTAssertEqual(days.map(\.date), [d(4)])
        XCTAssertEqual(days.map(\.workMinutes), [240])
        XCTAssertEqual(days.map(\.capacityMinutes), [240])
        XCTAssertEqual(days.map(\.units), [0.5])
        XCTAssertEqual(days.reduce(0) { $0 + $1.workMinutes }, 240, "Project Work=240")

        let a = try assignment(p, task: 1)
        XCTAssertEqual(a.units, 0.5, accuracy: 0.0001)
        XCTAssertEqual(a.workHours * 60, 240, accuracy: 0.001)
        XCTAssertEqual(a.start, d(4, 8))
        XCTAssertEqual(a.finish, d(4, 17))
    }

    /// Project PeakUnits=1, Work=1440, Overallocated=False. This run's calendar
    /// automation was refused, so the script took its every-Wednesday fallback;
    /// the day off still falls inside the task.
    func testDayOffMatchesProject() throws {
        let p = try project("day-off")
        let ana = try XCTUnwrap(p.resource(uid: 1))
        XCTAssertEqual(ana.maxUnits, 1, accuracy: 0.0001)
        XCTAssertEqual(p.peakUnits(of: ana), 1, accuracy: 0.0001)
        XCTAssertFalse(p.isOverAllocated(ana))
        XCTAssertTrue(p.overAllocatedPeriods(of: ana).isEmpty)

        let days = p.dailyLoad(of: ana)
        XCTAssertEqual(days.map(\.date), [d(4), d(5), d(6), d(7)])
        XCTAssertEqual(days.map(\.workMinutes), [480, 480, 0, 480])
        XCTAssertEqual(days.map(\.workingMinutes), [480, 480, 0, 480])
        XCTAssertEqual(days.map(\.units), [1, 1, 0, 1])
        XCTAssertEqual(days.reduce(0) { $0 + $1.workMinutes }, 1440, "Project Work=1440")

        let a = try assignment(p, task: 1)
        XCTAssertEqual(a.units, 1, accuracy: 0.0001)
        XCTAssertEqual(a.workHours * 60, 1440, accuracy: 0.001)
        XCTAssertEqual(a.start, d(4, 8))
        XCTAssertEqual(a.finish, d(7, 17))
    }

    /// Project PeakUnits=1, Work=960, Overallocated=False. The morning-calendar
    /// automation was refused, so Project saved the 24 Hours fallback; the
    /// resource's Standard calendar still keeps the task to two 8-hour days.
    func testTaskCalendarMatchesProject() throws {
        let p = try project("task-calendar")
        let ana = try XCTUnwrap(p.resource(uid: 1))
        XCTAssertEqual(ana.maxUnits, 1, accuracy: 0.0001)
        XCTAssertEqual(p.peakUnits(of: ana), 1, accuracy: 0.0001)
        XCTAssertFalse(p.isOverAllocated(ana))
        XCTAssertTrue(p.overAllocatedPeriods(of: ana).isEmpty)

        let days = p.dailyLoad(of: ana)
        XCTAssertEqual(days.map(\.date), [d(4), d(5)])
        XCTAssertEqual(days.map(\.workMinutes), [480, 480])
        XCTAssertEqual(days.map(\.capacityMinutes), [480, 480])
        XCTAssertEqual(days.map(\.units), [1, 1])
        XCTAssertEqual(days.reduce(0) { $0 + $1.workMinutes }, 960, "Project Work=960")

        let task = try XCTUnwrap(p.task(uid: 1))
        XCTAssertEqual(task.calendar, "24 Hours")
        let a = try assignment(p, task: 1)
        XCTAssertEqual(a.units, 1, accuracy: 0.0001)
        XCTAssertEqual(a.workHours * 60, 960, accuracy: 0.001)
        XCTAssertEqual(a.start, d(4, 8))
        XCTAssertEqual(a.finish, d(5, 17))
    }

    /// Project PeakUnits=1, Work=960, Overallocated=False. The two-day task
    /// starts Thursday and finishes Friday; the run did not span a weekend, so
    /// the weekend-zeroes case stays with the unit test.
    func testWeekendPlanMatchesProject() throws {
        let p = try project("weekend")
        let ana = try XCTUnwrap(p.resource(uid: 1))
        XCTAssertEqual(ana.maxUnits, 1, accuracy: 0.0001)
        XCTAssertEqual(p.peakUnits(of: ana), 1, accuracy: 0.0001)
        XCTAssertFalse(p.isOverAllocated(ana))
        XCTAssertTrue(p.overAllocatedPeriods(of: ana).isEmpty)

        let days = p.dailyLoad(of: ana)
        XCTAssertEqual(days.map(\.date), [d(7), d(8)])
        XCTAssertEqual(days.map(\.workMinutes), [480, 480])
        XCTAssertEqual(days.map(\.capacityMinutes), [480, 480])
        XCTAssertEqual(days.map(\.units), [1, 1])
        XCTAssertEqual(days.reduce(0) { $0 + $1.workMinutes }, 960, "Project Work=960")

        let task = try XCTUnwrap(p.task(uid: 1))
        XCTAssertEqual(task.start, d(7, 8))
        XCTAssertEqual(task.finish, d(8, 17))
        let a = try assignment(p, task: 1)
        XCTAssertEqual(a.workHours * 60, 960, accuracy: 0.001)
    }

    /// A 50% task and a 60% task: Project PeakUnits=1.1, Work=3360,
    /// Overallocated=True. On a fixed-units task, setting the units changed the
    /// durations Project saved: A is eight days (32 hours) and B five days
    /// (24 hours), so 110% meets on 6-8 and 11-12 January, 528 minutes a day.
    func testPeakWeekMatchesProject() throws {
        let p = try project("peak-week")
        let ana = try XCTUnwrap(p.resource(uid: 1))
        XCTAssertEqual(ana.maxUnits, 1, accuracy: 0.0001)
        XCTAssertEqual(p.peakUnits(of: ana), 1.1, accuracy: 0.0001)
        XCTAssertTrue(p.isOverAllocated(ana))
        XCTAssertEqual(p.overAllocatedPeriods(of: ana).map(\.date),
                       [d(6), d(7), d(8), d(11), d(12)])
        XCTAssertEqual(p.overAllocatedTasks(of: ana), [1, 2])

        let days = p.dailyLoad(of: ana)
        XCTAssertEqual(days.map(\.date),
                       [d(4), d(5), d(6), d(7), d(8), d(9), d(10), d(11), d(12), d(13)])
        XCTAssertEqual(days.map(\.workMinutes),
                       [240, 240, 528, 528, 528, 0, 0, 528, 528, 240])
        XCTAssertEqual(days.map(\.workingMinutes),
                       [480, 480, 480, 480, 480, 0, 0, 480, 480, 480])
        XCTAssertEqual(days.map(\.units), [0.5, 0.5, 1.1, 1.1, 1.1, 0, 0, 1.1, 1.1, 0.5])
        XCTAssertEqual(days.reduce(0) { $0 + $1.workMinutes }, 3360, "Project Work=3360")

        let a = try assignment(p, task: 1), b = try assignment(p, task: 2)
        XCTAssertEqual(a.units, 0.5, accuracy: 0.0001)
        XCTAssertEqual(a.workHours * 60, 1920, accuracy: 0.001)
        XCTAssertEqual(a.start, d(4, 8))
        XCTAssertEqual(a.finish, d(13, 17))
        XCTAssertEqual(b.units, 0.6, accuracy: 0.0001)
        XCTAssertEqual(b.workHours * 60, 1440, accuracy: 0.001)
        XCTAssertEqual(b.start, d(6, 8))
        XCTAssertEqual(b.finish, d(12, 17))
    }
}
