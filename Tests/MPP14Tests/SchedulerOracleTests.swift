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
import MPPKit

/// The scheduler and the editing commands against Microsoft Project's own
/// answers for issue #685, computed by Project for Microsoft 365. Each test
/// builds the plan in code, on the Standard calendar (08:00–12:00, 13:00–17:00,
/// Monday to Friday) starting Monday 4 Jan 2027, and checks Project's dates and
/// slack exactly.
final class SchedulerOracleTests: XCTestCase {
    private func d(_ m: Int, _ day: Int, _ h: Int = 0, _ min: Int = 0) -> Date { MPPTime.date(2027, m, day, h, min) }

    private func plan(_ tasks: [ProjectTask], _ relations: [Relation] = []) -> Project {
        var p = Project(title: "Oracle", start: d(1, 4, 8))
        p.calendar = ProjectCalendar(name: "Standard")
        p.tasks = tasks
        for i in p.tasks.indices {
            p.tasks[i].rowID = i + 1
            if p.tasks[i].outlineLevel == 0 { p.tasks[i].outlineLevel = 1 }
        }
        p.relations = relations
        return p
    }

    private func task(_ uid: Int, _ days: Double, _ configure: (inout ProjectTask) -> Void = { _ in }) -> ProjectTask {
        var t = ProjectTask(uid: uid, name: "Task \(uid)")
        t.durationDays = days
        configure(&t)
        return t
    }

    // MARK: 1. No later than against a link

    /// With honour constraints on (the default), a Start No Later Than holds
    /// the task at its date against a later link; both tasks show the overlap
    /// as -1440 minutes (three working days) of total slack.
    func testStartNoLaterThanAgainstALink() throws {
        var p = plan([task(1, 5), task(2, 2) { $0.constraint = "SNLT"; $0.constraintDate = self.d(1, 6, 8) }],
                     [Relation(predUID: 1, succUID: 2)])
        try Scheduler.schedule(&p)
        XCTAssertEqual(p.task(uid: 1)?.start, d(1, 4, 8))
        XCTAssertEqual(p.task(uid: 1)?.finish, d(1, 8, 17))
        XCTAssertEqual(p.task(uid: 2)?.start, d(1, 6, 8))
        XCTAssertEqual(p.task(uid: 2)?.finish, d(1, 7, 17))
        XCTAssertEqual(p.totalFloatMinutes(uid: 1), -3 * 480)
        XCTAssertEqual(p.totalFloatMinutes(uid: 2), -3 * 480)

        // A Finish No Later Than at the same instant gives the same dates and
        // the same slack.
        var q = plan([task(1, 5), task(2, 2) { $0.constraint = "FNLT"; $0.constraintDate = self.d(1, 7, 17) }],
                     [Relation(predUID: 1, succUID: 2)])
        try Scheduler.schedule(&q)
        XCTAssertEqual(q.task(uid: 2)?.start, d(1, 6, 8))
        XCTAssertEqual(q.task(uid: 2)?.finish, d(1, 7, 17))
        XCTAssertEqual(q.totalFloatMinutes(uid: 1), -3 * 480)
        XCTAssertEqual(q.totalFloatMinutes(uid: 2), -3 * 480)
    }

    /// With honour constraints off, the link wins.
    func testStartNoLaterThanHonourOffLinkWins() throws {
        var p = plan([task(1, 5), task(2, 2) { $0.constraint = "SNLT"; $0.constraintDate = self.d(1, 6, 8) }],
                     [Relation(predUID: 1, succUID: 2)])
        p.honorsConstraintDates = false
        try Scheduler.schedule(&p)
        XCTAssertEqual(p.task(uid: 2)?.start, d(1, 11, 8))
        XCTAssertEqual(p.task(uid: 2)?.finish, d(1, 12, 17))
    }

    /// The early dates a "no later than" constraint holds a task back from are
    /// written and read back, so the negative slack survives a save.
    func testEarlyDatesRoundTripThroughTheWriter() throws {
        var p = plan([task(1, 5), task(2, 2) { $0.constraint = "SNLT"; $0.constraintDate = self.d(1, 6, 8) }],
                     [Relation(predUID: 1, succUID: 2)])
        try Scheduler.schedule(&p)
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Samples/Blank-Template.mpp")
        let template = try MPP14Template.neutralized([UInt8](Data(contentsOf: url)))
        let back = try MPP14File(bytes: try MPP14Writer(template: template).build(p)).readProject()
        XCTAssertEqual(back.task(uid: 2)?.start, d(1, 6, 8))
        XCTAssertEqual(back.task(uid: 2)?.earlyStart, d(1, 11, 8))
        XCTAssertEqual(back.totalFloatMinutes(uid: 2), -3 * 480)
    }

    // MARK: 3. Start No Earlier Than on a summary

    /// A summary's Start No Earlier Than moves its children, and the summary
    /// spans them.
    func testSummaryStartNoEarlierThanMovesChildren() throws {
        var p = plan([task(1, 0) { $0.constraint = "SNET"; $0.constraintDate = self.d(1, 11, 8) },
                      task(2, 2) { $0.parentUID = 1; $0.outlineLevel = 2 },
                      task(3, 3) { $0.parentUID = 1; $0.outlineLevel = 2 }],
                     [Relation(predUID: 2, succUID: 3)])
        try Scheduler.schedule(&p)
        XCTAssertEqual(p.task(uid: 2)?.start, d(1, 11, 8))
        XCTAssertEqual(p.task(uid: 2)?.finish, d(1, 12, 17))
        XCTAssertEqual(p.task(uid: 3)?.start, d(1, 13, 8))
        XCTAssertEqual(p.task(uid: 3)?.finish, d(1, 15, 17))
        XCTAssertEqual(p.task(uid: 1)?.start, d(1, 11, 8))
        XCTAssertEqual(p.task(uid: 1)?.finish, d(1, 15, 17))
    }

    // MARK: 4. Manually scheduled summary

    /// A manually scheduled summary keeps its own dates over its automatic
    /// child, which then has float up to the summary's finish.
    func testManualSummaryKeepsItsDates() throws {
        var p = plan([task(1, 10) { $0.manual = true; $0.start = self.d(1, 4, 8); $0.finish = self.d(1, 15, 17) },
                      task(2, 5) { $0.parentUID = 1; $0.outlineLevel = 2 }])
        try Scheduler.schedule(&p)
        XCTAssertEqual(p.task(uid: 1)?.start, d(1, 4, 8))
        XCTAssertEqual(p.task(uid: 1)?.finish, d(1, 15, 17))
        XCTAssertEqual(p.task(uid: 2)?.start, d(1, 4, 8))
        XCTAssertEqual(p.task(uid: 2)?.finish, d(1, 8, 17))
        XCTAssertEqual(p.totalFloatMinutes(uid: 2), 5 * 480)
        XCTAssertEqual(p.freeFloatMinutes(uid: 2), 5 * 480)
    }

    /// A link to a task that isn't in the plan is skipped when free float is
    /// worked out, instead of stopping the program.
    func testFreeFloatSkipsALinkToAMissingTask() throws {
        var p = plan([task(1, 2), task(2, 3)], [Relation(predUID: 1, succUID: 2)])
        try Scheduler.schedule(&p)
        p.relations.append(Relation(predUID: 2, succUID: 99))
        var percent = Relation(predUID: 98, succUID: 1)
        percent.lagUnits = "%"
        percent.lagDays = 0.5
        p.relations.append(percent)
        let floats = p.freeFloats()
        XCTAssertEqual(floats[1], 0)
        XCTAssertNotNil(floats[2])
    }

    // MARK: 5. Changing units on a fixed-units task

    /// A fixed-units task keeps its work when its units change, and its
    /// duration follows.
    func testFixedUnitsChangingUnitsKeepsWork() throws {
        var p = plan([task(1, 4) { $0.taskType = TaskType.fixedUnits.rawValue; $0.workHours = 32 }])
        p.resources = [Resource(uid: 1, name: "Ana")]
        p.assignments = [Assignment(taskUID: 1, resourceUID: 1, units: 1)]
        p.setUnits(0.5, taskUID: 1, resourceUID: 1)
        XCTAssertEqual(p.task(uid: 1)?.durationDays ?? 0, 8, accuracy: 1e-9)
        XCTAssertEqual(p.task(uid: 1)?.workHours ?? 0, 32, accuracy: 1e-9)
        try Scheduler.schedule(&p)
        XCTAssertEqual(p.task(uid: 1)?.start, d(1, 4, 8))
        XCTAssertEqual(p.task(uid: 1)?.finish, d(1, 13, 17))
    }

    // MARK: 6. Effort-driven when a resource is added

    /// Adding a resource to an effort-driven task keeps the work and shortens
    /// the duration; without effort driven the duration stays and the work
    /// grows.
    func testEffortDrivenWhenAResourceIsAdded() throws {
        var driven = plan([task(1, 4) {
            $0.taskType = TaskType.fixedUnits.rawValue; $0.effortDriven = true; $0.workHours = 32
        }])
        driven.resources = [Resource(uid: 1, name: "Ana")]
        driven.assignments = [Assignment(taskUID: 1, resourceUID: 1, units: 1)]
        driven.setResources([("Ana", 1), ("Ben", 1)], of: 1)
        XCTAssertEqual(driven.task(uid: 1)?.durationDays ?? 0, 2, accuracy: 1e-9)
        XCTAssertEqual(driven.task(uid: 1)?.workHours ?? 0, 32, accuracy: 1e-9)
        try Scheduler.schedule(&driven)
        XCTAssertEqual(driven.task(uid: 1)?.start, d(1, 4, 8))
        XCTAssertEqual(driven.task(uid: 1)?.finish, d(1, 5, 17))

        var fixed = plan([task(1, 4) { $0.taskType = TaskType.fixedUnits.rawValue; $0.workHours = 32 }])
        fixed.resources = [Resource(uid: 1, name: "Ana")]
        fixed.assignments = [Assignment(taskUID: 1, resourceUID: 1, units: 1)]
        fixed.setResources([("Ana", 1), ("Ben", 1)], of: 1)
        XCTAssertEqual(fixed.task(uid: 1)?.durationDays ?? 0, 4, accuracy: 1e-9)
        XCTAssertEqual(fixed.task(uid: 1)?.workHours ?? 0, 64, accuracy: 1e-9)
    }

    // MARK: 7. Free slack

    /// Free slack as Project computes it: how far a task can slip before a
    /// successor's early start, or — with no successor — the project finish.
    func testFreeSlack() throws {
        var p = plan([task(1, 3), task(2, 1), task(3, 2), task(4, 4), task(5, 2)],
                     [Relation(predUID: 1, succUID: 3),
                      Relation(predUID: 2, succUID: 3),
                      Relation(predUID: 1, succUID: 5, lagDays: 1)])
        try Scheduler.schedule(&p)
        // A 4-6 Jan, B 4 Jan, C 7-8 Jan, D 4-7 Jan, E 8-11 Jan.
        XCTAssertEqual(p.task(uid: 1)?.start, d(1, 4, 8))
        XCTAssertEqual(p.task(uid: 1)?.finish, d(1, 6, 17))
        XCTAssertEqual(p.task(uid: 2)?.start, d(1, 4, 8))
        XCTAssertEqual(p.task(uid: 2)?.finish, d(1, 4, 17))
        XCTAssertEqual(p.task(uid: 3)?.start, d(1, 7, 8))
        XCTAssertEqual(p.task(uid: 3)?.finish, d(1, 8, 17))
        XCTAssertEqual(p.task(uid: 4)?.start, d(1, 4, 8))
        XCTAssertEqual(p.task(uid: 4)?.finish, d(1, 7, 17))
        XCTAssertEqual(p.task(uid: 5)?.start, d(1, 8, 8))
        XCTAssertEqual(p.task(uid: 5)?.finish, d(1, 11, 17))
        // Total and free slack, exactly as Project shows them.
        XCTAssertEqual(p.totalFloatMinutes(uid: 1), 0)
        XCTAssertEqual(p.freeFloatMinutes(uid: 1), 0)
        XCTAssertEqual(p.totalFloatMinutes(uid: 2), 3 * 480)
        XCTAssertEqual(p.freeFloatMinutes(uid: 2), 2 * 480)
        XCTAssertEqual(p.totalFloatMinutes(uid: 3), 480)
        XCTAssertEqual(p.freeFloatMinutes(uid: 3), 480)
        XCTAssertEqual(p.totalFloatMinutes(uid: 4), 2 * 480)
        XCTAssertEqual(p.freeFloatMinutes(uid: 4), 2 * 480)
        XCTAssertEqual(p.totalFloatMinutes(uid: 5), 0)
        XCTAssertEqual(p.freeFloatMinutes(uid: 5), 0)
    }

    // MARK: 8. Actual finish on an elapsed duration

    /// An elapsed duration counts round the clock: setting an actual finish
    /// three calendar days later keeps the 4320-minute duration, not working
    /// time on the project calendar.
    func testActualFinishOnAnElapsedDuration() throws {
        var p = plan([task(1, 9) { $0.durationUnits = "ed"; $0.constraint = "SNET"; $0.constraintDate = self.d(1, 8, 8) }])
        try Scheduler.schedule(&p)
        XCTAssertEqual(p.task(uid: 1)?.finish, d(1, 11, 8))
        p.setActualStart(uid: 1, d(1, 8, 8))
        p.setActualFinish(uid: 1, d(1, 11, 8))
        XCTAssertEqual(p.task(uid: 1)?.durationDays ?? 0, 9, accuracy: 1e-9)
        try Scheduler.schedule(&p)
        XCTAssertEqual(p.task(uid: 1)?.finish, d(1, 11, 8))
    }

    // MARK: 2. Inactive tasks

    /// An inactive task keeps its dates but passes its links on as if it took
    /// no time: A (2 days) -> B (3 days, inactive) -> C (2 days). C starts when
    /// B would; the project finishes with C; B's own late dates come from its
    /// link to C, so it shows -1440 minutes (three days) of slack, and A none.
    func testInactiveTaskPassesItsLinksOn() throws {
        var p = plan([task(1, 2), task(2, 3) { $0.active = false }, task(3, 2)],
                     [Relation(predUID: 1, succUID: 2), Relation(predUID: 2, succUID: 3)])
        try Scheduler.schedule(&p)
        XCTAssertEqual(p.task(uid: 2)?.start, d(1, 6, 8))
        XCTAssertEqual(p.task(uid: 2)?.finish, d(1, 8, 17))
        XCTAssertEqual(p.task(uid: 3)?.start, d(1, 6, 8))
        XCTAssertEqual(p.task(uid: 3)?.finish, d(1, 7, 17))
        XCTAssertEqual(p.task(uid: 2)?.lateStart, d(1, 1, 8))
        XCTAssertEqual(p.task(uid: 2)?.lateFinish, d(1, 5, 17))
        XCTAssertEqual(p.totalFloatMinutes(uid: 1), 0)
        XCTAssertEqual(p.totalFloatMinutes(uid: 2), -3 * 480)
        XCTAssertEqual(p.totalFloatMinutes(uid: 3), 0)
    }

    /// An inactive child doesn't widen its summary: Design over Build (5 days,
    /// inactive) -> Test (2 days), then Deploy (1 day). Design spans Test
    /// alone, and the project ends with it.
    func testInactiveChildLeavesItsSummary() throws {
        var p = plan([task(1, 0), task(2, 5) { $0.active = false; $0.outlineLevel = 2; $0.parentUID = 1 },
                      task(3, 2) { $0.outlineLevel = 2; $0.parentUID = 1 }, task(4, 1)],
                     [Relation(predUID: 2, succUID: 3)])
        try Scheduler.schedule(&p)
        XCTAssertEqual(p.task(uid: 3)?.start, d(1, 4, 8))
        XCTAssertEqual(p.task(uid: 1)?.finish, d(1, 5, 17))
        XCTAssertEqual(p.task(uid: 4)?.lateFinish, d(1, 5, 17))
        XCTAssertEqual(p.task(uid: 2)?.lateFinish, d(1, 1, 17))
    }

    /// Active is written and read back: the bit Project reads, and its copy.
    func testActiveRoundTripsThroughTheWriter() throws {
        var p = plan([task(1, 2), task(2, 3) { $0.active = false }, task(3, 2)],
                     [Relation(predUID: 1, succUID: 2), Relation(predUID: 2, succUID: 3)])
        try Scheduler.schedule(&p)
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Samples/Blank-Template.mpp")
        let template = try MPP14Template.neutralized([UInt8](Data(contentsOf: url)))
        let back = try MPP14File(bytes: try MPP14Writer(template: template).build(p)).readProject()
        XCTAssertEqual(back.tasks.map(\.active), [true, false, true])
        XCTAssertEqual(back.task(uid: 3)?.start, d(1, 6, 8))
    }
}
