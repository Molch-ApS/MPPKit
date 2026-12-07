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
import Foundation
@testable import MPP14
import MPPModel

/// Task Type, Effort-driven, Work, Duration and assignment Units against the
/// plans Microsoft Project saved (#702): the file holds Project's own answers,
/// and recalculating with no edit must leave them alone.
final class TaskTypeTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    /// A Project-saved file from `Corpus/`, fetched by `Tools/ci/fetch-corpus.sh`.
    private func corpus(_ name: String) throws -> Project {
        let url = Self.root.appendingPathComponent("Corpus/\(name)")
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw XCTSkip("no \(name) in Corpus — run Tools/ci/fetch-corpus.sh")
        }
        return try MPP14File(path: url.path).readProject()
    }

    /// A file checked in under `Tests/Files/`.
    private func saved(_ name: String) throws -> Project {
        try MPP14File(path: Self.root.appendingPathComponent("Tests/Files/\(name)").path).readProject()
    }

    private func assertTask(_ p: Project, _ uid: Int, type: String, effortDriven: Bool,
                            durationMinutes: Double, workHours: Double,
                            file: StaticString = #filePath, line: UInt = #line) throws {
        let t = try XCTUnwrap(p.task(uid: uid), "task \(uid) is missing", file: file, line: line)
        XCTAssertEqual(t.taskType, type, "task \(uid) \(t.name) type", file: file, line: line)
        XCTAssertEqual(t.effortDriven, effortDriven, "task \(uid) \(t.name) effort driven",
                       file: file, line: line)
        XCTAssertEqual(t.durationDays * Double(p.minutesPerDay), durationMinutes, accuracy: 0.01,
                       "task \(uid) \(t.name) duration", file: file, line: line)
        XCTAssertEqual(t.workHours, workHours, accuracy: 0.0001,
                       "task \(uid) \(t.name) work", file: file, line: line)
    }

    private func assertAssignment(_ p: Project, taskUID: Int, resourceUID: Int,
                                  units: Double, workHours: Double,
                                  file: StaticString = #filePath, line: UInt = #line) throws {
        let a = try XCTUnwrap(p.assignments.first {
            $0.taskUID == taskUID && $0.resourceUID == resourceUID
        }, "assignment \(taskUID)/\(resourceUID) is missing", file: file, line: line)
        XCTAssertEqual(a.units, units, accuracy: 0.0001,
                       "assignment \(taskUID)/\(resourceUID) units", file: file, line: line)
        XCTAssertEqual(a.workHours, workHours, accuracy: 0.0001,
                       "assignment \(taskUID)/\(resourceUID) work", file: file, line: line)
    }

    // MARK: - Fixed units

    /// A fixed-units task keeps its duration when units or work change, so the
    /// plan Project saved pairs whole days with 50 %, 100 % and 150 % units
    /// and with 75, 125 and 112.5 hours of work.
    func testFixedUnitsWithEffortDrivenReadsUnitsAndWork() throws {
        let p = try corpus("mpp14timephased.mpp")
        XCTAssertEqual(p.minutesPerDay, 450)

        try assertTask(p, 1, type: "fixed_units", effortDriven: true,
                       durationMinutes: 4500, workHours: 75)
        try assertAssignment(p, taskUID: 1, resourceUID: 1, units: 1, workHours: 75)

        try assertTask(p, 25, type: "fixed_units", effortDriven: true,
                       durationMinutes: 9000, workHours: 75)
        try assertAssignment(p, taskUID: 25, resourceUID: 25, units: 0.5, workHours: 75)

        try assertTask(p, 33, type: "fixed_units", effortDriven: true,
                       durationMinutes: 3000.015, workHours: 75)
        try assertAssignment(p, taskUID: 33, resourceUID: 33, units: 1.5, workHours: 75)

        try assertTask(p, 34, type: "fixed_units", effortDriven: true,
                       durationMinutes: 8333.28, workHours: 125)
        try assertAssignment(p, taskUID: 34, resourceUID: 34, units: 1.5, workHours: 125)

        try assertTask(p, 41, type: "fixed_units", effortDriven: true,
                       durationMinutes: 4500, workHours: 112.5)
        try assertAssignment(p, taskUID: 41, resourceUID: 39, units: 1.5, workHours: 112.5)
    }

    /// Two work resources at 100 % and 63 % on one fixed-units task: each has
    /// its own share of the work, and the task's Work is their sum.
    func testFixedUnitsWithTwoAssignmentsReadsTheirWork() throws {
        let p = try corpus("mpp14assignmentcustom.mpp")
        try assertTask(p, 1, type: "fixed_units", effortDriven: true,
                       durationMinutes: 20_640, workHours: 560.72)
        try assertAssignment(p, taskUID: 1, resourceUID: 1, units: 1, workHours: 344)
        try assertAssignment(p, taskUID: 1, resourceUID: 2, units: 0.63, workHours: 216.72)
    }

    /// Effort-driven off: Project keeps the 103 hours it saved and the 25 %
    /// resource's 23 hours even though duration × units would give more.
    func testFixedUnitsWithoutEffortDrivenReadsUnitsAndWork() throws {
        let p = try corpus("mpp14assignmentfields.mpp")
        try assertTask(p, 1, type: "fixed_units", effortDriven: false,
                       durationMinutes: 4261.008, workHours: 103)
        try assertAssignment(p, taskUID: 1, resourceUID: 1, units: 1, workHours: 80)
        try assertAssignment(p, taskUID: 1, resourceUID: 4, units: 0.25, workHours: 23)

        let plain = try corpus("mpp14timephased2.mpp")
        try assertTask(plain, 1, type: "fixed_units", effortDriven: false,
                       durationMinutes: 4800, workHours: 80)
        try assertAssignment(plain, taskUID: 1, resourceUID: 1, units: 1, workHours: 80)
    }

    // MARK: - Fixed work and fixed duration

    /// Fixed work: 48 hours over two full-time resources is three days, and
    /// each assignment is 24 hours.
    func testFixedWorkReadsWorkUnitsAndDuration() throws {
        let p = try corpus("mpp14baseline.mpp")
        try assertTask(p, 6, type: "fixed_work", effortDriven: true,
                       durationMinutes: 1440, workHours: 48)
        try assertAssignment(p, taskUID: 6, resourceUID: 2, units: 1, workHours: 24)
        try assertAssignment(p, taskUID: 6, resourceUID: 1, units: 1, workHours: 24)
    }

    /// Fixed duration: Project keeps the three days even though Ana was off
    /// one of them, so the task has 16 hours of work, not duration × units.
    func testFixedDurationKeepsProjectWork() throws {
        let p = try saved("ResourceCalendars/fixed-duration-leave.mpp")
        try assertTask(p, 1, type: "fixed_duration", effortDriven: false,
                       durationMinutes: 1440, workHours: 16)
        try assertAssignment(p, taskUID: 1, resourceUID: 1, units: 1, workHours: 16)
    }

    /// The same plan at 100 % with effort driven on and off: the task and its
    /// assignment keep three days and 24 hours.
    func testFixedUnitsEffortDrivenOnAndOff() throws {
        let off = try saved("ResourceCalendars/fixed-units-leave.mpp")
        try assertTask(off, 1, type: "fixed_units", effortDriven: false,
                       durationMinutes: 1440, workHours: 24)
        try assertAssignment(off, taskUID: 1, resourceUID: 1, units: 1, workHours: 24)

        let on = try saved("ResourceCalendars/effort-driven-leave.mpp")
        try assertTask(on, 1, type: "fixed_units", effortDriven: true,
                       durationMinutes: 1440, workHours: 24)
        try assertAssignment(on, taskUID: 1, resourceUID: 1, units: 1, workHours: 24)

        // Project saved this one from XML that had no task Work; it derived
        // the 8 hours from the assignment and stored them in the .mpp.
        let blank = try saved("MSPDI/mspdi-none-saved.mpp")
        try assertTask(blank, 1, type: "fixed_units", effortDriven: false,
                       durationMinutes: 480, workHours: 8)
        try assertAssignment(blank, taskUID: 1, resourceUID: 1, units: 1, workHours: 8)
    }

    // MARK: - Recalculating with no edit

    /// The plans the checks above use, plus the other Project-saved plans with
    /// units other than 100 %. Scheduling them with no edit must leave Task
    /// Type, Effort-driven, Work, Duration and every assignment's Units and
    /// Work as Project wrote them.
    private static let plans = [
        "Corpus/mpp14baseline.mpp",
        "Corpus/mpp14timephased.mpp",
        "Corpus/mpp14timephased2.mpp",
        "Corpus/mpp14timephasedsegments.mpp",
        "Corpus/mpp14timephasedsegmentsmanual.mpp",
        "Corpus/mpp14timephasedsegmentsmanualoffsets.mpp",
        "Corpus/mpp14assignmentfields.mpp",
        "Corpus/mpp14assignmentcustom.mpp",
        "Corpus/mpp14resource.mpp",
        "Corpus/mpp14recurring.mpp",
        "Corpus/mpp14duration.mpp",
        "Corpus/mpp14task.mpp",
        "Corpus/mpp14task-from2013.mpp",
        "Tests/Files/ResourceCalendars/fixed-units-leave.mpp",
        "Tests/Files/ResourceCalendars/effort-driven-leave.mpp",
        "Tests/Files/ResourceCalendars/fixed-duration-leave.mpp",
        "Tests/Files/Levelling/half-time-a.mpp",
        "Tests/Files/Levelling/half-time-b.mpp",
        "Tests/Files/Levelling/half-time-c.mpp",
        "Tests/Files/ResourceLoad/part-max.mpp",
        "Tests/Files/ResourceLoad/peak-week.mpp",
        "Tests/Files/Formulas/resource-fields.mpp",
        "Tests/Files/MSPDI/mspdi-full-saved.mpp",
        "Tests/Files/MSPDI/mspdi-none-saved.mpp",
    ]

    func testNoEditRecalculationKeepsProjectValues() throws {
        var checked = 0
        for name in Self.plans {
            let url = Self.root.appendingPathComponent(name)
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            let stored = try MPP14File(path: url.path).readProject()
            var recomputed = stored
            try Scheduler.schedule(&recomputed)
            checked += 1

            for t in stored.tasks where !t.summary {
                guard let r = recomputed.task(uid: t.uid) else {
                    XCTFail("\(name): task \(t.uid) \(t.name) disappeared")
                    continue
                }
                XCTAssertEqual(r.taskType, t.taskType, "\(name): \(t.name) type")
                XCTAssertEqual(r.effortDriven, t.effortDriven, "\(name): \(t.name) effort driven")
                XCTAssertEqual(r.durationDays * Double(stored.minutesPerDay),
                               t.durationDays * Double(stored.minutesPerDay),
                               accuracy: 0.001, "\(name): \(t.name) duration")
                XCTAssertEqual(r.workHours, t.workHours, accuracy: 0.0001,
                               "\(name): \(t.name) work")
            }

            XCTAssertEqual(recomputed.assignments.count, stored.assignments.count,
                           "\(name): assignment count")
            for a in stored.assignments {
                guard let r = recomputed.assignments.first(where: {
                    $0.taskUID == a.taskUID && $0.resourceUID == a.resourceUID
                }) else {
                    XCTFail("\(name): assignment \(a.taskUID)/\(a.resourceUID) disappeared")
                    continue
                }
                XCTAssertEqual(r.units, a.units, accuracy: 0.0001,
                               "\(name): assignment \(a.taskUID)/\(a.resourceUID) units")
                XCTAssertEqual(r.workHours, a.workHours, accuracy: 0.0001,
                               "\(name): assignment \(a.taskUID)/\(a.resourceUID) work")
            }
        }
        XCTAssertGreaterThan(checked, 0, "no Project-saved plan was found — run Tools/ci/fetch-corpus.sh")
    }

    // MARK: - The matching MSPDI plans

    /// Files Project saved as `.mpp` whose XML twin carries the same plan:
    /// the two readers must give the same Task Type, Effort-driven, Work,
    /// Duration, Units and assignment Work.
    private static let pairs: [(mpp: String, xml: String, hasTaskWork: Bool)] = [
        ("Corpus/mpp14timephased.mpp", "Corpus/mspditimephased.xml", true),
        ("Corpus/mpp14timephasedsegments.mpp", "Corpus/mspditimephasedsegments.xml", true),
        ("Corpus/mpp14assignmentfields.mpp", "Corpus/mspdiassignmentfields.xml", true),
        ("Corpus/mpp14assignmentcustom.mpp", "Corpus/mspdiassignmentcustom.xml", true),
        ("Corpus/mpp14resource.mpp", "Corpus/mspdiresource.xml", true),
        ("Corpus/mpp14duration.mpp", "Corpus/mspdiduration.xml", true),
        ("Corpus/mpp14splittask.mpp", "Corpus/mspdisplittask.xml", true),
        ("Corpus/mpp14relations.mpp", "Corpus/mspdirelations.xml", true),
        ("Corpus/mpp14nulltasks.mpp", "Corpus/mspdinulltasks.xml", true),
        ("Corpus/mpp14baselines.mpp", "Corpus/baselines.xml", true),
        // This XML (the old writer's) has no task Work; Project derived it on opening.
        ("Tests/Files/MSPDI/mspdi-full-saved.mpp", "Tests/Files/MSPDI/mspdi-full.xml", false),
    ]

    func testMatchingMSPDIPlansAgree() throws {
        var checked = 0
        for pair in Self.pairs {
            let mppURL = Self.root.appendingPathComponent(pair.mpp)
            let xmlURL = Self.root.appendingPathComponent(pair.xml)
            guard FileManager.default.fileExists(atPath: mppURL.path),
                  FileManager.default.fileExists(atPath: xmlURL.path) else { continue }
            let mpp = try MPP14File(path: mppURL.path).readProject()
            let xml = try MSPDI.project(from: Data(contentsOf: xmlURL))
            checked += 1
            XCTAssertEqual(xml.tasks.count, mpp.tasks.count, "\(pair.mpp): task count")
            XCTAssertEqual(xml.assignments.count, mpp.assignments.count, "\(pair.mpp): assignment count")

            for t in mpp.tasks where !t.summary {
                guard let x = xml.task(uid: t.uid) else {
                    XCTFail("\(pair.mpp): task \(t.uid) \(t.name) is missing from \(pair.xml)")
                    continue
                }
                XCTAssertEqual(t.name, x.name, "\(pair.mpp): task \(t.uid) name")
                XCTAssertEqual(t.taskType, x.taskType, "\(pair.mpp): \(t.name) type")
                XCTAssertEqual(t.effortDriven, x.effortDriven, "\(pair.mpp): \(t.name) effort driven")
                XCTAssertEqual(t.durationDays, x.durationDays, accuracy: 0.001,
                               "\(pair.mpp): \(t.name) duration")
                if pair.hasTaskWork {
                    XCTAssertEqual(t.workHours, x.workHours, accuracy: 0.01,
                                   "\(pair.mpp): \(t.name) work")
                }
            }

            for a in mpp.assignments {
                guard let x = xml.assignments.first(where: {
                    $0.taskUID == a.taskUID && $0.resourceUID == a.resourceUID
                }) else {
                    XCTFail("\(pair.mpp): assignment \(a.taskUID)/\(a.resourceUID) is missing from \(pair.xml)")
                    continue
                }
                XCTAssertEqual(a.units, x.units, accuracy: 0.0001,
                               "\(pair.mpp): assignment \(a.taskUID)/\(a.resourceUID) units")
                XCTAssertEqual(a.workHours, x.workHours, accuracy: 0.01,
                               "\(pair.mpp): assignment \(a.taskUID)/\(a.resourceUID) work")
            }
        }
        XCTAssertGreaterThan(checked, 0, "no matching .mpp/.xml plan was found — run Tools/ci/fetch-corpus.sh")
    }
}
