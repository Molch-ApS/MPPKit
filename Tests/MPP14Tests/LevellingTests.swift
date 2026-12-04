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

/// Resource levelling against the plans Microsoft Project saved for issue #28
/// (roadmap #1146 phase 1). Each scenario reads the plan Project saved before
/// levelling (`-a`), levels it with the options `lab-levelling.ps1` set, and
/// compares every task's dates and levelling delay and every resource's
/// overallocated flag with the `-b` plan and with `project-results.txt`.
final class LevellingTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private var directory: URL { Self.root.appendingPathComponent("Tests/Files/Levelling") }

    private func file(_ name: String) throws -> Project {
        try MPP14File(path: directory.appendingPathComponent(name).path).readProject()
    }

    // MARK: - Project's printed results

    private struct OracleTask {
        let id: Int
        let name: String
        let start: Date?
        let finish: Date?
        let delay: Double
    }

    private struct OracleResource {
        let name: String
        let overallocated: Bool
    }

    private struct OracleBlock {
        var tasks: [Int: OracleTask] = [:]
        var resources: [OracleResource] = []
    }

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
            guard !scenario.isEmpty, !block.isEmpty else { continue }
            if line.hasPrefix("t ") {
                let f = line.dropFirst(2).split(separator: "|", omittingEmptySubsequences: false)
                    .map { String($0).trimmingCharacters(in: .whitespaces) }
                guard f.count >= 6, let id = Int(f[0]) else { continue }
                let delay = Double(f[5].split(separator: " ").first.map(String.init) ?? "") ?? 0
                current.tasks[id] = OracleTask(id: id, name: f[1], start: date(f[2]),
                                               finish: date(f[3]), delay: delay)
            } else if line.hasPrefix("r ") {
                let f = line.dropFirst(2).split(separator: "|", omittingEmptySubsequences: false)
                    .map { String($0).trimmingCharacters(in: .whitespaces) }
                guard f.count >= 2 else { continue }
                current.resources.append(
                    OracleResource(name: f[0], overallocated: f[1].lowercased() == "true"))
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

    /// Compare a levelled plan with the `-b` plan Project saved and with the
    /// same block in `project-results.txt`. Every task and resource is checked,
    /// so a missing or extra row fails too.
    private func assertSame(_ levelled: Project, _ expected: Project,
                            scenario: String, block: String,
                            file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(levelled.tasks.count, expected.tasks.count, "\(scenario): task count",
                       file: file, line: line)
        let printed = oracle[scenario]?[block]
        XCTAssertNotNil(printed, "\(scenario): \(block) in project-results.txt", file: file, line: line)

        for want in expected.tasks {
            guard let got = levelled.task(uid: want.uid) else {
                XCTFail("\(scenario): task \(want.uid) \(want.name) is missing", file: file, line: line)
                continue
            }
            XCTAssertEqual(got.start, want.start, "\(scenario): \(want.name) start", file: file, line: line)
            XCTAssertEqual(got.finish, want.finish, "\(scenario): \(want.name) finish", file: file, line: line)
            XCTAssertEqual(got.levelingDelay, want.levelingDelay,
                           "\(scenario): \(want.name) levelling delay", file: file, line: line)
            XCTAssertEqual(got.preleveledStart, want.preleveledStart,
                           "\(scenario): \(want.name) preleveled start", file: file, line: line)
            XCTAssertEqual(got.preleveledFinish, want.preleveledFinish,
                           "\(scenario): \(want.name) preleveled finish", file: file, line: line)
            if let printedTask = printed?.tasks[want.rowID] {
                XCTAssertEqual(got.start, printedTask.start, "\(scenario): results \(want.name) start",
                               file: file, line: line)
                XCTAssertEqual(got.finish, printedTask.finish, "\(scenario): results \(want.name) finish",
                               file: file, line: line)
                XCTAssertEqual(got.levelingDelay, printedTask.delay,
                               "\(scenario): results \(want.name) delay", file: file, line: line)
            } else {
                XCTFail("\(scenario): results has no task \(want.rowID) \(want.name)", file: file, line: line)
            }
        }

        XCTAssertEqual(levelled.resources.count, expected.resources.count, "\(scenario): resource count",
                       file: file, line: line)
        for want in expected.resources {
            guard let got = levelled.resource(uid: want.uid) else {
                XCTFail("\(scenario): resource \(want.name) is missing", file: file, line: line)
                continue
            }
            let expectedOver = expected.isOverAllocated(want)
            XCTAssertEqual(levelled.isOverAllocated(got), expectedOver,
                           "\(scenario): \(want.name) overallocated", file: file, line: line)
            if let printedResource = printed?.resources.first(where: { $0.name == want.name }) {
                XCTAssertEqual(levelled.isOverAllocated(got), printedResource.overallocated,
                               "\(scenario): results \(want.name) overallocated", file: file, line: line)
            } else {
                XCTFail("\(scenario): results has no resource \(want.name)", file: file, line: line)
            }
        }

        XCTAssertEqual(levelled.levelFrom, expected.levelFrom, "\(scenario): level from", file: file, line: line)
        XCTAssertEqual(levelled.levelTo, expected.levelTo, "\(scenario): level to", file: file, line: line)
    }

    // MARK: - Scenarios

    private func options(_ change: (inout LevelingOptions) -> Void = { _ in }) -> LevelingOptions {
        var options = LevelingOptions()
        change(&options)
        return options
    }

    func testTwoParallel() throws {
        var plan = try file("two-parallel-a.mpp")
        try plan.levelResources()
        assertSame(plan, try file("two-parallel-b.mpp"), scenario: "two-parallel", block: "after")
    }

    func testOrderIDOnly() throws {
        var plan = try file("order-id-a.mpp")
        try plan.levelResources(options: options { $0.order = .idOnly })
        assertSame(plan, try file("order-id-b.mpp"), scenario: "order-id", block: "after")
    }

    func testOrderStandard() throws {
        var plan = try file("order-standard-a.mpp")
        try plan.levelResources(options: options { $0.order = .standard })
        assertSame(plan, try file("order-standard-b.mpp"), scenario: "order-standard", block: "after")
    }

    func testOrderPriorityStandard() throws {
        var plan = try file("order-priority-a.mpp")
        try plan.levelResources(options: options { $0.order = .priorityStandard })
        assertSame(plan, try file("order-priority-b.mpp"), scenario: "order-priority", block: "after")
    }

    func testWithinSlack() throws {
        var plan = try file("within-slack-a.mpp")
        try plan.levelResources(options: options { $0.levelWithinSlack = true })
        assertSame(plan, try file("within-slack-b.mpp"), scenario: "within-slack", block: "after")
    }

    func testCanSplitOnAndOff() throws {
        var split = try file("can-split-a.mpp")
        try split.levelResources(options: options { $0.canSplit = true })
        assertSame(split, try file("can-split-split.mpp"),
                   scenario: "can-split", block: "after (can split)")

        var noSplit = try file("can-split-a.mpp")
        try noSplit.levelResources(options: options { $0.canSplit = false })
        assertSame(noSplit, try file("can-split-nosplit.mpp"),
                   scenario: "can-split", block: "after (no split)")
    }

    /// The lab assigned X to a resource literally named "Ana,Ben", so no
    /// resource overlaps and both options leave the plan alone. It still checks
    /// that each option's saved plan comes through unchanged.
    func testIndividualAssignmentsOnAndOff() throws {
        var on = try file("individual-assignments-a.mpp")
        try on.levelResources(options: options { $0.levelIndividualAssignments = true })
        assertSame(on, try file("individual-assignments-on.mpp"),
                   scenario: "individual-assignments", block: "after (individual on)")

        var off = try file("individual-assignments-a.mpp")
        try off.levelResources(options: options { $0.levelIndividualAssignments = false })
        assertSame(off, try file("individual-assignments-off.mpp"),
                   scenario: "individual-assignments", block: "after (individual off)")
    }

    /// B's assignment is 100% on a resource whose Max Units is 50%. Project
    /// splits B into half-days (a 300-minute delay and two idle gaps); MPPKit
    /// delays whole tasks and does not create splits, so the dates differ.
    func testHalfTime() throws {
        // Linux XCTest has no XCTExpectFailure; there the known difference is a
        // skip rather than a silent pass. On Apple platforms it is expected.
        #if os(macOS)
        var plan = try file("half-time-b.mpp")
        try plan.levelResources()
        let expected = try file("half-time-c.mpp")
        XCTExpectFailure("Project splits an assignment above Max Units into half-day work; MPPKit does not create splits") {
            assertSame(plan, expected, scenario: "half-time", block: "after levelling")
        }
        #else
        throw XCTSkip("Linux XCTest lacks XCTExpectFailure; known difference: Project splits an assignment above Max Units into half-day work, MPPKit does not create splits")
        #endif
    }

    func testSummaryAndMilestone() throws {
        var plan = try file("summary-and-milestone-a.mpp")
        try plan.levelResources()
        assertSame(plan, try file("summary-and-milestone-b.mpp"),
                   scenario: "summary-and-milestone", block: "after")
    }

    func testClearRestoresTheDelays() throws {
        var plan = try file("clear-a.mpp")
        try plan.levelResources()
        assertSame(plan, try file("clear-b.mpp"), scenario: "clear", block: "after levelling")

        plan.clearLeveling()
        try Scheduler.schedule(&plan)
        assertSame(plan, try file("clear-c.mpp"), scenario: "clear", block: "after clear")
    }

    func testRange() throws {
        var plan = try file("range-a.mpp")
        try plan.levelResources(options: options {
            $0.from = MPPTime.date(2027, 1, 4)
            $0.to = MPPTime.date(2027, 1, 5, 17)
        })
        assertSame(plan, try file("range-b.mpp"),
                   scenario: "range", block: "after (range 4-5 Jan)")
    }
}
