// MPPKit: Microsoft Project (.mpp) files in Swift
// Copyright (C) 2026 Henrik Petersen
//
// This program is free software: you can redistribute it and/or modify it
// under the terms of the GNU Affero General Public License version 3 as
// published by the Free Software Foundation. It is distributed WITHOUT ANY
// WARRANTY; see the LICENSE file for details. https://mppstudio.com
//
// SPDX-License-Identifier: AGPL-3.0-only

@testable import MPP14
import XCTest
import Foundation
import MPPKit

/// Recurring tasks against the plans Microsoft Project saved for issue #28
/// (roadmap #1146). `lab.ps1` builds one pattern per scenario in Project and
/// prints every task's dates, duration, recurring and summary flags, constraint
/// and priority; the plans, the script and `project-results.txt` sit next to
/// each other in `Tests/Files/Recurring`. Each printed row is compared with the
/// plan MPPKit reads, and the pattern is regenerated to compare with both. A
/// scenario the lab did not save is a skip with the reason, never a pass.
final class RecurringProjectTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private var directory: URL { Self.root.appendingPathComponent("Tests/Files/Recurring") }

    /// One `t:` row of `project-results.txt`.
    private struct OracleTask {
        let id: Int
        let name: String
        let level: Int
        let start: Date?
        let finish: Date?
        let durationMinutes: Double?
        let recurring: Bool
        let summary: Bool
        let constraint: String
        let constraintDate: Date?
        let priority: Int
    }

    private struct OracleBlock {
        var tasks: [Int: OracleTask] = [:]
        var failure: String?
    }

    private lazy var oracle: [String: OracleBlock] = parseOracle()

    /// The script was run unattended and stopped in the Recurring Task dialog,
    /// which left a `TIMEOUT` line and no plans.
    private lazy var timedOut: Bool = {
        guard let text = try? String(contentsOf: directory.appendingPathComponent("project-results.txt"),
                                     encoding: .utf8) else { return false }
        return text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            .contains { $0.trimmingCharacters(in: .whitespacesAndNewlines) == "TIMEOUT" }
    }()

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
            } else if line.hasPrefix("t ") {
                let f = line.dropFirst(2).split(separator: "|", omittingEmptySubsequences: false)
                    .map { String($0).trimmingCharacters(in: .whitespaces) }
                guard f.count >= 11, let id = Int(f[0]), let level = Int(f[2]),
                      let priority = Int(f[10]) else { continue }
                block.tasks[id] = OracleTask(
                    id: id, name: f[1], level: level, start: date(f[3]), finish: date(f[4]),
                    durationMinutes: Double(f[5]), recurring: boolean(f[6]),
                    summary: boolean(f[7]), constraint: constraintName(f[8]),
                    constraintDate: date(f[9]), priority: priority)
            }
        }
        save()
        return out
    }

    private func boolean(_ text: String) -> Bool {
        text.lowercased() == "true"
    }

    /// Project's `PjConstraint` values, which differ from the file's own order:
    /// 2 is start-no-earlier-than.
    private func constraintName(_ text: String) -> String {
        switch text.trimmingCharacters(in: .whitespaces).lowercased() {
        case "0", "asap": return "ASAP"
        case "1", "alap": return "ALAP"
        case "2", "snet": return "SNET"
        case "3", "snlt": return "SNLT"
        case "4", "fnet": return "FNET"
        case "5", "fnlt": return "FNLT"
        case "6", "mso": return "MSO"
        case "7", "mfo": return "MFO"
        default: return text.uppercased()
        }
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

    /// The pattern each scenario's `lab.ps1` call asks Project for. The values
    /// the dialog's radio buttons choose (end after three occurrences, end by
    /// date) are checked on the plan, not here.
    private struct ExpectedPattern {
        var frequency: RecurrenceFrequency
        var interval: Int = 1
        var start: String
        var workingDaysOnly: Bool = false
        var weeklyDays: Set<Int> = []
        var relative: Bool = false
        var dayNumber: Int? = nil
        var dayOfWeek: Int? = nil
        var monthNumber: Int? = nil
        var durations: Double = 0.125
        var units: String = "h"

        func check(_ pattern: RecurrencePattern, _ name: String,
                   file: StaticString = #filePath, line: UInt = #line) {
            XCTAssertEqual(pattern.frequency, frequency, "\(name): frequency", file: file, line: line)
            XCTAssertEqual(pattern.interval, interval, "\(name): interval", file: file, line: line)
            XCTAssertEqual(MPPTime.iso(pattern.start), start, "\(name): start", file: file, line: line)
            XCTAssertEqual(pattern.workingDaysOnly, workingDaysOnly,
                           "\(name): working days only", file: file, line: line)
            XCTAssertEqual(pattern.weeklyDays, weeklyDays, "\(name): weekly days", file: file, line: line)
            XCTAssertEqual(pattern.relative, relative, "\(name): relative", file: file, line: line)
            if let dayNumber {
                XCTAssertEqual(pattern.dayNumber, dayNumber, "\(name): day number", file: file, line: line)
            }
            if let dayOfWeek {
                XCTAssertEqual(pattern.dayOfWeek, dayOfWeek, "\(name): weekday", file: file, line: line)
            }
            if let monthNumber {
                XCTAssertEqual(pattern.monthNumber, monthNumber, "\(name): month", file: file, line: line)
            }
            XCTAssertEqual(pattern.occurrences, 3, "\(name): occurrences", file: file, line: line)
            XCTAssertEqual(pattern.durationDays, durations, accuracy: 0.0001,
                           "\(name): duration", file: file, line: line)
            XCTAssertEqual(pattern.durationUnits, units, "\(name): duration units", file: file, line: line)
        }
    }

    /// Read the plan Project saved, compare every printed row with it, and
    /// regenerate the pattern to check the summary and each occurrence again.
    private func assertScenario(_ name: String, pattern expected: ExpectedPattern,
                                occurrenceDays: [String],
                                file: StaticString = #filePath, line: UInt = #line) throws {
        if timedOut {
            throw XCTSkip("\(name): the lab timed out in the Recurring Task dialog and saved no plan — see Tests/Files/Recurring/lab.md")
        }
        let block = oracle[name] ?? OracleBlock()
        if let failure = block.failure {
            throw XCTSkip("\(name) failed in the lab: \(failure)")
        }
        guard !block.tasks.isEmpty else {
            throw XCTSkip("\(name) has no rows in project-results.txt — run Tests/Files/Recurring/lab.ps1")
        }
        let url = directory.appendingPathComponent("\(name).mpp")
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw XCTSkip("no \(name).mpp — run Tests/Files/Recurring/lab.ps1")
        }
        let project = try MPP14File(path: url.path).readProject()

        let summaries = project.tasks.filter { $0.recurrence != nil }
        XCTAssertEqual(summaries.count, 1, "\(name): recurring summaries", file: file, line: line)
        let summary = try XCTUnwrap(summaries.first, "\(name): no recurring summary", file: file, line: line)
        let pattern = try XCTUnwrap(summary.recurrence, "\(name): no pattern", file: file, line: line)
        expected.check(pattern, name, file: file, line: line)

        let rows = project.tasks.filter { $0.rowID > 0 }
        XCTAssertEqual(rows.count, block.tasks.count, "\(name): task count", file: file, line: line)
        for (id, want) in block.tasks.sorted(by: { $0.key < $1.key }) {
            guard let task = rows.first(where: { $0.rowID == id }) else {
                XCTFail("\(name): no task with ID \(id)", file: file, line: line)
                continue
            }
            assertSame(task, want, name, minutesPerDay: project.minutesPerDay,
                       file: file, line: line)
        }

        // The same pattern from the model: the summary and its occurrences
        // must be what Project saved and printed.
        var generated = Project(title: "Generated", start: summary.start ?? pattern.start)
        generated.calendar = project.calendar
        generated.minutesPerDay = project.minutesPerDay
        generated.defaultStartTime = project.defaultStartTime
        let uid = generated.addRecurringTask(name: summary.name,
                                             duration: pattern.durationDays, pattern: pattern)
        let gotSummary = try XCTUnwrap(generated.task(uid: uid), "\(name): generated summary",
                                       file: file, line: line)
        let printedSummary = try XCTUnwrap(block.tasks[summary.rowID], "\(name): printed summary",
                                           file: file, line: line)
        XCTAssertEqual(gotSummary.start, summary.start, "\(name): summary start",
                       file: file, line: line)
        XCTAssertEqual(gotSummary.finish, summary.finish, "\(name): summary finish",
                       file: file, line: line)
        XCTAssertEqual(gotSummary.durationDays, summary.durationDays, accuracy: 0.0001,
                       "\(name): summary duration", file: file, line: line)
        XCTAssertEqual(gotSummary.durationUnits, summary.durationUnits,
                       "\(name): summary duration units", file: file, line: line)
        XCTAssertEqual(gotSummary.milestone, summary.milestone,
                       "\(name): summary milestone", file: file, line: line)
        XCTAssertEqual(gotSummary.summary, summary.summary,
                       "\(name): summary flag", file: file, line: line)
        XCTAssertEqual(gotSummary.priority, summary.priority,
                       "\(name): summary priority", file: file, line: line)
        if let minutes = printedSummary.durationMinutes {
            XCTAssertEqual(gotSummary.durationDays * Double(generated.minutesPerDay),
                           minutes, accuracy: 0.5,
                           "\(name): summary printed duration", file: file, line: line)
        }
        XCTAssertTrue(printedSummary.recurring, "\(name): printed summary recurring", file: file, line: line)
        XCTAssertTrue(printedSummary.summary, "\(name): printed summary flag", file: file, line: line)

        let made = generated.tasks.filter { $0.parentUID == uid }
        let actual = project.tasks.filter { $0.parentUID == summary.uid }
        // Project's IDs run in outline order: the summary's occurrences are
        // the rows after it, up to the next row at its level or above.
        var printed: [OracleTask] = []
        for task in block.tasks.values.sorted(by: { $0.id < $1.id }) where task.id > printedSummary.id {
            if task.level <= printedSummary.level { break }
            printed.append(task)
        }
        XCTAssertEqual(made.count, actual.count, "\(name): occurrence count", file: file, line: line)
        XCTAssertEqual(made.count, printed.count, "\(name): printed occurrence count", file: file, line: line)
        XCTAssertEqual(made.map { $0.start.map(MPPTime.iso) ?? "" }, occurrenceDays,
                       "\(name): occurrence days", file: file, line: line)
        for (mine, was) in zip(made, actual) {
            XCTAssertEqual(mine.name, was.name, "\(name): occurrence name", file: file, line: line)
            XCTAssertEqual(mine.start, was.start, "\(name): \(was.name) start", file: file, line: line)
            XCTAssertEqual(mine.finish, was.finish, "\(name): \(was.name) finish", file: file, line: line)
            XCTAssertEqual(mine.constraint, was.constraint, "\(name): \(was.name) constraint",
                           file: file, line: line)
            XCTAssertEqual(mine.constraintDate, was.constraintDate,
                           "\(name): \(was.name) constraint date", file: file, line: line)
            XCTAssertEqual(mine.priority, was.priority, "\(name): \(was.name) priority",
                           file: file, line: line)
            XCTAssertEqual(mine.durationUnits, was.durationUnits,
                           "\(name): \(was.name) duration units", file: file, line: line)
            XCTAssertEqual(mine.durationDays, was.durationDays, accuracy: 0.0001,
                           "\(name): \(was.name) duration", file: file, line: line)
            XCTAssertEqual(mine.milestone, was.milestone,
                           "\(name): \(was.name) milestone", file: file, line: line)
            XCTAssertEqual(mine.summary, was.summary,
                           "\(name): \(was.name) summary", file: file, line: line)
        }
        for (mine, want) in zip(made, printed) {
            XCTAssertEqual(mine.name, want.name, "\(name): printed \(want.name) name",
                           file: file, line: line)
            XCTAssertEqual(mine.start, want.start, "\(name): printed \(want.name) start",
                           file: file, line: line)
            XCTAssertEqual(mine.finish, want.finish, "\(name): printed \(want.name) finish",
                           file: file, line: line)
            XCTAssertEqual((mine.constraint ?? "ASAP"), want.constraint,
                           "\(name): printed \(want.name) constraint", file: file, line: line)
            XCTAssertEqual(mine.constraintDate, want.constraintDate,
                           "\(name): printed \(want.name) constraint date", file: file, line: line)
            XCTAssertEqual(mine.priority, want.priority, "\(name): printed \(want.name) priority",
                           file: file, line: line)
            XCTAssertEqual(mine.recurring, want.recurring,
                           "\(name): printed \(want.name) recurring", file: file, line: line)
            XCTAssertEqual(mine.summary, want.summary,
                           "\(name): printed \(want.name) summary", file: file, line: line)
            if let minutes = want.durationMinutes {
                XCTAssertEqual(mine.durationDays * Double(generated.minutesPerDay), minutes,
                               accuracy: 0.5, "\(name): printed \(want.name) duration",
                               file: file, line: line)
            }
        }
    }

    private func assertSame(_ task: ProjectTask, _ want: OracleTask, _ name: String,
                            minutesPerDay: Int,
                            file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(task.name, want.name, "\(name): task \(want.id) name", file: file, line: line)
        XCTAssertEqual(task.start, want.start, "\(name): task \(want.id) start", file: file, line: line)
        XCTAssertEqual(task.finish, want.finish, "\(name): task \(want.id) finish", file: file, line: line)
        XCTAssertEqual((task.constraint ?? "ASAP"), want.constraint,
                       "\(name): task \(want.id) constraint", file: file, line: line)
        XCTAssertEqual(task.constraintDate, want.constraintDate,
                       "\(name): task \(want.id) constraint date", file: file, line: line)
        XCTAssertEqual(task.priority, want.priority, "\(name): task \(want.id) priority",
                       file: file, line: line)
        XCTAssertEqual(task.recurring, want.recurring, "\(name): task \(want.id) recurring",
                       file: file, line: line)
        XCTAssertEqual(task.summary, want.summary, "\(name): task \(want.id) summary",
                       file: file, line: line)
        XCTAssertEqual(task.outlineLevel, want.level, "\(name): task \(want.id) level",
                       file: file, line: line)
        if let minutes = want.durationMinutes {
            XCTAssertEqual(task.durationDays * Double(minutesPerDay), minutes,
                           accuracy: 0.5, "\(name): task \(want.id) duration", file: file, line: line)
        }
    }

    func testDailyEveryDay() throws {
        try assertScenario(
            "daily-every-day",
            pattern: ExpectedPattern(frequency: .daily, start: "2027-01-04"),
            occurrenceDays: ["2027-01-04", "2027-01-05", "2027-01-06"])
    }

    func testDailyEveryOtherWorkday() throws {
        try assertScenario(
            "daily-every-other-workday",
            pattern: ExpectedPattern(frequency: .daily, interval: 2, start: "2027-01-02",
                                     workingDaysOnly: true),
            occurrenceDays: ["2027-01-04", "2027-01-06", "2027-01-08"])
    }

    func testWeeklyMondayWednesdayFriday() throws {
        try assertScenario(
            "weekly-mon-wed-fri",
            pattern: ExpectedPattern(frequency: .weekly, start: "2027-01-02",
                                     weeklyDays: [2, 4, 6]),
            occurrenceDays: ["2027-01-04", "2027-01-06", "2027-01-08"])
    }

    func testMonthlyFifteenth() throws {
        try assertScenario(
            "monthly-15th",
            pattern: ExpectedPattern(frequency: .monthly, start: "2027-01-15", dayNumber: 15),
            occurrenceDays: ["2027-01-15", "2027-02-15", "2027-03-15"])
    }

    func testMonthlyThirdMonday() throws {
        try assertScenario(
            "monthly-third-monday",
            pattern: ExpectedPattern(frequency: .monthly, start: "2027-01-18",
                                     relative: true, dayNumber: 3, dayOfWeek: 2),
            occurrenceDays: ["2027-01-18", "2027-02-15", "2027-03-15"])
    }

    func testYearlyFifteenthJune() throws {
        try assertScenario(
            "yearly-15-june",
            pattern: ExpectedPattern(frequency: .yearly, start: "2027-06-15",
                                     dayNumber: 15, monthNumber: 6),
            occurrenceDays: ["2027-06-15", "2028-06-15", "2029-06-15"])
    }

    func testYearlyThirdMondayJune() throws {
        try assertScenario(
            "yearly-third-monday-june",
            pattern: ExpectedPattern(frequency: .yearly, start: "2027-06-15",
                                     relative: true, dayNumber: 3, dayOfWeek: 2,
                                     monthNumber: 6),
            occurrenceDays: ["2027-06-21", "2028-06-19", "2029-06-18"])
    }
}
