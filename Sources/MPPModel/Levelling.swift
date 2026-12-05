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

/// Resource levelling, as Microsoft Project's Level Resources does it: delay
/// tasks so that no resource carries more work at once than its Max Units
/// allows, and leave the delays on the tasks the way Project saves them (#28,
/// roadmap #1146 phase 1).
///
/// This is Project's dialog in code. It finds over-allocations a day at a time
/// (Level Period Basis: Day by Day) against each resource's own working time,
/// walks the tasks in the chosen order, and
/// moves a task to the first day its resource has room for it, writing the
/// move as an elapsed-day levelling delay. A task is never moved past a
/// "must start/finish on" date, never past a priority of 1000, and never when
/// its resource says it cannot be levelled. Tasks already started, manual
/// tasks and milestones are left where they are; tasks that cannot level
/// still count against their resources' time.
public struct LevelingOptions: Sendable, Equatable {
    /// Project's Leveling Order.
    public enum Order: Sendable, Equatable {
        /// Delay tasks by ID, the higher ID yielding first.
        case idOnly
        /// Project's Standard order: predecessor relationships, total slack,
        /// dates, priority and constraints.
        case standard
        /// Priority first, then Standard's criteria.
        case priorityStandard
    }

    public var order: Order = .standard
    /// "Level within available slack": a delay may use a task's total slack and
    /// no more, even when that leaves it over-allocated.
    public var levelWithinSlack = false
    /// "Level assignments individually": accepted, but a delayed task moves as
    /// a whole; assignment-only delays are read and written, not calculated.
    public var levelIndividualAssignments = true
    /// "Leveling can create splits": accepted; a delayed task keeps its own
    /// work in one piece rather than being split around the resource.
    public var canSplit = true
    /// "Level proposed bookings": count proposed resources as booked.
    public var levelProposedBookings = false
    /// "Level from" and "Level to"; both nil levels the whole plan.
    public var from: Date?
    public var to: Date?

    public init() {}
}

public extension Project {
    /// Level every resource, as Project's Level Now does with these options.
    ///
    /// Each task's start and finish as they stand are saved in
    /// `preleveledStart` / `preleveledFinish`, as Project writes them, and the
    /// result is scheduled. Throws only what `Scheduler` throws: a dependency
    /// cycle or a link to a task that is not there.
    mutating func levelResources(options: LevelingOptions = LevelingOptions()) throws {
        // The dates Project writes as preleveled dates are the ones the plan
        // had before this run, not the scheduler's view of them. Only tasks
        // inside the levelling window and open to levelling get them; a task
        // levelling never looked at keeps none, as Project's files show.
        let saved = Dictionary(uniqueKeysWithValues: tasks.map {
            ($0.uid, (start: $0.start, finish: $0.finish))
        })
        let rangeStart = options.from ?? .distantPast
        let rangeEnd = options.to ?? .distantFuture
        for i in tasks.indices {
            let span = saved[tasks[i].uid] ?? (start: nil, finish: nil)
            guard let a = span.start ?? span.finish, let b = span.finish ?? span.start,
                  a <= rangeEnd, b >= rangeStart, tasks[i].priority < 1000 else { continue }
            tasks[i].preleveledStart = span.start
            tasks[i].preleveledFinish = span.finish
        }
        // One schedule for both the dates levelling reads and the dates it
        // writes; a file's saved late dates can be stale (#1146).
        try Scheduler.schedule(&self)
        levelFrom = options.from
        levelTo = options.to

        let byUID = Dictionary(resources.map { ($0.uid, $0) }, uniquingKeysWith: { a, _ in a })
        let assigned = Dictionary(grouping: assignments, by: \.taskUID)
        let summaryUIDs = Set(tasks.map(\.parentUID))
        let successors = Set(relations.map(\.predUID))
        let slack = totalFloats()
        let timeFor = workingTimes()
        let taskTimes = taskCalendarTimes()
        let resourceTimes = resourceCalendarTimes()
        let projectTime = taskTimes(nil)

        /// The working time of one assignment: its resource's calendar within
        /// the task's own, or the task's alone when it ignores resource
        /// calendars (#685).
        func assignmentTime(_ task: ProjectTask, _ resource: Resource) -> WorkingTime {
            assignmentWorkingTime(task, resource: resource,
                                  taskTimes: taskTimes, resourceTimes: resourceTimes)
        }
        /// The resource's own calendar, where the plan gives it one.
        func resourceTime(_ resource: Resource) -> WorkingTime {
            resourceTimes[resource.uid] ?? projectTime
        }
        /// Working minutes of an assignment in `[from, to)`.
        func workMinutes(_ task: ProjectTask, _ resource: Resource, _ from: Date, _ to: Date) -> Int {
            assignmentTime(task, resource).minutes(from: from, to: to)
        }

        /// Whether levelling may move this resource's work at all.
        func levelable(_ resource: Resource) -> Bool {
            resource.canLevel && (resource.bookingType == .committed || options.levelProposedBookings)
        }
        /// Whether this task may be delayed. A priority of 1000 is Project's
        /// "do not level", and a manual or started task keeps its dates.
        func canDelay(_ task: ProjectTask) -> Bool {
            guard !task.summary, !summaryUIDs.contains(task.uid), task.active,
                  task.percentComplete == 0, task.priority < 1000, !task.manual,
                  (assigned[task.uid] ?? []).contains(where: { byUID[$0.resourceUID].map(levelable) ?? false })
            else { return false }
            // A "must start on" task has nowhere to move to.
            if task.constraint == "MSO" || task.constraint == "MFO" { return false }
            return true
        }
        let movable = Set(tasks.filter(canDelay).map(\.uid))

        // Work already placed on each resource, in minutes, by wall-clock day
        // number: each assignment on its own working calendar.
        var load: [Int: [Int: Double]] = [:]
        func addLoad(of task: ProjectTask, start: Date?, finish: Date?) {
            guard task.active, let start, let finish, finish > start else { return }
            for a in assigned[task.uid] ?? [] {
                guard let resource = byUID[a.resourceUID] else { continue }
                var day = MPPTime.startOfDay(start)
                while day <= finish {
                    let end = MPPTime.adding(days: 1, to: day)
                    let from = max(start, day), to = min(finish, end)
                    let minutes = to > from ? workMinutes(task, resource, from, to) : 0
                    if minutes > 0 {
                        load[a.resourceUID, default: [:]][MPPTime.dayNumber(day), default: 0] +=
                            a.units * Double(minutes)
                    }
                    day = end
                }
            }
        }
        func inRange(_ day: Date) -> Bool {
            if let from = options.from, day < MPPTime.startOfDay(from) { return false }
            if let to = options.to, day > MPPTime.startOfDay(to) { return false }
            return true
        }
        /// The first moment at or after `start` where this task's resource has
        /// room for all of it, looking a day (or an hour) at a time.
        func place(_ task: ProjectTask, from start: Date) -> Date {
            let duration = Int.clamped(task.durationDays * Double(minutesPerDay)) + task.splitMinutes
            let time = timeFor(task)
            // An assignment above its resource's Max Units cannot fit any day;
            // Project splits it, which is not modelled here.
            if (assigned[task.uid] ?? []).contains(where: {
                guard let r = byUID[$0.resourceUID] else { return false }
                return $0.units > max(0.01, r.maxUnits) + 0.001
            }) {
                return time.nextWorkingMoment(start)
            }
            var candidate = time.nextWorkingMoment(start)
            let step: (Date) -> Date = {
                time.nextWorkingMoment(MPPTime.adding(days: 1, to: MPPTime.startOfDay($0)))
            }
            for _ in 0..<10_000 {
                let finish = task.durationDays <= 0
                    ? candidate
                    : task.isElapsed ? candidate.addingTimeInterval(Double(duration) * 60)
                                     : time.advance(candidate, minutes: duration)
                var fits = true
                if finish > candidate {
                    for a in assigned[task.uid] ?? [] {
                        guard let resource = byUID[a.resourceUID], levelable(resource) else { continue }
                        var day = MPPTime.startOfDay(candidate)
                        while day <= finish, fits {
                            let end = MPPTime.adding(days: 1, to: day)
                            let lo = max(candidate, day), hi = min(finish, end)
                            if hi > lo, inRange(day) {
                                // The day's work against the time the resource
                                // has that day, as Project's Day by Day check.
                                let available = resourceTime(resource).minutes(from: day, to: end)
                                let work = a.units * Double(workMinutes(task, resource, lo, hi))
                                let capacity = max(0.01, resource.maxUnits) * Double(available)
                                if work > 0.001,
                                   (load[a.resourceUID]?[MPPTime.dayNumber(day)] ?? 0) + work > capacity + 0.001 {
                                    fits = false
                                }
                            }
                            day = end
                        }
                        if !fits { break }
                    }
                }
                if fits { return candidate }
                let next = step(candidate)
                if next <= candidate { break }
                candidate = next
            }
            // A task whose own units exceed Max Units cannot fit at any date;
            // Project splits it. Leave it where it is rather than move it for
            // ever (the split itself is not modelled).
            return time.nextWorkingMoment(start)
        }
        /// The delay, in elapsed minutes, from `from` to `to`: the unit Project
        /// writes levelling delays in.
        func elapsedMinutes(from: Date, to: Date) -> Double {
            max(0, (to.timeIntervalSince(from) / 60).rounded())
        }
        /// Project's order: the task that gives way first comes last in this
        /// list, so walking it places the tasks that keep their dates first.
        func standardLess(_ a: ProjectTask, _ b: ProjectTask, hasLinks: Bool) -> Bool {
            if options.order == .priorityStandard, a.priority != b.priority {
                return a.priority > b.priority
            }
            if hasLinks, !options.levelWithinSlack {
                // Predecessor relationships first: a task with successors is
                // protected, so a chain is placed before a task that can slide.
                let sa = successors.contains(a.uid), sb = successors.contains(b.uid)
                if sa != sb { return sa }
                // Then total slack: with successors the least slack is kept
                // first; without, the most slack is the one that gives way.
                let ka = Double(slack[a.uid] ?? 0) * (sa ? 1 : -1)
                let kb = Double(slack[b.uid] ?? 0) * (sb ? 1 : -1)
                if ka != kb { return ka < kb }
            } else {
                // No links, or levelling within slack, makes slack the order.
                let ka = Double(slack[a.uid] ?? 0), kb = Double(slack[b.uid] ?? 0)
                if ka != kb { return ka < kb }
            }
            if a.priority != b.priority { return a.priority > b.priority }
            let da = a.start ?? .distantPast, db = b.start ?? .distantPast
            if da != db { return da < db }
            return a.rowID != b.rowID ? a.rowID < b.rowID : a.uid < b.uid
        }
        let hasLinks = !relations.isEmpty
        var queue = tasks.filter { movable.contains($0.uid) }.sorted {
            options.order == .idOnly
                ? ($0.rowID != $1.rowID ? $0.rowID < $1.rowID : $0.uid < $1.uid)
                : standardLess($0, $1, hasLinks: hasLinks)
        }
        var placed = Set(tasks.map(\.uid).filter { !movable.contains($0) })
        var predecessors: [Int: [Int]] = [:]
        for rel in relations { predecessors[rel.succUID, default: []].append(rel.predUID) }

        // What cannot be moved still occupies its resources.
        for t in tasks where !movable.contains(t.uid) { addLoad(of: t, start: t.start, finish: t.finish) }

        while !queue.isEmpty {
            // A successor waits for its predecessors, even when the order puts
            // it first, so its start is measured from their levelled dates.
            guard let pick = queue.firstIndex(where: {
                (predecessors[$0.uid] ?? []).allSatisfy { placed.contains($0) }
            }) ?? queue.indices.first else { break }
            let task = queue.remove(at: pick)
            let i = tasks.firstIndex { $0.uid == task.uid }!
            var probe = self
            probe.tasks[i].levelingDelay = 0
            try Scheduler.schedule(&probe)
            guard let base = probe.tasks[i].start else {
                placed.insert(task.uid)
                continue
            }
            var target = place(task, from: base)
            if options.levelWithinSlack, target > base,
               let allowed = probe.totalFloatMinutes(uid: task.uid) {
                let time = timeFor(task)
                let limit = time.nextWorkingMoment(time.advance(base, minutes: max(0, allowed)))
                if limit < target { target = limit }
            }
            let delay = elapsedMinutes(from: base, to: target)
            tasks[i].levelingDelay = delay
            tasks[i].levelingDelayUnits = "ed"
            try Scheduler.schedule(&self)
            placed.insert(task.uid)
            addLoad(of: tasks[i], start: tasks[i].start, finish: tasks[i].finish)
        }
        // Summaries span their children and the plan finishes where its tasks do.
        try Scheduler.schedule(&self)
        // A free milestone stays at the time Project saved: the scheduler rolls
        // a zero-duration task on to the working day, but Project keeps a
        // milestone date entered at midnight.
        for i in tasks.indices {
            let uid = tasks[i].uid
            if tasks[i].durationDays == 0, tasks[i].levelingDelay == 0,
               (predecessors[uid] ?? []).isEmpty, !successors.contains(uid),
               let start = saved[uid]?.start, let finish = saved[uid]?.finish {
                tasks[i].start = start
                tasks[i].finish = finish
            }
        }
        finish = tasks.compactMap(\.finish).max()
        // Project saves each assignment with its task's dates; the resource
        // load reads them, so a delayed task's assignments move with it.
        let taskByUID = Dictionary(tasks.map { ($0.uid, $0) }, uniquingKeysWith: { a, _ in a })
        for i in assignments.indices {
            guard let task = taskByUID[assignments[i].taskUID] else { continue }
            assignments[i].start = task.start
            assignments[i].finish = task.finish
        }
    }

    /// Clear Leveling: every task and assignment delay goes back to 0, so the
    /// scheduler restores the dates the plan had before it was levelled.
    /// Preleveled dates are kept, as Project keeps them.
    mutating func clearLeveling() {
        for i in tasks.indices {
            tasks[i].levelingDelay = 0
            tasks[i].levelingDelayUnits = "ed"
        }
        for i in assignments.indices {
            assignments[i].levelingDelay = 0
            // The assignment's own dates were the levelled ones; once the
            // scheduler restores the task's dates, it follows them again.
            assignments[i].start = nil
            assignments[i].finish = nil
        }
    }
}
