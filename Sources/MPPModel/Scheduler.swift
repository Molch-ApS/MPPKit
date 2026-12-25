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

/// A critical-path scheduler: the subset of Project's own scheduling needed
/// to give every task the dates Project gives it when it recalculates.
///
/// Handled: the four link types with lags and leads (working, elapsed or a
/// percentage of the predecessor), links on summary tasks (they bind every
/// task underneath), all eight constraints, deadlines, task calendars with
/// changed-hours exceptions, resource calendars (a task is worked in its work
/// resources' calendars, within its own calendar, each resource by its own,
/// unless the task ignores resource calendars), elapsed durations, split tasks
/// (their idle time is kept), milestones, manually scheduled tasks (left where
/// they are, but given late dates) and summary roll-up. Progress follows
/// Project: finished work has no float and holds nothing back; work under way
/// has its late start at its actual start and holds its predecessors only to
/// where its work has reached.
///
/// A backward pass then gives every task its late start and finish (and so
/// slack and the critical path), and as-late-as-possible tasks are moved to
/// their late dates. The "no later than" constraints (`SNLT`, `FNLT`) and the
/// "must" constraints (`MSO`, `MFO`) cap the late dates and, while the project
/// honours constraint dates (Project's default), hold the task at the date
/// against its links (the late links then show negative slack). The date the
/// links wanted is kept in `Project.constraintConflicts` for the apps to warn
/// with; with the option off, the links win. Of the constraints on a summary
/// task, Project accepts only Start No Earlier Than (it moves every task under
/// it) and Finish No Later Than (it caps their late dates without moving them);
/// it rejects the others, so only those two are handled (#685). Resource
/// levelling is not done.
public enum Scheduler {
    public enum Failure: Error, CustomStringConvertible, Equatable {
        case unknownTask(Int)
        case cycle([Int])
        case unknownCalendar(String)

        public var description: String {
            switch self {
            case .unknownTask(let uid): return "relation references unknown task uid \(uid)"
            case .cycle(let uids): return "dependency cycle: " + uids.map(String.init).joined(separator: " -> ")
            case .unknownCalendar(let name): return "task references unknown calendar \"\(name)\""
            }
        }
    }

    /// Recompute `start`, `finish` and summary durations in place.
    public static func schedule(_ project: inout Project) throws {
        project.constraintConflicts = []
        let projectTime = WorkingTime(calendar: project.calendar)
        var calendars: Set<String> = ["Standard"]
        if let std = project.calendar { calendars.insert(std.name) }
        for cal in project.calendars { calendars.insert(cal.name) }
        let ownTime = project.taskCalendarTimes()
        let scheduledTime = project.workingTimes()
        /// The working time a task's work is scheduled in: its resources'
        /// calendars where they have their own, else its own or the project's.
        func time(for task: ProjectTask) throws -> WorkingTime {
            if let name = task.calendar, !calendars.contains(name) { throw Failure.unknownCalendar(name) }
            return scheduledTime(task)
        }
        /// The task's own calendar (or the project's): what its links' lags
        /// are counted in.
        func lagTime(for task: ProjectTask) -> WorkingTime { ownTime(task.calendar) }

        let index = Dictionary(uniqueKeysWithValues: project.tasks.enumerated().map { ($1.uid, $0) })
        var children: [Int: [Int]] = [:]
        // A parent that isn't in the plan is no parent: the task stands on its own.
        for t in project.tasks where t.parentUID != 0 && index[t.parentUID] != nil { children[t.parentUID, default: []].append(t.uid) }
        var leafCache: [Int: [Int]] = [:]
        func leaves(under uid: Int) -> [Int] {
            guard let kids = children[uid] else { return [uid] }
            if let cached = leafCache[uid] { return cached }
            let out = kids.flatMap(leaves(under:))
            leafCache[uid] = out
            return out
        }

        // Predecessor links per leaf. A link onto a summary binds each leaf
        // under it; a link from a summary is evaluated on its rolled-up dates.
        var incoming: [Int: [Relation]] = [:]
        // Dependency graph: a node waits for its predecessors, a summary for
        // its children.
        var waitsFor: [Int: Set<Int>] = [:]
        for rel in project.relations {
            guard index[rel.predUID] != nil else { throw Failure.unknownTask(rel.predUID) }
            guard index[rel.succUID] != nil else { throw Failure.unknownTask(rel.succUID) }
            for leaf in leaves(under: rel.succUID) {
                incoming[leaf, default: []].append(rel)
                waitsFor[leaf, default: []].insert(rel.predUID)
            }
        }
        for (parent, kids) in children { waitsFor[parent, default: []].formUnion(kids) }

        // Kahn's algorithm, in row order so ties schedule predictably.
        var pending = waitsFor.mapValues(\.count)
        var dependents: [Int: [Int]] = [:]
        for (node, deps) in waitsFor { for d in deps { dependents[d, default: []].append(node) } }
        var ready = project.tasks.map(\.uid).filter { (pending[$0] ?? 0) == 0 }
        var order: [Int] = []
        order.reserveCapacity(project.tasks.count)
        var head = 0
        while head < ready.count {
            let uid = ready[head]
            head += 1
            order.append(uid)
            for next in dependents[uid] ?? [] {
                pending[next, default: 0] -= 1
                if pending[next] == 0 { ready.append(next) }
            }
        }
        if order.count < project.tasks.count {
            let done = Set(order)
            let stuck = project.tasks.map(\.uid).filter { !done.contains($0) }
            throw Failure.cycle(stuck)
        }

        let projectStart = projectTime.nextWorkingMoment(project.start)

        /// A task's duration in minutes: working minutes, or wall-clock ones
        /// for an elapsed duration.
        func durationMinutes(_ t: ProjectTask) -> Int {
            Int.clamped(t.durationDays * Double(project.minutesPerDay))
        }
        /// `date` moved by a link's lag, forwards (`sign` 1) or backwards (-1),
        /// in the successor's working time — or wall-clock for an elapsed lag;
        /// a percentage lag is that share of the predecessor's duration.
        func lagged(_ date: Date, _ rel: Relation, sign: Int, wt: WorkingTime) -> Date {
            let minutes: Int
            if rel.lagIsPercent {
                let pred = project.tasks[index[rel.predUID]!]
                minutes = Int.clamped(rel.lagDays * Double(durationMinutes(pred)))
            } else {
                minutes = Int.clamped(rel.lagDays * Double(project.minutesPerDay))
            }
            let m = minutes * sign
            if m == 0 { return date }
            if rel.lagIsElapsed { return date.addingTimeInterval(Double(m) * 60) }
            return m > 0 ? wt.advance(date, minutes: m) : wt.retreat(date, minutes: -m)
        }
        /// The finish `minutes` after `start`, and the start `minutes` before
        /// `finish`, for a task with this duration kind.
        func after(_ start: Date, _ minutes: Int, _ t: ProjectTask, _ wt: WorkingTime) -> Date {
            t.isElapsed ? start.addingTimeInterval(Double(minutes) * 60) : wt.advance(start, minutes: minutes)
        }
        func before(_ finish: Date, _ minutes: Int, _ t: ProjectTask, _ wt: WorkingTime) -> Date {
            t.isElapsed ? finish.addingTimeInterval(-Double(minutes) * 60) : wt.retreat(finish, minutes: minutes)
        }
        let leafOrder = order.filter { children[$0] == nil }

        // Project accepts only two constraints on a summary task: a Start No
        // Earlier Than moves every task under it, and a Finish No Later Than
        // caps their late dates (showing the overlap as negative slack) without
        // moving their early dates. It rejects the others with "Invalid
        // constraint", so those are not read as summary constraints (#685).
        var summaryStartFloor: [Int: Date] = [:]
        var summaryFinishCap: [Int: Date] = [:]
        for t in project.tasks where children[t.uid] != nil {
            guard let d = t.constraintDate else { continue }
            let uids = leaves(under: t.uid)
            switch t.constraint {
            case "SNET":
                for uid in uids { summaryStartFloor[uid] = max(summaryStartFloor[uid] ?? .distantPast, d) }
            case "FNLT":
                guard project.honorsConstraintDates else { break }
                for uid in uids { summaryFinishCap[uid] = min(summaryFinishCap[uid] ?? .distantFuture, d) }
            default: break
            }
        }

        /// Forward pass. `notBefore` holds starts imposed from outside the pass:
        /// as-late-as-possible tasks placed at their late start.
        /// The working minutes each task's levelling delay added to its
        /// start: the backward pass takes them off again, so the delay gives
        /// no float to the tasks before it (as in Project, #1140).
        var delayAdded: [Int: Int] = [:]
        // The start and finish the links and no-earlier constraints alone give
        // each leaf: what a no-later or must constraint, or a summary's, is
        // compared with when it holds the task elsewhere. Rebuilt on each pass,
        // so the final schedule's values are the ones reported.
        var wantedStart: [Int: Date] = [:]
        var wantedFinish: [Int: Date] = [:]
        func forward(notBefore: [Int: Date]) throws {
            wantedStart.removeAll(keepingCapacity: true)
            wantedFinish.removeAll(keepingCapacity: true)
            for uid in order {
                var task = project.tasks[index[uid]!]
                if let kids = children[uid] {
                    // A manually scheduled summary keeps its own dates over its
                    // automatic children (#685).
                    if task.manual, task.start != nil, task.finish != nil {
                        task.summary = true
                        task.earlyStart = task.start
                        task.earlyFinish = task.finish
                        project.tasks[index[uid]!] = task
                        continue
                    }
                    // An inactive child doesn't widen its summary, unless all
                    // of them are inactive (#685).
                    let all = kids.map { project.tasks[index[$0]!] }
                    let spans = all.contains(where: \.active) ? all.filter(\.active) : all
                    task.start = spans.compactMap(\.start).min()
                    task.finish = spans.compactMap(\.finish).max()
                    if let s = task.start, let f = task.finish {
                        task.durationDays = Double(projectTime.minutes(from: s, to: f)) / Double(project.minutesPerDay)
                    }
                    task.summary = true
                    task.earlyStart = task.start
                    task.earlyFinish = task.finish
                    project.tasks[index[uid]!] = task
                    continue
                }
                task.summary = false
                if task.manual, task.start != nil, task.finish != nil { continue }

                let wt = try time(for: task)
                // A fixed-duration task's duration is counted in its own
                // calendar: its resources' calendars decide when the work is
                // done, not how long the task is (#685).
                let spanTime = task.taskType == TaskType.fixedDuration.rawValue
                    ? ownTime(task.calendar) : wt
                let minutes = durationMinutes(task)
                let isMilestone = minutes == 0
                // A gap the shorter task no longer reaches goes.
                if !task.splits.isEmpty {
                    task.splits = task.splits.filter { $0.workMinutes > 0 && $0.workMinutes < minutes }
                    task.splitMinutes = task.splits.reduce(0) { $0 + $1.idleMinutes }
                }
                var span = minutes + task.splitMinutes

                // A Start No Earlier Than replaces the project start as the
                // floor, so a task can be set to have begun before it — as in
                // Project, which warns about it but keeps the date.
                var start = projectStart
                if task.constraint == "SNET", let d = task.constraintDate { start = min(start, d) }
                var finishFloor: Date?
                let lt = lagTime(for: task)
                for rel in incoming[uid] ?? [] {
                    let pred = project.tasks[index[rel.predUID]!]
                    guard let ps = pred.start, var pf = pred.finish else { continue }
                    // An inactive task passes its links on as if it took no
                    // time: its successors follow its start (#685).
                    if !pred.active { pf = ps }
                    switch rel.type {
                    case "SS": start = max(start, lagged(ps, rel, sign: 1, wt: lt))
                    case "FF": finishFloor = max(finishFloor ?? .distantPast, lagged(pf, rel, sign: 1, wt: lt))
                    case "SF": finishFloor = max(finishFloor ?? .distantPast, lagged(ps, rel, sign: 1, wt: lt))
                    default: start = max(start, lagged(pf, rel, sign: 1, wt: lt))
                    }
                }
                switch task.constraint {
                case "SNET": if let d = task.constraintDate { start = max(start, d) }
                case "FNET": if let d = task.constraintDate { finishFloor = max(finishFloor ?? .distantPast, d) }
                default: break
                }
                if let f = summaryStartFloor[uid] { start = max(start, f) }
                if let floor = notBefore[uid] { start = max(start, floor) }
                // A levelling delay moves the start on from where the links and
                // constraints put it: round the clock for elapsed units, else in
                // working time (#1140). Thursday 08:00 and 3 elapsed days is
                // Sunday, so Monday 08:00, as in Project.
                delayAdded[uid] = nil
                if task.levelingDelay > 0, task.actualStart == nil {
                    let from = wt.nextWorkingMoment(start)
                    start = task.levelingDelayUnits.hasPrefix("e")
                        ? from.addingTimeInterval(task.levelingDelay * 60)
                        : wt.advance(from, minutes: Int.clamped(task.levelingDelay))
                    delayAdded[uid] = wt.minutes(from: from, to: wt.nextWorkingMoment(start))
                }
                // Work that has begun stays where it began — as in Project, an
                // actual start pins the task even before any progress is entered.
                let started = task.actualStart
                let wanted = start
                if let a = started { start = a; finishFloor = nil }
                if !isMilestone, started == nil { start = wt.nextWorkingMoment(start) }
                // Under way and wanted later: with "Split in-progress tasks"
                // on, the part still to do resumes at the date the links and
                // constraints give, and the done part stays (as in Project).
                if let a = started, project.splitsInProgressTasks, !isMilestone, !task.isElapsed,
                   task.percentComplete > 0, task.percentComplete < 100 {
                    let done = Int.clamped(Double(minutes) * Double(task.percentComplete) / 100)
                    let earlier = task.splits.filter { $0.workMinutes < done }
                    let stop = wt.advance(a, minutes: done + earlier.reduce(0) { $0 + $1.idleMinutes })
                    let resume = wt.nextWorkingMoment(wanted)
                    if resume > stop {
                        let idle = wt.minutes(from: stop, to: resume)
                        task.splits = (earlier + [TaskSplit(workMinutes: done, idleMinutes: idle)]
                            + task.splits.filter { $0.workMinutes > done })
                        task.splitMinutes = task.splits.reduce(0) { $0 + $1.idleMinutes }
                        span = minutes + task.splitMinutes
                    }
                }
                var finish = isMilestone ? start : after(start, span, task, spanTime)
                if let floor = finishFloor {
                    let fromFinish = isMilestone ? floor : before(floor, span, task, spanTime)
                    if fromFinish > start {
                        // Driven by its finish: Project keeps the finish at
                        // the exact instant the link or constraint imposes
                        // (Monday 08:00 rather than the Friday evening before).
                        start = fromFinish
                        finish = floor
                    }
                }
                // The early dates keep what the links and no-earlier
                // constraints wanted, before a no-later or must constraint
                // holds the task elsewhere.
                wantedStart[uid] = start
                wantedFinish[uid] = finish
                task.earlyStart = start
                task.earlyFinish = finish
                // While the project honours constraint dates (Project's
                // default), a task's no-later or must constraint holds it at
                // the date against the links, and the overlap shows as
                // negative slack. A summary's Finish No Later Than does not
                // move its children's early dates; it only caps their late
                // dates in the backward pass (#685).
                if project.honorsConstraintDates, started == nil {
                    var startCap: Date?
                    var finishCap: Date?
                    if task.constraint == "SNLT", let d = task.constraintDate {
                        startCap = d
                    }
                    if task.constraint == "FNLT", let d = task.constraintDate {
                        finishCap = d
                    }
                    if let cap = startCap, start > cap {
                        start = cap
                        finish = isMilestone ? cap : after(cap, span, task, spanTime)
                    }
                    if let cap = finishCap, finish > cap {
                        finish = cap
                        start = isMilestone ? cap : before(cap, span, task, spanTime)
                    }
                    // Must Start On and Must Finish On pin the exact date.
                    if task.constraint == "MSO", let d = task.constraintDate {
                        start = d
                        finish = isMilestone ? d : after(d, span, task, spanTime)
                    } else if task.constraint == "MFO", let d = task.constraintDate {
                        finish = d
                        start = isMilestone ? d : before(d, span, task, spanTime)
                    }
                }
                task.start = start
                task.finish = finish
                if task.percentComplete > 0, task.actualStart == nil { task.actualStart = start }
                if task.percentComplete == 100, task.actualFinish == nil { task.actualFinish = finish }
                project.tasks[index[uid]!] = task
            }
        }

        // Each leaf's outgoing links, by index: a link on a summary stands
        // for its leaves on both ends. The successor end is evaluated once per
        // link — the earliest late dates among its leaves — rather than once
        // per pair of leaves, which grew with the product of two phases' sizes.
        var outgoing: [Int: [Int]] = [:]
        for (i, rel) in project.relations.enumerated() {
            for p in leaves(under: rel.predUID) { outgoing[p, default: []].append(i) }
        }

        /// Backward pass: the latest each leaf can start and finish without
        /// delaying the project finish or breaking a constraint.
        func backward() throws {
            // A manual summary's dates can extend past its leaves, so the pass
            // starts from the latest finish anywhere, not only among leaves.
            // An inactive task doesn't hold the project's finish (#685).
            guard let projectFinish = project.tasks.filter(\.active).compactMap(\.finish).max() else { return }
            var stopDate: [Int: Date] = [:]
            /// For an inactive task: where its links bind it, as if it took no
            /// time. Its predecessors see this, not its own late dates.
            var passThrough: [Int: Date] = [:]
            /// Per link: the earliest late start (or stop date, for work under
            /// way) and late finish among the unfinished leaves it binds.
            var successorEnds: [Int: (start: Date?, finish: Date?)] = [:]
            func ends(of i: Int) -> (start: Date?, finish: Date?) {
                if let e = successorEnds[i] { return e }
                var start: Date?, finish: Date?
                for succ in leaves(under: project.relations[i].succUID) {
                    let s = project.tasks[index[succ]!]
                    // Finished work no longer waits for anything.
                    if s.percentComplete == 100 { continue }
                    if !s.active {
                        if let p = passThrough[succ] { start = min(start ?? p, p); finish = min(finish ?? p, p) }
                        continue
                    }
                    guard let sls = s.lateStart, let slf = s.lateFinish else { continue }
                    // A successor under way holds its predecessors only up to
                    // where its own work has reached (its stop date).
                    var held = stopDate[succ] ?? sls
                    if let d = delayAdded[succ], d > 0, stopDate[succ] == nil, let st = try? time(for: s) {
                        held = st.retreat(held, minutes: d)
                    }
                    start = min(start ?? held, held)
                    finish = min(finish ?? slf, slf)
                }
                successorEnds[i] = (start, finish)
                return (start, finish)
            }
            for uid in leafOrder.reversed() {
                var task = project.tasks[index[uid]!]
                let wt = try time(for: task)
                // As in the forward pass, a fixed-duration task's span is
                // counted in its own calendar (#685).
                let spanTime = task.taskType == TaskType.fixedDuration.rawValue
                    ? ownTime(task.calendar) : wt
                // A manually scheduled task keeps its dates, but Project still
                // works out how late it could be: its float is real.
                let minutes = task.manual
                    ? (task.start.flatMap { s in task.finish.map { spanTime.minutes(from: s, to: $0) } } ?? 0)
                    : durationMinutes(task) + task.splitMinutes
                let isMilestone = minutes == 0
                // With multiple critical paths, a task no link leads on from
                // may finish no later than it does: the end of every chain is
                // critical, not only the one that ends the project.
                var lf = project.multipleCriticalPaths && outgoing[uid] == nil ? (task.finish ?? projectFinish) : projectFinish
                var startCap: Date?
                for i in outgoing[uid] ?? [] {
                    let rel = project.relations[i]
                    let e = ends(of: i)
                    guard let sls = e.start, let slf = e.finish else { continue }
                    // The lag runs in the successor's working time, back as
                    // forward: Project does both ways.
                    let swt = index[rel.succUID].map { lagTime(for: project.tasks[$0]) } ?? lagTime(for: task)
                    switch rel.type {
                    case "SS": startCap = min(startCap ?? .distantFuture, lagged(sls, rel, sign: -1, wt: swt))
                    case "FF": lf = min(lf, lagged(slf, rel, sign: -1, wt: swt))
                    case "SF": startCap = min(startCap ?? .distantFuture, lagged(slf, rel, sign: -1, wt: swt))
                    default: lf = min(lf, lagged(sls, rel, sign: -1, wt: swt))
                    }
                }
                // An inactive task passes its links' bound on to the tasks
                // before it, as if it took no time; its own late dates come
                // from its links as usual (#685).
                if !task.active { passThrough[uid] = min(lf, startCap ?? lf) }
                // A deadline is a late finish the plan has promised: Project
                // caps the late finish there, which is how a missed deadline
                // shows as negative float.
                if let deadline = task.deadline { lf = min(lf, deadline) }
                if project.honorsConstraintDates {
                    switch task.constraint {
                    case "MFO": if let d = task.constraintDate { lf = d }
                    case "FNLT": if let d = task.constraintDate { lf = min(lf, d) }
                    case "MSO": if let d = task.constraintDate { startCap = d }
                    case "SNLT": if let d = task.constraintDate { startCap = min(startCap ?? .distantFuture, d) }
                    default: break
                    }
                    // A summary's Finish No Later Than caps its leaves' late
                    // finishes, as a deadline would; it does not move their
                    // early dates (#685).
                    if let d = summaryFinishCap[uid] { lf = min(lf, d) }
                }
                // Finished work has no float: Project sets its late dates to
                // the dates it happened on.
                if task.percentComplete == 100 {
                    task.lateStart = task.start
                    task.lateFinish = task.finish
                    project.tasks[index[uid]!] = task
                    continue
                }
                var ls = isMilestone ? lf : before(lf, minutes, task, spanTime)
                if let cap = startCap, cap < ls || task.constraint == "MSO" {
                    ls = cap
                    lf = isMilestone ? cap : after(cap, minutes, task, spanTime)
                }
                // Work under way can no longer start later: its late start is
                // the day it started, and only its finish has float.
                if task.actualStart != nil, let s = task.start {
                    ls = s
                    let done = Int.clamped(Double(minutes) * Double(task.percentComplete) / 100)
                    stopDate[uid] = after(s, done, task, spanTime)
                }
                // Project writes an automatic task's late finish at the end of
                // the working time before it (Friday 17:00, not Monday 08:00).
                // A manual task and a milestone keep the moment as it is.
                if !task.manual, !isMilestone, !task.isElapsed, let p = spanTime.previousWorkingMoment(lf),
                   p < lf, spanTime.minutes(from: p, to: lf) == 0 { lf = p }
                task.lateStart = ls
                task.lateFinish = lf
                project.tasks[index[uid]!] = task
            }
            // Summaries span their leaves' late dates. A manual leaf not yet
            // started counts with its own dates, as in Project: a summary over
            // such work has the late dates of its own bar.
            for uid in order.reversed() where children[uid] != nil {
                let leafTasks = leaves(under: uid).map { project.tasks[index[$0]!] }
                let kids = leafTasks.contains(where: \.active) ? leafTasks.filter(\.active) : leafTasks
                func asIs(_ t: ProjectTask) -> Bool { t.manual && t.actualStart == nil && t.percentComplete == 0 }
                project.tasks[index[uid]!].lateStart = kids.compactMap { asIs($0) ? $0.start : $0.lateStart }.min()
                project.tasks[index[uid]!].lateFinish = kids.compactMap { asIs($0) ? $0.finish : $0.lateFinish }.max()
            }
        }

        try forward(notBefore: [:])
        try backward()
        // As late as possible: an unstarted ALAP task moves to its late start,
        // and its successors follow on the next forward pass.
        var alap: [Int: Date] = [:]
        for uid in leafOrder {
            let t = project.tasks[index[uid]!]
            if t.constraint == "ALAP", !t.manual, t.percentComplete == 0, let ls = t.lateStart { alap[uid] = ls }
        }
        if !alap.isEmpty {
            try forward(notBefore: alap)
            try backward()
        }
        // The constraints the links pushed against: the date the links alone
        // wanted, for the apps to warn with. Only while the plan honours them.
        // A summary reports a Finish No Later Than against the latest date its
        // leaves wanted; Project keeps no other constraint on a summary (#685).
        var conflicts: [ConstraintConflict] = []
        if project.honorsConstraintDates {
            for t in project.tasks {
                guard let d = t.constraintDate, t.actualStart == nil else { continue }
                if children[t.uid] != nil {
                    if t.constraint == "FNLT",
                       let w = leaves(under: t.uid).compactMap({ wantedFinish[$0] }).max(), w > d {
                        conflicts.append(ConstraintConflict(taskUID: t.uid, constraint: "FNLT", wantedDate: w))
                    }
                    continue
                }
                switch t.constraint {
                case "SNLT":
                    if let w = wantedStart[t.uid], w > d {
                        conflicts.append(ConstraintConflict(taskUID: t.uid, constraint: "SNLT", wantedDate: w))
                    }
                case "FNLT":
                    if let w = wantedFinish[t.uid], w > d {
                        conflicts.append(ConstraintConflict(taskUID: t.uid, constraint: "FNLT", wantedDate: w))
                    }
                case "MSO":
                    if let w = wantedStart[t.uid], w > d {
                        conflicts.append(ConstraintConflict(taskUID: t.uid, constraint: "MSO", wantedDate: w))
                    }
                case "MFO":
                    if let w = wantedFinish[t.uid], w > d {
                        conflicts.append(ConstraintConflict(taskUID: t.uid, constraint: "MFO", wantedDate: w))
                    }
                default: break
                }
            }
        }
        project.constraintConflicts = conflicts
        project.finish = project.tasks.compactMap(\.finish).max()
    }
}

extension Project {
    /// Save the current schedule into baseline `slot` (0 is `Baseline`, 1...10
    /// are `Baseline1`...`Baseline10`, 11 and up the app's own), as Project's Set Baseline does: start,
    /// finish, duration, work and cost per task, summaries spanning their
    /// children and adding up their work and cost; assignments get the same
    /// snapshot without a duration, and resources the work and cost their
    /// assignments add up to.
    /// Gives every task without a baseline in `slot` one from its current
    /// dates, leaving the tasks that have one alone: the plan of a task is kept
    /// before tracking first moves it, never replaced.
    ///
    /// `was` is the plan as it was read, if any: see `setBaseline`.
    public mutating func keepPlan(slot: Int = 0, keepingFrom was: Project? = nil) {
        guard tasks.contains(where: { $0.baselines[slot] == nil }) else { return }
        var snapshot = self
        snapshot.setBaseline(slot: slot, keepingFrom: was)
        for i in tasks.indices where tasks[i].baselines[slot] == nil {
            tasks[i].baselines[slot] = snapshot.tasks[i].baselines[slot]
        }
        for i in assignments.indices where assignments[i].baselines[slot] == nil {
            assignments[i].baselines[slot] = snapshot.assignments[i].baselines[slot]
        }
    }

    /// Copies the schedule into baseline `slot`, as `keepPlan` describes, for
    /// every task, assignment and resource.
    ///
    /// Work and cost are copied as they are. An assignment's work is the one
    /// the file holds when `was` (the plan as it was read) shows nothing it
    /// depends on has changed since, so a contour, overtime or a part-time
    /// calendar is not lost; otherwise it is duration × units × hours per day,
    /// as the writer saves it. Costs are those `recalculateCosts(keepingFrom:)`
    /// gives.
    public mutating func setBaseline(slot: Int = 0, keepingFrom was: Project? = nil) {
        precondition(slot >= 0, "baseline slot must be >= 0")
        var costed = self
        costed.recalculateCosts(keepingFrom: was)
        let assigned = assignmentWorkHours(keepingFrom: was)
        var children: [Int: [Int]] = [:]
        for t in tasks { children[t.parentUID, default: []].append(t.uid) }
        // A material's quantity is no work of the task's.
        let material = Set(resources.filter { $0.type == "material" }.map(\.uid))
        var direct: [Int: Double] = [:]
        for (i, a) in assignments.enumerated() where task(uid: a.taskUID) != nil {
            guard !material.contains(a.resourceUID) else { continue }
            direct[a.taskUID, default: 0] += assigned[i]
        }
        func work(_ uid: Int) -> Double {
            (direct[uid] ?? 0) + (children[uid] ?? []).reduce(0) { $0 + work($1) }
        }
        func rounded(_ hours: Double) -> Double { (hours * 10_000).rounded() / 10_000 }
        for i in tasks.indices {
            let t = tasks[i]
            tasks[i].baselines[slot] = Baseline(start: t.start, finish: t.finish,
                                                durationDays: t.durationDays,
                                                workHours: rounded(work(t.uid)),
                                                cost: costed.tasks[i].cost)
        }
        var perResource: [Int: (work: Double, cost: Double)] = [:]
        for i in assignments.indices {
            guard let t = task(uid: assignments[i].taskUID) else { continue }
            let hours = rounded(assigned[i])
            let cost = costed.assignments[i].cost
            assignments[i].baselines[slot] = Baseline(start: t.start, finish: t.finish, workHours: hours, cost: cost)
            let sum = perResource[assignments[i].resourceUID] ?? (0, 0)
            perResource[assignments[i].resourceUID] = (sum.work + hours, sum.cost + cost)
        }
        for i in resources.indices {
            let sum = perResource[resources[i].uid] ?? (0, 0)
            resources[i].baselines[slot] = Baseline(workHours: sum.work, cost: sum.cost)
        }
    }

    /// Each assignment's work in hours, in `assignments` order: what the file
    /// holds when the plan as it was read (`was`) has the same assignment with
    /// the same units and dates, on a task with the same dates, duration,
    /// splits, calendar and progress; otherwise the task's duration × units × hours
    /// per day. Project keeps an assignment's work as it is until one of
    /// these changes, and a contoured, part-time or overtime assignment does
    /// not hold duration × units of it. A material assignment's is its quantity
    /// (`materialQuantity`), whatever the task's length.
    public func assignmentWorkHours(keepingFrom was: Project? = nil) -> [Double] {
        let hoursPerDay = Double(minutesPerDay) / 60
        let byUID = Dictionary(tasks.map { ($0.uid, $0) }, uniquingKeysWith: { a, _ in a })
        let kept = keepsAssignmentWork(keepingFrom: was)
        let material = Dictionary(resources.filter { $0.type == "material" }.map { ($0.uid, $0) }, uniquingKeysWith: { a, _ in a })
        return assignments.indices.map { i in
            let a = assignments[i]
            guard let t = byUID[a.taskUID] else { return 0 }
            if let r = material[a.resourceUID] { return materialQuantity(of: a, on: t, rate: r, in: was) }
            return kept[i] ? a.workHours : t.durationDays * hoursPerDay * a.units
        }
    }

    /// Per assignment, in `assignments` order: whether the work the file
    /// holds still stands (see `assignmentWorkHours`).
    public func keepsAssignmentWork(keepingFrom was: Project?) -> [Bool] {
        guard let was, was.minutesPerDay == minutesPerDay else { return assignments.map { _ in false } }
        let byUID = Dictionary(tasks.map { ($0.uid, $0) }, uniquingKeysWith: { a, _ in a })
        return assignments.map { a in byUID[a.taskUID].map { Self.sameWorkInputs(a, $0, in: was) } ?? false }
    }

    static func sameWorkInputs(_ a: Assignment, _ t: ProjectTask, in was: Project) -> Bool {
        guard let wt = was.task(uid: t.uid),
              let wa = was.assignments.first(where: { $0.taskUID == a.taskUID && $0.resourceUID == a.resourceUID })
        else { return false }
        return wt.start == t.start && wt.finish == t.finish && wt.durationDays == t.durationDays
            && wt.durationUnits == t.durationUnits && wt.percentComplete == t.percentComplete
            && wt.splits == t.splits && wt.calendar == t.calendar
            && wt.ignoreResourceCalendars == t.ignoreResourceCalendars
            && wa.units == a.units && wa.workHours == a.workHours
            && wa.start == a.start && wa.finish == a.finish
    }

    /// Drop baseline `slot` everywhere.
    public mutating func clearBaseline(slot: Int = 0) {
        for i in tasks.indices { tasks[i].baselines[slot] = nil }
        for i in resources.indices { resources[i].baselines[slot] = nil }
        for i in assignments.indices { assignments[i].baselines[slot] = nil }
    }
}
