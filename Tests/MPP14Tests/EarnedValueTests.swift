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

/// Earned value as Microsoft Project calculates it (#1146). Every expected
/// number below is worked out by hand from the baseline and the progress.
final class EarnedValueTests: XCTestCase {
    private func d(_ day: Int, _ hour: Int = 0) -> Date { MPPTime.date(2026, 3, day, hour) }

    /// Monday 2 March 2026, Standard calendar: one ten-day task at 100 a hour,
    /// baselined at 8 000, with the status date at the end of day five. The
    /// baseline covers Monday 2 to Friday 13 March, so half its working time
    /// lies before the status date.
    private func plan() throws -> Project {
        var p = Project(title: "Earned Value", start: d(2, 8))
        p.calendar = ProjectCalendar(name: "Standard")
        var r = Resource(uid: 1, name: "Crew")
        r.costRateTables = [[PayRate(standardPerHour: 100)], [], [], [], []]
        p.resources = [r]
        var t = ProjectTask(uid: 1, name: "Work")
        t.durationDays = 10
        t.rowID = 1
        p.tasks = [t]
        p.assignments = [Assignment(taskUID: 1, resourceUID: 1)]
        try Scheduler.schedule(&p)
        p.setBaseline(slot: 0)
        p.statusDate = d(6, 17)
        return p
    }

    /// 8 000 of baseline cost, 4 000 planned by the status date and 2 400 earned
    /// at 30 %, against 3 000 spent.
    func testTaskEarnedValueAtTheStatusDate() throws {
        var p = try plan()
        p.tasks[0].percentComplete = 30
        p.tasks[0].actualCost = 3_000
        let ev = try XCTUnwrap(p.earnedValue(uid: 1))

        XCTAssertEqual(ev.bac, 8_000, accuracy: 0.001)
        XCTAssertEqual(ev.bcws, 4_000, accuracy: 0.001)
        XCTAssertEqual(ev.bcwp, 2_400, accuracy: 0.001)
        XCTAssertEqual(ev.acwp, 3_000, accuracy: 0.001)
        XCTAssertEqual(ev.sv, -1_600, accuracy: 0.001)
        XCTAssertEqual(ev.cv, -600, accuracy: 0.001)
        XCTAssertEqual(ev.svPercent, -40, accuracy: 0.001)
        XCTAssertEqual(ev.cvPercent, -25, accuracy: 0.001)
        XCTAssertEqual(ev.spi, 0.6, accuracy: 0.0001)
        XCTAssertEqual(ev.cpi, 0.8, accuracy: 0.0001)
        // 3 000 + (8 000 - 2 400) / 0.8 = 10 000.
        XCTAssertEqual(ev.eac, 10_000, accuracy: 0.001)
        XCTAssertEqual(ev.vac, -2_000, accuracy: 0.001)
        // (8 000 - 2 400) / (8 000 - 3 000) = 1.12.
        XCTAssertEqual(ev.tcpi, 1.12, accuracy: 0.0001)

        XCTAssertEqual(p.earnedValue, ev)
    }

    /// A task with a baseline but no progress has no CPI to project from, so
    /// its remaining budget is the whole baseline: EAC is BAC and VAC is 0.
    func testNoProgressAtTheStatusDate() throws {
        let p = try plan()
        let ev = try XCTUnwrap(p.earnedValue(uid: 1))

        XCTAssertEqual(ev.bcws, 4_000, accuracy: 0.001)
        XCTAssertEqual(ev.bcwp, 0, accuracy: 0.001)
        XCTAssertEqual(ev.acwp, 0, accuracy: 0.001)
        XCTAssertEqual(ev.sv, -4_000, accuracy: 0.001)
        XCTAssertEqual(ev.cv, 0, accuracy: 0.001)
        XCTAssertEqual(ev.svPercent, -100, accuracy: 0.001)
        XCTAssertEqual(ev.cvPercent, 0, accuracy: 0.001)
        XCTAssertEqual(ev.cpi, 0, accuracy: 0.0001)
        XCTAssertEqual(ev.spi, 0, accuracy: 0.0001)
        XCTAssertEqual(ev.eac, 8_000, accuracy: 0.001)
        XCTAssertEqual(ev.vac, 0, accuracy: 0.001)
        XCTAssertEqual(ev.tcpi, 1, accuracy: 0.0001)
    }

    /// The task's method overrides the plan's default: at Physical % Complete
    /// 40, BCWP is 3 200 even though % Complete is 30.
    func testPhysicalPercentCompleteIsEarnedValue() throws {
        var p = try plan()
        p.tasks[0].percentComplete = 30
        p.tasks[0].earnedValueMethod = .physicalPercentComplete
        p.tasks[0].physicalPercentComplete = 40
        p.tasks[0].actualCost = 3_000
        let ev = try XCTUnwrap(p.earnedValue(uid: 1))

        XCTAssertEqual(ev.bcwp, 3_200, accuracy: 0.001)
        XCTAssertEqual(ev.sv, -800, accuracy: 0.001)
        XCTAssertEqual(ev.cv, 200, accuracy: 0.001)
        XCTAssertEqual(ev.svPercent, -20, accuracy: 0.001)
        XCTAssertEqual(ev.cvPercent, 6.25, accuracy: 0.001)
        XCTAssertEqual(ev.spi, 0.8, accuracy: 0.0001)
        XCTAssertEqual(ev.cpi, 3_200.0 / 3_000, accuracy: 0.0001)
        // 3 000 + (8 000 - 3 200) / (3 200 / 3 000) = 7 500.
        XCTAssertEqual(ev.eac, 7_500, accuracy: 0.001)
        XCTAssertEqual(ev.vac, 500, accuracy: 0.001)
        // (8 000 - 3 200) / (8 000 - 3 000) = 0.96.
        XCTAssertEqual(ev.tcpi, 0.96, accuracy: 0.0001)
    }

    /// A task with no method of its own follows the plan's default: Physical
    /// % Complete on the plan makes BCWP use Physical % Complete 40 too.
    func testPlanDefaultEarnedValueMethod() throws {
        var p = try plan()
        p.options.earnedValueMethod = .physicalPercentComplete
        p.tasks[0].percentComplete = 30
        p.tasks[0].physicalPercentComplete = 40
        let ev = try XCTUnwrap(p.earnedValue(uid: 1))

        XCTAssertEqual(ev.bcwp, 3_200, accuracy: 0.001)
        XCTAssertNil(p.tasks[0].earnedValueMethod)
    }

    /// A summary adds up its children: A (five days, 50 %, 2 500 spent) and B
    /// (five days after it, 20 %, 1 000 spent). Both have a CPI of 0.8, so
    /// their EACs add to the same figure the summary's totals give.
    func testSummaryRollsUpItsChildren() throws {
        var p = Project(title: "Earned Value", start: d(2, 8))
        p.calendar = ProjectCalendar(name: "Standard")
        var r = Resource(uid: 1, name: "Crew")
        r.costRateTables = [[PayRate(standardPerHour: 100)], [], [], [], []]
        p.resources = [r]
        func task(_ uid: Int, _ name: String, _ days: Double, _ level: Int) -> ProjectTask {
            var t = ProjectTask(uid: uid, name: name)
            t.durationDays = days
            t.outlineLevel = level
            t.rowID = uid
            return t
        }
        p.tasks = [task(1, "Phase", 0, 1), task(2, "A", 5, 2), task(3, "B", 5, 2)]
        p.normalizeOutline()
        p.relations = [Relation(predUID: 2, succUID: 3)]
        p.assignments = [Assignment(taskUID: 2, resourceUID: 1), Assignment(taskUID: 3, resourceUID: 1)]
        try Scheduler.schedule(&p)
        p.setBaseline(slot: 0)
        p.statusDate = d(6, 17)
        p.tasks[1].percentComplete = 50
        p.tasks[1].actualCost = 2_500
        p.tasks[2].percentComplete = 20
        p.tasks[2].actualCost = 1_000

        let ev = try XCTUnwrap(p.earnedValue(uid: 1))
        XCTAssertEqual(ev.bac, 8_000, accuracy: 0.001)
        XCTAssertEqual(ev.bcws, 4_000, accuracy: 0.001)
        XCTAssertEqual(ev.bcwp, 2_800, accuracy: 0.001)
        XCTAssertEqual(ev.acwp, 3_500, accuracy: 0.001)
        XCTAssertEqual(ev.sv, -1_200, accuracy: 0.001)
        XCTAssertEqual(ev.cv, -700, accuracy: 0.001)
        XCTAssertEqual(ev.svPercent, -30, accuracy: 0.001)
        XCTAssertEqual(ev.cvPercent, -25, accuracy: 0.001)
        XCTAssertEqual(ev.spi, 0.7, accuracy: 0.0001)
        XCTAssertEqual(ev.cpi, 0.8, accuracy: 0.0001)
        // The children's EACs, 5 000 each.
        XCTAssertEqual(ev.eac, 10_000, accuracy: 0.001)
        XCTAssertEqual(ev.vac, -2_000, accuracy: 0.001)
        // (8 000 - 2 800) / (8 000 - 3 500).
        XCTAssertEqual(ev.tcpi, 5_200.0 / 4_500, accuracy: 0.0001)

        XCTAssertEqual(p.earnedValue, ev)
        XCTAssertEqual(p.earnedValue(of: p.tasks[0]), ev)
    }

    /// An assignment carries its own baseline cost and actual cost, and the
    /// task's progress.
    func testAssignmentEarnedValue() throws {
        var p = try plan()
        p.tasks[0].percentComplete = 30
        p.tasks[0].actualCost = 3_000
        p.assignments[0].actualCost = 3_000
        let ev = p.earnedValue(of: p.assignments[0])

        XCTAssertEqual(ev.bac, 8_000, accuracy: 0.001)
        XCTAssertEqual(ev.bcws, 4_000, accuracy: 0.001)
        XCTAssertEqual(ev.bcwp, 2_400, accuracy: 0.001)
        XCTAssertEqual(ev.acwp, 3_000, accuracy: 0.001)
        XCTAssertEqual(ev.eac, 10_000, accuracy: 0.001)
        XCTAssertEqual(ev.tcpi, 1.12, accuracy: 0.0001)
    }

    /// The plan's earned value baseline selects Baseline1, not Baseline: the
    /// same dates at 200 a hour give 16 000 of BAC and 8 000 of BCWS.
    func testEarnedValueBaselineSelectsTheSlot() throws {
        var p = try plan()
        p.resources[0].costRateTables[0][0].standardPerHour = 200
        p.setBaseline(slot: 1)
        p.options.earnedValueBaseline = 1
        p.tasks[0].percentComplete = 30
        p.tasks[0].actualCost = 3_000
        let ev = try XCTUnwrap(p.earnedValue(uid: 1))

        XCTAssertEqual(ev.bac, 16_000, accuracy: 0.001)
        XCTAssertEqual(ev.bcws, 8_000, accuracy: 0.001)
        XCTAssertEqual(ev.bcwp, 4_800, accuracy: 0.001)
        XCTAssertEqual(ev.sv, -3_200, accuracy: 0.001)
        XCTAssertEqual(ev.cv, 1_800, accuracy: 0.001)
        XCTAssertEqual(ev.cpi, 1.6, accuracy: 0.0001)
        XCTAssertEqual(ev.spi, 0.6, accuracy: 0.0001)
        XCTAssertEqual(ev.eac, 10_000, accuracy: 0.001)
        XCTAssertEqual(ev.vac, 6_000, accuracy: 0.001)
        XCTAssertEqual(ev.tcpi, 11_200.0 / 13_000, accuracy: 0.0001)
    }

    /// Without a baseline every figure is zero, whatever the progress says.
    func testNoBaselineIsAllZero() throws {
        var p = Project(title: "No baseline", start: d(2, 8))
        p.calendar = ProjectCalendar(name: "Standard")
        var t = ProjectTask(uid: 1, name: "Work")
        t.durationDays = 10
        t.rowID = 1
        p.tasks = [t]
        try Scheduler.schedule(&p)
        p.statusDate = d(6, 17)
        p.tasks[0].percentComplete = 50

        let ev = try XCTUnwrap(p.earnedValue(uid: 1))
        XCTAssertEqual(ev, .zero)
        XCTAssertEqual(p.earnedValue, .zero)
    }
}

/// Earned value against the plans Microsoft Project saved for issue #1146.
/// `lab.ps1` builds each scenario in Project and prints its figures; the
/// plans and `project-results.txt` sit next to it in `Tests/Files/EarnedValue`.
/// Every printed figure of every task, the project summary and (for
/// `ev-assignment`) the assignment is compared with MPPKit's answer. A
/// scenario the lab did not save is a skip with the reason, never a pass.
final class EarnedValueProjectTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private var directory: URL { Self.root.appendingPathComponent("Tests/Files/EarnedValue") }

    /// One row of `project-results.txt`: the eleven figures Project printed, as
    /// numbers, with a nil for a figure the COM property did not answer.
    private struct Figures {
        var id: Int
        var name: String
        var bcws: Double?
        var bcwp: Double?
        var acwp: Double?
        var sv: Double?
        var cv: Double?
        var cpi: Double?
        var spi: Double?
        var eac: Double?
        var vac: Double?
        var tcpi: Double?
        var bac: Double?
    }

    private struct OracleBlock {
        var tasks: [Int: Figures] = [:]
        var project: Figures?
        var assignment: Figures?
        var failure: String?
    }

    private lazy var oracle: [String: OracleBlock] = parseOracle()

    private func parseOracle() -> [String: OracleBlock] {
        var out: [String: OracleBlock] = [:]
        let url = directory.appendingPathComponent("project-results.txt")
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return out }
        var scenario = ""
        var block = OracleBlock()
        func save() {
            guard !scenario.isEmpty else { return }
            out[scenario] = block
        }
        for raw in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let line = String(raw).trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("== ") && line.hasSuffix(" ==") {
                save()
                scenario = String(line.dropFirst(3).dropLast(3))
                block = OracleBlock()
                continue
            }
            guard !scenario.isEmpty else { continue }
            if let r = line.range(of: " : FAILED ") {
                block.failure = String(line[r.upperBound...])
            } else if line.hasPrefix("project: ") {
                block.project = figures(fields(String(line.dropFirst("project: ".count))))
            } else if line.hasPrefix("assignment: ") {
                block.assignment = figures(fields(String(line.dropFirst("assignment: ".count))))
            } else if let first = line.first, first.isNumber {
                if let f = figures(fields(line)) { block.tasks[f.id] = f }
            }
        }
        save()
        return out
    }

    private func fields(_ line: String) -> [String] {
        line.split(separator: "|", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    /// `ID | Name | BCWS | BCWP | ACWP | SV | CV | CPI | SPI | EAC | VAC |
    /// TCPI | BAC`, as `lab.ps1` prints it.
    private func figures(_ f: [String]) -> Figures? {
        guard f.count >= 3, let id = Int(f[0]) else { return nil }
        let values = Array(f.dropFirst(2))
        func value(_ i: Int) -> Double? { i < values.count ? number(values[i]) : nil }
        return Figures(id: id, name: f[1], bcws: value(0), bcwp: value(1), acwp: value(2),
                       sv: value(3), cv: value(4), cpi: value(5), spi: value(6),
                       eac: value(7), vac: value(8), tcpi: value(9), bac: value(10))
    }

    /// Project prints with the machine's locale: accept a comma decimal and a
    /// thousands separator, and an amount no separator at all.
    private func number(_ text: String) -> Double? {
        var s = text.filter { $0.isNumber || $0 == "." || $0 == "," || $0 == "-" || $0 == "+" }
        guard s.contains(where: { $0.isNumber }) else { return nil }
        let dot = s.lastIndex(of: ".")
        let comma = s.lastIndex(of: ",")
        let decimal: String.Index?
        if dot != nil && comma != nil { decimal = dot! > comma! ? dot : comma }
        else { decimal = dot ?? comma }
        guard let decimal else { return Double(s) }
        let separator = s[decimal]
        let tail = s[s.index(after: decimal)...]
        // "4,000" is a thousands separator, not three decimals.
        if tail.count == 3 && tail.allSatisfy({ $0.isNumber }) && s[..<decimal].contains(where: { $0.isNumber }) {
            s.remove(at: decimal)
            s = s.replacingOccurrences(of: ",", with: "").replacingOccurrences(of: ".", with: "")
            return Double(s)
        }
        if separator == "," {
            s = s.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".")
        } else {
            s = s.replacingOccurrences(of: ",", with: "")
        }
        return Double(s)
    }

    private func check(_ got: Double, _ want: Double?, _ label: String,
                       _ file: StaticString, _ line: UInt) {
        guard let want else { return }
        let accuracy = max(0.01, abs(want) * 1e-6)
        XCTAssertEqual(got, want, accuracy: accuracy, label, file: file, line: line)
    }

    private func assertFigures(_ got: EarnedValue, _ want: Figures, _ label: String,
                               file: StaticString = #filePath, line: UInt = #line) {
        let printed = [want.bcws, want.bcwp, want.acwp, want.sv, want.cv, want.cpi,
                       want.spi, want.eac, want.vac, want.tcpi, want.bac].compactMap { $0 }
        XCTAssertFalse(printed.isEmpty, "\(label): no figures in project-results.txt",
                       file: file, line: line)
        check(got.bcws, want.bcws, "\(label) BCWS", file, line)
        check(got.bcwp, want.bcwp, "\(label) BCWP", file, line)
        check(got.acwp, want.acwp, "\(label) ACWP", file, line)
        check(got.sv, want.sv, "\(label) SV", file, line)
        check(got.cv, want.cv, "\(label) CV", file, line)
        check(got.cpi, want.cpi, "\(label) CPI", file, line)
        check(got.spi, want.spi, "\(label) SPI", file, line)
        check(got.eac, want.eac, "\(label) EAC", file, line)
        check(got.vac, want.vac, "\(label) VAC", file, line)
        check(got.tcpi, want.tcpi, "\(label) TCPI", file, line)
        check(got.bac, want.bac, "\(label) BAC", file, line)
    }

    /// Read the plan Project saved, recompute every row MPPKit knows and
    /// compare it with the figures Project printed for that scenario.
    private func assertScenario(_ name: String,
                                file: StaticString = #filePath, line: UInt = #line) throws {
        let block = oracle[name] ?? OracleBlock()
        if let failure = block.failure {
            throw XCTSkip("\(name) failed in the lab: \(failure)")
        }
        guard block.project != nil || !block.tasks.isEmpty else {
            throw XCTSkip("\(name) has no figures in project-results.txt — run Tests/Files/EarnedValue/lab.ps1")
        }
        let url = directory.appendingPathComponent("\(name).mpp")
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw XCTSkip("no \(name).mpp — run Tests/Files/EarnedValue/lab.ps1")
        }
        let p = try MPP14File(path: url.path).readProject()

        let rows = p.tasks.filter { $0.rowID > 0 }
        XCTAssertEqual(block.tasks.count, rows.count, "\(name): task count",
                       file: file, line: line)
        for (id, want) in block.tasks.sorted(by: { $0.key < $1.key }) {
            guard let task = rows.first(where: { $0.rowID == id }) else {
                XCTFail("\(name): no task with ID \(id)", file: file, line: line)
                continue
            }
            assertFigures(p.earnedValue(of: task), want, "\(name): task \(id) \(task.name)",
                          file: file, line: line)
        }
        if let want = block.project {
            assertFigures(p.earnedValue, want, "\(name): project summary", file: file, line: line)
        }
        if let want = block.assignment {
            guard let a = p.assignments.first(where: {
                $0.taskUID == want.id && p.resource(uid: $0.resourceUID)?.name == want.name
            }) else {
                XCTFail("\(name): no assignment of \(want.name) to task \(want.id)",
                        file: file, line: line)
                return
            }
            assertFigures(p.earnedValue(of: a), want, "\(name): assignment \(want.name)",
                          file: file, line: line)
        }
    }

    func testPercent0() throws { try assertScenario("ev-percent-0") }
    func testPercent30() throws { try assertScenario("ev-percent-30") }
    func testPercent50() throws { try assertScenario("ev-percent-50") }
    func testPercent70() throws { try assertScenario("ev-percent-70") }
    func testPhysical40() throws { try assertScenario("ev-physical-40") }
    func testSummary() throws { try assertScenario("ev-summary") }
    func testAssignment() throws { try assertScenario("ev-assignment") }
    func testBaseline1() throws { try assertScenario("ev-baseline-1") }
}
