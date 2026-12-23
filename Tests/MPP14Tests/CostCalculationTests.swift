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

/// Costs as Microsoft Project calculates them for work, material and cost
/// resources, and the setters an app changes them through. The plans under
/// `Tests/Files/Costs` are the ones Project saved for the lab; each test reads
/// one, works its costs out again, and checks them against what Project wrote
/// in the file and printed in the lab's transcript.
final class CostCalculationTests: XCTestCase {
    private static let plans = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Tests/Files/Costs")

    private func project(_ scenario: String) throws -> Project {
        try MPP14File(path: Self.plans.appendingPathComponent("\(scenario).mpp").path).readProject()
    }

    /// The plan written over the scenario's file (over the blank template without one) and read again.
    private func reread(_ p: Project, from scenario: String?) throws -> Project {
        let template = scenario.map { Self.plans.appendingPathComponent("\($0).mpp") }
            ?? Self.root.appendingPathComponent("Samples/Blank-Template.mpp")
        return try MPP14File(bytes: MPP14Writer(template: [UInt8](try Data(contentsOf: template))).build(p)).readProject()
    }

    private func d(_ y: Int, _ m: Int, _ day: Int, _ h: Int = 0) -> Date { MPPTime.date(y, m, day, h, 0) }

    private func task(_ uid: Int, _ name: String, _ days: Double,
                      _ configure: (inout ProjectTask) -> Void = { _ in }) -> ProjectTask {
        var t = ProjectTask(uid: uid, name: name)
        t.durationDays = days
        configure(&t)
        return t
    }

    private func plan(_ resources: [Resource], _ tasks: [ProjectTask],
                      _ assignments: [Assignment]) -> Project {
        var p = Project(title: "Costs", start: d(2027, 1, 4, 8))
        p.calendar = ProjectCalendar(name: "Standard")
        p.resources = resources
        p.tasks = tasks
        p.assignments = assignments
        p.normalizeOutline()
        return p
    }

    private func resource(uid: Int = 1, name: String = "Crew", type: String = "work",
                          rates: [PayRate], accrual: String = "prorated") -> Resource {
        var r = Resource(uid: uid, name: name)
        r.type = type
        r.costRateTables = [rates, [], [], [], []]
        r.accrueAt = accrual
        return r
    }

    // MARK: - The lab's plans

    /// `standard-overtime`: overtime belongs to the assignment's work and costs
    /// the overtime rate; adding 8 h to a 4 d task shortened it to 3 d. At 50%
    /// half the overtime is done, so the actual cost is half the total.
    func testStandardOvertimePlanMatchesProject() throws {
        var p = try project("standard-overtime")
        let saved = p
        p.recalculateCosts()

        XCTAssertEqual(p.tasks.map(\.durationDays), [3, 3])
        XCTAssertEqual(p.assignments.compactMap(\.overtimeWork), [8, 8])
        XCTAssertEqual(p.tasks.map(\.cost), [2880, 2880])
        XCTAssertEqual(p.tasks.map(\.actualCost), [0, 1440])
        XCTAssertEqual(p.tasks.map(\.remainingCost), [2880, 1440])
        XCTAssertEqual(p.assignments.map(\.cost), [2880, 2880])
        XCTAssertEqual(p.assignments.map(\.actualCost), [0, 1440])
        XCTAssertEqual(p.resources[0].cost, 5760)
        XCTAssertEqual(p.resources[0].actualCost, 1440)
        XCTAssertEqual(p.resources[0].remainingCost, 4320)
        // The amounts Project wrote in the file agree with the recalculation.
        XCTAssertEqual(saved.tasks.map(\.cost), [2880, 2880])
        XCTAssertEqual(saved.assignments.map(\.actualCost), [0, 1440])
    }

    /// `rate-change`: this lab run could not add the dated rate, so the saved
    /// plan carries one rate of 100 from 1984; Project still cost the 4 d task
    /// at 32 h × 100. `CostTests` covers the date boundary with two rates.
    func testRateChangePlanMatchesProject() throws {
        var p = try project("rate-change")
        let saved = p
        p.recalculateCosts()

        XCTAssertEqual(p.resources[0].costRateTables[0].last?.standardPerHour, 100)
        XCTAssertEqual(p.tasks[0].cost, 3200)
        XCTAssertEqual(p.assignments[0].cost, 3200)
        XCTAssertEqual(p.resources[0].cost, 3200)
        XCTAssertEqual(saved.tasks[0].cost, 3200)
    }

    /// `table-b`: the assignment names table B (1), so its 2 d cost 150 an hour,
    /// not table A's 80.
    func testTableBPlanMatchesProject() throws {
        var p = try project("table-b")
        let saved = p
        p.recalculateCosts()

        XCTAssertEqual(p.resources[0].costRateTables[0].last?.standardPerHour, 80)
        XCTAssertEqual(p.resources[0].costRateTables[1].last?.standardPerHour, 150)
        XCTAssertEqual(p.assignments[0].costRateTable, 1)
        XCTAssertEqual(p.tasks[0].cost, 2400)
        XCTAssertEqual(p.assignments[0].cost, 2400)
        XCTAssertEqual(p.resources[0].cost, 2400)
        XCTAssertEqual(saved.assignments[0].cost, 2400, accuracy: 0.01)
    }

    /// `cost-per-use`: 125 an hour and 50 a use on a 3 d task at 50%; the use
    /// is due once the work has started.
    func testCostPerUsePlanMatchesProject() throws {
        var p = try project("cost-per-use")
        let saved = p
        p.recalculateCosts()

        XCTAssertEqual(p.tasks[0].cost, 3050)
        XCTAssertEqual(p.tasks[0].actualCost, 1550)
        XCTAssertEqual(p.tasks[0].remainingCost, 1500)
        XCTAssertEqual(p.assignments[0].cost, 3050)
        XCTAssertEqual(p.assignments[0].actualCost, 1550)
        XCTAssertEqual(p.resources[0].cost, 3050)
        XCTAssertEqual(p.resources[0].actualCost, 1550)
        XCTAssertEqual(p.resources[0].remainingCost, 1500)
        XCTAssertEqual(saved.tasks[0].actualCost, 1550)
    }

    /// `work-accrual`: 2 d at 100 an hour, accrued at the start, the end or
    /// prorated, on tasks 0, 50 and 100% complete.
    func testWorkAccrualPlanMatchesProject() throws {
        var p = try project("work-accrual")
        let saved = p
        p.recalculateCosts()

        XCTAssertEqual(p.tasks.map(\.cost), Array(repeating: 1600, count: 9))
        XCTAssertEqual(p.tasks.map(\.actualCost), [0, 1600, 1600, 0, 0, 1600, 0, 800, 1600])
        XCTAssertEqual(p.tasks.map(\.remainingCost), [1600, 0, 0, 1600, 1600, 0, 1600, 800, 0])
        XCTAssertEqual(p.resources.map(\.cost), [4800, 4800, 4800])
        XCTAssertEqual(p.resources.map(\.actualCost), [3200, 1600, 2400])
        XCTAssertEqual(p.resources.map(\.remainingCost), [1600, 3200, 2400])
        XCTAssertEqual(saved.tasks.map(\.actualCost), [0, 1600, 1600, 0, 0, 1600, 0, 800, 1600])
    }

    /// `fixed-cost-accrual`: a 400 fixed cost accrued at the start, the end or
    /// prorated, on tasks 0, 50 and 100% complete.
    func testFixedCostAccrualPlanMatchesProject() throws {
        var p = try project("fixed-cost-accrual")
        let saved = p
        p.recalculateCosts()

        XCTAssertEqual(p.tasks.map(\.fixedCost), Array(repeating: 400, count: 9))
        XCTAssertEqual(p.tasks.map(\.fixedCostAccrual),
                       ["start", "start", "start", "end", "end", "end",
                        "prorated", "prorated", "prorated"])
        XCTAssertEqual(p.tasks.map(\.cost), Array(repeating: 400, count: 9))
        XCTAssertEqual(p.tasks.map(\.actualCost), [0, 400, 400, 0, 0, 400, 0, 200, 400])
        XCTAssertEqual(p.tasks.map(\.remainingCost), [400, 0, 0, 400, 400, 0, 400, 200, 0])
        XCTAssertEqual(saved.tasks.map(\.actualCost), [0, 400, 400, 0, 0, 400, 0, 200, 400])
    }

    /// `material-fixed`: 4 tons at 25 plus 10 a use; a fixed amount is bought
    /// once, not each day.
    func testMaterialFixedPlanMatchesProject() throws {
        var p = try project("material-fixed")
        let saved = p
        p.recalculateCosts()

        XCTAssertEqual(p.resources[0].type, "material")
        XCTAssertEqual(p.resources[0].costRateTables[0].first?.standardPerHour, 25)
        XCTAssertEqual(p.resources[0].costRateTables[0].first?.costPerUse, 10)
        XCTAssertEqual(p.assignments[0].units, 4)
        XCTAssertEqual(p.assignments[0].workHours, 4)
        XCTAssertEqual(p.tasks[0].cost, 110)
        XCTAssertEqual(p.assignments[0].cost, 110)
        XCTAssertEqual(p.resources[0].cost, 110)
        XCTAssertEqual(p.resources[0].remainingCost, 110)
        XCTAssertEqual(saved.tasks[0].cost, 110)
    }

    /// `material-variable`: Project keeps the `/d` in the assignment's units,
    /// so 2 a day over 3 d is 0.25 an hour and 6 tons of work. The cost is the
    /// 6 tons at 10 plus 5 a use; the other resource has only the 5 a use.
    func testMaterialVariablePlanMatchesProject() throws {
        var p = try project("material-variable")
        let saved = p
        p.recalculateCosts()

        let variable = try XCTUnwrap(p.assignments.first { $0.taskUID == 2 })
        XCTAssertEqual(variable.units, 0.25)
        XCTAssertEqual(variable.workHours, 6)
        XCTAssertEqual(p.task(uid: 2)?.cost, 65)
        XCTAssertEqual(variable.cost, 65)
        XCTAssertEqual(p.resources.first { $0.name == "Sand" }?.cost, 65)
        XCTAssertEqual(p.task(uid: 1)?.cost, 5)
        XCTAssertEqual(p.resources.first { $0.name == "Steel" }?.cost, 5)
        XCTAssertEqual(saved.tasks.map(\.cost), [5, 65])
    }

    /// Progress on a task, or a longer one, buys no more of a fixed amount: the
    /// saved file still says 4 tons, on the assignment and in its cost.
    func testAFixedMaterialKeepsItsQuantityWhenItsTaskChanges() throws {
        let edits: [(inout Project) -> Void] = [
            { $0.tasks[0].percentComplete = 50 },
            { $0.tasks[0].durationDays = 5 },
        ]
        for edit in edits {
            var p = try project("material-fixed")
            let was = p
            edit(&p)
            try Scheduler.schedule(&p)
            p.recalculateCosts(keepingFrom: was)
            XCTAssertEqual(p.assignmentWorkHours(keepingFrom: was), [4])
            var back = try reread(p, from: "material-fixed")
            XCTAssertEqual(back.assignments[0].units, 4)
            XCTAssertEqual(back.assignments[0].workHours, 4)
            XCTAssertEqual(back.tasks[0].cost, 110)
            back.recalculateCosts()
            XCTAssertEqual(back.tasks[0].cost, 110)
        }
    }

    /// Two units a day do follow the days: 5 days use 10, at 10 each plus 5 a use.
    func testAVariableMaterialFollowsItsTasksLength() throws {
        var p = try project("material-variable")
        let was = p
        let i = try XCTUnwrap(p.tasks.firstIndex { $0.uid == 2 })
        p.tasks[i].durationDays = 5
        try Scheduler.schedule(&p)
        p.recalculateCosts(keepingFrom: was)
        XCTAssertEqual(p.task(uid: 2)?.cost, 105)
        let back = try reread(p, from: "material-variable")
        XCTAssertEqual(back.assignments.first { $0.taskUID == 2 }?.workHours, 10)
        XCTAssertEqual(back.task(uid: 2)?.cost, 105)
    }

    /// A plan built in code: 8 m³ are 8 in the file and in a baseline, and the
    /// task and its resources have no hours of work from them.
    func testAMaterialInANewPlanIsSavedAsItsQuantity() throws {
        let r = resource(name: "Concrete", type: "material", rates: [PayRate(standardPerHour: 128)])
        var p = plan([r], [task(1, "slab", 3)], [Assignment(taskUID: 1, resourceUID: 1, units: 8)])
        try Scheduler.schedule(&p)
        p.recalculateCosts()
        p.setBaseline()
        XCTAssertEqual(p.assignments[0].baselines[0]?.workHours, 8)
        XCTAssertEqual(p.tasks[0].baselines[0]?.workHours, 0)
        var back = try reread(p, from: nil)
        XCTAssertEqual(back.assignments[0].workHours, 8)
        XCTAssertEqual(back.tasks[0].workHours, 0)
        back.recalculateCosts()
        XCTAssertEqual(back.tasks[0].cost, 1024)
    }

    /// `cost-resource`: the assignment's own 500 is the cost and 200 is actual;
    /// it rolls up into the task and the resource without a rate to work from.
    func testCostResourcePlanMatchesProject() throws {
        var p = try project("cost-resource")
        let saved = p
        p.recalculateCosts()

        XCTAssertEqual(p.resources[0].costRateTables, [])
        XCTAssertEqual(p.assignments[0].cost, 500)
        XCTAssertEqual(p.assignments[0].actualCost, 200)
        XCTAssertEqual(p.assignments[0].remainingCost, 300)
        XCTAssertEqual(p.tasks[0].cost, 500)
        XCTAssertEqual(p.tasks[0].actualCost, 200)
        XCTAssertEqual(p.tasks[0].remainingCost, 300)
        XCTAssertEqual(p.resources[0].cost, 500)
        XCTAssertEqual(p.resources[0].actualCost, 200)
        XCTAssertEqual(p.resources[0].remainingCost, 300)
        XCTAssertEqual(saved.tasks[0].cost, 500)
    }

    // MARK: - Plans built in code

    /// A material resource in a plan built in code has no work to read, so a
    /// variable rate consumes its units each day, at the rate in force.
    func testMaterialVariableRateConsumesUnitsEachDay() throws {
        var r = resource(name: "Steel", type: "material",
                         rates: [PayRate(standardPerHour: 10, costPerUse: 5)])
        r.materialRatePerDay = true
        var p = plan([r], [task(1, "work", 3)],
                     [Assignment(taskUID: 1, resourceUID: 1, units: 2)])
        try Scheduler.schedule(&p)
        p.recalculateCosts()
        // 3 days × 2 units a day at 10, plus one cost per use.
        XCTAssertEqual(p.assignments[0].cost, 65)

        p.tasks[0].percentComplete = 50
        p.recalculateCosts()
        XCTAssertEqual(p.assignments[0].actualCost, 35)
        XCTAssertEqual(p.resources[0].actualCost, 35)
    }

    /// Remaining cost and a resource's total follow the assignment's cost.
    func testRemainingCostAndResourceTotal() throws {
        var p = plan([resource(rates: [PayRate(standardPerHour: 80)])],
                     [task(1, "one", 1) { $0.percentComplete = 50 }, task(2, "two", 2)],
                     [Assignment(taskUID: 1, resourceUID: 1), Assignment(taskUID: 2, resourceUID: 1)])
        try Scheduler.schedule(&p)
        p.recalculateCosts()
        XCTAssertEqual(p.assignments.map(\.cost), [640, 1280])
        XCTAssertEqual(p.assignments.map(\.actualCost), [320, 0])
        XCTAssertEqual(p.assignments.map(\.remainingCost), [320, 1280])
        XCTAssertEqual(p.resources[0].cost, 1920)
        XCTAssertEqual(p.resources[0].actualCost, 320)
        XCTAssertEqual(p.resources[0].remainingCost, 1600)
    }

    // MARK: - Editing

    /// Each setter recalculates the costs it touches.
    func testSettersRecalculateCosts() throws {
        var p = plan([resource(rates: [PayRate(standardPerHour: 80)])],
                     [task(1, "work", 2)],
                     [Assignment(taskUID: 1, resourceUID: 1)])
        try Scheduler.schedule(&p)
        p.recalculateCosts()
        XCTAssertEqual(p.tasks[0].cost, 1280)

        p.setStandardRate(90, resourceUID: 1)
        XCTAssertEqual(p.assignments[0].cost, 1440)
        p.setCostPerUse(10, resourceUID: 1)
        XCTAssertEqual(p.assignments[0].cost, 1450)
        p.setOvertimeRate(120, resourceUID: 1)
        p.setMaxUnits(0.5, resourceUID: 1)
        XCTAssertEqual(p.assignments[0].cost, 1450)
        p.setFixedCost(50, taskUID: 1)
        XCTAssertEqual(p.tasks[0].cost, 1500)

        p.tasks[0].percentComplete = 50
        p.setAccrueAt("end", resourceUID: 1)
        XCTAssertEqual(p.assignments[0].actualCost, 0)
        p.setAccrueAt("start", resourceUID: 1)
        XCTAssertEqual(p.assignments[0].actualCost, 1450)
        p.setFixedCostAccrual("prorated", taskUID: 1)
        XCTAssertEqual(p.tasks[0].actualCost, 1450 + 25)
    }

    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    /// Every setter's value comes back through a file.
    func testSettersRoundTripThroughTheWriter() throws {
        let template = [UInt8](try Data(contentsOf: Self.root.appendingPathComponent("Samples/Blank-Template.mpp")))
        var p = plan([resource(rates: [PayRate(standardPerHour: 80)])],
                     [task(1, "work", 2)],
                     [Assignment(taskUID: 1, resourceUID: 1)])
        try Scheduler.schedule(&p)
        p.setResourceType("material", resourceUID: 1)
        p.setMaxUnits(2.5, resourceUID: 1)
        p.setStandardRate(85, resourceUID: 1)
        p.setOvertimeRate(110, resourceUID: 1)
        p.setCostPerUse(12, resourceUID: 1)
        p.setAccrueAt("start", resourceUID: 1)
        p.setFixedCost(50, taskUID: 1)
        p.setFixedCostAccrual("end", taskUID: 1)
        // One material unit at 85 plus 12 a use, and the fixed cost.
        XCTAssertEqual(p.assignments[0].cost, 97)
        XCTAssertEqual(p.tasks[0].cost, 147)

        let bytes = try MPP14Writer(template: template).build(p)
        let back = try MPP14File(bytes: bytes).readProject()
        XCTAssertEqual(back.resources.first?.type, "material")
        XCTAssertEqual(back.resources.first?.maxUnits, 2.5)
        XCTAssertEqual(back.resources.first?.costRateTables.first?.first,
                       PayRate(standardPerHour: 85, overtimePerHour: 110, costPerUse: 12))
        XCTAssertEqual(back.resources.first?.accrueAt, "start")
        XCTAssertEqual(back.resources.first?.cost, 97)
        XCTAssertEqual(back.tasks.first?.fixedCost, 50)
        XCTAssertEqual(back.tasks.first?.fixedCostAccrual, "end")
        XCTAssertEqual(back.assignments.first?.cost, 97)
        XCTAssertEqual(back.assignments.first?.remainingCost, 97)
    }
}
