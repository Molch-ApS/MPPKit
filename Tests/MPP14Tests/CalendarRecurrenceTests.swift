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
import MPPKit

/// Recurring calendar exceptions and named work weeks, checked against the
/// plans Microsoft Project saved (#1140).
final class CalendarRecurrenceTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private func corpus(_ name: String) throws -> [UInt8] {
        let dir = ProcessInfo.processInfo.environment["MPP_CORPUS"].map { URL(fileURLWithPath: $0) }
            ?? Self.root.appendingPathComponent("Corpus")
        let url = dir.appendingPathComponent(name)
        guard let data = try? Data(contentsOf: url) else {
            throw XCTSkip("no \(name) in \(dir.path) — run Tools/ci/fetch-corpus.sh")
        }
        return [UInt8](data)
    }

    private func corpusURL(_ name: String) throws -> URL {
        let dir = ProcessInfo.processInfo.environment["MPP_CORPUS"].map { URL(fileURLWithPath: $0) }
            ?? Self.root.appendingPathComponent("Corpus")
        let url = dir.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw XCTSkip("no \(name) in \(dir.path) — run Tools/ci/fetch-corpus.sh")
        }
        return url
    }

    private func d(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        MPPTime.date(year, month, day, hour, minute)
    }

    private func exception(_ cal: ProjectCalendar, _ name: String) throws -> CalendarException {
        try XCTUnwrap(cal.exceptions.first { $0.name == name }, "no exception \(name)")
    }

    /// A calendar's definition blob, as the file stores it.
    private func calendarBlob(_ bytes: [UInt8], uid: Int = 1) throws -> [UInt8] {
        let file = try MPP14File(bytes: bytes)
        let table = CalendarTable(root: file.root)
        return try XCTUnwrap(table.payload(uid: uid, field: MPP.CalendarVar.data))
    }

    /// The byte offset of each exception record, from the blob's own count.
    private func exceptionOffsets(_ blob: [UInt8]) -> [Int] {
        let r = BinaryReader(blob)
        var out: [Int] = []
        var pos = 7 * 60 + 4
        for _ in 0..<Int(r.u16(at: 7 * 60) ?? 0) {
            out.append(pos)
            let nameLength = Int(r.u32(at: pos + 88) ?? 0)
            pos += 92 + ((nameLength + 3) / 4) * 4
        }
        return out
    }

    // MARK: Reading Project's own patterns

    /// `calendar-recurring-exceptions-project2013-mpp14.mpp` carries one of
    /// every pattern. The recurrence words are in each 92-byte record at +72
    /// (type), +76...+79 (the pattern) and +4 (occurrences); see
    /// `CalendarData` for the byte-level proof.
    func testReadsEveryRecurringPatternFromProject() throws {
        let p = try MPP14File(bytes: try corpus("calendar-recurring-exceptions-project2013-mpp14.mpp")).readProject()
        let cal = try XCTUnwrap(p.calendar)
        XCTAssertEqual(cal.exceptions.count, 27)

        let daily1 = try exception(cal, "Daily 1")
        XCTAssertNil(daily1.recurrence)
        XCTAssertTrue(daily1.enteredByOccurrences, "an everyday recurrence still counts occurrences")
        XCTAssertEqual(daily1.start, d(2000, 1, 1))
        XCTAssertEqual(daily1.finish, d(2000, 1, 3))

        let daily2 = try exception(cal, "Daily 2")
        XCTAssertEqual(daily2.recurrence, CalendarRecurrence(
            frequency: .daily, interval: 3, occurrences: 4))
        XCTAssertTrue(daily2.enteredByOccurrences)
        XCTAssertEqual(daily2.start, d(2000, 2, 1))
        XCTAssertEqual(daily2.finish, d(2000, 2, 10))

        let weekly = try exception(cal, "Weekly 2 Tuesday")
        XCTAssertEqual(weekly.recurrence, CalendarRecurrence(
            frequency: .weekly, interval: 2, occurrences: 4, weeklyDays: [3]))
        XCTAssertEqual(weekly.occurrenceDates().map(MPPTime.iso),
                       ["2001-01-02", "2001-01-16", "2001-01-30", "2001-02-13"])

        let monthlyRelative = try exception(cal, "Monthly Relative 2")
        XCTAssertEqual(monthlyRelative.recurrence, CalendarRecurrence(
            frequency: .monthly, interval: 3, occurrences: 4, relative: true,
            dayNumber: 2, dayOfWeek: 3))
        XCTAssertEqual(monthlyRelative.occurrenceDates().map(MPPTime.iso),
                       ["2002-01-08", "2002-04-09", "2002-07-09", "2002-10-08"])

        let monthlyAbsolute = try exception(cal, "Monthly Absolute 2")
        XCTAssertEqual(monthlyAbsolute.recurrence, CalendarRecurrence(
            frequency: .monthly, interval: 5, occurrences: 6, dayNumber: 4))

        let yearlyRelative = try exception(cal, "Yearly Relative 1")
        XCTAssertEqual(yearlyRelative.recurrence, CalendarRecurrence(
            frequency: .yearly, occurrences: 4, relative: true, dayNumber: 1,
            dayOfWeek: 3, monthNumber: 3))

        let yearlyAbsolute = try exception(cal, "Yearly Absolute 1")
        XCTAssertEqual(yearlyAbsolute.recurrence, CalendarRecurrence(
            frequency: .yearly, occurrences: 3, dayNumber: 1, monthNumber: 2))
        XCTAssertEqual(yearlyAbsolute.occurrenceDates().map(MPPTime.iso),
                       ["2005-02-01", "2006-02-01", "2007-02-01"])

        let working = try exception(cal, "Recurring Working")
        XCTAssertFalse(working.isNonWorking)
        XCTAssertEqual(working.working, [540...780, 840...1_020])
        XCTAssertEqual(working.recurrence, CalendarRecurrence(
            frequency: .monthly, interval: 1, occurrences: 3, relative: true,
            dayNumber: 1, dayOfWeek: 7))
    }

    /// The `.mpp` and the MSPDI file Project saved from the same plan carry
    /// the same 27 patterns. MSPDI also writes Project 2003's legacy
    /// `WeekDay` exceptions beside `Exceptions`; reading them twice would
    /// double every day, so the modern list must win.
    func testMPPAndMSPDIAgreeOnEveryPattern() throws {
        let mpp = try MPP14File(bytes: try corpus("calendar-recurring-exceptions-project2013-mpp14.mpp")).readProject()
        let xml = try MSPDI.project(from: Data(contentsOf: try corpusURL("calendar-recurring-exceptions-project2013-mspdi.xml")))
        let a = try XCTUnwrap(mpp.calendar)
        let b = try XCTUnwrap(xml.calendar)
        XCTAssertEqual(a.exceptions, b.exceptions)
        XCTAssertEqual(a.exceptions.map(\.expanded), b.exceptions.map(\.expanded))
    }

    /// Every recurring record Project saved has its end-after-occurrences flag
    /// set at +8; a plain exception record has it clear. The MSPDI file from
    /// the same plan has the matching `EnteredByOccurrences` values.
    func testRecurrenceEndFlagIsReadFromItsRecordByte() throws {
        let recurring = try calendarBlob(try corpus("calendar-recurring-exceptions-project2013-mpp14.mpp"))
        let r = BinaryReader(recurring)
        let recurringRecords = exceptionOffsets(recurring)
        XCTAssertEqual(recurringRecords.count, 27)
        for (i, pos) in recurringRecords.enumerated() {
            XCTAssertEqual(r.u32(at: pos + 8), 1, "recurring record \(i)")
        }

        let plain = try calendarBlob(try corpus("mpp14exceptions.mpp"))
        let p = BinaryReader(plain)
        let plainRecords = exceptionOffsets(plain)
        XCTAssertEqual(plainRecords.count, 3)
        for (i, pos) in plainRecords.enumerated() {
            XCTAssertEqual(p.u32(at: pos + 8), 0, "plain record \(i)")
        }
    }

    /// "End after" stops at the occurrence count even when the range runs on;
    /// "End by" stops at the range's last day whatever the count says.
    func testRecurrenceEndChoosesCountOrLastDay() throws {
        let count = CalendarException(
            start: d(2026, 1, 6), finish: d(2026, 12, 31), name: "Count",
            recurrence: CalendarRecurrence(frequency: .weekly, interval: 2,
                                           occurrences: 3, weeklyDays: [3]),
            enteredByOccurrences: true)
        XCTAssertEqual(count.occurrenceDates().map(MPPTime.iso),
                       ["2026-01-06", "2026-01-20", "2026-02-03"])

        let day = CalendarException(
            start: d(2026, 1, 6), finish: d(2026, 3, 31), name: "Day",
            recurrence: CalendarRecurrence(frequency: .weekly, interval: 2,
                                           occurrences: 99, weeklyDays: [3]),
            enteredByOccurrences: false)
        XCTAssertEqual(day.occurrenceDates().count, 7)
        XCTAssertEqual(day.occurrenceDates().last.map(MPPTime.iso), "2026-03-31")
    }

    /// The everyday pattern Project stores as type 1 has no pattern words; its
    /// flag keeps it distinct from a plain multi-day exception.
    func testEverydayRecurrenceKeepsItsCountAndFlag() throws {
        let everyday = CalendarException(
            start: d(2026, 1, 5), finish: d(2026, 1, 7), name: "Daily",
            enteredByOccurrences: true)
        let plain = CalendarException(
            start: d(2026, 2, 2), finish: d(2026, 2, 4), name: "Plain")
        let decoded = CalendarData.parse(CalendarData.build(week: [:], exceptions: [everyday, plain]))
        XCTAssertEqual(decoded.exceptions.map(\.enteredByOccurrences), [true, false])
        XCTAssertNil(decoded.exceptions[0].recurrence)
        XCTAssertNil(decoded.exceptions[1].recurrence)
        XCTAssertEqual(decoded.exceptions[0].lastDay, d(2026, 1, 7))
    }

    // MARK: Working time

    func testRecurringExceptionExpandsIntoWorkingTime() throws {
        var cal = ProjectCalendar()
        // Every second Tuesday off, 6 January to 31 March 2026.
        cal.exceptions = [CalendarException(
            start: d(2026, 1, 6), finish: d(2026, 3, 31), name: "Training",
            recurrence: CalendarRecurrence(frequency: .weekly, interval: 2,
                                           occurrences: 7, weeklyDays: [3]))]
        let wt = WorkingTime(calendar: cal)
        XCTAssertTrue(wt.ranges(on: d(2026, 1, 6)).isEmpty, "Tuesday 6 January")
        XCTAssertFalse(wt.ranges(on: d(2026, 1, 13)).isEmpty, "the Tuesday after is a working day")
        XCTAssertTrue(wt.ranges(on: d(2026, 1, 20)).isEmpty, "two weeks later")
        XCTAssertFalse(wt.ranges(on: d(2026, 1, 27)).isEmpty)
    }

    func testNamedWorkWeekOverridesTheNormalWeek() throws {
        var cal = ProjectCalendar()
        var week: [Int: [ClosedRange<Int>]?] = [:]
        week[2] = .some(nil)                 // a Monday off
        week[6] = [480...720]                // a half-day Friday
        cal.workWeeks = [CalendarWorkWeek(name: "Short week", start: d(2026, 3, 2),
                                          finish: d(2026, 3, 6), week: week)]
        let wt = WorkingTime(calendar: cal)
        XCTAssertTrue(wt.ranges(on: d(2026, 3, 2)).isEmpty, "Monday in the work week")
        XCTAssertEqual(wt.ranges(on: d(2026, 3, 3)), ProjectCalendar.defaultWorkingDay)
        XCTAssertEqual(wt.ranges(on: d(2026, 3, 6)), [480...720])
        XCTAssertEqual(wt.ranges(on: d(2026, 3, 9)), ProjectCalendar.defaultWorkingDay,
                       "the normal week returns after the range")
    }

    func testExceptionWinsInsideANamedWorkWeek() throws {
        var cal = ProjectCalendar()
        var week: [Int: [ClosedRange<Int>]?] = [:]
        week[2] = .some(nil)
        cal.workWeeks = [CalendarWorkWeek(name: "Short week", start: d(2026, 3, 2),
                                          finish: d(2026, 3, 6), week: week)]
        cal.exceptions = [CalendarException(start: d(2026, 3, 2), name: "Stock take",
                                            working: [480...720])]
        let wt = WorkingTime(calendar: cal)
        XCTAssertEqual(wt.ranges(on: d(2026, 3, 2)), [480...720])
    }

    // MARK: The calendar blob

    func testCalendarDataRoundTripsPatternsAndWorkWeeks() throws {
        let week: [Int: [ClosedRange<Int>]?] = [2: ProjectCalendar.defaultWorkingDay,
                                                1: nil, 7: nil]
        let patterns = [
            CalendarException(start: d(2026, 1, 5), finish: d(2026, 1, 30), name: "Daily",
                              recurrence: CalendarRecurrence(frequency: .daily, interval: 2,
                                                             occurrences: 13)),
            CalendarException(start: d(2026, 1, 6), finish: d(2026, 3, 31), name: "Weekly",
                              recurrence: CalendarRecurrence(frequency: .weekly, interval: 2,
                                                             occurrences: 7, weeklyDays: [3, 5])),
            CalendarException(start: d(2026, 1, 1), finish: d(2026, 12, 31), name: "Monthly",
                              recurrence: CalendarRecurrence(frequency: .monthly, interval: 1,
                                                             occurrences: 12, relative: true,
                                                             dayNumber: 5, dayOfWeek: 6)),
            CalendarException(start: d(2026, 1, 1), finish: d(2028, 12, 31), name: "Yearly",
                              recurrence: CalendarRecurrence(frequency: .yearly,
                                                             occurrences: 3, relative: true,
                                                             dayNumber: 4, dayOfWeek: 4,
                                                             monthNumber: 11)),
        ]
        var workWeek: [Int: [ClosedRange<Int>]?] = [:]
        workWeek[2] = nil
        workWeek[6] = [480...720]
        let weeks = [CalendarWorkWeek(name: "Summer", start: d(2026, 6, 1),
                                      finish: d(2026, 8, 31), week: workWeek)]

        let decoded = CalendarData.parse(CalendarData.build(week: week, exceptions: patterns,
                                                           workWeeks: weeks))
        XCTAssertEqual(decoded.week, week)
        XCTAssertEqual(decoded.exceptions.sorted { $0.start < $1.start },
                       patterns.sorted { $0.start < $1.start })
        XCTAssertEqual(decoded.workWeeks, weeks)
    }

    /// The writer's recurrence words, at the offsets `CalendarData` documents
    /// from the Project-saved file: +72 type, +76 the pattern, +78 interval.
    func testRecurrenceWordsAreWrittenWhereProjectKeepsThem() throws {
        let weekly = CalendarException(start: d(2026, 1, 6), finish: d(2026, 3, 31),
                                       name: "Weekly",
                                       recurrence: CalendarRecurrence(frequency: .weekly,
                                                                      interval: 2, occurrences: 7,
                                                                      weeklyDays: [3]))
        let blob = CalendarData.build(week: [:], exceptions: [weekly])
        let r = BinaryReader(blob)
        XCTAssertEqual(r.u16(at: 420), 1)
        XCTAssertEqual(r.u16(at: 424 + 72), 6)
        XCTAssertEqual(r.u8(at: 424 + 76), 0x04)      // Tuesday
        XCTAssertEqual(r.u16(at: 424 + 78), 2)
        XCTAssertEqual(r.u32(at: 424 + 88), 14)       // "Weekly" + NUL in UTF-16
    }

    // MARK: MSPDI

    func testMSPDIReadsEveryPatternAndWorkWeek() throws {
        let xml = """
        <Project xmlns="http://schemas.microsoft.com/project"><Name>Patterns</Name>
        <StartDate>2026-01-05T08:00:00</StartDate><CalendarUID>1</CalendarUID>
        <Calendars><Calendar><UID>1</UID><Name>Standard</Name><IsBaseCalendar>1</IsBaseCalendar>
        <WeekDays><WeekDay><DayType>2</DayType><DayWorking>1</DayWorking><WorkingTimes>
        <WorkingTime><FromTime>08:00:00</FromTime><ToTime>17:00:00</ToTime></WorkingTime>
        </WorkingTimes></WeekDay></WeekDays>
        <Exceptions>
        <Exception><EnteredByOccurrences>1</EnteredByOccurrences><TimePeriod>
        <FromDate>2026-01-05T00:00:00</FromDate><ToDate>2026-01-30T23:59:00</ToDate></TimePeriod>
        <Occurrences>4</Occurrences><Name>Every 3 days</Name><Type>7</Type><Period>3</Period>
        <DayWorking>0</DayWorking></Exception>
        <Exception><EnteredByOccurrences>1</EnteredByOccurrences><TimePeriod>
        <FromDate>2026-02-02T00:00:00</FromDate><ToDate>2026-03-30T23:59:00</ToDate></TimePeriod>
        <Occurrences>5</Occurrences><Name>Weekly</Name><Type>6</Type><Period>2</Period>
        <DaysOfWeek>6</DaysOfWeek><DayWorking>0</DayWorking></Exception>
        <Exception><EnteredByOccurrences>1</EnteredByOccurrences><TimePeriod>
        <FromDate>2026-01-01T00:00:00</FromDate><ToDate>2026-12-31T23:59:00</ToDate></TimePeriod>
        <Occurrences>12</Occurrences><Name>Second Tuesday</Name><Type>5</Type><Period>1</Period>
        <MonthItem>5</MonthItem><MonthPosition>1</MonthPosition><DayWorking>0</DayWorking></Exception>
        <Exception><EnteredByOccurrences>1</EnteredByOccurrences><TimePeriod>
        <FromDate>2026-01-01T00:00:00</FromDate><ToDate>2026-12-31T23:59:00</ToDate></TimePeriod>
        <Occurrences>12</Occurrences><Name>Fourth</Name><Type>4</Type><Period>1</Period>
        <MonthDay>4</MonthDay><DayWorking>0</DayWorking></Exception>
        <Exception><EnteredByOccurrences>1</EnteredByOccurrences><TimePeriod>
        <FromDate>2026-01-01T00:00:00</FromDate><ToDate>2029-12-31T23:59:00</ToDate></TimePeriod>
        <Occurrences>3</Occurrences><Name>Last Friday November</Name><Type>3</Type>
        <Month>10</Month><MonthItem>8</MonthItem><MonthPosition>4</MonthPosition>
        <DayWorking>0</DayWorking></Exception>
        <Exception><EnteredByOccurrences>1</EnteredByOccurrences><TimePeriod>
        <FromDate>2026-01-01T00:00:00</FromDate><ToDate>2028-12-31T23:59:00</ToDate></TimePeriod>
        <Occurrences>3</Occurrences><Name>March 3</Name><Type>2</Type><Month>2</Month>
        <MonthDay>3</MonthDay><DayWorking>0</DayWorking></Exception>
        </Exceptions>
        <WorkWeeks><WorkWeek><Name>Summer</Name><TimePeriod>
        <FromDate>2026-06-01T00:00:00</FromDate><ToDate>2026-08-31T23:59:00</ToDate></TimePeriod>
        <WeekDays><WeekDay><DayType>2</DayType><DayWorking>0</DayWorking></WeekDay>
        <WeekDay><DayType>6</DayType><DayWorking>1</DayWorking><WorkingTimes>
        <WorkingTime><FromTime>08:00:00</FromTime><ToTime>12:00:00</ToTime></WorkingTime>
        </WorkingTimes></WeekDay></WeekDays></WorkWeek></WorkWeeks>
        </Calendar></Calendars></Project>
        """
        let p = try MSPDI.project(from: Data(xml.utf8))
        let cal = try XCTUnwrap(p.calendar)
        XCTAssertEqual(cal.exceptions.count, 6)
        XCTAssertEqual(try exception(cal, "Every 3 days").recurrence,
                       CalendarRecurrence(frequency: .daily, interval: 3, occurrences: 4))
        XCTAssertEqual(try exception(cal, "Weekly").recurrence,
                       CalendarRecurrence(frequency: .weekly, interval: 2, occurrences: 5,
                                          weeklyDays: [2, 3]))
        XCTAssertEqual(try exception(cal, "Second Tuesday").recurrence,
                       CalendarRecurrence(frequency: .monthly, interval: 1, occurrences: 12,
                                          relative: true, dayNumber: 2, dayOfWeek: 3))
        XCTAssertEqual(try exception(cal, "Fourth").recurrence,
                       CalendarRecurrence(frequency: .monthly, interval: 1, occurrences: 12,
                                          dayNumber: 4))
        XCTAssertEqual(try exception(cal, "Last Friday November").recurrence,
                       CalendarRecurrence(frequency: .yearly, occurrences: 3, relative: true,
                                          dayNumber: 5, dayOfWeek: 6, monthNumber: 11))
        XCTAssertEqual(try exception(cal, "March 3").recurrence,
                       CalendarRecurrence(frequency: .yearly, occurrences: 3, dayNumber: 3,
                                          monthNumber: 3))
        let week = try XCTUnwrap(cal.workWeeks.first)
        XCTAssertEqual(week.name, "Summer")
        XCTAssertEqual(week.start, d(2026, 6, 1))
        XCTAssertEqual(week.finish, d(2026, 8, 31))
        XCTAssertEqual(week.week[2], .some(nil))
        XCTAssertEqual(week.week[6], [480...720])
    }

    func testMSPDIWritesPatternsAndWorkWeeksBack() throws {
        var p = Project(title: "Patterns", start: d(2026, 1, 5, 8))
        var cal = ProjectCalendar(name: "Standard")
        cal.exceptions = [
            CalendarException(start: d(2026, 1, 6), finish: d(2026, 3, 31), name: "Weekly",
                              recurrence: CalendarRecurrence(frequency: .weekly, interval: 2,
                                                             occurrences: 7, weeklyDays: [2, 3])),
            CalendarException(start: d(2026, 1, 1), finish: d(2029, 12, 31), name: "Last Friday",
                              recurrence: CalendarRecurrence(frequency: .yearly, occurrences: 3,
                                                             relative: true, dayNumber: 5,
                                                             dayOfWeek: 6, monthNumber: 11)),
        ]
        var week: [Int: [ClosedRange<Int>]?] = [:]
        week[2] = nil
        week[6] = [480...720]
        cal.workWeeks = [CalendarWorkWeek(name: "Summer", start: d(2026, 6, 1),
                                          finish: d(2026, 8, 31), week: week)]
        p.calendar = cal

        let text = String(decoding: MSPDI.data(p), as: UTF8.self)
        XCTAssertTrue(text.contains("<Type>6</Type>"))
        XCTAssertTrue(text.contains("<Period>2</Period>"))
        XCTAssertTrue(text.contains("<DaysOfWeek>6</DaysOfWeek>"))
        XCTAssertTrue(text.contains("<Type>3</Type>"))
        XCTAssertTrue(text.contains("<Month>10</Month>"))
        XCTAssertTrue(text.contains("<WorkWeeks>"))
        XCTAssertTrue(text.contains("<Name>Summer</Name>"))

        let back = try MSPDI.project(from: MSPDI.data(p))
        XCTAssertEqual(back.calendar?.exceptions, cal.exceptions)
        XCTAssertEqual(back.calendar?.workWeeks, cal.workWeeks)
    }

    func testMSPDILegacyWeekDayExceptionsAreNotDoubled() throws {
        func xml(withModern: Bool) -> Data {
            let legacy = """
            <WeekDay><DayType>0</DayType><DayWorking>0</DayWorking><TimePeriod>
            <FromDate>2026-05-01T00:00:00</FromDate><ToDate>2026-05-01T23:59:00</ToDate>
            </TimePeriod></WeekDay>
            """
            let modern = """
            <Exceptions><Exception><TimePeriod><FromDate>2026-05-01T00:00:00</FromDate>
            <ToDate>2026-05-01T23:59:00</ToDate></TimePeriod><Name>May Day</Name>
            <Type>1</Type><DayWorking>0</DayWorking></Exception></Exceptions>
            """
            return Data("""
            <Project xmlns="http://schemas.microsoft.com/project"><Name>Legacy</Name>
            <StartDate>2026-05-01T08:00:00</StartDate><CalendarUID>1</CalendarUID>
            <Calendars><Calendar><UID>1</UID><Name>Standard</Name><IsBaseCalendar>1</IsBaseCalendar>
            <WeekDays>\(legacy)</WeekDays>\(withModern ? modern : "")
            </Calendar></Calendars></Project>
            """.utf8)
        }
        let onlyLegacy = try MSPDI.project(from: xml(withModern: false))
        XCTAssertEqual(onlyLegacy.calendar?.exceptions.count, 1)
        let both = try MSPDI.project(from: xml(withModern: true))
        XCTAssertEqual(both.calendar?.exceptions.count, 1, "the modern Exception, not both")
        XCTAssertEqual(both.calendar?.exceptions.first?.name, "May Day")
    }

    /// MSPDI says which end the user chose; it must survive a write and a read.
    func testMSPDIKeepsEndByDateAndEndAfterCount() throws {
        let xml = """
        <Project xmlns="http://schemas.microsoft.com/project"><Name>Ends</Name>
        <StartDate>2026-01-05T08:00:00</StartDate><CalendarUID>1</CalendarUID>
        <Calendars><Calendar><UID>1</UID><Name>Standard</Name><IsBaseCalendar>1</IsBaseCalendar>
        <Exceptions>
        <Exception><EnteredByOccurrences>1</EnteredByOccurrences><TimePeriod>
        <FromDate>2026-01-06T00:00:00</FromDate><ToDate>2026-12-31T23:59:00</ToDate></TimePeriod>
        <Occurrences>7</Occurrences><Name>Count</Name><Type>6</Type><Period>2</Period>
        <DaysOfWeek>4</DaysOfWeek><DayWorking>0</DayWorking></Exception>
        <Exception><EnteredByOccurrences>0</EnteredByOccurrences><TimePeriod>
        <FromDate>2026-01-06T00:00:00</FromDate><ToDate>2026-03-31T23:59:00</ToDate></TimePeriod>
        <Occurrences>99</Occurrences><Name>Date</Name><Type>6</Type><Period>2</Period>
        <DaysOfWeek>4</DaysOfWeek><DayWorking>0</DayWorking></Exception>
        </Exceptions></Calendar></Calendars></Project>
        """
        let p = try MSPDI.project(from: Data(xml.utf8))
        let cal = try XCTUnwrap(p.calendar)
        XCTAssertEqual(try exception(cal, "Count").enteredByOccurrences, true)
        XCTAssertEqual(try exception(cal, "Date").enteredByOccurrences, false)
        XCTAssertEqual(try exception(cal, "Count").occurrenceDates().count, 7)
        XCTAssertEqual(try exception(cal, "Date").occurrenceDates().count, 7,
                       "the range end wins over the stale count")

        let text = String(decoding: MSPDI.data(p), as: UTF8.self)
        XCTAssertTrue(text.contains("<EnteredByOccurrences>0</EnteredByOccurrences>"))
        let back = try MSPDI.project(from: MSPDI.data(p))
        XCTAssertEqual(back.calendar?.exceptions, cal.exceptions)
    }

    // MARK: Writing an .mpp

    func testWriterKeepsRecurringExceptionsAndWorkWeeks() throws {
        let blank = [UInt8](try Data(contentsOf: Self.root.appendingPathComponent("Samples/Blank-Template.mpp")))
        var p = try MPP14File(bytes: blank).readProject()
        var cal = try XCTUnwrap(p.calendar)
        cal.exceptions = [
            CalendarException(start: d(2026, 1, 5), finish: d(2026, 1, 30), name: "Daily",
                              recurrence: CalendarRecurrence(frequency: .daily, interval: 2,
                                                             occurrences: 13)),
            CalendarException(start: d(2026, 1, 6), finish: d(2026, 3, 31), name: "Weekly",
                              recurrence: CalendarRecurrence(frequency: .weekly, interval: 2,
                                                             occurrences: 7, weeklyDays: [3, 5])),
            CalendarException(start: d(2026, 1, 1), finish: d(2026, 12, 31), name: "Monthly absolute",
                              recurrence: CalendarRecurrence(frequency: .monthly, interval: 5,
                                                             occurrences: 6, dayNumber: 4)),
            CalendarException(start: d(2026, 2, 1), finish: d(2026, 12, 31), name: "Monthly relative",
                              recurrence: CalendarRecurrence(frequency: .monthly, interval: 1,
                                                             occurrences: 12, relative: true,
                                                             dayNumber: 5, dayOfWeek: 6)),
            CalendarException(start: d(2026, 3, 1), finish: d(2028, 12, 31), name: "Yearly absolute",
                              recurrence: CalendarRecurrence(frequency: .yearly, occurrences: 3,
                                                             dayNumber: 1, monthNumber: 2)),
            CalendarException(start: d(2026, 4, 1), finish: d(2029, 12, 31), name: "Yearly relative",
                              recurrence: CalendarRecurrence(frequency: .yearly, occurrences: 3,
                                                             relative: true, dayNumber: 5,
                                                             dayOfWeek: 6, monthNumber: 11)),
            CalendarException(start: d(2026, 5, 1), finish: d(2026, 6, 6), name: "Working",
                              working: [540...780, 840...1_020],
                              recurrence: CalendarRecurrence(frequency: .monthly, interval: 1,
                                                             occurrences: 3, relative: true,
                                                             dayNumber: 1, dayOfWeek: 7)),
            // A plain range, not a recurrence.
            CalendarException(start: d(2026, 6, 1), finish: d(2026, 6, 3), name: "Plain"),
        ]
        var week: [Int: [ClosedRange<Int>]?] = [:]
        week[2] = nil
        week[6] = [480...720]
        cal.workWeeks = [CalendarWorkWeek(name: "Summer", start: d(2026, 6, 1),
                                          finish: d(2026, 8, 31), week: week)]
        p.calendar = cal

        let saved = try MPP14Writer(template: blank).build(p)
        let back = try MPP14File(bytes: saved).readProject()
        let order: (CalendarException, CalendarException) -> Bool = { $0.start < $1.start }
        XCTAssertEqual(back.calendar?.exceptions.sorted(by: order), cal.exceptions.sorted(by: order))
        XCTAssertEqual(back.calendar?.workWeeks, cal.workWeeks)

        let blob = try calendarBlob(saved, uid: cal.uid)
        let r = BinaryReader(blob)
        let records = exceptionOffsets(blob)
        let sorted = cal.exceptions.sorted { $0.start < $1.start }
        XCTAssertEqual(records.count, sorted.count)
        let flags = records.compactMap { r.u32(at: $0 + 8) }
        XCTAssertEqual(flags.filter { $0 == 1 }.count,
                       sorted.filter { $0.enteredByOccurrences }.count)
        XCTAssertEqual(flags.filter { $0 == 0 }.count,
                       sorted.filter { !$0.enteredByOccurrences }.count)
    }
}
