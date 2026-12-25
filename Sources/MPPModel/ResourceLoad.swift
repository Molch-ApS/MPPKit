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

/// One day of a resource's timephased load.
public struct ResourceLoadDay: Equatable, Sendable {
    /// Wall-clock midnight of the day.
    public var date: Date
    /// Work the resource has that day, in minutes.
    public var workMinutes: Double
    /// Working minutes the resource's own calendar gives the day: 0 on a day
    /// off or at the weekend.
    public var workingMinutes: Int
    /// Work Max Units allow in that day's working time, in minutes.
    public var capacityMinutes: Double
    /// The most units the resource carries at any one moment that day, all
    /// assignments added up. 1.0 is one full-time person.
    public var units: Double

    public init(date: Date, workMinutes: Double, workingMinutes: Int,
                capacityMinutes: Double, units: Double) {
        self.date = date
        self.workMinutes = workMinutes
        self.workingMinutes = workingMinutes
        self.capacityMinutes = capacityMinutes
        self.units = units
    }

    /// Project's Overallocated for the day: more work than Max Units allow in
    /// that day's working time. The flag is day by day, as Project's Resource
    /// Usage shows it; a short task that fits the day is not over even when
    /// the units it adds up to at one moment are above 100%.
    public var isOverAllocated: Bool { workMinutes > capacityMinutes + 0.001 }
}

/// One week of a resource's timephased load.
public struct ResourceLoadWeek: Equatable, Sendable {
    /// Wall-clock midnight the week starts on.
    public var start: Date
    /// Wall-clock midnight after the week.
    public var end: Date
    /// Work the resource has that week, in minutes.
    public var workMinutes: Double
    /// Work Max Units allow in the week's working time, in minutes.
    public var capacityMinutes: Double
    /// The most units the resource carries at any one moment that week.
    public var units: Double

    public init(start: Date, end: Date, workMinutes: Double,
                capacityMinutes: Double, units: Double) {
        self.start = start
        self.end = end
        self.workMinutes = workMinutes
        self.capacityMinutes = capacityMinutes
        self.units = units
    }

    public var isOverAllocated: Bool { workMinutes > capacityMinutes + 0.001 }
}

/// A stretch of a resource's working time with a constant number of units:
/// one assignment, or several whose work overlaps.
public struct ResourceLoadSpan: Equatable, Sendable {
    public var start: Date
    public var finish: Date
    /// All assignments' units added up over the span; 1.0 is full time.
    public var units: Double

    public init(start: Date, finish: Date, units: Double) {
        self.start = start
        self.finish = finish
        self.units = units
    }
}

/// Resource loading: how much work each person is carrying, day by day and
/// week by week, and the most they are booked at one time.
///
/// This lives in the model rather than in a view because two places need the same
/// answer — the Resources screen draws it, and the schedule's status bar reports
/// how many people are over capacity. A figure that decides whether someone is
/// double-booked must be computed once: two implementations that disagree by a
/// rounding step would put "0 over-allocated" on one screen and a red bar on
/// another, and the user would be right to trust neither.
public extension Project {

    /// The most one person can work: the highest availability row when the
    /// resource has a table, else Max Units. Used where a single figure is
    /// wanted, such as a summary's peak against capacity; a day's load uses
    /// `capacity(of:on:)`, because the table can change it from day to day.
    func capacity(of resource: Resource) -> Double {
        max(0.01, resource.availability.map(\.units).max() ?? resource.maxUnits)
    }

    /// The units a resource has available on `day`: the availability row that
    /// covers it, or Max Units when it has no table. Outside every row the
    /// resource is unavailable, so the capacity is zero.
    func capacity(of resource: Resource, on day: Date) -> Double {
        guard !resource.availability.isEmpty else { return max(0.01, resource.maxUnits) }
        let start = MPPTime.startOfDay(day)
        let end = MPPTime.adding(days: 1, to: start)
        guard let row = resource.availability.first(where: {
            $0.from < end && $0.to >= start
        }) else { return 0 }
        return max(0, row.units)
    }

    /// The resource's work day by day, from the first assignment's start to the
    /// last one's finish, weekends and days off included with no work.
    ///
    /// Work follows Project: an assignment works at its units for every working
    /// minute on the resource's calendar (and its task's calendar, where the
    /// task has one) until its work is done, so a day off inside a task holds
    /// no work and a half-day task finishes at noon. A task whose "Scheduling
    /// ignores resource calendars" is set works on its own calendar instead,
    /// so a resource can show work on one of its days off (#685).
    func dailyLoad(of resource: Resource) -> [ResourceLoadDay] {
        timeline(of: resource).days
    }

    /// The resource's bookings as stretches of constant units: Project's
    /// timephased units, where overlapping assignments add up.
    func loadSpans(of resource: Resource) -> [ResourceLoadSpan] {
        timeline(of: resource).spans
    }

    /// Work per week in minutes, with the busiest units in the week.
    ///
    /// Weeks are calendar weeks starting from the resource's first assignment,
    /// so the series is comparable between people; `firstWeekday` is the day
    /// weeks start on, as Foundation counts (1 Sunday, 2 Monday, the default:
    /// ISO 8601).
    func weeklyWork(of resource: Resource, limit: Int = 260, firstWeekday: Int = 2) -> [ResourceLoadWeek] {
        let load = timeline(of: resource)
        guard let first = load.days.first?.date, let last = load.days.last?.date else { return [] }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        calendar.firstWeekday = (1...7).contains(firstWeekday) ? firstWeekday : 2
        var week = calendar.dateInterval(of: .weekOfYear, for: first)?.start ?? first
        let byDay = Dictionary(load.days.map { (MPPTime.dayNumber($0.date), $0) },
                               uniquingKeysWith: { a, _ in a })
        var out: [ResourceLoadWeek] = []
        while week <= last, out.count < limit {
            let end = MPPTime.adding(days: 7, to: week)
            var work = 0.0, weekCapacity = 0.0, units = 0.0
            for offset in 0..<7 {
                let day = MPPTime.adding(days: offset, to: week)
                if let entry = byDay[MPPTime.dayNumber(day)] {
                    work += entry.workMinutes
                    units = max(units, entry.units)
                }
                let working = load.time.ranges(on: day).reduce(0) {
                    $0 + $1.upperBound - $1.lowerBound
                }
                weekCapacity += Double(working) * capacity(of: resource, on: day)
            }
            out.append(ResourceLoadWeek(start: week, end: end, workMinutes: work,
                                        capacityMinutes: weekCapacity, units: units))
            week = end
        }
        return out
    }

    /// Load per week for one resource, as a multiple of *their own* capacity.
    ///
    /// Weeks are calendar weeks starting from the resource's first assignment, so
    /// the series is comparable between people: 1.0 means full, 1.6 means booked
    /// six tenths beyond what they have. `firstWeekday` is the day weeks start on,
    /// as Foundation counts (1 Sunday, 2 Monday, the default: ISO 8601).
    func weeklyLoad(of resource: Resource, limit: Int = 260, firstWeekday: Int = 2) -> [Double] {
        weeklyWork(of: resource, limit: limit, firstWeekday: firstWeekday).map {
            $0.capacityMinutes > 0 ? $0.workMinutes / $0.capacityMinutes : 0
        }
    }

    /// The most a resource is booked at any one time, in units: Project's Peak
    /// Units. Every assignment's units are added up while its work overlaps
    /// another's.
    ///
    /// This is the figure to hold against Max Units. It can be above capacity
    /// while the resource is not overallocated: two half-day tasks in one day
    /// meet at 200% for an hour but leave the day's work within its hours.
    func peakUnits(of resource: Resource) -> Double {
        timeline(of: resource).spans.map(\.units).max() ?? 0
    }

    /// The most a resource is booked at any one time: `peakUnits(of:)`, under
    /// the name the apps already call.
    func peakLoad(of resource: Resource) -> Double {
        peakUnits(of: resource)
    }

    /// Whether the resource is scheduled for more work than Max Units allow in
    /// any day's working time: Project's Overallocated.
    ///
    /// The check is Day by Day, Project's default window for levelling, so a
    /// day over capacity flags the resource even when the week's average is
    /// under it, and two short tasks that fill a day without exceeding its
    /// hours do not.
    func isOverAllocated(_ resource: Resource) -> Bool {
        timeline(of: resource).days.contains(where: \.isOverAllocated)
    }

    /// The days on which the resource has more work than Max Units allow, the
    /// periods a levelling pass would look at first.
    func overAllocatedPeriods(of resource: Resource) -> [ResourceLoadDay] {
        timeline(of: resource).days.filter(\.isOverAllocated)
    }

    /// The tasks under way while the resource is booked beyond their Max
    /// Units, by `uid`: the ones to move, shorten or hand to someone else.
    func overAllocatedTasks(of resource: Resource) -> Set<Int> {
        let load = timeline(of: resource)
        var over = Set<Int>()
        for day in load.days where day.isOverAllocated {
            let end = MPPTime.adding(days: 1, to: day.date)
            for interval in load.intervals where interval.start < end && interval.finish > day.date {
                over.insert(interval.taskUID)
            }
        }
        return over
    }

    /// Every task that has someone over-allocated on it while it runs.
    func overAllocatedTasks() -> Set<Int> {
        resources.reduce(into: Set<Int>()) { $0.formUnion(overAllocatedTasks(of: $1)) }
    }

    /// How many people are over-allocated, and by how much at the worst.
    ///
    /// Returns the count and the highest load seen, against each person's own
    /// capacity, so a caller can say "2 over capacity" without recomputing. The count is what belongs on the schedule's
    /// status bar: a plan whose dates are fine and whose people are double-booked
    /// is not a plan that can be executed, and nothing else on that screen says so.
    func allocationSummary() -> (over: Int, peak: Double) {
        guard !resources.isEmpty else { return (0, 0) }
        var over = 0
        var peak = 0.0
        for resource in resources {
            let load = timeline(of: resource)
            peak = max(peak, (load.spans.map(\.units).max() ?? 0) / capacity(of: resource))
            if load.days.contains(where: \.isOverAllocated) { over += 1 }
        }
        return (over, peak)
    }
}

/// One stretch of work: an assignment working on one calendar range.
private struct LoadInterval {
    var start: Date
    var finish: Date
    /// Minutes of work per working minute (1.0 at 100%).
    var units: Double
    var taskUID: Int
}

/// A resource's assignments laid out in time, and the days and spans that
/// follow from them.
private struct ResourceTimeline {
    var intervals: [LoadInterval] = []
    var days: [ResourceLoadDay] = []
    var spans: [ResourceLoadSpan] = []
    var time: WorkingTime
}

private extension Project {
    /// The resource's own working time: its base calendar's week and
    /// exceptions with its own over them, as `resourceCalendarTimes()` builds
    /// it for the scheduler.
    func ownWorkingTime(of resource: Resource) -> WorkingTime? {
        guard let uid = resource.calendarUID,
              let own = resourceCalendars.first(where: { $0.uid == uid }) else { return nil }
        return WorkingTime(calendar: resolvedResourceCalendar(own))
    }

    /// Lay the resource's assignments out in time once.
    func timeline(of resource: Resource) -> ResourceTimeline {
        let byUID = Dictionary(tasks.map { ($0.uid, $0) }, uniquingKeysWith: { a, _ in a })
        let taskTimes = taskCalendarTimes()
        let resourceTimes = resourceCalendarTimes()
        let resourceTime = ownWorkingTime(of: resource)
        let ownTime = resourceTime ?? WorkingTime(calendar: calendar)
        // Material and cost resources carry no work: Project has no load for
        // them.
        guard resource.type != "material", resource.type != "cost" else {
            return ResourceTimeline(time: ownTime)
        }
        var intervals: [LoadInterval] = []
        var first: Date?
        var last: Date?
        for a in assignments where a.resourceUID == resource.uid {
            guard let task = byUID[a.taskUID], a.units > 0 else { continue }
            guard let start = a.start ?? task.start, let finish = a.finish ?? task.finish,
                  finish > start else { continue }
            let time = assignmentWorkingTime(task, resource: resource,
                                             taskTimes: taskTimes, resourceTimes: resourceTimes)
            let segments = workingSegments(time, from: start, to: finish)
            let available = segments.reduce(0.0) { $0 + Double($1.minutes) }
            // The work the file holds, or the work the assignment's days hold
            // at its units (the task's duration on its own calendars).
            let work = a.workHours > 0 ? a.workHours * 60 : a.units * available
            guard work > 0.001, available > 0 else { continue }
            // Flat contour: the work is spread evenly over the assignment's
            // working days, so every working minute carries the same units.
            // Other contours are not modelled; the file's work is kept and
            // spread flat, which is Project's Flat shape.
            let rate = work / available
            for segment in segments {
                intervals.append(LoadInterval(start: segment.start, finish: segment.finish,
                                              units: rate, taskUID: task.uid))
            }
            first = min(first ?? start, start)
            last = max(last ?? finish, finish)
        }
        guard let from = first, let to = last else {
            return ResourceTimeline(time: ownTime)
        }

        var days: [ResourceLoadDay] = []
        var day = MPPTime.startOfDay(from)
        let finalDay = MPPTime.startOfDay(to)
        var guardCount = 0
        while day <= finalDay, guardCount < 36_600 {
            let next = MPPTime.adding(days: 1, to: day)
            let working = ownTime.ranges(on: day).reduce(0) { $0 + $1.upperBound - $1.lowerBound }
            let inDay = intervals.filter { $0.start < next && $0.finish > day }
            let work = inDay.reduce(0.0) { sum, interval in
                let lo = max(interval.start, day), hi = min(interval.finish, next)
                return hi > lo ? sum + interval.units * hi.timeIntervalSince(lo) / 60 : sum
            }
            days.append(ResourceLoadDay(date: day, workMinutes: work,
                                        workingMinutes: working,
                                        capacityMinutes: Double(working) * capacity(of: resource, on: day),
                                        units: peak(inDay, from: day, to: next)))
            day = next
            guardCount += 1
        }
        return ResourceTimeline(intervals: intervals, days: days,
                                spans: spans(of: intervals), time: ownTime)
    }
}

/// The working ranges of `time` between two instants, split at day boundaries.
private func workingSegments(_ time: WorkingTime, from start: Date,
                             to finish: Date) -> [(start: Date, finish: Date, minutes: Int)] {
    guard finish > start else { return [] }
    var out: [(start: Date, finish: Date, minutes: Int)] = []
    var day = MPPTime.startOfDay(start)
    let lastDay = MPPTime.startOfDay(finish)
    var guardCount = 0
    while day <= lastDay, guardCount < 36_600 {
        for range in time.ranges(on: day) {
            let lo = max(day.addingTimeInterval(Double(range.lowerBound) * 60), start)
            let hi = min(day.addingTimeInterval(Double(range.upperBound) * 60), finish)
            let minutes = Int(((hi.timeIntervalSince(lo)) / 60).rounded())
            if hi > lo, minutes > 0 { out.append((lo, hi, minutes)) }
        }
        day = MPPTime.adding(days: 1, to: day)
        guardCount += 1
    }
    return out
}

/// The highest units carried at one moment in `[from, to)`.
private func peak(_ intervals: [LoadInterval], from: Date, to: Date) -> Double {
    var events: [(at: Date, units: Double)] = []
    for interval in intervals {
        let lo = max(interval.start, from), hi = min(interval.finish, to)
        guard hi > lo else { continue }
        events.append((lo, interval.units))
        events.append((hi, -interval.units))
    }
    // An end and a start at the same instant do not overlap.
    events.sort { $0.at == $1.at ? $0.units < $1.units : $0.at < $1.at }
    var active = 0.0, highest = 0.0
    for event in events {
        active += event.units
        highest = max(highest, active)
    }
    return highest
}

/// A resource pool's load: every pool resource's work over all its sharers.
public extension Project {

    /// Each pool resource's load day by day across every sharer, keyed by the
    /// resource's `uid`.
    ///
    /// A resource is shared work: two plans that each book Ana for a full day
    /// put sixteen hours against one eight-hour day, and Project reports her
    /// overallocated. Each sharer is laid out through `sharingResources(from:)`
    /// first so its assignments land on the pool's resource uids. The pool
    /// plan itself is counted too when it has assignments of its own, as
    /// Project's pool shows those alongside the sharers'. `units` adds each
    /// plan's peak for the day, an upper bound when two plans' peaks fall at
    /// different moments; the overallocated flag follows the work and capacity.
    func poolLoad(sharers: [Project]) -> [Int: [ResourceLoadDay]] {
        var out: [Int: [ResourceLoadDay]] = [:]
        for resource in resources {
            out[resource.uid] = poolLoad(of: resource, sharers: sharers)
        }
        return out
    }

    /// One pool resource's load day by day across every sharer, from its
    /// first booked day to its last.
    func poolLoad(of resource: Resource, sharers: [Project]) -> [ResourceLoadDay] {
        var work: [Int: Double] = [:]
        var units: [Int: Double] = [:]
        var working: [Int: Int] = [:]
        var first: Date?
        var last: Date?

        func add(_ days: [ResourceLoadDay]) {
            for day in days {
                let number = MPPTime.dayNumber(day.date)
                work[number, default: 0] += day.workMinutes
                units[number, default: 0] += day.units
                working[number] = max(working[number] ?? 0, day.workingMinutes)
                first = min(first ?? day.date, day.date)
                last = max(last ?? day.date, day.date)
            }
        }

        add(dailyLoad(of: resource))
        for sharer in sharers {
            let shared = sharer.sharingResources(from: self, precedence: .pool)
            if let pooled = shared.resource(uid: resource.uid) {
                add(shared.dailyLoad(of: pooled))
            }
        }

        guard let from = first, let to = last else { return [] }
        let time = ownWorkingTime(of: resource) ?? WorkingTime(calendar: calendar)
        var out: [ResourceLoadDay] = []
        var day = MPPTime.startOfDay(from)
        let finalDay = MPPTime.startOfDay(to)
        var guardCount = 0
        while day <= finalDay, guardCount < 36_600 {
            let number = MPPTime.dayNumber(day)
            let workingMinutes = working[number]
                ?? time.ranges(on: day).reduce(0) { $0 + $1.upperBound - $1.lowerBound }
            out.append(ResourceLoadDay(date: day,
                                       workMinutes: work[number] ?? 0,
                                       workingMinutes: workingMinutes,
                                       capacityMinutes: Double(workingMinutes) * capacity(of: resource, on: day),
                                       units: units[number] ?? 0))
            day = MPPTime.adding(days: 1, to: day)
            guardCount += 1
        }
        return out
    }
}

/// The intervals merged into stretches of constant units, adjacent stretches
/// of the same units joined.
private func spans(of intervals: [LoadInterval]) -> [ResourceLoadSpan] {
    let points = Set(intervals.flatMap { [$0.start, $0.finish] }).sorted()
    guard points.count > 1 else { return [] }
    // Only the intervals under way at a point are added up there, in the order given:
    // a resource with thousands of assignments has few at any one moment.
    let byStart = intervals.indices.filter { intervals[$0].finish > intervals[$0].start }
        .sorted { intervals[$0].start < intervals[$1].start }
    var next = 0
    var active: [Int] = []
    var out: [ResourceLoadSpan] = []
    for i in 0..<(points.count - 1) {
        let start = points[i], finish = points[i + 1]
        active.removeAll { intervals[$0].finish <= start }
        let had = active.count
        while next < byStart.count, intervals[byStart[next]].start <= start {
            active.append(byStart[next])
            next += 1
        }
        if active.count > had { active.sort() }
        let units = active.reduce(0.0) { $0 + intervals[$1].units }
        guard units > 0.001 else { continue }
        if let last = out.last, last.finish == start, abs(last.units - units) < 0.001 {
            out[out.count - 1].finish = finish
        } else {
            out.append(ResourceLoadSpan(start: start, finish: finish, units: units))
        }
    }
    return out
}
