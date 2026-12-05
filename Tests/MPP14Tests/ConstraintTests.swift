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
import MPPKit
import MPPModel

/// Constraints as Project schedules them (#685): a Start or Finish No Later
/// Than and Must Start/Finish On against a link, and Start No Earlier Than and
/// Finish No Later Than on a summary. Each scenario reads the plan Project
/// saved, reschedules it with MPPKit, and compares every task's dates, late
/// dates and slack with the plan and the values `lab.ps1` printed.
final class ConstraintTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private var directory: URL { Self.root.appendingPathComponent("Tests/Files/Constraints") }

    private func file(_ name: String) throws -> Project {
        try MPP14File(path: directory.appendingPathComponent(name).path).readProject()
    }

    // MARK: - Project's printed results

    private struct OracleTask {
        let id: Int
        let name: String
        let start: Date?
        let finish: Date?
        let slack: Int
        let constraint: String?
        let constraintDate: Date?
        let summary: Bool
    }

    private struct OracleBlock {
        var tasks: [Int: OracleTask] = [:]
    }

    /// Project's constraint number to MPPKit's name; 0 is no constraint.
    private let constraintNames: [Int: String] = [
        2: "MSO", 3: "MFO", 4: "SNET", 5: "SNLT", 6: "FNET", 7: "FNLT",
    ]

    /// One `-- block --` of one scenario in `project-results.txt`.
    private lazy var oracle: [String: [String: OracleBlock]] = parseOracle()

    private func parseOracle() -> [String: [String: OracleBlock]] {
        var out: [String: [String: OracleBlock]] = [:]
        guard let text = try? String(contentsOf: directory.appendingPathComponent("project-results.txt"), encoding: .utf8)
        else { return out }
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
            guard !scenario.isEmpty, !block.isEmpty, line.hasPrefix("t ") else { continue }
            let f = line.dropFirst(2).split(separator: "|", omittingEmptySubsequences: false)
                .map { String($0).trimmingCharacters(in: .whitespaces) }
            guard f.count >= 6, let id = Int(f[0]), let slack = Int(f[4]),
                  let type = Int(f[5]) else { continue }
            current.tasks[id] = OracleTask(
                id: id, name: f[1], start: date(f[2]), finish: date(f[3]), slack: slack,
                constraint: type == 0 ? nil : constraintNames[type],
                constraintDate: date(f[6]),
                summary: f.count > 7 && f[7] == "Summary")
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

    private func d(_ month: Int, _ day: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
        MPPTime.date(2027, month, day, h, min)
    }

    /// Compare a rescheduled plan with the plan Project saved and with the
    /// same block in `project-results.txt`: start and finish against both,
    /// late dates against the file, and slack against the printed value. The
    /// early dates differ by design when a constraint holds a task away from
    /// them, so they are not compared with the file.
    private func assertSame(_ scheduled: Project, _ saved: Project, scenario: String, block: String,
                            testFile: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(scheduled.tasks.count, saved.tasks.count, "\(scenario): task count",
                       file: testFile, line: line)
        let printed = oracle[scenario]?[block]
        XCTAssertNotNil(printed, "\(scenario): \(block) in project-results.txt", file: testFile, line: line)
        XCTAssertEqual(printed?.tasks.count, saved.tasks.count, "\(scenario): printed task count",
                       file: testFile, line: line)

        for want in saved.tasks {
            guard let got = scheduled.task(uid: want.uid) else {
                XCTFail("\(scenario): task \(want.uid) \(want.name) is missing", file: testFile, line: line)
                continue
            }
            XCTAssertEqual(got.start, want.start, "\(scenario): \(want.name) start", file: testFile, line: line)
            XCTAssertEqual(got.finish, want.finish, "\(scenario): \(want.name) finish", file: testFile, line: line)
            XCTAssertEqual(got.lateStart, want.lateStart, "\(scenario): \(want.name) late start",
                           file: testFile, line: line)
            XCTAssertEqual(got.lateFinish, want.lateFinish, "\(scenario): \(want.name) late finish",
                           file: testFile, line: line)

            guard let printedTask = printed?.tasks[want.rowID] else {
                XCTFail("\(scenario): results has no task \(want.rowID) \(want.name)", file: testFile, line: line)
                continue
            }
            XCTAssertEqual(got.start, printedTask.start, "\(scenario): results \(want.name) start",
                           file: testFile, line: line)
            XCTAssertEqual(got.finish, printedTask.finish, "\(scenario): results \(want.name) finish",
                           file: testFile, line: line)
            XCTAssertEqual(scheduled.totalFloatMinutes(uid: want.uid), printedTask.slack,
                           "\(scenario): results \(want.name) slack", file: testFile, line: line)
            XCTAssertEqual(want.constraint, printedTask.constraint, "\(scenario): \(want.name) constraint",
                           file: testFile, line: line)
            XCTAssertEqual(want.constraintDate, printedTask.constraintDate,
                           "\(scenario): \(want.name) constraint date", file: testFile, line: line)
            XCTAssertEqual(want.summary, printedTask.summary, "\(scenario): \(want.name) summary",
                           file: testFile, line: line)
        }
    }

    private func assertScenario(_ scenario: String, file name: String, block: String,
                                testFile: StaticString = #filePath, line: UInt = #line) throws {
        let saved = try file(name)
        var scheduled = saved
        try Scheduler.schedule(&scheduled)
        assertSame(scheduled, saved, scenario: scenario, block: block, testFile: testFile, line: line)
    }

    // MARK: - A Start or Finish No Later Than against a link

    func testStartNoLaterThanHonourOn() throws {
        try assertScenario("snlt-link", file: "snlt-link-on.mpp", block: "honour on")
    }

    func testStartNoLaterThanHonourOff() throws {
        try assertScenario("snlt-link", file: "snlt-link-off.mpp", block: "honour off")
    }

    func testFinishNoLaterThanHonourOn() throws {
        try assertScenario("fnlt-link", file: "fnlt-link-on.mpp", block: "honour on")
    }

    func testFinishNoLaterThanHonourOff() throws {
        try assertScenario("fnlt-link", file: "fnlt-link-off.mpp", block: "honour off")
    }

    // MARK: - Must Start On and Must Finish On against a link

    func testMustStartOnHonourOn() throws {
        try assertScenario("mso-link", file: "mso-link-on.mpp", block: "honour on")
    }

    func testMustStartOnHonourOff() throws {
        try assertScenario("mso-link", file: "mso-link-off.mpp", block: "honour off")
    }

    func testMustFinishOnHonourOn() throws {
        try assertScenario("mfo-link", file: "mfo-link-on.mpp", block: "honour on")
    }

    func testMustFinishOnHonourOff() throws {
        try assertScenario("mfo-link", file: "mfo-link-off.mpp", block: "honour off")
    }

    // MARK: - Constraints on a summary

    func testSummaryStartNoEarlierThanHonourOn() throws {
        try assertScenario("summary-snet", file: "summary-snet-on.mpp", block: "honour on")
    }

    func testSummaryStartNoEarlierThanHonourOff() throws {
        try assertScenario("summary-snet", file: "summary-snet-off.mpp", block: "honour off")
    }

    /// Project accepts a summary Finish No Later Than, caps the children's late
    /// dates (negative slack) and leaves their early dates alone, but does not
    /// write the constraint back to the plan: the `-on` file has no `FNLT` on
    /// S, so MPPKit cannot know the date from the file alone.
    func testSummaryFinishNoLaterThanHonourOn() throws {
        let saved = try file("summary-fnlt-on.mpp")
        XCTAssertNil(saved.task(uid: 1)?.constraint, "Project does not keep the summary constraint in the file")
        var scheduled = saved
        try Scheduler.schedule(&scheduled)
        // Linux XCTest has no XCTExpectFailure; there the known difference is a
        // skip rather than a silent pass. On Apple platforms it is expected.
        #if os(macOS)
        XCTExpectFailure("Project does not write the summary Finish No Later Than to the plan; only its late dates keep the -960 minutes") {
            assertSame(scheduled, saved, scenario: "summary-fnlt", block: "honour on")
        }
        #else
        throw XCTSkip("Linux XCTest lacks XCTExpectFailure; known difference: Project does not write the summary Finish No Later Than to the plan, so its -960 minutes of late dates and slack cannot be read back")
        #endif
    }

    func testSummaryFinishNoLaterThanHonourOff() throws {
        try assertScenario("summary-fnlt", file: "summary-fnlt-off.mpp", block: "honour off")
    }

    /// The same scenario with the constraint `lab.ps1` set put back, since
    /// Project dropped it from the saved plan: the early dates stay where the
    /// links put them and only the late dates are capped, as Project's saved
    /// late dates and printed slack show.
    func testSummaryFinishNoLaterThanCapsLateDatesOnly() throws {
        var p = try file("summary-fnlt-on.mpp")
        guard let summary = p.tasks.firstIndex(where: { $0.uid == 1 }) else {
            return XCTFail("summary-fnlt-on.mpp has no task 1")
        }
        p.tasks[summary].constraint = "FNLT"
        p.tasks[summary].constraintDate = d(1, 6, 17)
        try Scheduler.schedule(&p)

        XCTAssertEqual(p.task(uid: 2)?.start, d(1, 4, 8), "A start stays as the links put it")
        XCTAssertEqual(p.task(uid: 2)?.finish, d(1, 5, 17), "A finish stays as the links put it")
        XCTAssertEqual(p.task(uid: 3)?.start, d(1, 6, 8), "B start stays as the links put it")
        XCTAssertEqual(p.task(uid: 3)?.finish, d(1, 8, 17), "B finish stays as the links put it")
        XCTAssertEqual(p.task(uid: 1)?.start, d(1, 4, 8), "S start")
        XCTAssertEqual(p.task(uid: 1)?.finish, d(1, 8, 17), "S finish")

        // Project's saved late start for A is a day earlier than plain CPM
        // gives; that one value is what the wrapped raw-plan test records.
        // The dates and slack the scenario printed all match here.
        XCTAssertEqual(p.task(uid: 3)?.lateStart, d(1, 4, 8))
        XCTAssertEqual(p.task(uid: 3)?.lateFinish, d(1, 6, 17))
        XCTAssertEqual(p.task(uid: 1)?.lateStart, MPPTime.date(2026, 12, 31, 8))
        XCTAssertEqual(p.task(uid: 1)?.lateFinish, d(1, 6, 17))
        XCTAssertEqual(p.totalFloatMinutes(uid: 1), -2 * 480)
        XCTAssertEqual(p.totalFloatMinutes(uid: 2), -2 * 480)
        XCTAssertEqual(p.totalFloatMinutes(uid: 3), -2 * 480)
        XCTAssertEqual(p.constraintConflicts,
                       [ConstraintConflict(taskUID: 1, constraint: "FNLT", wantedDate: d(1, 8, 17))])
    }
}
