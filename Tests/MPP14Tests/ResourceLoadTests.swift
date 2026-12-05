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

    /// The availability table replaces Max Units day by day: a 50% day, a
    /// gap with no capacity at all, then a full day. Work outside every row
    /// is overallocated, as Project shows it.
    func testAvailabilityChangesDailyCapacity() {
        var p = plan(maxUnits: 1, [(1, 2, 4, 1)])
        p.resources[0].availability = [
            ResourceAvailability(from: d(2), to: MPPTime.date(2026, 11, 2, 23, 59), units: 0.5),
            ResourceAvailability(from: d(4), to: MPPTime.date(2026, 11, 4, 23, 59), units: 1),
        ]
        let crew = p.resources[0]
        let days = p.dailyLoad(of: crew)
        XCTAssertEqual(days.map(\.capacityMinutes), [240, 0, 480])
        XCTAssertEqual(days.map(\.isOverAllocated), [true, true, false])
        XCTAssertEqual(p.weeklyWork(of: crew).first?.capacityMinutes ?? 0, 720, accuracy: 0.001)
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

    /// Two tasks at 100% over the same three days do 16 hours of work a day
    /// against 8 available, so the resource is overallocated every day.
    func testTwoOverlappingFullTimeTasksAreOverAllocated() {
        let p = plan(maxUnits: 1, [(1, 2, 4, 1), (2, 2, 4, 1)])
        let crew = p.resources[0]
        XCTAssertEqual(p.peakUnits(of: crew), 2, accuracy: 0.0001)
        XCTAssertTrue(p.isOverAllocated(crew))
        XCTAssertEqual(p.overAllocatedPeriods(of: crew).map(\.date), [d(2, 0), d(3, 0), d(4, 0)])
        XCTAssertEqual(p.overAllocatedTasks(of: crew), [1, 2])
        XCTAssertFalse(p.loadSpans(of: crew).isEmpty)
        XCTAssertTrue(p.loadSpans(of: crew).allSatisfy { $0.units == 2 })
        let days = p.dailyLoad(of: crew)
        XCTAssertEqual(days.first?.workMinutes ?? 0, 960, accuracy: 0.001)
        XCTAssertEqual(days.first?.capacityMinutes ?? 0, 480, accuracy: 0.001)
    }

    /// A 50% person booked at 50% does four hours in an eight-hour day: full,
    /// but not over.
    func testAPartTimeResourceBookedToItsMaximumIsNotOverAllocated() {
        let p = plan(maxUnits: 0.5, [(1, 2, 2, 0.5)])
        let crew = p.resources[0]
        XCTAssertEqual(p.peakUnits(of: crew), 0.5, accuracy: 0.0001)
        XCTAssertFalse(p.isOverAllocated(crew))
        XCTAssertTrue(p.overAllocatedPeriods(of: crew).isEmpty)
        XCTAssertEqual(p.dailyLoad(of: crew)[0].workMinutes, 240, accuracy: 0.001)
        XCTAssertEqual(p.dailyLoad(of: crew)[0].capacityMinutes, 240, accuracy: 0.001)
    }

    /// A day off on the resource's calendar is a zero in the middle of the
    /// task, not work squeezed into the other days.
    func testAResourceDayOffInsideATaskHoldsNoWork() {
        var p = plan(maxUnits: 1, [])
        p.calendar = ProjectCalendar(name: "Standard")
        p.calendar?.uid = 1
        p.resources[0].calendarUID = 10
        var leave = ProjectCalendar(name: "Crew")
        leave.uid = 10
        leave.resourceUID = 1
        leave.baseCalendarUID = 1
        leave.exceptions = [CalendarException(start: d(4, 0), name: "Leave")]
        p.resourceCalendars = [leave]
        p.tasks = [ProjectTask(uid: 1, name: "Pour", start: d(2), finish: d(5, 17))]
        p.assignments = [Assignment(taskUID: 1, resourceUID: 1)]
        let crew = p.resources[0]
        let days = p.dailyLoad(of: crew)
        XCTAssertEqual(days.map(\.date), [d(2, 0), d(3, 0), d(4, 0), d(5, 0)])
        XCTAssertEqual(days.map(\.workMinutes), [480, 480, 0, 480])
        XCTAssertEqual(days.map(\.workingMinutes), [480, 480, 0, 480])
        XCTAssertEqual(p.peakUnits(of: crew), 1, accuracy: 0.0001)
        XCTAssertFalse(p.isOverAllocated(crew))
    }

    /// A task calendar narrows the days the resource works: four mornings are
    /// four hours of work each, not eight.
    func testATaskCalendarNarrowsTheWorkDay() {
        var p = plan(maxUnits: 1, [])
        var mornings = ProjectCalendar(name: "Mornings")
        mornings.uid = 2
        for weekday in 2...6 { mornings.week[weekday] = [480...720] }
        p.calendars = [mornings]
        p.tasks = [ProjectTask(uid: 1, name: "Study", start: d(2), finish: d(5, 12))]
        p.tasks[0].calendar = "Mornings"
        p.assignments = [Assignment(taskUID: 1, resourceUID: 1)]
        let crew = p.resources[0]
        let days = p.dailyLoad(of: crew)
        XCTAssertEqual(days.map(\.workMinutes), [240, 240, 240, 240])
        XCTAssertEqual(days.map(\.workingMinutes), [480, 480, 480, 480])
        XCTAssertEqual(p.peakUnits(of: crew), 1, accuracy: 0.0001)
        XCTAssertFalse(p.isOverAllocated(crew))
    }

    /// Half a day is half a day's work, and a 100% person is still at 100%
    /// while they work.
    func testAHalfDayTaskIsHalfADaysWork() {
        var p = plan(maxUnits: 1, [(1, 2, 2, 1)])
        p.tasks[0].finish = d(2, 12)
        let crew = p.resources[0]
        XCTAssertEqual(p.dailyLoad(of: crew)[0].workMinutes, 240, accuracy: 0.001)
        XCTAssertEqual(p.peakUnits(of: crew), 1, accuracy: 0.0001)
        XCTAssertFalse(p.isOverAllocated(crew))
    }

    /// Two half-day tasks in the same morning meet at 200% but fill exactly
    /// the day's hours, so Project does not flag the resource. This is why
    /// the flag follows work, not summed units.
    func testTwoHalfDayTasksInOneMorningFillTheDayWithoutOverAllocating() {
        var p = plan(maxUnits: 1, [(1, 2, 2, 1), (2, 2, 2, 1)])
        p.tasks[0].finish = d(2, 12)
        p.tasks[1].finish = d(2, 12)
        let crew = p.resources[0]
        XCTAssertEqual(p.peakUnits(of: crew), 2, accuracy: 0.0001)
        XCTAssertEqual(p.dailyLoad(of: crew)[0].workMinutes, 480, accuracy: 0.001)
        XCTAssertFalse(p.isOverAllocated(crew))
        XCTAssertTrue(p.overAllocatedPeriods(of: crew).isEmpty)
    }

    /// Saturday and Sunday are in the series as zeroes, and a task that spans
    /// them does not work then.
    func testWeekendDaysCarryNoWork() {
        let p = plan(maxUnits: 1, [(1, 5, 9, 1)])
        let crew = p.resources[0]
        let days = p.dailyLoad(of: crew)
        XCTAssertEqual(days.map(\.date), [d(5, 0), d(6, 0), d(7, 0), d(8, 0), d(9, 0)])
        XCTAssertEqual(days.map(\.workMinutes), [480, 480, 0, 0, 480])
        XCTAssertEqual(days.map(\.workingMinutes), [480, 480, 0, 0, 480])
        XCTAssertEqual(p.peakUnits(of: crew), 1, accuracy: 0.0001)
        XCTAssertFalse(p.isOverAllocated(crew))
    }

    /// The peak can fall in the middle of the week: 50% Monday to Thursday
    /// and 60% Wednesday to Friday meet at 110% on Wednesday and Thursday.
    func testPeakIsFoundAnywhereInTheWeek() {
        let p = plan(maxUnits: 1, [(1, 2, 5, 0.5), (2, 4, 6, 0.6)])
        let crew = p.resources[0]
        XCTAssertEqual(p.peakUnits(of: crew), 1.1, accuracy: 0.0001)
        XCTAssertTrue(p.isOverAllocated(crew))
        XCTAssertEqual(p.overAllocatedPeriods(of: crew).map(\.date), [d(4, 0), d(5, 0)])
        XCTAssertEqual(p.overAllocatedTasks(of: crew), [1, 2])
        let week = p.weeklyWork(of: crew)
        XCTAssertEqual(week.count, 1)
        XCTAssertEqual(week.first?.workMinutes ?? 0, 1_824, accuracy: 0.001)
        XCTAssertEqual(week.first?.capacityMinutes ?? 0, 2_400, accuracy: 0.001)
        XCTAssertEqual(week.first?.units ?? 0, 1.1, accuracy: 0.0001)
    }
}
