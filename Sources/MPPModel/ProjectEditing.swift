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

/// Structural edits, keeping the outline consistent: tasks stay in outline
/// (row) order, every `parentUID` matches the nearest preceding task one level
/// up, and links and assignments never point at deleted tasks.
///
/// None of these reschedule; call `Scheduler.schedule` afterwards.
extension Project {
    /// The rows a task's subtree occupies: the task and its descendants.
    public func subtree(of uid: Int) -> Range<Int>? {
        guard let i = tasks.firstIndex(where: { $0.uid == uid }) else { return nil }
        var end = i + 1
        while end < tasks.count, tasks[end].outlineLevel > tasks[i].outlineLevel { end += 1 }
        return i..<end
    }

    public func children(of uid: Int) -> [ProjectTask] { tasks.filter { $0.parentUID == uid } }

    public func isSummary(_ uid: Int) -> Bool { tasks.contains { $0.parentUID == uid } }

    public var nextTaskUID: Int { (tasks.map(\.uid).max() ?? 0) + 1 }

    /// Add a recurring task, as Project's Insert › Recurring Task does: a
    /// summary task called `name` whose children are the occurrences of
    /// `pattern`, each `duration` project days long. Occurrences are scheduled
    /// on the project calendar, and a non-working nominal date moves to the
    /// next working moment while its "start no earlier than" stays on the
    /// nominal date. Returns the summary's uid; call `Scheduler.schedule`
    /// afterwards to lay the new tasks into the rest of the plan.
    @discardableResult
    public mutating func addRecurringTask(name: String, duration: Double,
                                         pattern: RecurrencePattern) -> Int {
        var pattern = pattern
        pattern.durationDays = max(0, duration)
        if pattern.durationUnits.isEmpty { pattern.durationUnits = "d" }
        if pattern.sequence <= 0 {
            pattern.sequence = (tasks.compactMap { $0.recurrence?.sequence }.max() ?? 0) + 1
        }
        var summary = ProjectTask(uid: nextTaskUID, name: name)
        summary.outlineLevel = 1
        summary.summary = true
        summary.taskType = TaskType.fixedDuration.rawValue
        summary.durationUnits = "d"
        summary.recurrence = pattern
        tasks.append(summary)
        normalizeOutline()
        replaceOccurrences(of: summary.uid, pattern: pattern)
        return summary.uid
    }

    /// Edit a recurring task's pattern and regenerate its occurrences, as
    /// Project does. The pattern's duration and units decide the new
    /// occurrences; the summary's own name is unchanged.
    public mutating func setRecurrence(_ pattern: RecurrencePattern, of uid: Int) {
        guard let i = tasks.firstIndex(where: { $0.uid == uid }), tasks[i].recurrence != nil else { return }
        var pattern = pattern
        if pattern.sequence <= 0 { pattern.sequence = tasks[i].recurrence?.sequence ?? 0 }
        if pattern.sequence <= 0 {
            pattern.sequence = (tasks.compactMap { $0.recurrence?.sequence }.max() ?? 0) + 1
        }
        tasks[i].recurrence = pattern
        tasks[i].taskType = TaskType.fixedDuration.rawValue
        replaceOccurrences(of: uid, pattern: pattern)
    }

    /// Regenerate the occurrences of a recurring task from the pattern it
    /// already carries.
    public mutating func regenerateRecurringTask(_ uid: Int) {
        guard let pattern = tasks.first(where: { $0.uid == uid })?.recurrence else { return }
        setRecurrence(pattern, of: uid)
    }

    /// Replace a recurring summary's occurrence subtasks.
    private mutating func replaceOccurrences(of summaryUID: Int, pattern: RecurrencePattern) {
        guard let i = tasks.firstIndex(where: { $0.uid == summaryUID }) else { return }
        let level = tasks[i].outlineLevel
        var end = i + 1
        while end < tasks.count, tasks[end].outlineLevel > level { end += 1 }
        let gone = Set(tasks[i + 1..<end].map(\.uid))
        if !gone.isEmpty {
            tasks.removeSubrange(i + 1..<end)
            relations.removeAll { gone.contains($0.predUID) || gone.contains($0.succUID) }
            assignments.removeAll { gone.contains($0.taskUID) }
        }

        var dates = recurrenceDates(pattern)
        if dates.isEmpty { dates = [MPPTime.startOfDay(pattern.start)] }
        if var stored = tasks[i].recurrence {
            stored.occurrences = dates.count
            // Project records the last nominal date even when the pattern ends
            // after a count; an end-by-date keeps the user's date.
            if !stored.useEndDate || stored.finish == nil { stored.finish = dates.last }
            tasks[i].recurrence = stored
        }
        var uid = (tasks.map(\.uid).max() ?? 0) + 1
        var occurrences: [ProjectTask] = []
        occurrences.reserveCapacity(dates.count)
        for (n, nominal) in dates.enumerated() {
            let times = recurrenceOccurrence(nominal, pattern)
            var task = ProjectTask(uid: uid, name: "\(tasks[i].name) \(n + 1)",
                                   start: times.start, finish: times.finish)
            uid += 1
            task.outlineLevel = level + 1
            task.parentUID = summaryUID
            task.durationDays = max(0, pattern.durationDays)
            task.durationUnits = pattern.durationUnits
            task.milestone = task.durationDays == 0
            task.constraint = "SNET"
            task.constraintDate = recurrenceMoment(nominal, pattern)
            task.priority = 1_000
            occurrences.append(task)
        }
        tasks.insert(contentsOf: occurrences, at: i + 1)
        normalizeOutline()

        guard let si = tasks.firstIndex(where: { $0.uid == summaryUID }) else { return }
        let children = tasks[(si + 1)..<min(tasks.count, si + 1 + occurrences.count)]
        if let start = children.compactMap(\.start).min(),
           let finish = children.compactMap(\.finish).max() {
            tasks[si].start = start
            tasks[si].finish = finish
            let minutes = WorkingTime(calendar: calendar).minutes(from: start, to: finish)
            tasks[si].durationDays = (Double(minutes) / Double(minutesPerDay) * 10_000).rounded() / 10_000
        }
        tasks[si].milestone = false
        normalizeOutline()
    }

    /// Insert a task below `uid` (after its subtree, at its level), or at the
    /// end when `uid` is nil. Returns the new task's uid.
    @discardableResult
    public mutating func insertTask(after uid: Int?, name: String = "New task", durationDays: Double = 1) -> Int {
        var t = ProjectTask(uid: nextTaskUID, name: name)
        t.durationDays = durationDays
        t.milestone = durationDays == 0
        var at = tasks.count
        if let uid, let span = subtree(of: uid) {
            t.outlineLevel = tasks[span.lowerBound].outlineLevel
            at = span.upperBound
        }
        tasks.insert(t, at: at)
        normalizeOutline()
        return t.uid
    }

    /// Insert a task directly above `uid`, at its level. Returns the new uid.
    @discardableResult
    public mutating func insertTask(before uid: Int, name: String = "New task",
                                    durationDays: Double = 1) -> Int {
        var t = ProjectTask(uid: nextTaskUID, name: name)
        t.durationDays = durationDays
        t.milestone = durationDays == 0
        guard let i = tasks.firstIndex(where: { $0.uid == uid }) else {
            tasks.append(t)
            normalizeOutline()
            return t.uid
        }
        t.outlineLevel = tasks[i].outlineLevel
        tasks.insert(t, at: i)
        normalizeOutline()
        return t.uid
    }

    /// Remove every link into `uid`.
    public mutating func removePredecessors(of uid: Int) {
        relations.removeAll { $0.succUID == uid }
    }

    /// Delete a task, its subtree, and every link and assignment touching them.
    public mutating func deleteTask(_ uid: Int) {
        guard let span = subtree(of: uid) else { return }
        let gone = Set(tasks[span].map(\.uid))
        tasks.removeSubrange(span)
        relations.removeAll { gone.contains($0.predUID) || gone.contains($0.succUID) }
        assignments.removeAll { gone.contains($0.taskUID) }
        normalizeOutline()
    }

    /// Make a task (and its subtree) a child of the task above it.
    /// Returns false when there is no task above at the same level.
    @discardableResult
    public mutating func indent(_ uid: Int) -> Bool {
        guard let span = subtree(of: uid), span.lowerBound > 0 else { return false }
        let level = tasks[span.lowerBound].outlineLevel
        guard tasks[span.lowerBound - 1].outlineLevel >= level else { return false }
        for i in span { tasks[i].outlineLevel += 1 }
        normalizeOutline()
        return true
    }

    /// Move a task (and its subtree) up one outline level.
    @discardableResult
    public mutating func outdent(_ uid: Int) -> Bool {
        guard let span = subtree(of: uid), tasks[span.lowerBound].outlineLevel > 1 else { return false }
        // Later siblings now follow a task one level up, so the outline makes
        // them its children — as in Project.
        for i in span { tasks[i].outlineLevel -= 1 }
        normalizeOutline()
        return true
    }

    /// Add a link, replacing any existing one between the same two tasks.
    /// Refuses self-links, links within one subtree, and cycles.
    @discardableResult
    public mutating func link(_ pred: Int, _ succ: Int, type: String = "FS", lagDays: Double = 0) -> Bool {
        guard pred != succ, task(uid: pred) != nil, task(uid: succ) != nil else { return false }
        if let s = subtree(of: pred), tasks[s].contains(where: { $0.uid == succ }) { return false }
        if let s = subtree(of: succ), tasks[s].contains(where: { $0.uid == pred }) { return false }
        // The new link makes every task under `succ` depend on `pred`.
        let bound = subtree(of: succ).map { tasks[$0].map(\.uid) } ?? [succ]
        let graph = DependencyGraph(self)
        if bound.contains(where: { graph.reaches(from: $0, to: pred) }) { return false }
        relations.removeAll { $0.predUID == pred && $0.succUID == succ }
        relations.append(Relation(predUID: pred, succUID: succ, type: type, lagDays: lagDays))
        return true
    }

    public mutating func unlink(_ pred: Int, _ succ: Int) {
        relations.removeAll { $0.predUID == pred && $0.succUID == succ }
    }

    /// Whether `to` depends on `from`, in the scheduler's terms: a link binds
    /// every task under a summary successor, and a summary waits for its
    /// children — so a link from a summary makes its successor depend on
    /// everything beneath it.
    /// Builds the graph for one question; ask many through `DependencyGraph`.
    public func reaches(from: Int, to: Int) -> Bool {
        DependencyGraph(self).reaches(from: from, to: to)
    }

    /// The resource with this name, ignoring case and surrounding spaces.
    public func resourceUID(named name: String) -> Int? {
        let key = name.trimmingCharacters(in: .whitespaces).lowercased()
        return resources.first { $0.name.trimmingCharacters(in: .whitespaces).lowercased() == key }?.uid
    }

    /// A new resource, as typing a name Project doesn't know adds one: a work
    /// resource at 100%, its initials from the name.
    @discardableResult
    public mutating func addResource(named name: String) -> Int {
        let uid = (resources.map(\.uid).max() ?? 0) + 1
        var r = Resource(uid: uid, name: name.trimmingCharacters(in: .whitespaces))
        r.rowID = resources.count + 1
        r.initials = String(r.name.split(separator: " ").prefix(3).compactMap(\.first)).uppercased()
        resources.append(r)
        return uid
    }

    /// Assigns exactly these resources to a task, by name, in this order. A
    /// name no resource has becomes a new resource; `units` nil keeps an
    /// existing assignment's units, or 100% for a new one.
    public mutating func setResources(_ entries: [(name: String, units: Double?)], of uid: Int) {
        guard tasks.contains(where: { $0.uid == uid }), !isSummary(uid) else { return }
        var keep: [Assignment] = []
        for (name, units) in entries where !name.trimmingCharacters(in: .whitespaces).isEmpty {
            let rid = resourceUID(named: name) ?? addResource(named: name)
            guard !keep.contains(where: { $0.resourceUID == rid }) else { continue }
            if var a = assignments.first(where: { $0.taskUID == uid && $0.resourceUID == rid }) {
                if let units { a.units = units }
                keep.append(a)
            } else {
                keep.append(Assignment(taskUID: uid, resourceUID: rid, units: units ?? 1))
            }
        }
        assignments.removeAll { $0.taskUID == uid }
        assignments.append(contentsOf: keep)
        // A fixed-work or effort-driven task keeps its work: the new units
        // change its duration. Otherwise the duration stays and the work
        // follows (#685).
        if let i = tasks.firstIndex(where: { $0.uid == uid }) {
            if tasks[i].taskType == TaskType.fixedWork.rawValue || tasks[i].effortDriven {
                setWork(workHours(of: uid), of: uid)
            } else {
                tasks[i].workHours = derivedWorkHours(of: uid)
            }
        }
    }

    // MARK: Costs

    /// Set a resource's kind: `work`, `material` or `cost`. The costs it is
    /// part of are worked out again.
    public mutating func setResourceType(_ type: String, resourceUID: Int) {
        guard ["work", "material", "cost"].contains(type),
              let i = resources.firstIndex(where: { $0.uid == resourceUID }) else { return }
        resources[i].type = type
        recalculateCosts()
    }

    /// Set a resource's Max Units (1.0 is 100%).
    public mutating func setMaxUnits(_ units: Double, resourceUID: Int) {
        guard let i = resources.firstIndex(where: { $0.uid == resourceUID }) else { return }
        resources[i].maxUnits = max(0, units)
        recalculateCosts()
    }

    /// Set the standard rate in cost rate table A, for the rate in force at
    /// the project's start. A table with dated rates keeps them.
    public mutating func setStandardRate(_ rate: Double, resourceUID: Int) {
        updateRate(resourceUID: resourceUID) { $0.standardPerHour = rate }
    }

    /// Set the overtime rate in cost rate table A, for the rate in force at
    /// the project's start.
    public mutating func setOvertimeRate(_ rate: Double, resourceUID: Int) {
        updateRate(resourceUID: resourceUID) { $0.overtimePerHour = rate }
    }

    /// Set the cost per use in cost rate table A, for the rate in force at
    /// the project's start.
    public mutating func setCostPerUse(_ amount: Double, resourceUID: Int) {
        updateRate(resourceUID: resourceUID) { $0.costPerUse = amount }
    }

    /// Set when a resource's cost falls due: `start`, `end` or `prorated`.
    public mutating func setAccrueAt(_ accrual: String, resourceUID: Int) {
        guard ["start", "end", "prorated"].contains(accrual),
              let i = resources.firstIndex(where: { $0.uid == resourceUID }) else { return }
        resources[i].accrueAt = accrual
        recalculateCosts()
    }

    /// Set a task's fixed cost, apart from its resources' work.
    public mutating func setFixedCost(_ amount: Double, taskUID: Int) {
        guard let i = tasks.firstIndex(where: { $0.uid == taskUID }) else { return }
        tasks[i].fixedCost = amount
        recalculateCosts()
    }

    /// Set when a task's fixed cost falls due: `start`, `end` or `prorated`.
    public mutating func setFixedCostAccrual(_ accrual: String, taskUID: Int) {
        guard ["start", "end", "prorated"].contains(accrual),
              let i = tasks.firstIndex(where: { $0.uid == taskUID }) else { return }
        tasks[i].fixedCostAccrual = accrual
        recalculateCosts()
    }

    /// Change one field of the rate in force at the project's start in cost
    /// rate table A, adding the table or the rate when the resource has none.
    private mutating func updateRate(resourceUID: Int, _ change: (inout PayRate) -> Void) {
        guard let i = resources.firstIndex(where: { $0.uid == resourceUID }) else { return }
        var tables = resources[i].costRateTables
        if tables.isEmpty { tables = [[PayRate(standardPerHour: 0)]] }
        if tables[0].isEmpty { tables[0] = [PayRate(standardPerHour: 0)] }
        if let n = tables[0].firstIndex(where: { ($0.until ?? .distantFuture) > start }) {
            change(&tables[0][n])
        } else {
            tables[0].append(PayRate(standardPerHour: 0))
            change(&tables[0][tables[0].count - 1])
        }
        resources[i].costRateTables = tables
        recalculateCosts()
    }

    // MARK: Work, units and duration

    /// The units of a task's work resources added up: 2.0 for two people
    /// full time.
    public func assignedUnits(of uid: Int) -> Double {
        let work = Set(resources.filter { $0.type == "work" }.map(\.uid))
        return assignments.filter { $0.taskUID == uid && work.contains($0.resourceUID) }.reduce(0) { $0 + $1.units }
    }

    /// A task's work in hours from its duration and units, as the writer
    /// stores it: duration × units × hours per day.
    public func derivedWorkHours(of uid: Int) -> Double {
        guard let t = task(uid: uid) else { return 0 }
        return t.durationDays * Double(minutesPerDay) / 60 * assignedUnits(of: uid)
    }

    /// Set a task's work, as typing it in Project's Work column does. A
    /// fixed-units or fixed-work task changes its duration (work ÷ units ÷
    /// hours per day); a fixed-duration task changes its units instead. A
    /// task without resources only records the work.
    public mutating func setWork(_ hours: Double, of uid: Int) {
        guard let i = tasks.firstIndex(where: { $0.uid == uid }), !isSummary(uid) else { return }
        let hours = max(0, hours)
        tasks[i].workHours = hours
        let units = assignedUnits(of: uid)
        guard units > 0 else { return }
        let hoursPerDay = Double(minutesPerDay) / 60
        if tasks[i].taskType == TaskType.fixedDuration.rawValue {
            let old = derivedWorkHours(of: uid)
            guard old > 0 else { return }
            scaleUnits(of: uid, by: hours / old)
        } else {
            tasks[i].durationDays = hours / (units * hoursPerDay)
        }
    }

    /// Set one assignment's units. A fixed-work or fixed-units task keeps its
    /// work, so its duration changes (Project keeps the work when units
    /// change); a fixed-duration task keeps its duration and its work follows.
    /// 2 people on 48 hours of fixed work take 3 days, 3 people 2.
    public mutating func setUnits(_ units: Double, taskUID: Int, resourceUID: Int) {
        guard let a = assignments.firstIndex(where: { $0.taskUID == taskUID && $0.resourceUID == resourceUID }),
              let i = tasks.firstIndex(where: { $0.uid == taskUID }) else { return }
        let type = tasks[i].taskType
        let work = (type == TaskType.fixedWork.rawValue || type == TaskType.fixedUnits.rawValue)
            ? workHours(of: taskUID) : nil
        assignments[a].units = max(0, units)
        if let work { setWork(work, of: taskUID) } else { tasks[i].workHours = derivedWorkHours(of: taskUID) }
    }

    /// Set a task's duration. A fixed-work task keeps its work, so its units
    /// change in proportion; other tasks keep their units and their work
    /// follows.
    public mutating func setDuration(_ days: Double, of uid: Int) {
        guard let i = tasks.firstIndex(where: { $0.uid == uid }), !isSummary(uid) else { return }
        let days = max(0, days)
        if tasks[i].taskType == TaskType.fixedWork.rawValue, assignedUnits(of: uid) > 0, days > 0 {
            let work = workHours(of: uid)
            let old = tasks[i].durationDays
            tasks[i].durationDays = days
            if old > 0 { scaleUnits(of: uid, by: old / days) }
            tasks[i].workHours = work
        } else {
            tasks[i].durationDays = days
            tasks[i].workHours = derivedWorkHours(of: uid)
        }
    }

    /// The task's work: as stored, or from its duration and units when the
    /// file had none.
    private func workHours(of uid: Int) -> Double {
        let stored = task(uid: uid)?.workHours ?? 0
        return stored > 0 ? stored : derivedWorkHours(of: uid)
    }

    private mutating func scaleUnits(of uid: Int, by factor: Double) {
        for a in assignments.indices where assignments[a].taskUID == uid { assignments[a].units *= factor }
    }

    /// Move a task to start at `date`, the way dragging a bar does in Project:
    /// a manual task moves outright, an automatic one gets a "start no earlier
    /// than" constraint.
    public mutating func moveTask(_ uid: Int, toStart date: Date) {
        guard let i = tasks.firstIndex(where: { $0.uid == uid }), !isSummary(uid) else { return }
        if tasks[i].manual, let s = tasks[i].start, let f = tasks[i].finish {
            tasks[i].start = date
            tasks[i].finish = date.addingTimeInterval(f.timeIntervalSince(s))
        } else {
            tasks[i].constraint = "SNET"
            tasks[i].constraintDate = date
        }
    }

    /// Rebuild `parentUID` and `rowID` from the outline levels, clamping any
    /// level that rises by more than one.
    public mutating func normalizeOutline() {
        var stack: [(uid: Int, level: Int)] = []
        for i in tasks.indices {
            var level = max(1, tasks[i].outlineLevel)
            level = min(level, (stack.last?.level ?? 0) + 1)
            while let top = stack.last, top.level >= level { stack.removeLast() }
            tasks[i].outlineLevel = level
            tasks[i].parentUID = stack.last?.uid ?? 0
            tasks[i].rowID = i + 1
            stack.append((tasks[i].uid, level))
        }
        let summaries = Set(tasks.map(\.parentUID))
            .union(tasks.filter { $0.isSubproject }.map(\.uid))
        for i in tasks.indices { tasks[i].summary = summaries.contains(tasks[i].uid) }
        // A summary cannot carry its own assignments.
        assignments.removeAll { summaries.contains($0.taskUID) }
    }
}

// MARK: - Presentation helpers
//
// Derived facts the interface needs but the file does not store. They live here
// rather than in the app so the outline and the chart cannot disagree about what
// "critical" or "which phase" means.

extension Project {

    /// Total float, in seconds of working time.
    ///
    /// The definition is the one `Scheduler`'s backward pass produces: how far a
    /// task's start can slip before it delays the project. Zero therefore *is*
    /// the critical path — which is why the interface can treat "no slack" and
    /// "critical" as the same statement rather than maintaining two flags.
    /// Total slack in working minutes (see `totalFloatMinutes`).
    public func totalSlack(uid: Int) -> Int? { totalFloatMinutes(uid: uid) }

    /// Free slack in working minutes (see `freeFloatMinutes`).
    public func freeSlack(uid: Int) -> Int? { freeFloatMinutes(uid: uid) }

    /// Which workstream (top-level phase) a task belongs to, as an index.
    ///
    /// Colour in this design answers "which part of the programme is this?", so
    /// the answer has to be stable: a task takes the pigment of its root
    /// ancestor, and every task in a phase therefore shares one hue. Summaries
    /// return their own root index so a collapsed phase can be coloured too.
    /// `outlinePhase` for every task in one pass: uid -> index of its top-level
    /// ancestor. Views that colour every row need this rather than one call per
    /// row, which walks the outline once per task and is quadratic.
    ///
    /// A phase is a top-level summary — a headline with tasks under it. A
    /// top-level task with nothing under it is not a phase: it takes index 0,
    /// as the project's own tasks.
    public func outlinePhases() -> [Int: Int] {
        var out: [Int: Int] = [:]
        out.reserveCapacity(tasks.count)
        let summaries = Set(tasks.map(\.parentUID))
        var phase = -1
        var current: Int?
        for t in tasks {
            if t.parentUID == 0 {
                if summaries.contains(t.uid) { phase += 1; current = phase } else { current = nil }
            }
            out[t.uid] = current ?? 0
        }
        return out
    }

    /// The top-level summaries, in outline order: the plan's phases.
    public var phaseRoots: [ProjectTask] {
        let summaries = Set(tasks.map(\.parentUID))
        return tasks.filter { $0.parentUID == 0 && summaries.contains($0.uid) }
    }

    public func outlinePhase(uid: Int) -> Int {
        let roots = phaseRoots
        guard let index = roots.firstIndex(where: { root in contains(root.uid, uid) }) else { return 0 }
        return index
    }

    /// Whether `ancestor` is `uid` or contains it.
    private func contains(_ ancestor: Int, _ uid: Int) -> Bool {
        var current = task(uid: uid)
        var guardCount = 0
        while let t = current, guardCount < 64 {
            if t.uid == ancestor { return true }
            current = t.parentUID == 0 ? nil : task(uid: t.parentUID)
            guardCount += 1
        }
        return false
    }
}

// MARK: - Constraint vocabulary

/// The names a scheduler uses for constraints.
///
/// These live beside the raw values rather than in the interface because they
/// are Microsoft Project's own vocabulary — the same words appear in Project's
/// Task Information dialog, and in the file's constraint field. Keeping them
/// here means the abbreviation stored on disk and the phrase shown to a user
/// can never drift apart.
extension ConstraintType {
    public var label: String {
        switch self {
        case .asSoonAsPossible: String(localized: "As Soon As Possible")
        case .asLateAsPossible: String(localized: "As Late As Possible")
        case .mustStartOn: String(localized: "Must Start On")
        case .mustFinishOn: String(localized: "Must Finish On")
        case .startNoEarlierThan: String(localized: "Start No Earlier Than")
        case .startNoLaterThan: String(localized: "Start No Later Than")
        case .finishNoEarlierThan: String(localized: "Finish No Earlier Than")
        case .finishNoLaterThan: String(localized: "Finish No Later Than")
        }
    }

    /// Whether the constraint pins a date, and so needs one beside it. Asking
    /// for a date when the constraint does not use one is the most common way a
    /// scheduling form confuses people.
    public var needsDate: Bool {
        self != .asSoonAsPossible && self != .asLateAsPossible
    }
}

// MARK: - Progress against the baseline

extension Project {
    /// Project's Start and Finish Variance of any task against the baseline in
    /// `slot`, in working days on the project calendar, which is built once for
    /// a whole pass. For a table of tasks: asking by uid searches the plan and
    /// builds the calendar again for every row (#1503).
    public func variances(slot: Int = 0) -> (ProjectTask) -> (start: Double?, finish: Double?) {
        let time = WorkingTime(calendar: calendar)
        let perDay = Double(max(1, minutesPerDay))
        func days(from a: Date?, to b: Date?) -> Double? {
            guard let a, let b else { return nil }
            return Double(time.signedMinutes(from: a, to: b)) / perDay
        }
        return { t in
            guard let base = t.baselines[slot] else { return (nil, nil) }
            return (days(from: base.start, to: t.start), days(from: base.finish, to: t.finish))
        }
    }

    /// Project's Start Variance, in working days: how far a task now starts
    /// after (positive) or before (negative) its baselined start. The app calls
    /// it float — the delay drawn as a dashed bar ahead of the task.
    public func startVarianceDays(uid: Int, slot: Int = 0) -> Double? {
        task(uid: uid).flatMap { variances(slot: slot)($0).start }
    }

    /// Project's Finish Variance, in working days. Negative: finished early.
    public func finishVarianceDays(uid: Int, slot: Int = 0) -> Double? {
        task(uid: uid).flatMap { variances(slot: slot)($0).finish }
    }

    /// Starts a task `days` working days after its baselined start, by giving
    /// it that actual start — the task moves, and its successors with it.
    public mutating func setStartVariance(uid: Int, days: Int, slot: Int = 0) {
        guard let i = tasks.firstIndex(where: { $0.uid == uid }),
              let b = tasks[i].baselines[slot]?.start else { return }
        let time = WorkingTime(calendar: calendar)
        let minutes = abs(days) * minutesPerDay
        let day = days == 0 ? b
            : days > 0 ? time.nextWorkingMoment(time.advance(b, minutes: minutes))
            : time.retreat(b, minutes: minutes)
        tasks[i].actualStart = day
    }

    /// Project's Actual Start: the task is pinned there. Nil while no progress
    /// is entered puts it back in the scheduler's hands.
    public mutating func setActualStart(uid: Int, _ date: Date?) {
        guard let i = tasks.firstIndex(where: { $0.uid == uid }) else { return }
        if date == nil, tasks[i].percentComplete > 0 { return }
        tasks[i].actualStart = date
    }

    /// Project's Actual Finish: the task is complete on that day, its duration
    /// what it took, counted in the task's own working time (its calendar,
    /// its resources'), or in wall-clock time for an elapsed duration, less
    /// any gap it was split by. Nil reopens a finished task.
    public mutating func setActualFinish(uid: Int, _ date: Date?) {
        guard let i = tasks.firstIndex(where: { $0.uid == uid }), let start = tasks[i].start else { return }
        guard let date else {
            tasks[i].actualFinish = nil
            if tasks[i].percentComplete == 100 { tasks[i].percentComplete = 0 }
            return
        }
        guard date >= start else { return }
        let t = tasks[i]
        var minutes = t.isElapsed ? Int.clamped(date.timeIntervalSince(start) / 60)
            : workingTimes()(t).minutes(from: start, to: date)
        if t.splitMinutes > 0, minutes > t.splitMinutes { minutes -= t.splitMinutes }
        tasks[i].durationDays = Double(minutes) / Double(max(1, minutesPerDay))
        tasks[i].actualStart = tasks[i].actualStart ?? start
        tasks[i].actualFinish = date
        tasks[i].percentComplete = 100
    }

    /// The baselined span of the work: earliest baselined start to latest
    /// baselined finish. Nil when no task has a baseline.
    public func baselineSpan(slot: Int = 0) -> ClosedRange<Date>? {
        let leaves = tasks.filter { !$0.summary }
        guard let s = leaves.compactMap({ $0.baselines[slot]?.start }).min(),
              let f = leaves.compactMap({ $0.baselines[slot]?.finish }).max(), s <= f else { return nil }
        return s...f
    }

    /// Working days the project now finishes after (positive) or before
    /// (negative) its baselined finish.
    public func finishForecastDays(slot: Int = 0) -> Double? {
        guard let span = baselineSpan(slot: slot),
              let finish = tasks.filter({ !$0.summary }).compactMap(\.finish).max() else { return nil }
        return Double(WorkingTime(calendar: calendar).signedMinutes(from: span.upperBound, to: finish))
            / Double(max(1, minutesPerDay))
    }

    /// The project's % complete as Project rolls it up: each task's progress
    /// weighted by its duration.
    public func percentComplete() -> Double {
        let leaves = tasks.filter { !$0.summary }
        let total = leaves.reduce(0) { $0 + $1.durationDays }
        guard total > 0 else {
            return leaves.isEmpty ? 0 : leaves.reduce(0) { $0 + Double($1.percentComplete) } / Double(leaves.count)
        }
        return leaves.reduce(0) { $0 + $1.durationDays * Double($1.percentComplete) } / total
    }

    /// A summary task's % complete as Project rolls it up, and as the writer
    /// saves it: the tasks at the bottom under it, each weighted by its
    /// duration, however deep they sit. A sub-phase does not count by its
    /// own span. `uid` 0 is the whole project.
    public func percentComplete(under uid: Int) -> Double {
        var kids: [Int: [ProjectTask]] = [:]
        for t in tasks { kids[t.parentUID, default: []].append(t) }
        var leaves: [ProjectTask] = []
        var queue = kids[uid] ?? []
        while let t = queue.popLast() {
            if let more = kids[t.uid], !more.isEmpty, t.uid != 0 { queue += more } else { leaves.append(t) }
        }
        // A summary of milestones shows 0 %, done or not.
        let total = leaves.reduce(0) { $0 + $1.durationDays }
        guard total > 0 else { return 0 }
        return leaves.reduce(0) { $0 + $1.durationDays * Double($1.percentComplete) } / total
    }
}

// MARK: - Update Project

extension Project {
    /// Project's Update Project, "update work as complete through" `date`:
    /// every task scheduled to have started by then gets its actual start, and
    /// its % complete from the share of its duration that lies before `date`
    /// (`partial`), or 100% only once it should have finished (`!partial`, "0%
    /// or 100% complete only"). Tasks with progress already ahead are left alone.
    public mutating func updateProgress(through date: Date, partial: Bool = true) {
        let time = workingTimes()
        let summaries = Set(tasks.map(\.parentUID))
        for i in tasks.indices where !summaries.contains(tasks[i].uid) {
            let t = tasks[i]
            guard let s = t.start, let f = t.finish, s < date, t.percentComplete < 100 else { continue }
            let wt = time(t)
            let total = wt.minutes(from: s, to: f)
            let done = f <= date ? 100 : (total == 0 ? 100 : Int.clamped(Double(wt.minutes(from: s, to: date)) / Double(total) * 100, .down))
            let pct = partial ? done : (done == 100 ? 100 : 0)
            guard pct > t.percentComplete else { continue }
            tasks[i].percentComplete = pct
            if tasks[i].actualStart == nil, pct > 0 { tasks[i].actualStart = s }
            if pct == 100, tasks[i].actualFinish == nil { tasks[i].actualFinish = f }
        }
        statusDate = date
    }

    /// Project's "reschedule uncompleted work to start after" `date`: an
    /// unstarted task that should already have begun is moved to start after
    /// the date, by a Start No Earlier Than constraint, as Project does. Work
    /// under way keeps its start (Project splits it; that is not modelled).
    /// Returns how many tasks moved.
    @discardableResult
    public mutating func rescheduleUncompletedWork(after date: Date) -> Int {
        let summaries = Set(tasks.map(\.parentUID))
        var moved = 0
        for i in tasks.indices where !summaries.contains(tasks[i].uid) {
            let t = tasks[i]
            guard !t.manual, t.percentComplete == 0, t.actualStart == nil, let s = t.start, s < date else { continue }
            tasks[i].constraint = "SNET"
            tasks[i].constraintDate = date
            moved += 1
        }
        statusDate = date
        return moved
    }
}

public extension Project {
    /// Drops assignments to a task or resource the plan doesn't have. The .mpp reader
    /// leaves out a resource with no name (which Project allows) and a task that is
    /// gone, and the writer refuses an assignment to either ("assignment references
    /// unknown resource"): MPP Studio #1125, where such a plan opened and then couldn't
    /// be saved. MSPDI drops them the same way.
    mutating func dropStrayAssignments() {
        let tasks = Set(self.tasks.map(\.uid)), resources = Set(self.resources.map(\.uid))
        assignments.removeAll { !tasks.contains($0.taskUID) || !resources.contains($0.resourceUID) }
    }
}
