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

/// Project's options for a plan, against `Project-Options.mpp`: a plan Microsoft
/// Project for Microsoft 365 saved with every option below changed from its
/// default (#1140).
final class ProjectOptionsTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private func file(_ path: String) throws -> [UInt8] {
        [UInt8](try Data(contentsOf: Self.root.appendingPathComponent(path)))
    }

    /// Every option the item list knows, in the project and view Props.
    private static let projectItems: [UInt32] = [
        0x0240_0004, 0x0240_0011, 0x0240_0012, 0x0240_0014, 0x0240_0015, 0x0240_0016, 0x0240_0018,
        0x0240_001A, 0x0240_001B, 0x0240_0025, 0x0240_002C, 0x0240_0031, 0x0240_0032, 0x0240_0039,
        0x0240_003A, 0x0240_0041, 0x0240_0042, 0x0240_0044, 0x0240_138A, 0x0240_13A9, 0x0240_13AE,
        0x0240_13C8,
    ]

    private func items(_ bytes: [UInt8]) throws -> (project: MPP.PropsStream, view: MPP.PropsStream) {
        let root = try CFBFile(bytes: bytes).root
        return (MPP.parseProps(try root.stream(path: "   114/Props")), MPP.parseProps(try root.stream(path: "   214/Props")))
    }

    private func projectsChoices(_ p: inout Project) {
        p.honorsConstraintDates = false
        p.splitsInProgressTasks = false
        p.multipleCriticalPaths = true
        p.criticalSlackDays = 3
        var o = ProjectOptions()
        o.schedulesFromStart = true
        o.firstWeekday = 1
        o.fiscalYearStartMonth = 4
        o.fiscalYearNamedByStart = true
        o.currencyPosition = .after
        o.currencyDigits = 0
        o.defaultTaskType = .fixedDuration
        o.newTasksEffortDriven = true
        o.newTasksEstimated = false
        o.newTasksManual = false
        o.durationUnit = .weeks
        o.workUnit = .minutes
        o.autolinksTasks = true
        o.earnedValueMethod = .physicalPercentComplete
        o.earnedValueBaseline = 2
        o.calculatesActualCosts = false
        o.spreadsActualCostToStatusDate = true
        o.showsProjectSummaryTask = true
        p.options = o
    }

    func testReadsProjectsOptions() throws {
        let p = try MPP14File(bytes: try file("Tests/Files/Project-Options.mpp")).readProject()
        var expected = p
        projectsChoices(&expected)
        XCTAssertEqual(p.options, expected.options)
        XCTAssertFalse(p.honorsConstraintDates)
        XCTAssertFalse(p.splitsInProgressTasks)
        XCTAssertTrue(p.multipleCriticalPaths)
        XCTAssertEqual(p.criticalSlackDays, 3)
        XCTAssertEqual(p.currencySymbol, "EUR ")
        XCTAssertEqual(p.statusDate, MPPTime.date(2027, 1, 8))
    }

    /// A plan's defaults read as Project's defaults.
    func testReadsTheDefaults() throws {
        let p = try MPP14File(bytes: try file("Samples/Blank-Template.mpp")).readProject()
        XCTAssertTrue(p.honorsConstraintDates)
        XCTAssertFalse(p.multipleCriticalPaths)
        XCTAssertEqual(p.criticalSlackDays, 0)
        XCTAssertEqual(p.options.schedulesFromStart, true)
        XCTAssertEqual(p.options.defaultTaskType, TaskType.fixedUnits)
        XCTAssertEqual(p.options.earnedValueBaseline, 0)
        XCTAssertEqual(p.options.calculatesActualCosts, true)
        // MPPKit's template shows the project summary task.
        XCTAssertEqual(p.options.showsProjectSummaryTask, true)
    }

    /// Set on a new plan, the options are written as the very bytes Project
    /// wrote for them.
    func testWritesTheBytesProjectWrites() throws {
        let blank = try file("Samples/Blank-Template.mpp")
        var p = try MPP14File(bytes: blank).readProject()
        projectsChoices(&p)
        let ours = try items(try MPP14Writer(template: blank).build(p))
        let projects = try items(try file("Tests/Files/Project-Options.mpp"))
        for key in Self.projectItems {
            XCTAssertNotNil(ours.project[key], String(format: "%08x", key))
            // Project wrote "effort driven" on as 0xFF in this file, and as 1
            // in another that it read back alike; MPPKit writes 1.
            if key == 0x0240_0032 { XCTAssertEqual(ours.project[key], [1, 0]); continue }
            XCTAssertEqual(ours.project[key], projects.project[key], String(format: "%08x", key))
        }
        XCTAssertEqual(ours.view[0x0340_0009], projects.view[0x0340_0009])
        let back = try MPP14File(bytes: try MPP14Writer(template: blank).build(p)).readProject()
        XCTAssertEqual(back.options, p.options)
        XCTAssertTrue(back.multipleCriticalPaths)
        XCTAssertFalse(back.honorsConstraintDates)
    }

    /// Saved again unchanged, Project's file keeps every option as it was.
    func testKeepsTheOptionsOfAFile() throws {
        let bytes = try file("Tests/Files/Project-Options.mpp")
        let p = try MPP14File(bytes: bytes).readProject()
        let ours = try items(try MPP14Writer(template: bytes).build(p))
        let projects = try items(bytes)
        for key in Self.projectItems { XCTAssertEqual(ours.project[key], projects.project[key], String(format: "%08x", key)) }
        XCTAssertEqual(ours.view[0x0340_0009], projects.view[0x0340_0009])
    }

    /// An option left nil keeps the file's value.
    func testNilKeepsTheFilesValue() throws {
        let bytes = try file("Tests/Files/Project-Options.mpp")
        var p = try MPP14File(bytes: bytes).readProject()
        p.options = ProjectOptions()
        let back = try MPP14File(bytes: try MPP14Writer(template: bytes).build(p)).readProject()
        XCTAssertEqual(back.options.firstWeekday, 1)
        XCTAssertEqual(back.options.durationUnit, ProjectOptions.EntryUnit.weeks)
    }

    // MARK: Multiple critical paths

    private func d(_ m: Int, _ day: Int, _ h: Int = 0) -> Date { MPPTime.date(2026, m, day, h) }

    /// As in Project's lab plan: Design 3d → Build 5d → Test 2d; a phase over
    /// Spec 2d → Draft 2d; Loose 1d with no links. Monday 2 Nov 2026.
    private func chains() -> Project {
        var p = Project(title: "Chains", start: d(11, 2, 8))
        p.calendar = ProjectCalendar(name: "Standard")
        func task(_ uid: Int, _ days: Double, parent: Int = 0) -> ProjectTask {
            var t = ProjectTask(uid: uid, name: "Task \(uid)")
            t.durationDays = days
            t.rowID = uid
            t.parentUID = parent
            t.outlineLevel = parent == 0 ? 1 : 2
            return t
        }
        var phase = task(4, 0)
        phase.summary = true
        p.tasks = [task(1, 3), task(2, 5), task(3, 2), phase, task(5, 2, parent: 4), task(6, 2, parent: 4), task(7, 1)]
        p.relations = [Relation(predUID: 1, succUID: 2), Relation(predUID: 2, succUID: 3), Relation(predUID: 5, succUID: 6)]
        return p
    }

    /// Project's answers: one critical path by default; with multiple
    /// critical paths, each task no link leads on from is critical, and
    /// so is everything that drives it.
    func testMultipleCriticalPaths() throws {
        var p = chains()
        try Scheduler.schedule(&p)
        XCTAssertEqual(p.criticalUIDs(), [1, 2, 3])
        XCTAssertEqual(p.totalFloatMinutes(uid: 6), 6 * 480)
        XCTAssertEqual(p.totalFloatMinutes(uid: 7), 9 * 480)

        p.multipleCriticalPaths = true
        try Scheduler.schedule(&p)
        XCTAssertEqual(p.criticalUIDs(), [1, 2, 3, 4, 5, 6, 7])
        XCTAssertEqual(p.task(uid: 6)?.lateFinish, p.task(uid: 6)?.finish)
        XCTAssertEqual(p.task(uid: 5)?.lateFinish, d(11, 3, 17))
        XCTAssertEqual(p.task(uid: 4)?.lateFinish, d(11, 5, 17))
        XCTAssertEqual(p.task(uid: 7)?.lateFinish, d(11, 2, 17))
    }

    /// The options the scheduler follows are scheduling inputs: changing one
    /// recalculates.
    func testSchedulingOptionsAreInputs() {
        let p = chains()
        for change in [{ (q: inout Project) in q.multipleCriticalPaths = true },
                       { (q: inout Project) in q.honorsConstraintDates = false },
                       { (q: inout Project) in q.splitsInProgressTasks = false }] {
            var q = p
            change(&q)
            XCTAssertFalse(p.hasSameSchedulingInputs(as: q))
        }
    }
}
