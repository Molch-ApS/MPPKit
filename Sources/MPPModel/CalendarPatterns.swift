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

/// How a calendar exception repeats: Project's "Recurrence pattern" in the
/// Change Working Time dialog.
///
/// The exception's own `start` and `finish` are the range it applies to, so
/// `CalendarRecurrence` only says which days inside that range are affected.
/// Project also keeps a count (its "occurrences") beside the range; it is read
/// and written unchanged.
///
/// The four forms match MSPDI's `Type` element (1/7 daily, 6 weekly, 4/5
/// monthly, 2/3 yearly) and the recurrence type word in the `.mpp` calendar
/// blob, which use the same numbering (see `CalendarData`).
public struct CalendarRecurrence: Equatable, Codable, Sendable {
    public var frequency: RecurrenceFrequency
    /// Every `interval` days, weeks or months; yearly patterns repeat yearly.
    public var interval: Int
    /// Project's number of occurrences, kept so a file written back is the
    /// same one Project wrote.
    public var occurrences: Int
    /// A weekly pattern's weekdays (`1` = Sunday ... `7` = Saturday).
    public var weeklyDays: Set<Int>
    /// The relative monthly/yearly form ("the third Monday") rather than a day
    /// of the month.
    public var relative: Bool
    /// A day of the month, or the ordinal of a relative pattern (5 is last).
    public var dayNumber: Int
    /// The weekday of a relative monthly or yearly pattern.
    public var dayOfWeek: Int?
    /// The month (1...12) of a yearly pattern.
    public var monthNumber: Int?

    public init(frequency: RecurrenceFrequency, interval: Int = 1, occurrences: Int = 1,
                weeklyDays: Set<Int> = [], relative: Bool = false, dayNumber: Int = 1,
                dayOfWeek: Int? = nil, monthNumber: Int? = nil) {
        self.frequency = frequency
        self.interval = max(1, interval)
        self.occurrences = max(1, occurrences)
        self.weeklyDays = weeklyDays
        self.relative = relative
        self.dayNumber = max(1, dayNumber)
        self.dayOfWeek = dayOfWeek
        self.monthNumber = monthNumber
    }
}

/// A named working week: a date range in which the calendar follows its own
/// week rather than the calendar's normal week.
///
/// Project's Change Working Time dialog calls these "work weeks"; MSPDI stores
/// them in `WorkWeeks` and MPP14 after the calendar's exceptions. `week` has
/// the same shape as `ProjectCalendar.week`: an absent weekday keeps the
/// calendar's normal week, `nil` is non-working, and ranges are working times.
public struct CalendarWorkWeek: Equatable, Codable, Sendable {
    public var name: String
    /// Wall-clock midnight of the first day.
    public var start: Date
    /// Wall-clock midnight of the last day.
    public var finish: Date
    public var week: [Int: [ClosedRange<Int>]?]

    public init(name: String, start: Date, finish: Date,
                week: [Int: [ClosedRange<Int>]?] = [:]) {
        self.name = name
        self.start = MPPTime.startOfDay(start)
        self.finish = MPPTime.startOfDay(finish)
        self.week = week
    }
}

extension CalendarException {
    /// A recurring exception as the plain exceptions it stands for. Project
    /// keeps a daily range with an interval of one day as one range; every
    /// other pattern becomes one exception per occurrence date, which is what
    /// Project itself writes when it expands a calendar for another tool.
    public var expanded: [CalendarException] {
        guard let recurrence else { return [self] }
        // An everyday pattern ending on the range's last day is the same as
        // the plain range; one ending after a count stops before it may.
        if recurrence.frequency == .daily && recurrence.interval == 1
            && !enteredByOccurrences { return [self] }
        return occurrenceDates().map {
            CalendarException(start: $0, name: name, working: working)
        }
    }

    /// The dates a recurring exception falls on, inside its range and in
    /// ascending order. Empty for a non-recurring exception.
    public func occurrenceDates() -> [Date] {
        guard let recurrence else { return [] }
        let first = MPPTime.startOfDay(start)
        let last = finish.map(MPPTime.startOfDay)
        let interval = max(1, recurrence.interval)
        // "End after" counts occurrences; "End by" stops on the range's last
        // day, which is the start day when the model has no separate finish.
        let dateEnd = last ?? (enteredByOccurrences ? nil : first)
        let countLimit = enteredByOccurrences ? max(1, recurrence.occurrences) : 100_000
        var out: [Date] = []

        func more(_ day: Date) -> Bool {
            guard out.count < countLimit else { return false }
            return dateEnd.map { day <= $0 } ?? true
        }

        switch recurrence.frequency {
        case .daily:
            var day = first
            while more(day) {
                out.append(day)
                day = MPPTime.adding(days: interval, to: day)
            }

        case .weekly:
            let days = recurrence.weeklyDays.isEmpty
                ? Set([MPPTime.weekday(first)]) : recurrence.weeklyDays
            var week = MPPTime.adding(days: -(MPPTime.weekday(first) - 1), to: first)
            while out.count < countLimit {
                if let dateEnd, week > dateEnd { break }
                for weekday in days.sorted() {
                    let day = MPPTime.adding(days: weekday - 1, to: week)
                    guard day >= first, more(day) else {
                        if let dateEnd, day > dateEnd { return out }
                        continue
                    }
                    out.append(day)
                }
                week = MPPTime.adding(days: 7 * interval, to: week)
            }

        case .monthly:
            var (year, month, _) = MPPTime.yearMonthDay(first)
            let weekday = recurrence.dayOfWeek ?? MPPTime.weekday(first)
            if recurrence.relative {
                while out.count < countLimit {
                    let day = Self.relativeDay(year: year, month: month,
                                               ordinal: recurrence.dayNumber, weekday: weekday)
                    if day >= first {
                        guard more(day) else { break }
                        out.append(day)
                    } else if let dateEnd, MPPTime.date(year, month, 1) > dateEnd {
                        break
                    }
                    (year, month) = Self.monthAfter(year: year, month: month, by: interval)
                    if let dateEnd, MPPTime.date(year, month, 1) > dateEnd { break }
                }
            } else {
                // Project starts in the month after the range start when the
                // required day of the month has already passed.
                var day = Self.monthDay(year: year, month: month, day: recurrence.dayNumber)
                if day < first {
                    (year, month) = Self.monthAfter(year: year, month: month, by: 1)
                    day = Self.monthDay(year: year, month: month, day: recurrence.dayNumber)
                }
                while out.count < countLimit {
                    guard more(day) else { break }
                    out.append(day)
                    (year, month) = Self.monthAfter(year: year, month: month, by: interval)
                    day = Self.monthDay(year: year, month: month, day: recurrence.dayNumber)
                }
            }

        case .yearly:
            var (year, _, _) = MPPTime.yearMonthDay(first)
            let month = min(max(1, recurrence.monthNumber ?? MPPTime.yearMonthDay(first).month), 12)
            let weekday = recurrence.dayOfWeek ?? MPPTime.weekday(first)
            if recurrence.relative {
                while out.count < countLimit {
                    let day = Self.relativeDay(year: year, month: month,
                                               ordinal: recurrence.dayNumber, weekday: weekday)
                    if day >= first {
                        guard more(day) else { break }
                        out.append(day)
                    }
                    year += interval
                }
            } else {
                var day = Self.monthDay(year: year, month: month, day: recurrence.dayNumber)
                if day < first { year += 1; day = Self.monthDay(year: year, month: month, day: recurrence.dayNumber) }
                while out.count < countLimit {
                    guard more(day) else { break }
                    out.append(day)
                    year += interval
                    day = Self.monthDay(year: year, month: month, day: recurrence.dayNumber)
                }
            }
        }
        return out
    }

    /// The 1st of the month, moved forward by `by` months.
    private static func monthAfter(year: Int, month: Int, by: Int) -> (Int, Int) {
        let total = year * 12 + (month - 1) + max(1, by)
        return (total / 12, total % 12 + 1)
    }

    /// A day of a month, clamped to the month's last day as Project does.
    private static func monthDay(year: Int, month: Int, day: Int) -> Date {
        MPPTime.date(year, month, min(max(1, day), MPPTime.daysInMonth(year, month)))
    }

    /// Project's "first Monday", "third Tuesday", "last Friday": ordinal 5 is
    /// the last weekday of the month.
    private static func relativeDay(year: Int, month: Int, ordinal: Int, weekday: Int) -> Date {
        let first = MPPTime.date(year, month, 1)
        if ordinal > 4 {
            let last = monthDay(year: year, month: month, day: MPPTime.daysInMonth(year, month))
            let back = (MPPTime.weekday(last) - weekday + 7) % 7
            return MPPTime.adding(days: -back, to: last)
        }
        let ahead = (weekday - MPPTime.weekday(first) + 7) % 7
        return MPPTime.adding(days: ahead + 7 * (max(1, ordinal) - 1), to: first)
    }
}

extension ProjectCalendar {
    /// The calendar's exceptions with recurring patterns expanded, and its
    /// named work weeks turned into one exception per day in their range.
    ///
    /// Work weeks come first so an exception on a day inside one still wins,
    /// which is how Project applies the two together.
    public var expandedExceptions: [CalendarException] {
        workWeekExceptions + exceptions.flatMap(\.expanded)
    }

    /// One exception per day of every named work week. A day the work week
    /// leaves unset follows the calendar's normal week.
    public var workWeekExceptions: [CalendarException] {
        var out: [CalendarException] = []
        var budget = WorkingTime.exceptionDayLimit
        for workWeek in workWeeks {
            let first = MPPTime.startOfDay(workWeek.start)
            let last = MPPTime.startOfDay(workWeek.finish)
            guard first <= last else { continue }
            var day = first
            while day <= last, budget > 0 {
                let weekday = MPPTime.weekday(day)
                let ranges = workWeek.week[weekday].map { $0 ?? [] }
                    ?? workingRanges(weekday: weekday)
                out.append(CalendarException(start: day, name: workWeek.name, working: ranges))
                day = MPPTime.adding(days: 1, to: day)
                budget -= 1
            }
        }
        return out
    }
}
