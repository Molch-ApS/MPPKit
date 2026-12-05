// MPPKit: Microsoft Project (.mpp) files in Swift
// Copyright (C) 2026 Henrik Petersen
//
// This program is free software: you can redistribute it and/or modify it
// under the terms of the GNU Affero General Public License version 3 as
// published by the Free Software Foundation. It is distributed WITHOUT ANY
// WARRANTY; see the LICENSE file for details. https://mppstudio.com
//
// SPDX-License-Identifier: AGPL-3.0-only

#if os(WASI)
import FoundationEssentials
#else
import Foundation
#endif

/// How often a recurring task's occurrences fall.
public enum RecurrenceFrequency: String, CaseIterable, Codable, Sendable {
    case daily
    case weekly
    case monthly
    case yearly
}

/// A recurring task's pattern, as Project keeps it on the summary task.
///
/// Project stores a recurring task as a summary whose subtasks are the
/// occurrences, and keeps this pattern in the summary's recurring data. A
/// pattern starts on `start`; it ends on `finish` when `useEndDate` is set,
/// otherwise after `occurrences` occurrences. `weeklyDays` uses Foundation's
/// weekday numbers (`1` = Sunday ... `7` = Saturday), as `MPPTime.weekday`.
///
/// For monthly and yearly patterns, `relative` chooses Project's relative form
/// ("the third Monday") rather than an absolute day of the month. `dayNumber`
/// is then the ordinal (`5` is the last) and `dayOfWeek` the weekday; otherwise
/// `dayNumber` is the day of the month. `monthNumber` is the month of a yearly
/// pattern.
public struct RecurrencePattern: Equatable, Codable, Sendable {
    public var frequency: RecurrenceFrequency
    /// Every `interval` days, weeks, months or years; 1 is every one.
    public var interval: Int
    /// The first nominal date. Its time of day is the occurrence start time,
    /// or the project's default start time when it is midnight.
    public var start: Date
    /// The last nominal date, when `useEndDate` is set.
    public var finish: Date?
    /// How many occurrences to make when `useEndDate` is off.
    public var occurrences: Int
    /// End on `finish` rather than after `occurrences` occurrences.
    public var useEndDate: Bool
    /// Daily patterns count working days only, as Project's "Every weekday".
    public var workingDaysOnly: Bool
    /// The weekdays of a weekly pattern.
    public var weeklyDays: Set<Int>
    /// Use the relative form of a monthly or yearly pattern.
    public var relative: Bool
    /// A day of the month, or the ordinal of a relative pattern.
    public var dayNumber: Int
    /// The weekday of a relative monthly or yearly pattern.
    public var dayOfWeek: Int?
    /// The month (1...12) of a yearly pattern.
    public var monthNumber: Int?
    /// The duration of each occurrence, in project days.
    public var durationDays: Double
    /// The units each occurrence's duration is shown in.
    public var durationUnits: String
    /// The file's own recurrence number, kept so a file written back is the
    /// same one Project wrote. Zero lets the writer number a new pattern.
    public var sequence: Int

    public init(frequency: RecurrenceFrequency, start: Date, interval: Int = 1,
                finish: Date? = nil, occurrences: Int = 1, useEndDate: Bool = false,
                workingDaysOnly: Bool = false, weeklyDays: Set<Int> = [],
                relative: Bool = false, dayNumber: Int? = nil, dayOfWeek: Int? = nil,
                monthNumber: Int? = nil, durationDays: Double = 1, durationUnits: String = "d",
                sequence: Int = 0) {
        let startParts = MPPTime.yearMonthDay(start)
        self.frequency = frequency
        self.start = start
        self.interval = interval
        self.finish = finish
        self.occurrences = occurrences
        self.useEndDate = useEndDate
        self.workingDaysOnly = workingDaysOnly
        self.weeklyDays = weeklyDays
        self.relative = relative
        // With no day given, an absolute pattern follows its start date.
        self.dayNumber = dayNumber
            ?? (relative ? 1 : (frequency == .monthly || frequency == .yearly ? startParts.day : 1))
        self.dayOfWeek = dayOfWeek
        self.monthNumber = monthNumber ?? (frequency == .yearly ? startParts.month : nil)
        self.durationDays = durationDays
        self.durationUnits = durationUnits
        self.sequence = sequence
    }
}

extension Project {
    private static let recurrenceLimit = 1_000

    /// The given start time, or the plan's default start time for midnight.
    private func recurrenceStartTime(_ pattern: RecurrencePattern) -> Int {
        let minute = MPPTime.minuteOfDay(pattern.start)
        return minute == 0 ? defaultStartTime : minute
    }

    /// The time of day a nominal occurrence starts.
    func recurrenceMoment(_ day: Date, _ pattern: RecurrencePattern) -> Date {
        MPPTime.startOfDay(day).addingTimeInterval(Double(recurrenceStartTime(pattern)) * 60)
    }

    /// The nominal dates of a pattern's occurrences, before a working-time
    /// calendar moves them. Only dates, in ascending order.
    public func recurrenceDates(_ pattern: RecurrencePattern) -> [Date] {
        let working = WorkingTime(calendar: calendar)
        return Self.recurrenceDates(pattern, working: working)
    }

    static func recurrenceDates(_ p: RecurrencePattern, working: WorkingTime) -> [Date] {
        let limit = recurrenceLimit
        let interval = max(1, p.interval)
        let startDay = MPPTime.startOfDay(p.start)
        let finishDay = p.finish.map(MPPTime.startOfDay)
        let wanted = p.useEndDate ? limit : min(limit, max(0, p.occurrences))
        guard p.useEndDate || wanted > 0 else { return [] }

        func more(_ day: Date, _ count: Int) -> Bool {
            if p.useEndDate {
                guard let finishDay else { return count < limit }
                return day <= finishDay && count < limit
            }
            return count < wanted
        }
        func nextMonth(_ year: inout Int, _ month: inout Int, _ by: Int) {
            let total = year * 12 + (month - 1) + by
            year = total / 12
            month = total % 12 + 1
        }
        func monthDate(_ year: Int, _ month: Int, _ day: Int) -> Date {
            MPPTime.date(year, month, min(max(1, day), MPPTime.daysInMonth(year, month)))
        }
        func lastWeekday(_ year: Int, _ month: Int, _ weekday: Int) -> Date {
            let last = MPPTime.daysInMonth(year, month)
            let day = monthDate(year, month, last)
            let back = (MPPTime.weekday(day) - weekday + 7) % 7
            return MPPTime.adding(days: -back, to: day)
        }
        func relativeDay(_ year: Int, _ month: Int, ordinal: Int, weekday: Int) -> Date {
            if ordinal > 4 { return lastWeekday(year, month, weekday) }
            let first = monthDate(year, month, 1)
            let ahead = (weekday - MPPTime.weekday(first) + 7) % 7
            return MPPTime.adding(days: ahead + 7 * (max(1, ordinal) - 1), to: first)
        }

        var out: [Date] = []
        switch p.frequency {
        case .daily:
            var day = startDay
            if p.workingDaysOnly {
                // A damaged calendar may have no working day at all; stop
                // rather than step forever.
                var scan = 0
                while working.ranges(on: day).isEmpty, scan < 36_600 {
                    day = MPPTime.adding(days: 1, to: day)
                    scan += 1
                }
                if working.ranges(on: day).isEmpty { return [] }
            }
            while more(day, out.count) {
                out.append(day)
                if p.workingDaysOnly {
                    var stepped = 0
                    repeat {
                        day = MPPTime.adding(days: 1, to: day)
                        if !working.ranges(on: day).isEmpty { stepped += 1 }
                    } while stepped < interval
                } else {
                    day = MPPTime.adding(days: interval, to: day)
                }
            }
        case .weekly:
            let days = p.weeklyDays.isEmpty ? Set([MPPTime.weekday(startDay)]) : p.weeklyDays
            var week = MPPTime.adding(days: -(MPPTime.weekday(startDay) - 1), to: startDay)
            while more(week, out.count) {
                for offset in 0..<7 {
                    let day = MPPTime.adding(days: offset, to: week)
                    guard day >= startDay, days.contains(MPPTime.weekday(day)), more(day, out.count) else { continue }
                    out.append(day)
                }
                week = MPPTime.adding(days: 7 * interval, to: week)
            }
        case .monthly:
            var (year, month, _) = MPPTime.yearMonthDay(startDay)
            if p.relative {
                let weekday = p.dayOfWeek ?? MPPTime.weekday(startDay)
                while more(monthDate(year, month, 1), out.count) {
                    let day = relativeDay(year, month, ordinal: p.dayNumber, weekday: weekday)
                    if day >= startDay, more(day, out.count) { out.append(day) }
                    nextMonth(&year, &month, interval)
                }
            } else {
                var day = monthDate(year, month, p.dayNumber)
                if day < startDay { nextMonth(&year, &month, 1); day = monthDate(year, month, p.dayNumber) }
                while more(day, out.count) {
                    out.append(day)
                    nextMonth(&year, &month, interval)
                    day = monthDate(year, month, p.dayNumber)
                }
            }
        case .yearly:
            var (year, _, _) = MPPTime.yearMonthDay(startDay)
            let month = min(max(1, p.monthNumber ?? MPPTime.yearMonthDay(startDay).month), 12)
            if p.relative {
                let weekday = p.dayOfWeek ?? MPPTime.weekday(startDay)
                while more(monthDate(year, month, 1), out.count) {
                    let day = relativeDay(year, month, ordinal: p.dayNumber, weekday: weekday)
                    if day >= startDay, more(day, out.count) { out.append(day) }
                    year += interval
                }
            } else {
                var day = monthDate(year, month, p.dayNumber)
                if day < startDay { year += 1; day = monthDate(year, month, p.dayNumber) }
                while more(day, out.count) {
                    out.append(day)
                    year += interval
                    day = monthDate(year, month, p.dayNumber)
                }
            }
        }
        return out
    }

    /// One occurrence's actual working start and finish for a nominal date.
    /// A non-working nominal day moves to the next working moment; Project
    /// keeps the nominal date in the occurrence's "start no earlier than".
    func recurrenceOccurrence(_ nominal: Date, _ pattern: RecurrencePattern) -> (start: Date, finish: Date) {
        let time = WorkingTime(calendar: calendar)
        let moment = recurrenceMoment(nominal, pattern)
        let start = time.nextWorkingMoment(moment)
        let minutes = Int.clamped(max(0, pattern.durationDays) * Double(minutesPerDay))
        let finish: Date
        if pattern.durationUnits.hasPrefix("e") {
            finish = start.addingTimeInterval(Double(minutes) * 60)
        } else if minutes == 0 {
            finish = start
        } else {
            finish = time.advance(start, minutes: minutes)
        }
        return (start, finish)
    }
}
