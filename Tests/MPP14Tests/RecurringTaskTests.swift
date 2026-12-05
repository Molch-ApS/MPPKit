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

/// Recurring tasks: Project's own patterns read from a Project-saved plan,
/// the occurrences they make, and the same patterns written back.
final class RecurringTaskTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    /// `mpp14recurring.mpp` is MPXJ's recurring-task plan, one occurrence of
    /// each pattern Project supports. It is not in the repository; fetch it
    /// with `Tools/ci/fetch-corpus.sh`.
    private func corpus() throws -> [UInt8] {
        let dir = ProcessInfo.processInfo.environment["MPP_CORPUS"].map { URL(fileURLWithPath: $0) }
            ?? Self.root.appendingPathComponent("Corpus")
        let url = dir.appendingPathComponent("mpp14recurring.mpp")
        guard let data = try? Data(contentsOf: url) else {
            throw XCTSkip("no mpp14recurring.mpp in \(dir.path) — run Tools/ci/fetch-corpus.sh")
        }
        return [UInt8](data)
    }

    private func template() throws -> [UInt8] {
        [UInt8](try Data(contentsOf: Self.root.appendingPathComponent("Samples/Blank-Template.mpp")))
    }

    /// The values MPXJ's `MppRecurringTest` asserts and Project shows for the
    /// corpus plan.
    func testReadsProjectRecurringPatterns() throws {
        let project = try MPP14File(bytes: try corpus()).readProject()
        let recurring = project.tasks.filter { $0.recurrence != nil }
        XCTAssertEqual(recurring.map(\.name), [
            "Daily Every Day", "Daily Every Other Workday", "Weekly Every Week",
            "Monthly 15th of Every Month", "Monthly Third Monday of Every Month",
            "Yearly 15th June", "Yearly Third Monday of June",
        ])

        let daily = try XCTUnwrap(project.task(uid: 1)?.recurrence)
        XCTAssertEqual(daily.frequency, .daily)
        XCTAssertEqual(daily.interval, 1)
        XCTAssertFalse(daily.workingDaysOnly)
        XCTAssertTrue(daily.useEndDate)
        XCTAssertEqual(MPPTime.iso(daily.start), "2008-06-15")
        XCTAssertEqual(daily.finish.map(MPPTime.iso), "2008-06-16")
        XCTAssertEqual(daily.occurrences, 2)
        XCTAssertEqual(daily.durationDays, 0.125)
        XCTAssertEqual(daily.durationUnits, "h")

        let workdays = try XCTUnwrap(project.task(uid: 4)?.recurrence)
        XCTAssertEqual(workdays.frequency, .daily)
        XCTAssertEqual(workdays.interval, 2)
        XCTAssertTrue(workdays.workingDaysOnly)
        XCTAssertFalse(workdays.useEndDate)
        XCTAssertEqual(workdays.occurrences, 3)
        XCTAssertEqual(workdays.finish.map(MPPTime.iso), "2008-06-23")

        let weekly = try XCTUnwrap(project.task(uid: 10)?.recurrence)
        XCTAssertEqual(weekly.frequency, .weekly)
        XCTAssertEqual(weekly.weeklyDays, [2, 4, 6])   // Monday, Wednesday, Friday

        let monthlyAbsolute = try XCTUnwrap(project.task(uid: 16)?.recurrence)
        XCTAssertEqual(monthlyAbsolute.frequency, .monthly)
        XCTAssertFalse(monthlyAbsolute.relative)
        XCTAssertEqual(monthlyAbsolute.dayNumber, 15)

        let monthlyRelative = try XCTUnwrap(project.task(uid: 22)?.recurrence)
        XCTAssertEqual(monthlyRelative.frequency, .monthly)
        XCTAssertTrue(monthlyRelative.relative)
        XCTAssertEqual(monthlyRelative.dayNumber, 3)
        XCTAssertEqual(monthlyRelative.dayOfWeek, 2)    // Monday

        let yearlyAbsolute = try XCTUnwrap(project.task(uid: 28)?.recurrence)
        XCTAssertEqual(yearlyAbsolute.frequency, .yearly)
        XCTAssertFalse(yearlyAbsolute.relative)
        XCTAssertEqual(yearlyAbsolute.dayNumber, 15)
        XCTAssertEqual(yearlyAbsolute.monthNumber, 6)

        let yearlyRelative = try XCTUnwrap(project.task(uid: 34)?.recurrence)
        XCTAssertEqual(yearlyRelative.frequency, .yearly)
        XCTAssertTrue(yearlyRelative.relative)
        XCTAssertEqual(yearlyRelative.dayNumber, 3)
        XCTAssertEqual(yearlyRelative.dayOfWeek, 2)
        XCTAssertEqual(yearlyRelative.monthNumber, 6)
    }

    /// The occurrences of every pattern are the dates Project made for them:
    /// a non-working nominal day moves to the next working moment while its
    /// start-no-earlier-than stays on the nominal day. The summary Project
    /// rolled up from them and every occurrence field the model carries are
    /// checked too.
    func testOccurrencesMatchProject() throws {
        let project = try MPP14File(bytes: try corpus()).readProject()
        for summary in project.tasks where summary.recurrence != nil {
            let pattern = try XCTUnwrap(summary.recurrence)
            let actual = project.tasks.filter { $0.parentUID == summary.uid }
            XCTAssertFalse(actual.isEmpty, summary.name)

            var generated = Project(title: "Generated", start: summary.start!)
            generated.calendar = project.calendar
            generated.minutesPerDay = project.minutesPerDay
            generated.defaultStartTime = project.defaultStartTime
            let uid = generated.addRecurringTask(name: summary.name,
                                                 duration: pattern.durationDays, pattern: pattern)
            let made = generated.tasks.filter { $0.parentUID == uid }
            let rolled = try XCTUnwrap(generated.task(uid: uid))

            XCTAssertEqual(rolled.start, summary.start, "\(summary.name): summary start")
            XCTAssertEqual(rolled.finish, summary.finish, "\(summary.name): summary finish")
            XCTAssertEqual(rolled.durationDays, summary.durationDays, accuracy: 0.0001,
                           "\(summary.name): summary duration")
            XCTAssertEqual(rolled.durationUnits, summary.durationUnits,
                           "\(summary.name): summary duration units")
            XCTAssertEqual(rolled.milestone, summary.milestone, "\(summary.name): summary milestone")
            XCTAssertEqual(rolled.summary, summary.summary, "\(summary.name): summary flag")
            XCTAssertEqual(rolled.priority, summary.priority, "\(summary.name): summary priority")

            XCTAssertEqual(made.count, actual.count, summary.name)
            for (mine, was) in zip(made, actual) {
                XCTAssertEqual(mine.name, was.name, summary.name)
                XCTAssertEqual(mine.start, was.start, summary.name)
                XCTAssertEqual(mine.finish, was.finish, summary.name)
                XCTAssertEqual(mine.constraint, was.constraint, summary.name)
                XCTAssertEqual(mine.constraintDate, was.constraintDate, summary.name)
                XCTAssertEqual(mine.priority, was.priority, summary.name)
                XCTAssertEqual(mine.durationDays, was.durationDays, accuracy: 0.0001, summary.name)
                XCTAssertEqual(mine.durationUnits, was.durationUnits, summary.name)
                XCTAssertEqual(mine.milestone, was.milestone, summary.name)
                XCTAssertEqual(mine.summary, was.summary, summary.name)
                XCTAssertEqual(mine.outlineLevel, was.outlineLevel, summary.name)
            }
        }
    }

    /// The 76 bytes the writer encodes are Project's own, field for field.
    func testPatternEncodingMatchesProject() throws {
        let bytes = try corpus()
        let file = try MPP14File(bytes: bytes)
        let project = try file.readProject()
        let base = "\(MPP.projectStorage)/TBkndTask"
        let meta = MPP.parseVarMeta(try file.root.stream(path: "\(base)/VarMeta"))
        let data = try file.root.stream(path: "\(base)/Var2Data")
        let tenthsPerDay = Double(project.minutesPerDay * 10)
        var seen = 0
        for task in project.tasks where task.recurrence != nil {
            guard let offset = meta.table[task.uid]?[MPP.TaskField.recurringData] else { continue }
            let raw = MPP.readVar(data, offset: offset)
            let pattern = try XCTUnwrap(task.recurrence)
            let encoded = MPP14Recurrence.encode(
                pattern,
                durationTenths: Int((pattern.durationDays * tenthsPerDay).rounded()),
                finishDay: MPPTime.dayNumber(pattern.finish ?? task.finish!))
            XCTAssertEqual(encoded, raw, task.name)
            seen += 1
        }
        XCTAssertEqual(seen, 7)
    }

    /// A new recurring task over the blank template: the summary and its
    /// occurrences survive the writer and read back with the same pattern.
    func testAddWritesAndReadsBack() throws {
        let template = try template()
        var project = try MPP14File(bytes: template).readProject()
        let pattern = RecurrencePattern(
            frequency: .daily, start: MPPTime.date(2027, 1, 2, 8),
            occurrences: 5, workingDaysOnly: true)
        let uid = project.addRecurringTask(name: "Daily stand-up", duration: 1, pattern: pattern)

        let saved = try MPP14Writer(template: template).build(project)
        let back = try MPP14File(bytes: saved).readProject()
        let summary = try XCTUnwrap(back.task(uid: uid))
        XCTAssertTrue(summary.summary)
        XCTAssertTrue(summary.isRecurring)
        let read = try XCTUnwrap(summary.recurrence)
        XCTAssertEqual(read.frequency, .daily)
        XCTAssertTrue(read.workingDaysOnly)
        XCTAssertEqual(read.occurrences, 5)
        XCTAssertEqual(read.durationDays, 1)
        XCTAssertEqual(read.durationUnits, "d")

        let children = back.tasks.filter { $0.parentUID == uid }
        XCTAssertEqual(children.count, 5)
        XCTAssertEqual(children.map { MPPTime.iso($0.start!) },
                       ["2027-01-04", "2027-01-05", "2027-01-06", "2027-01-07", "2027-01-08"])
        XCTAssertEqual(children.map(\.constraintDate).compactMap { $0.map(MPPTime.iso) },
                       ["2027-01-04", "2027-01-05", "2027-01-06", "2027-01-07", "2027-01-08"])
    }

    /// Editing the pattern replaces the occurrences, as Project does.
    func testEditingPatternRegeneratesOccurrences() throws {
        var project = try MPP14File(bytes: try template()).readProject()
        var pattern = RecurrencePattern(frequency: .weekly, start: MPPTime.date(2027, 1, 4, 8),
                                        occurrences: 2, weeklyDays: [2, 4])
        let uid = project.addRecurringTask(name: "Review", duration: 0.5, pattern: pattern)
        XCTAssertEqual(project.tasks.filter { $0.parentUID == uid }.count, 2)

        pattern.occurrences = 4
        project.setRecurrence(pattern, of: uid)
        let children = project.tasks.filter { $0.parentUID == uid }
        XCTAssertEqual(children.count, 4)
        XCTAssertEqual(children.map { MPPTime.iso($0.start!) },
                       ["2027-01-04", "2027-01-06", "2027-01-11", "2027-01-13"])
        XCTAssertEqual(project.tasks.last?.uid, children.last?.uid, "occurrences sit under their summary")

        let after = try MPP14File(bytes: try MPP14Writer(template: try template()).build(project)).readProject()
        let summary = try XCTUnwrap(after.task(uid: uid))
        XCTAssertEqual(summary.recurrence?.occurrences, 4)
        XCTAssertEqual(after.tasks.filter { $0.parentUID == uid }.count, 4)
    }

    /// MSPDI carries the pattern in the RecurringData element.
    func testMSPDIRoundTrip() throws {
        var project = try MPP14File(bytes: try template()).readProject()
        let pattern = RecurrencePattern(frequency: .monthly, start: MPPTime.date(2027, 1, 18, 8),
                                        occurrences: 3, relative: true, dayNumber: 2,
                                        dayOfWeek: 2, durationDays: 0.25, durationUnits: "h")
        let uid = project.addRecurringTask(name: "Board meeting", duration: 0.25, pattern: pattern)

        let xml = MSPDI.data(project)
        let text = String(decoding: [UInt8](xml), as: UTF8.self)
        XCTAssertTrue(text.contains("<Recurring>1</Recurring>"))
        XCTAssertTrue(text.contains("<RecurringData>"))
        XCTAssertTrue(text.contains("<RecurrenceType>8</RecurrenceType>"))
        XCTAssertTrue(text.contains("<DayNumber>2</DayNumber>"))
        XCTAssertTrue(text.contains("<DayOfWeek>2</DayOfWeek>"))

        let back = try MSPDI.project(from: xml)
        let summary = try XCTUnwrap(back.task(uid: uid))
        let read = try XCTUnwrap(summary.recurrence)
        XCTAssertEqual(read.frequency, .monthly)
        XCTAssertTrue(read.relative)
        XCTAssertEqual(read.dayNumber, 2)
        XCTAssertEqual(read.dayOfWeek, 2)
        XCTAssertEqual(read.occurrences, 3)
        XCTAssertEqual(read.durationDays, 0.25)
        XCTAssertEqual(read.durationUnits, "h")
    }
}
