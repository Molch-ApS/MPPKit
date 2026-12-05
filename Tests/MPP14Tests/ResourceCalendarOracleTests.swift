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

/// Resource calendars against Microsoft Project's own answers for issue #685
/// (roadmap #1146), from the plans Project for Microsoft 365 saved in the
/// Windows lab.
///
/// Each test reads a plan in `Tests/Files/ResourceCalendars/` as Project wrote
/// it, recomputes it with MPPKit, and compares every task, assignment and
/// resource with the plan Project saved and the lines it printed in
/// `project-results.txt`. Dates are wall-clock, durations and work are in
/// minutes, and Max Units and Peak Units are in units (1.0 = 100%).
final class ResourceCalendarOracleTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private var directory: URL { Self.root.appendingPathComponent("Tests/Files/ResourceCalendars") }

    private func file(_ name: String) throws -> Project {
        try MPP14File(path: directory.appendingPathComponent("\(name).mpp").path).readProject()
    }

    // MARK: - Project's printed results

    private struct OracleTask {
        let id: Int
        let name: String
        let start: Date?
        let finish: Date?
        let duration: Double
        let type: String
        let effortDriven: Bool
        let ignoreResourceCalendars: Bool
    }

    private struct OracleAssignment {
        let taskID: Int
        let resource: String
        let start: Date?
        let finish: Date?
        let units: Double
        let work: Double
    }

    private struct OracleResource {
        let name: String
        let maxUnits: Double
        let overallocated: Bool
        let peakUnits: Double
        let work: Double
    }

    private struct OracleBlock {
        var tasks: [OracleTask] = []
        var assignments: [OracleAssignment] = []
        var resources: [OracleResource] = []
    }

    /// One `-- block --` of one scenario in `project-results.txt`.
    private lazy var oracle: [String: [String: OracleBlock]] = parseOracle()

    private func parseOracle() -> [String: [String: OracleBlock]] {
        var out: [String: [String: OracleBlock]] = [:]
        guard let text = try? String(contentsOf: directory.appendingPathComponent("project-results.txt"),
                                      encoding: .utf8) else { return out }
        var scenario = "", block = ""
        var current = OracleBlock()
        func save() {
            guard !scenario.isEmpty, !block.isEmpty else { return }
            var blocks = out[scenario] ?? [:]
            blocks[block] = current
            out[scenario] = blocks
        }
        for raw in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let line = String(raw).trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("== ") && line.hasSuffix(" ==") {
                save()
                scenario = String(line.dropFirst(3).dropLast(3))
                block = ""
                current = OracleBlock()
                continue
            }
            if line.hasPrefix("-- ") && line.hasSuffix(" --") {
                save()
                block = String(line.dropFirst(3).dropLast(3))
                current = OracleBlock()
                continue
            }
            guard !scenario.isEmpty, !block.isEmpty else { continue }
            let fields = line.dropFirst(2).split(separator: "|", omittingEmptySubsequences: false)
                .map { String($0).trimmingCharacters(in: .whitespaces) }
            if line.hasPrefix("t ") {
                guard fields.count >= 8, let id = Int(fields[0]),
                      let duration = Double(fields[4]) else { continue }
                current.tasks.append(OracleTask(
                    id: id, name: fields[1], start: date(fields[2]), finish: date(fields[3]),
                    duration: duration,
                    type: ["0": "fixed_units", "1": "fixed_duration", "2": "fixed_work"][fields[5]]
                        ?? "fixed_units",
                    effortDriven: fields[6].lowercased() == "true",
                    ignoreResourceCalendars: fields[7].lowercased() == "true"))
            } else if line.hasPrefix("a ") {
                guard fields.count >= 6, let taskID = Int(fields[0]),
                      let units = Double(fields[4]), let work = Double(fields[5]) else { continue }
                current.assignments.append(OracleAssignment(
                    taskID: taskID, resource: fields[1], start: date(fields[2]),
                    finish: date(fields[3]), units: units, work: work))
            } else if line.hasPrefix("r ") {
                guard fields.count >= 5, let maxUnits = Double(fields[1]),
                      let peak = Double(fields[3]), let work = Double(fields[4]) else { continue }
                current.resources.append(OracleResource(
                    name: fields[0], maxUnits: maxUnits,
                    overallocated: fields[2].lowercased() == "true",
                    peakUnits: peak, work: work))
            }
        }
        save()
        return out
    }

    /// `yyyy-MM-ddTHH:mm`, as `project-results.txt` prints dates.
    private func date(_ text: String) -> Date? {
        let parts = text.split(separator: "T")
        guard parts.count == 2 else { return nil }
        let day = parts[0].split(separator: "-").compactMap { Int($0) }
        let time = parts[1].split(separator: ":").compactMap { Int($0) }
        guard day.count == 3, time.count >= 2 else { return nil }
        return MPPTime.date(day[0], day[1], day[2], time[0], time[1])
    }

    // MARK: - Comparison

    /// Compare a plan with the block Project printed for its scenario. Every
    /// task, assignment and resource is checked, so a missing or extra row
    /// fails too.
    private func assertMatches(_ plan: Project, scenario: String, block: String,
                               file: StaticString = #filePath, line: UInt = #line) {
        guard let printed = oracle[scenario]?[block] else {
            XCTFail("\(scenario): \(block) is missing from project-results.txt", file: file, line: line)
            return
        }
        XCTAssertEqual(plan.tasks.count, printed.tasks.count, "\(scenario): task count",
                       file: file, line: line)
        for want in printed.tasks {
            guard let got = plan.task(uid: want.id) else {
                XCTFail("\(scenario): task \(want.id) \(want.name) is missing", file: file, line: line)
                continue
            }
            XCTAssertEqual(got.name, want.name, "\(scenario): task \(want.id) name", file: file, line: line)
            XCTAssertEqual(got.start, want.start, "\(scenario): \(want.name) start", file: file, line: line)
            XCTAssertEqual(got.finish, want.finish, "\(scenario): \(want.name) finish", file: file, line: line)
            XCTAssertEqual(got.durationDays * Double(plan.minutesPerDay), want.duration,
                           accuracy: 0.001, "\(scenario): \(want.name) duration", file: file, line: line)
            XCTAssertEqual(got.taskType, want.type, "\(scenario): \(want.name) type", file: file, line: line)
            XCTAssertEqual(got.effortDriven, want.effortDriven,
                           "\(scenario): \(want.name) effort driven", file: file, line: line)
            XCTAssertEqual(got.ignoreResourceCalendars, want.ignoreResourceCalendars,
                           "\(scenario): \(want.name) ignores resource calendars", file: file, line: line)
        }

        XCTAssertEqual(plan.assignments.count, printed.assignments.count,
                       "\(scenario): assignment count", file: file, line: line)
        for want in printed.assignments {
            guard let got = plan.assignments.first(where: {
                $0.taskUID == want.taskID && plan.resource(uid: $0.resourceUID)?.name == want.resource
            }) else {
                XCTFail("\(scenario): assignment \(want.taskID) \(want.resource) is missing",
                        file: file, line: line)
                continue
            }
            XCTAssertEqual(got.start, want.start, "\(scenario): \(want.resource) start",
                           file: file, line: line)
            XCTAssertEqual(got.finish, want.finish, "\(scenario): \(want.resource) finish",
                           file: file, line: line)
            XCTAssertEqual(got.units, want.units, accuracy: 0.0001,
                           "\(scenario): \(want.resource) units", file: file, line: line)
            XCTAssertEqual(got.workHours * 60, want.work, accuracy: 0.001,
                           "\(scenario): \(want.resource) work", file: file, line: line)
        }

        XCTAssertEqual(plan.resources.count, printed.resources.count,
                       "\(scenario): resource count", file: file, line: line)
        for want in printed.resources {
            guard let got = plan.resources.first(where: { $0.name == want.name }) else {
                XCTFail("\(scenario): resource \(want.name) is missing", file: file, line: line)
                continue
            }
            XCTAssertEqual(got.maxUnits, want.maxUnits, accuracy: 0.0001,
                           "\(scenario): \(want.name) max units", file: file, line: line)
            XCTAssertEqual(plan.isOverAllocated(got), want.overallocated,
                           "\(scenario): \(want.name) overallocated", file: file, line: line)
            XCTAssertEqual(plan.peakUnits(of: got), want.peakUnits, accuracy: 0.0001,
                           "\(scenario): \(want.name) peak units", file: file, line: line)
            let load = plan.dailyLoad(of: got)
            XCTAssertEqual(load.reduce(0) { $0 + $1.workMinutes }, want.work, accuracy: 0.001,
                           "\(scenario): \(want.name) work", file: file, line: line)
        }
    }

    /// The same figures in the plan Project saved after levelling.
    private func assertSame(_ plan: Project, _ expected: Project, scenario: String,
                            file: StaticString = #filePath, line: UInt = #line) {
        for want in expected.tasks {
            guard let got = plan.task(uid: want.uid) else {
                XCTFail("\(scenario): task \(want.uid) \(want.name) is missing", file: file, line: line)
                continue
            }
            XCTAssertEqual(got.start, want.start, "\(scenario): \(want.name) start", file: file, line: line)
            XCTAssertEqual(got.finish, want.finish, "\(scenario): \(want.name) finish", file: file, line: line)
            XCTAssertEqual(got.levelingDelay, want.levelingDelay,
                           "\(scenario): \(want.name) levelling delay", file: file, line: line)
        }
        XCTAssertEqual(plan.resources.count, expected.resources.count,
                       "\(scenario): resource count", file: file, line: line)
        for want in expected.resources {
            guard let got = plan.resource(uid: want.uid) else {
                XCTFail("\(scenario): resource \(want.name) is missing", file: file, line: line)
                continue
            }
            XCTAssertEqual(plan.isOverAllocated(got), expected.isOverAllocated(want),
                           "\(scenario): \(want.name) overallocated", file: file, line: line)
        }
    }

    /// The work Project's saved assignment dates, work and calendar put on
    /// each January day (the daily `W` lines were empty in the lab transcript).
    private func assertDailyWork(_ plan: Project, _ resource: String,
                                 _ expected: [(day: Int, minutes: Double)], scenario: String,
                                 file: StaticString = #filePath, line: UInt = #line) {
        guard let r = plan.resources.first(where: { $0.name == resource }) else {
            XCTFail("\(scenario): resource \(resource) is missing", file: file, line: line)
            return
        }
        let days = plan.dailyLoad(of: r)
        XCTAssertEqual(days.map(\.date), expected.map { MPPTime.date(2027, 1, $0.day) },
                       "\(scenario): \(resource) days", file: file, line: line)
        XCTAssertEqual(days.map(\.workMinutes), expected.map(\.minutes),
                       "\(scenario): \(resource) daily work", file: file, line: line)
    }

    // MARK: - Scheduling scenarios

    /// Project: Monday 4 to Thursday 7 January, three days; Ana works Monday,
    /// Tuesday and Thursday, with Wednesday off. Saved and recomputed alike.
    func testFixedUnitsLeaveMatchesProject() throws {
        let saved = try file("fixed-units-leave")
        assertMatches(saved, scenario: "fixed-units-leave", block: "fixed units, leave")
        assertDailyWork(saved, "Ana", [(4, 480), (5, 480), (6, 0), (7, 480)],
                        scenario: "fixed-units-leave")

        var recomputed = saved
        try Scheduler.schedule(&recomputed)
        assertMatches(recomputed, scenario: "fixed-units-leave", block: "fixed units, leave")
        assertDailyWork(recomputed, "Ana", [(4, 480), (5, 480), (6, 0), (7, 480)],
                        scenario: "fixed-units-leave")
    }

    /// The same plan, effort driven: the work stays and the resource's day off
    /// still moves the finish.
    func testEffortDrivenLeaveMatchesProject() throws {
        let saved = try file("effort-driven-leave")
        assertMatches(saved, scenario: "effort-driven-leave", block: "effort driven, leave")
        assertDailyWork(saved, "Ana", [(4, 480), (5, 480), (6, 0), (7, 480)],
                        scenario: "effort-driven-leave")
        XCTAssertTrue(try XCTUnwrap(saved.task(uid: 1)).effortDriven)

        var recomputed = saved
        try Scheduler.schedule(&recomputed)
        assertMatches(recomputed, scenario: "effort-driven-leave", block: "effort driven, leave")
        assertDailyWork(recomputed, "Ana", [(4, 480), (5, 480), (6, 0), (7, 480)],
                        scenario: "effort-driven-leave")
    }

    /// The lab's comma-separated `ResourceNames` made one resource literally
    /// named "Ana,Ben" instead of two assignments, so A works Monday to
    /// Wednesday on it; B stays one day on Ana. Project's answer for the plan
    /// it saved is still checked in full.
    func testMultiResourceMatchesProject() throws {
        let saved = try file("multi-resource")
        assertMatches(saved, scenario: "multi-resource", block: "two resources, one with leave")
        assertDailyWork(saved, "Ana", [(4, 480)], scenario: "multi-resource")
        assertDailyWork(saved, "Ben", [], scenario: "multi-resource")
        assertDailyWork(saved, "Ana,Ben", [(4, 480), (5, 480), (6, 480)], scenario: "multi-resource")
        let a = try XCTUnwrap(saved.assignments.first { $0.taskUID == 1 })
        XCTAssertEqual(saved.resource(uid: a.resourceUID)?.name, "Ana,Ben")

        var recomputed = saved
        try Scheduler.schedule(&recomputed)
        assertMatches(recomputed, scenario: "multi-resource", block: "two resources, one with leave")
        assertDailyWork(recomputed, "Ana", [(4, 480)], scenario: "multi-resource")
        assertDailyWork(recomputed, "Ben", [], scenario: "multi-resource")
        assertDailyWork(recomputed, "Ana,Ben", [(4, 480), (5, 480), (6, 480)],
                        scenario: "multi-resource")
    }

    /// A fixed-duration task keeps its three days in its own calendar even
    /// when Ana is off on the Wednesday: Project finishes it on Wednesday
    /// 17:00 while her assignment does only the 16 hours she is there.
    func testFixedDurationLeaveMatchesProject() throws {
        let saved = try file("fixed-duration-leave")
        assertMatches(saved, scenario: "fixed-duration-leave", block: "fixed duration, leave")
        assertDailyWork(saved, "Ana", [(4, 480), (5, 480)], scenario: "fixed-duration-leave")
        XCTAssertEqual(try XCTUnwrap(saved.task(uid: 1)).taskType, TaskType.fixedDuration.rawValue)

        var recomputed = saved
        try Scheduler.schedule(&recomputed)
        assertMatches(recomputed, scenario: "fixed-duration-leave", block: "fixed duration, leave")
        assertDailyWork(recomputed, "Ana", [(4, 480), (5, 480)], scenario: "fixed-duration-leave")
        // The writer keeps Project's 16 hours because nothing the work depends
        // on changed, rather than deriving duration × units again.
        XCTAssertEqual(recomputed.assignmentWorkHours(keepingFrom: saved), [16])
    }

    // MARK: - Levelling scenarios

    /// Two half-day tasks fill Ana's Monday, so Project's Day by Day levelling
    /// leaves both at noon and only their overlapping units show.
    func testLevellingHalfDayMatchesProject() throws {
        let saved = try file("levelling-half-day-a")
        assertMatches(saved, scenario: "levelling-half-day", block: "before levelling")
        assertDailyWork(saved, "Ana", [(4, 480)], scenario: "levelling-half-day")

        var levelled = saved
        try levelled.levelResources()
        assertMatches(levelled, scenario: "levelling-half-day", block: "after levelling")
        assertDailyWork(levelled, "Ana", [(4, 480)], scenario: "levelling-half-day")
        assertSame(levelled, try file("levelling-half-day-b"), scenario: "levelling-half-day")
    }

    /// Ana is off Wednesday. Levelling moves one task to the next week and
    /// gives neither of them work on her day off.
    func testLevellingLeaveMatchesProject() throws {
        let saved = try file("levelling-leave-a")
        assertMatches(saved, scenario: "levelling-leave", block: "before levelling")
        assertDailyWork(saved, "Ana", [(4, 960), (5, 960), (6, 0), (7, 960)],
                        scenario: "levelling-leave")

        var levelled = saved
        try levelled.levelResources()
        assertMatches(levelled, scenario: "levelling-leave", block: "after levelling")
        assertDailyWork(levelled, "Ana",
                        [(4, 480), (5, 480), (6, 0), (7, 480), (8, 480),
                         (9, 0), (10, 0), (11, 480), (12, 480)],
                        scenario: "levelling-leave")
        assertSame(levelled, try file("levelling-leave-b"), scenario: "levelling-leave")
    }
}
