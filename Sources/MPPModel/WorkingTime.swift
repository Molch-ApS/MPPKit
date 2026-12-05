// MPPKit: Microsoft Project (.mpp) files in Swift
// Copyright (C) 2026 Henrik Petersen
//
// Portions are ported from pymppwriter, Copyright (c) Kevin McAleer,
// under the MIT License; see THIRD_PARTY_NOTICES.md.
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

/// Working-time arithmetic over a `ProjectCalendar`, in wall-clock minutes.
///
/// This is what turns "3 days starting Friday 13:00" into a finish date, and
/// what rolls a summary task's duration up from its children. All dates are
/// wall-clock (see `MPPTime`), so the arithmetic is independent of the
/// device's time zone.
public struct WorkingTime: Sendable {
    /// Working ranges per Foundation weekday (`1` = Sunday), sorted.
    public let windows: [Int: [ClosedRange<Int>]]
    /// Days (since the MPP epoch) whose hours an exception sets; an empty
    /// list is a non-working day.
    public let exceptionDays: [Int: [ClosedRange<Int>]]
    /// Non-working day numbers from exceptions.
    public var nonWorkingDays: Set<Int> { Set(exceptionDays.filter { $0.value.isEmpty }.keys) }

    /// Calendars worked side by side, each by its own (a task's resources):
    /// work starts when the first can start and is done when the last is.
    /// Empty for a single calendar.
    private let parts: [WorkingTime]

    /// A safety bound on day-by-day scans: a calendar with no working time at
    /// all must not loop forever.
    private static let scanLimit = 36_600
    /// The days all of a calendar's exceptions may cover together.
    public static let exceptionDayLimit = 400_000

    public init(calendar: ProjectCalendar?) {
        let cal = calendar ?? ProjectCalendar()
        var windows: [Int: [ClosedRange<Int>]] = [:]
        for weekday in 1...7 {
            let ranges = cal.workingRanges(weekday: weekday).sorted { $0.lowerBound < $1.lowerBound }
            if !ranges.isEmpty { windows[weekday] = ranges }
        }
        self.windows = windows
        var days: [Int: [ClosedRange<Int>]] = [:]
        // One entry per day: a damaged file's calendar can hold 9,999
        // exceptions of 65,535 days each. Real ones come nowhere near
        // `exceptionDayLimit` days together (Project's whole date range is about
        // 60,000); past it the rest are left out rather than take minutes and
        // gigabytes.
        var budget = Self.exceptionDayLimit
        // Recurring exceptions and named work weeks are applied as the days
        // they actually cover, as Project does.
        for x in cal.expandedExceptions {
            let first = MPPTime.dayNumber(x.start), last = MPPTime.dayNumber(x.lastDay)
            guard first <= last else { continue }
            guard last - first < budget else { break }
            budget -= last - first + 1
            let ranges = x.working.sorted { $0.lowerBound < $1.lowerBound }
            for d in first...last { days[d] = ranges }
        }
        self.exceptionDays = days
        self.parts = []
    }

    private init(windows: [Int: [ClosedRange<Int>]], exceptionDays: [Int: [ClosedRange<Int>]], parts: [WorkingTime]) {
        self.windows = windows
        self.exceptionDays = exceptionDays
        self.parts = parts
    }

    /// Several calendars worked side by side, as a task's resources each work
    /// their own: a stretch of work starts when the first can start and ends
    /// when the last is done, and a day's working ranges are all of theirs.
    public init(sideBySide calendars: [WorkingTime]) {
        let parts = calendars.flatMap { $0.parts.isEmpty ? [$0] : $0.parts }
        if parts.count == 1 {
            self = parts[0]
            return
        }
        var windows: [Int: [ClosedRange<Int>]] = [:]
        for weekday in 1...7 {
            let ranges = Self.union(parts.map { $0.windows[weekday] ?? [] })
            if !ranges.isEmpty { windows[weekday] = ranges }
        }
        var days: [Int: [ClosedRange<Int>]] = [:]
        for day in Set(parts.flatMap(\.exceptionDays.keys)) {
            let date = MPPTime.adding(days: day, to: MPPTime.epoch)
            days[day] = Self.union(parts.map { $0.ranges(on: date) })
        }
        self.init(windows: windows, exceptionDays: days, parts: parts)
    }

    /// The working time two calendars share: a task's own calendar and its
    /// resource's, which Project schedules the task in together.
    public func intersecting(_ other: WorkingTime) -> WorkingTime {
        if !parts.isEmpty { return WorkingTime(sideBySide: parts.map { $0.intersecting(other) }) }
        if !other.parts.isEmpty { return WorkingTime(sideBySide: other.parts.map { intersecting($0) }) }
        var windows: [Int: [ClosedRange<Int>]] = [:]
        for weekday in 1...7 {
            let ranges = Self.intersection(self.windows[weekday] ?? [], other.windows[weekday] ?? [])
            if !ranges.isEmpty { windows[weekday] = ranges }
        }
        var days: [Int: [ClosedRange<Int>]] = [:]
        for day in Set(exceptionDays.keys).union(other.exceptionDays.keys) {
            let date = MPPTime.adding(days: day, to: MPPTime.epoch)
            days[day] = Self.intersection(ranges(on: date), other.ranges(on: date))
        }
        return WorkingTime(windows: windows, exceptionDays: days, parts: [])
    }

    private static func union(_ lists: [[ClosedRange<Int>]]) -> [ClosedRange<Int>] {
        var out: [ClosedRange<Int>] = []
        for r in lists.joined().sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if let last = out.last, r.lowerBound <= last.upperBound {
                out[out.count - 1] = last.lowerBound...max(last.upperBound, r.upperBound)
            } else {
                out.append(r)
            }
        }
        return out
    }

    private static func intersection(_ a: [ClosedRange<Int>], _ b: [ClosedRange<Int>]) -> [ClosedRange<Int>] {
        var out: [ClosedRange<Int>] = []
        for x in a {
            for y in b {
                let lo = max(x.lowerBound, y.lowerBound), hi = min(x.upperBound, y.upperBound)
                if hi > lo { out.append(lo...hi) }
            }
        }
        return out.sorted { $0.lowerBound < $1.lowerBound }
    }

    /// The working ranges of the wall-clock day containing `day`.
    public func ranges(on day: Date) -> [ClosedRange<Int>] {
        if let ranges = exceptionDays[MPPTime.dayNumber(day)] { return ranges }
        return windows[MPPTime.weekday(day)] ?? []
    }

    /// Working minutes in a normal week.
    public var minutesPerWeek: Int {
        if !parts.isEmpty { return parts.map(\.minutesPerWeek).max() ?? 0 }
        return windows.values.joined().reduce(0) { $0 + $1.upperBound - $1.lowerBound }
    }

    /// Working minutes between two instants.
    public func minutes(from start: Date, to finish: Date) -> Int {
        if !parts.isEmpty { return parts.map { $0.minutes(from: start, to: finish) }.max() ?? 0 }
        guard finish > start else { return 0 }
        var total = 0
        var day = MPPTime.startOfDay(start)
        let lastDay = MPPTime.startOfDay(finish)
        let startMinute = MPPTime.minuteOfDay(start), finishMinute = MPPTime.minuteOfDay(finish)
        var guardCount = 0
        while day <= lastDay, guardCount < Self.scanLimit {
            for r in ranges(on: day) {
                let lo = day == MPPTime.startOfDay(start) ? max(r.lowerBound, startMinute) : r.lowerBound
                let hi = day == lastDay ? min(r.upperBound, finishMinute) : r.upperBound
                if hi > lo { total += hi - lo }
            }
            day = MPPTime.adding(days: 1, to: day)
            guardCount += 1
        }
        return total
    }

    /// The instant reached after `minutes` of working time from `start`.
    /// The result may sit on the end of a working range.
    public func advance(_ start: Date, minutes: Int) -> Date {
        if !parts.isEmpty { return parts.map { $0.advance(start, minutes: minutes) }.max() ?? start }
        var remaining = max(0, minutes)
        var day = MPPTime.startOfDay(start)
        let startDay = day, startMinute = MPPTime.minuteOfDay(start)
        for _ in 0..<Self.scanLimit {
            for r in ranges(on: day) {
                let lo = day == startDay ? max(r.lowerBound, startMinute) : r.lowerBound
                guard r.upperBound > lo else { continue }
                if remaining <= r.upperBound - lo {
                    return day.addingTimeInterval(Double(lo + remaining) * 60)
                }
                remaining -= r.upperBound - lo
            }
            day = MPPTime.adding(days: 1, to: day)
        }
        return start
    }

    /// The instant `minutes` of working time before `finish`. The result may
    /// sit on the start of a working range.
    public func retreat(_ finish: Date, minutes: Int) -> Date {
        if !parts.isEmpty { return parts.map { $0.retreat(finish, minutes: minutes) }.min() ?? finish }
        var remaining = max(0, minutes)
        var day = MPPTime.startOfDay(finish)
        let finishDay = day, finishMinute = MPPTime.minuteOfDay(finish)
        for _ in 0..<Self.scanLimit {
            for r in ranges(on: day).reversed() {
                let hi = day == finishDay ? min(r.upperBound, finishMinute) : r.upperBound
                guard hi > r.lowerBound else { continue }
                if remaining <= hi - r.lowerBound {
                    return day.addingTimeInterval(Double(hi - remaining) * 60)
                }
                remaining -= hi - r.lowerBound
            }
            day = MPPTime.adding(days: -1, to: day)
        }
        return finish
    }

    /// The first instant at or after `point` that work can start. The end of a
    /// range is not one: Project rolls 12:00 on to 13:00, and the end of the
    /// day on to the next morning.
    public func nextWorkingMoment(_ point: Date) -> Date {
        if !parts.isEmpty { return parts.map { $0.nextWorkingMoment(point) }.min() ?? point }
        var day = MPPTime.startOfDay(point)
        let pointDay = day, pointMinute = MPPTime.minuteOfDay(point)
        for _ in 0..<Self.scanLimit {
            for r in ranges(on: day) {
                let lo = day == pointDay ? max(r.lowerBound, pointMinute) : r.lowerBound
                if lo < r.upperBound { return day.addingTimeInterval(Double(lo) * 60) }
            }
            day = MPPTime.adding(days: 1, to: day)
        }
        return point
    }

    /// The last working instant at or before `point` — the end of the most
    /// recent range that has finished by then.
    public func previousWorkingMoment(_ point: Date) -> Date? {
        if !parts.isEmpty { return parts.compactMap { $0.previousWorkingMoment(point) }.max() }
        var day = MPPTime.startOfDay(point)
        let pointDay = day, pointMinute = MPPTime.minuteOfDay(point)
        for _ in 0..<3_700 {
            let ends = ranges(on: day).map(\.upperBound).filter { day < pointDay || $0 <= pointMinute }
            if let m = ends.max() { return day.addingTimeInterval(Double(m) * 60) }
            day = MPPTime.adding(days: -1, to: day)
        }
        return nil
    }

    /// Whether `point` falls inside a working range (end points excluded).
    public func isWorking(_ point: Date) -> Bool {
        let minute = MPPTime.minuteOfDay(point)
        return ranges(on: point).contains { $0.lowerBound <= minute && minute < $0.upperBound }
    }
}
