// MPPKit: Microsoft Project (.mpp) files in Swift
// Copyright (C) 2026 Henrik Petersen
//
// This program is free software: you can redistribute it and/or modify it
// under the terms of the GNU Affero General Public License version 3 as
// published by the Free Software Foundation. It is distributed WITHOUT ANY
// WARRANTY; see the LICENSE file for details. https://mppstudio.com
//
// SPDX-License-Identifier: AGPL-3.0-only

// Plain Swift and FoundationEssentials only (dates, numbers and the XML
// reader are written here), so Microsoft Project XML is read and written the
// same on Apple platforms, Linux and in the WebAssembly build.
#if os(WASI)
import FoundationEssentials
#else
import Foundation
#endif

/// Microsoft Project's XML format (MSPDI, the schema Project writes as
/// "XML Format"): the plan as text, for Project versions, tools and services
/// that do not read `.mpp`.
///
/// Written and read: project settings, base calendars (week, exceptions with
/// their working hours and recurrence, named work weeks), tasks (outline,
/// duration and its units, constraints, deadline, manual scheduling, progress,
/// Display on Timeline, notes, Text1–Text30, baseline 0–10), links (type, lag
/// and its units, cross-project predecessors), inserted subprojects and
/// external tasks, resources, and assignments.
public enum MSPDI {
    // MARK: Writing

    public static func data(_ p: Project) -> Data {
        var x = XMLOut()
        x.raw("<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n")
        x.open("Project", attrs: "xmlns=\"http://schemas.microsoft.com/project\"")
        x.leaf("SaveVersion", "14")
        x.leaf("Name", p.title)
        x.leaf("Title", p.title)
        // MSPDI has no element for a resource pool link (Project keeps it only
        // in the .mpp). This one carries it through MPPKit's own XML round
        // trip; Project ignores the element and drops the link on import.
        if let link = p.sharingLink {
            x.open("SharingLink")
            x.leaf("Path", link.path)
            x.leaf("Precedence", link.precedence == .pool ? "1" : "2")
            x.close("SharingLink")
        }
        if let v = p.author { x.leaf("Author", v) }
        if let v = p.company { x.leaf("Company", v) }
        if let v = p.manager { x.leaf("Manager", v) }
        let options = p.options
        x.leaf("ScheduleFromStart", (options.schedulesFromStart ?? true) ? "1" : "0")
        x.leaf("StartDate", date(p.start))
        if let f = p.finish ?? p.tasks.compactMap(\.finish).max() { x.leaf("FinishDate", date(f)) }
        // A month number, not a date: Project 2010's own XML writes 1 ... 12.
        if let m = options.fiscalYearStartMonth, (1...12).contains(m) { x.leaf("FYStartDate", "\(m)") }
        x.leaf("CriticalSlackLimit", "\(Int(max(0, min(9_999, p.criticalSlackDays.rounded()))))")
        if let d = options.currencyDigits, (0...9).contains(d) { x.leaf("CurrencyDigits", "\(d)") }
        if let c = p.currencySymbol { x.leaf("CurrencySymbol", c) }
        if let pos = options.currencyPosition { x.leaf("CurrencySymbolPosition", "\(currencyPositionCode(pos))") }
        x.leaf("CalendarUID", "1")
        x.leaf("DefaultStartTime", clock(p.defaultStartTime))
        x.leaf("DefaultFinishTime", clock(p.defaultFinishTime))
        x.leaf("MinutesPerDay", "\(p.minutesPerDay)")
        x.leaf("MinutesPerWeek", "\(p.minutesPerWeek)")
        x.leaf("DaysPerMonth", "\(p.daysPerMonth)")
        if let t = options.defaultTaskType { x.leaf("DefaultTaskType", "\(taskTypeCode(t))") }
        if let u = options.durationUnit { x.leaf("DurationFormat", "\(entryUnitCode(u))") }
        // WorkFormat uses the .mpp's work-unit codes (1 minute ... 5 month), not
        // the TimeUnit codes DurationFormat uses (3 minute ... 11 month).
        if let u = options.workUnit { x.leaf("WorkFormat", "\(workUnitCode(u))") }
        // Project's importer keeps the .mpp's inverted item: 0 means tasks honour
        // their constraint dates, 1 means they ignore them.
        x.leaf("HonorConstraints", p.honorsConstraintDates ? "0" : "1")
        x.leaf("MultipleCriticalPaths", p.multipleCriticalPaths ? "1" : "0")
        if let v = options.newTasksEffortDriven { x.leaf("NewTasksEffortDriven", v ? "1" : "0") }
        if let v = options.newTasksEstimated { x.leaf("NewTasksEstimated", v ? "1" : "0") }
        x.leaf("SplitsInProgressTasks", p.splitsInProgressTasks ? "1" : "0")
        if let v = options.spreadsActualCostToStatusDate { x.leaf("SpreadActualCost", v ? "1" : "0") }
        if let v = options.fiscalYearNamedByStart { x.leaf("FiscalYearStart", v ? "1" : "0") }
        if let d = options.firstWeekday, (1...7).contains(d) { x.leaf("WeekStartDay", "\(d - 1)") }
        if let b = options.earnedValueBaseline, (0...10).contains(b) { x.leaf("BaselineForEarnedValue", "\(b)") }
        if let s = p.statusDate { x.leaf("StatusDate", date(s)) }
        if let v = options.autolinksTasks { x.leaf("Autolink", v ? "1" : "0") }
        // Project always writes NewTasksAreManual: an absent element opens as
        // manual, so nil must still say 0 (automatic).
        x.leaf("NewTasksAreManual", (options.newTasksManual ?? false) ? "1" : "0")
        // Project reads its default task earned value method from
        // DefaultTaskEVMethod; the older EarnedValueMethod element is ignored.
        if let m = options.earnedValueMethod { x.leaf("DefaultTaskEVMethod", "\(earnedValueMethodCode(m))") }
        if let v = options.calculatesActualCosts { x.leaf("ActualsInSync", v ? "1" : "0") }
        // MSPDI has no project-summary-task setting (Project ignores the
        // element; it is a .mpp view property), so it is not written.

        // Text field names.
        let aliases = p.fieldAliases.compactMap { key, name -> (Int, String)? in
            guard key.lowercased().hasPrefix("text"), let n = Int(key.dropFirst(4)), let id = textFieldID(n) else { return nil }
            return (id, name)
        }.sorted { $0.0 < $1.0 }
        if !aliases.isEmpty {
            x.open("ExtendedAttributes")
            for (id, name) in aliases {
                x.open("ExtendedAttribute")
                x.leaf("FieldID", "\(id)")
                x.leaf("FieldName", "Text\(textNumber(id) ?? 0)")
                x.leaf("Alias", name)
                x.close("ExtendedAttribute")
            }
            x.close("ExtendedAttributes")
        }

        // Calendars: the project's as uid 1, then the other base calendars.
        var calendarUIDs: [String: Int] = [:]
        x.open("Calendars")
        let base = [p.calendar ?? ProjectCalendar()] + p.calendars.filter { $0.name != (p.calendar?.name ?? "Standard") }
        for (i, cal) in base.enumerated() {
            calendarUIDs[cal.name] = i + 1
            writeCalendar(cal, uid: i + 1, to: &x)
        }
        x.close("Calendars")

        x.open("Tasks")
        let summaries = Set(p.tasks.map(\.parentUID))
        for t in p.tasks {
            x.open("Task")
            x.leaf("UID", "\(t.uid)")
            x.leaf("ID", "\(t.rowID)")
            x.leaf("Name", t.name)
            x.leaf("Manual", t.manual ? "1" : "0")
            x.leaf("OutlineLevel", "\(t.outlineLevel)")
            if let w = t.wbs { x.leaf("WBS", w) }
            x.leaf("Priority", "\(t.priority)")
            if let s = t.start { x.leaf("Start", date(s)) }
            if let f = t.finish { x.leaf("Finish", date(f)) }
            x.leaf("Duration", duration(minutes: Int.clamped(t.durationDays * Double(p.minutesPerDay))))
            x.leaf("DurationFormat", "\(unitCode(t.durationUnits) + (t.estimated ? 32 : 0))")
            x.leaf("Estimated", t.estimated ? "1" : "0")
            x.leaf("Milestone", t.milestone || t.durationDays == 0 ? "1" : "0")
            // An inserted subproject is a summary row even when its tasks are
            // not in this plan to show beneath it.
            x.leaf("Summary", summaries.contains(t.uid) || t.isSubproject ? "1" : "0")
            if let sp = t.subproject {
                if sp.external {
                    x.leaf("ExternalTask", "1")
                    if !sp.file.isEmpty { x.leaf("ExternalTaskProject", sp.file) }
                } else {
                    x.leaf("IsSubproject", sp.linked ? "1" : "0")
                    x.leaf("IsSubprojectReadOnly", sp.readOnly ? "1" : "0")
                }
                if !sp.file.isEmpty { x.leaf("SubprojectName", sp.file) }
            }
            if let s = t.earlyStart { x.leaf("EarlyStart", date(s)) }
            if let f = t.earlyFinish { x.leaf("EarlyFinish", date(f)) }
            x.leaf("PercentComplete", "\(t.percentComplete)")
            if let a = t.actualStart { x.leaf("ActualStart", date(a)) }
            if let a = t.actualFinish { x.leaf("ActualFinish", date(a)) }
            x.leaf("ConstraintType", "\(constraintCode(t.constraint))")
            if let d = t.constraintDate { x.leaf("ConstraintDate", date(d)) }
            if let d = t.deadline { x.leaf("Deadline", date(d)) }
            if let c = t.calendar, let uid = calendarUIDs[c] { x.leaf("CalendarUID", "\(uid)") }
            x.leaf("Type", "\(["fixed_units": 0, "fixed_duration": 1, "fixed_work": 2][t.taskType] ?? 0)")
            x.leaf("EffortDriven", t.effortDriven ? "1" : "0")
            if let r = t.recurrence {
                x.leaf("Recurring", "1")
                x.open("RecurringData")
                x.leaf("RecurrenceType", "\(recurrenceCode(r.frequency))")
                x.leaf("StartDate", date(r.start))
                if let f = r.finish { x.leaf("FinishDate", date(f)) }
                x.leaf("Occurrences", "\(r.occurrences)")
                x.leaf("UseEndDate", r.useEndDate ? "1" : "0")
                x.leaf("WorkingDaysOnly", r.workingDaysOnly ? "1" : "0")
                x.leaf("Frequency", "\(r.interval)")
                x.leaf("Duration", duration(minutes: Int.clamped(r.durationDays * Double(p.minutesPerDay))))
                x.leaf("DurationFormat", "\(unitCode(r.durationUnits))")
                if r.frequency == .weekly { x.leaf("WeeklyDays", "\(recurrenceWeekdayMask(r.weeklyDays))") }
                if r.frequency == .monthly || r.frequency == .yearly {
                    x.leaf("Relative", r.relative ? "1" : "0")
                    x.leaf("DayNumber", "\(r.dayNumber)")
                    if let d = r.dayOfWeek { x.leaf("DayOfWeek", "\(d)") }
                    if let m = r.monthNumber { x.leaf("MonthNumber", "\(m)") }
                }
                x.close("RecurringData")
            }
            x.leaf("LevelAssignments", t.levelAssignments ? "1" : "0")
            x.leaf("LevelingCanSplit", t.levelingCanSplit ? "1" : "0")
            let delay = levelingDelayValue(t.levelingDelay, units: t.levelingDelayUnits, p)
            x.leaf("LevelingDelay", "\(delay.value)")
            x.leaf("LevelingDelayFormat", "\(delay.format)")
            if let d = t.preleveledStart { x.leaf("PreLeveledStart", date(d)) }
            if let d = t.preleveledFinish { x.leaf("PreLeveledFinish", date(d)) }
            if !t.notes.isEmpty { x.leaf("Notes", t.notes) }
            for r in p.relations where r.succUID == t.uid {
                x.open("PredecessorLink")
                x.leaf("PredecessorUID", "\(r.predUID)")
                x.leaf("Type", "\(["FF": 0, "FS": 1, "SF": 2, "SS": 3][r.type] ?? 1)")
                let lag = r.lagIsPercent ? Int.clamped(r.lagDays * 10_000)
                                         : Int.clamped(r.lagDays * Double(p.minutesPerDay) * 10)
                x.leaf("LinkLag", "\(lag)")
                x.leaf("LagFormat", "\(unitCode(r.lagUnits))")
                if let pred = p.task(uid: r.predUID), let sp = pred.subproject, sp.external || sp.taskID != nil {
                    // Project names the other plan and the task's ID there:
                    // "C:\plans\work.mpp\12".
                    x.leaf("CrossProject", "1")
                    let id = sp.taskID ?? pred.rowID
                    x.leaf("CrossProjectName", "\(sp.file)\\\(id)")
                }
                x.close("PredecessorLink")
            }
            for (n, v) in t.text.sorted(by: { $0.key < $1.key }) {
                guard let id = textFieldID(n) else { continue }
                x.open("ExtendedAttribute")
                x.leaf("FieldID", "\(id)")
                x.leaf("Value", v)
                x.close("ExtendedAttribute")
            }
            for (n, b) in t.baselines.projectSlots.sorted(by: { $0.key < $1.key }) {
                x.open("Baseline")
                x.leaf("Number", "\(n)")
                if let s = b.start { x.leaf("Start", date(s)) }
                if let f = b.finish { x.leaf("Finish", date(f)) }
                x.leaf("Duration", duration(minutes: Int.clamped(b.durationDays * Double(p.minutesPerDay))))
                x.leaf("Work", duration(minutes: Int.clamped(b.workHours * 60)))
                x.close("Baseline")
            }
            x.leaf("Active", t.active ? "1" : "0")
            x.leaf("DisplayOnTimeline", t.displayOnTimeline ? "1" : "0")
            if t.ignoreResourceCalendars { x.leaf("IgnoreResourceCalendar", "1") }
            x.close("Task")
        }
        x.close("Tasks")

        x.open("Resources")
        for (i, r) in p.resources.enumerated() {
            x.open("Resource")
            x.leaf("UID", "\(r.uid)")
            x.leaf("ID", "\(r.rowID == 0 ? i + 1 : r.rowID)")
            x.leaf("Name", r.name)
            x.leaf("Type", r.type == "work" ? "1" : "0")
            if r.type == "material", !r.materialLabel.isEmpty {
                x.leaf("MaterialLabel", r.materialLabel)
            }
            if !r.initials.isEmpty { x.leaf("Initials", r.initials) }
            if !r.email.isEmpty { x.leaf("EmailAddress", r.email) }
            if !r.group.isEmpty { x.leaf("Group", r.group) }
            x.leaf("MaxUnits", fixed2(r.maxUnits))
            x.leaf("CanLevel", r.canLevel ? "1" : "0")
            x.leaf("BookingType", r.bookingType == .proposed ? "1" : "0")
            if r.type == "cost" { x.leaf("IsCostResource", "1") }
            if !r.availability.isEmpty {
                x.open("AvailabilityPeriods")
                for a in r.availability {
                    x.open("AvailabilityPeriod")
                    x.leaf("AvailableFrom", date(a.from))
                    x.leaf("AvailableTo", date(a.to))
                    x.leaf("AvailableUnits", fixed2(a.units))
                    x.close("AvailabilityPeriod")
                }
                x.close("AvailabilityPeriods")
            }
            x.close("Resource")
        }
        x.close("Resources")

        x.open("Assignments")
        for (i, a) in p.assignments.enumerated() {
            x.open("Assignment")
            x.leaf("UID", "\(a.uid == 0 ? i + 1 : a.uid)")
            x.leaf("TaskUID", "\(a.taskUID)")
            x.leaf("ResourceUID", "\(a.resourceUID)")
            // The assignment's delay is in working days; the model has no unit
            // word for it, so a part-day delay falls back to minutes.
            let delay = levelingDelayValue(a.levelingDelay, units: "d", p)
            x.leaf("LevelingDelay", "\(delay.value)")
            x.leaf("LevelingDelayFormat", "\(delay.format)")
            x.leaf("Units", fixed2(a.units))
            // A material's work is its quantity, whatever the task's length.
            let hours = a.workHours > 0 ? a.workHours
                : (p.task(uid: a.taskUID).map { t in
                    if let r = p.resources.first(where: { $0.uid == a.resourceUID }), r.type == "material" {
                        return p.materialQuantity(of: a, on: t, rate: r, in: nil)
                    }
                    return t.durationDays * Double(p.minutesPerDay) / 60 * a.units
                } ?? 0)
            x.leaf("Work", duration(minutes: Int.clamped(hours * 60)))
            x.close("Assignment")
        }
        x.close("Assignments")
        x.close("Project")
        return Data(x.text.utf8)
    }

    private static func writeCalendar(_ cal: ProjectCalendar, uid: Int, to x: inout XMLOut) {
        x.open("Calendar")
        x.leaf("UID", "\(uid)")
        x.leaf("Name", cal.name)
        x.leaf("IsBaseCalendar", "1")
        x.leaf("BaseCalendarUID", "-1")
        x.open("WeekDays")
        for day in 1...7 {
            let ranges = cal.workingRanges(weekday: day)
            x.open("WeekDay")
            x.leaf("DayType", "\(day)")
            x.leaf("DayWorking", ranges.isEmpty ? "0" : "1")
            if !ranges.isEmpty { writeTimes(ranges, to: &x) }
            x.close("WeekDay")
        }
        x.close("WeekDays")
        if !cal.exceptions.isEmpty {
            x.open("Exceptions")
            for e in cal.exceptions {
                x.open("Exception")
                x.leaf("EnteredByOccurrences", e.enteredByOccurrences ? "1" : "0")
                x.open("TimePeriod")
                x.leaf("FromDate", date(e.start))
                x.leaf("ToDate", date(e.lastDay.addingTimeInterval(86_340)))
                x.close("TimePeriod")
                // An everyday recurrence keeps its count on the record, not
                // in pattern words, so it is the range's days.
                let occurrences = e.recurrence?.occurrences
                    ?? (e.enteredByOccurrences
                        ? max(1, MPPTime.dayNumber(e.lastDay) - MPPTime.dayNumber(e.start) + 1)
                        : 1)
                x.leaf("Occurrences", "\(occurrences)")
                x.leaf("Name", e.name)
                if let r = e.recurrence {
                    writeRecurrence(r, to: &x)
                } else {
                    x.leaf("Type", "1")
                }
                x.leaf("DayWorking", e.isNonWorking ? "0" : "1")
                if !e.isNonWorking { writeTimes(e.working, to: &x) }
                x.close("Exception")
            }
            x.close("Exceptions")
        }
        if !cal.workWeeks.isEmpty {
            x.open("WorkWeeks")
            for w in cal.workWeeks {
                x.open("WorkWeek")
                x.leaf("Name", w.name)
                x.open("TimePeriod")
                x.leaf("FromDate", date(w.start))
                x.leaf("ToDate", date(w.finish.addingTimeInterval(86_340)))
                x.close("TimePeriod")
                x.open("WeekDays")
                for day in 1...7 {
                    let ranges = w.week[day].map { $0 ?? [] } ?? cal.workingRanges(weekday: day)
                    x.open("WeekDay")
                    x.leaf("DayType", "\(day)")
                    x.leaf("DayWorking", ranges.isEmpty ? "0" : "1")
                    if !ranges.isEmpty { writeTimes(ranges, to: &x) }
                    x.close("WeekDay")
                }
                x.close("WeekDays")
                x.close("WorkWeek")
            }
            x.close("WorkWeeks")
        }
        x.close("Calendar")
    }

    /// Project's recurrence fields, whose numbers are the ones its XML schema
    /// documents: Type 7 daily every Period days, 6 weekly, 5 monthly
    /// relative, 4 monthly absolute, 3 yearly relative, 2 yearly absolute;
    /// Month is 0-based, MonthItem is 3 Sunday ... 9 Saturday, MonthPosition is
    /// 0 first ... 4 last and DaysOfWeek is a Sunday-first bit field.
    private static func writeRecurrence(_ r: CalendarRecurrence, to x: inout XMLOut) {
        switch r.frequency {
        case .daily:
            x.leaf("Type", "7")
            x.leaf("Period", "\(max(1, r.interval))")
        case .weekly:
            x.leaf("Type", "6")
            x.leaf("Period", "\(max(1, r.interval))")
            var mask = 0
            for day in r.weeklyDays where (1...7).contains(day) { mask |= 1 << (day - 1) }
            x.leaf("DaysOfWeek", "\(mask)")
        case .monthly:
            if r.relative {
                x.leaf("Type", "5")
                x.leaf("Period", "\(max(1, r.interval))")
                x.leaf("MonthItem", "\((r.dayOfWeek ?? 2) + 2)")
                x.leaf("MonthPosition", "\(max(0, r.dayNumber - 1))")
            } else {
                x.leaf("Type", "4")
                x.leaf("Period", "\(max(1, r.interval))")
                x.leaf("MonthDay", "\(r.dayNumber)")
            }
        case .yearly:
            x.leaf("Month", "\(min(max(1, r.monthNumber ?? 1), 12) - 1)")
            if r.relative {
                x.leaf("Type", "3")
                x.leaf("MonthItem", "\((r.dayOfWeek ?? 2) + 2)")
                x.leaf("MonthPosition", "\(max(0, r.dayNumber - 1))")
            } else {
                x.leaf("Type", "2")
                x.leaf("MonthDay", "\(r.dayNumber)")
            }
        }
    }

    private static func writeTimes(_ ranges: [ClosedRange<Int>], to x: inout XMLOut) {
        x.open("WorkingTimes")
        for r in ranges {
            x.open("WorkingTime")
            x.leaf("FromTime", clock(r.lowerBound) + ":00")
            x.leaf("ToTime", clock(r.upperBound % 1_440) + ":00")
            x.close("WorkingTime")
        }
        x.close("WorkingTimes")
    }

    // MARK: Reading

    public enum Failure: Error { case notMSPDI }

    public static func project(from data: Data) throws -> Project { try reading(data).project }

    /// The plan, and what the reader had to put right or couldn't read: Project's own
    /// files need nothing, files from scripts and other tools sometimes do.
    public static func reading(_ data: Data) throws -> (project: Project, repairs: Repairs) {
        let tree = try XMLTree.parse(data)
        guard tree.name == "Project" else { throw Failure.notMSPDI }
        var repairs = tidy(tree)
        return (try project(tree, repairs: &repairs), repairs)
    }

    private static func project(_ tree: XMLTree, repairs: inout Repairs) throws -> Project {
        func dateOf(_ s: String?) -> Date? { s.flatMap(parseDate) }
        let start = dateOf(tree["StartDate"]) ?? Date()
        var p = Project(title: tree["Name"] ?? tree["Title"] ?? "Project", start: start)
        p.author = tree["Author"]
        p.company = tree["Company"]
        p.manager = tree["Manager"]
        p.finish = dateOf(tree["FinishDate"])
        p.statusDate = dateOf(tree["StatusDate"])
        if let link = tree.child("SharingLink"), let path = link["Path"], !path.isEmpty {
            let value = link["Precedence"]?.lowercased()
            let precedence: SharingPrecedence = value == "2" || value == "sharer" || value == "sharers"
                ? .sharer : .pool
            p.sharingLink = SharingLink(path: path, precedence: precedence)
        }
        if let v = tree["MinutesPerDay"].flatMap(Int.init), v > 0 { p.minutesPerDay = v }
        if let v = tree["MinutesPerWeek"].flatMap(Int.init), v > 0 { p.minutesPerWeek = v }
        if let v = tree["DaysPerMonth"].flatMap(Int.init), v > 0 { p.daysPerMonth = v }
        if let v = tree["DefaultStartTime"].flatMap(parseClock) { p.defaultStartTime = v }
        if let v = tree["DefaultFinishTime"].flatMap(parseClock) { p.defaultFinishTime = v }
        p.currencySymbol = tree["CurrencySymbol"]
        // Inverted, as Project's own XML writes it: 0 honours constraints.
        p.honorsConstraintDates = tree["HonorConstraints"].map { $0 == "0" } ?? p.honorsConstraintDates
        p.splitsInProgressTasks = tree["SplitsInProgressTasks"].map { $0 == "1" } ?? p.splitsInProgressTasks
        p.multipleCriticalPaths = tree["MultipleCriticalPaths"].map { $0 == "1" } ?? p.multipleCriticalPaths
        if let v = tree["CriticalSlackLimit"].flatMap(Int.init) { p.criticalSlackDays = Double(v) }

        var options = ProjectOptions()
        options.schedulesFromStart = tree["ScheduleFromStart"].map { $0 == "1" }
        if let m = tree["FYStartDate"].flatMap(Int.init), (1...12).contains(m) { options.fiscalYearStartMonth = m }
        if let d = tree["WeekStartDay"].flatMap(Int.init), (0...6).contains(d) { options.firstWeekday = d + 1 }
        options.fiscalYearNamedByStart = tree["FiscalYearStart"].map { $0 == "1" }
        options.currencyPosition = tree["CurrencySymbolPosition"].flatMap(Int.init).flatMap(currencyPositionLabel)
        if let d = tree["CurrencyDigits"].flatMap(Int.init), (0...9).contains(d) { options.currencyDigits = d }
        options.defaultTaskType = tree["DefaultTaskType"].flatMap(Int.init).flatMap(taskTypeLabel)
        options.newTasksEffortDriven = tree["NewTasksEffortDriven"].map { $0 == "1" }
        options.newTasksEstimated = tree["NewTasksEstimated"].map { $0 == "1" }
        // An absent element opens as manual in Project, so that is the default.
        options.newTasksManual = tree["NewTasksAreManual"].map { $0 == "1" } ?? true
        options.durationUnit = tree["DurationFormat"].flatMap(Int.init).flatMap(entryUnitLabel)
        options.workUnit = tree["WorkFormat"].flatMap(Int.init).flatMap(workUnitLabel)
        options.autolinksTasks = tree["Autolink"].map { $0 == "1" }
        options.earnedValueMethod = (tree["DefaultTaskEVMethod"] ?? tree["EarnedValueMethod"])
            .flatMap(Int.init).flatMap(earnedValueMethodLabel)
        if let b = tree["BaselineForEarnedValue"].flatMap(Int.init), (0...10).contains(b) { options.earnedValueBaseline = b }
        options.calculatesActualCosts = tree["ActualsInSync"].map { $0 == "1" }
        options.spreadsActualCostToStatusDate = tree["SpreadActualCost"].map { $0 == "1" }
        // ShowProjectSummaryTask is not an MSPDI element: Project ignores it,
        // so the option stays nil when read from XML.
        p.options = options
        for a in tree.child("ExtendedAttributes")?.children("ExtendedAttribute") ?? [] {
            if let id = a["FieldID"].flatMap(Int.init), let n = textNumber(id), let alias = a["Alias"], !alias.isEmpty {
                p.fieldAliases["text\(n)"] = alias
            }
        }

        // Calendars.
        var calendarNames: [Int: String] = [:]
        let projectCalendarUID = tree["CalendarUID"].flatMap(Int.init) ?? 1
        for c in tree.child("Calendars")?.children("Calendar") ?? [] {
            guard c["IsBaseCalendar"] == "1", let uid = c["UID"].flatMap(Int.init) else { continue }
            var cal = ProjectCalendar(name: c["Name"] ?? "Calendar \(uid)")
            var legacy: [CalendarException] = []
            for d in c.child("WeekDays")?.children("WeekDay") ?? [] {
                guard let type = d["DayType"].flatMap(Int.init) else { continue }
                if type == 0 {
                    // Type 0 is an exception in Project 2003's layout. Project
                    // 2007 and later write the same days in Exceptions as
                    // well; the modern list wins then, so they are not doubled.
                    if let e = exception(from: d) { legacy.append(e) }
                    continue
                }
                let times = workingTimes(d)
                cal.week[type] = d["DayWorking"] == "1" && !times.isEmpty ? times : .some(nil)
            }
            var modern: [CalendarException] = []
            for e in c.child("Exceptions")?.children("Exception") ?? [] {
                if let x = exception(from: e) { modern.append(x) }
            }
            // Project 2007 and later write the same days in Exceptions as well;
            // a legacy WeekDay is left out when a modern exception covers its
            // day (a recurring one covers all its occurrence dates), so a day
            // only the old layout has is kept.
            var modernDays = Set<Int>()
            if !legacy.isEmpty {
                modernDays = Set(modern.flatMap { x in
                    x.expanded.flatMap { e in
                        MPPTime.dayNumber(e.start)...max(MPPTime.dayNumber(e.start), MPPTime.dayNumber(e.lastDay))
                    }
                })
            }
            cal.exceptions = legacy.filter { !modernDays.contains(MPPTime.dayNumber($0.start)) } + modern
            for w in c.child("WorkWeeks")?.children("WorkWeek") ?? [] {
                guard let period = w.child("TimePeriod"),
                      let from = period["FromDate"].flatMap(parseDate),
                      let to = period["ToDate"].flatMap(parseDate) else { continue }
                var week: [Int: [ClosedRange<Int>]?] = [:]
                for d in w.child("WeekDays")?.children("WeekDay") ?? [] {
                    guard let type = d["DayType"].flatMap(Int.init), (1...7).contains(type) else { continue }
                    let times = workingTimes(d)
                    week[type] = d["DayWorking"] == "1" && !times.isEmpty ? times : .some(nil)
                    // A day equal to the calendar's normal week carries no
                    // change; leave it unset as the MPP14 blob does.
                    let entry: [ClosedRange<Int>]? = week[type] ?? nil
                    if (entry ?? []) == cal.workingRanges(weekday: type) {
                        week.removeValue(forKey: type)
                    }
                }
                cal.workWeeks.append(CalendarWorkWeek(
                    name: w["Name"] ?? "",
                    start: MPPTime.startOfDay(from), finish: MPPTime.startOfDay(to), week: week))
            }
            calendarNames[uid] = cal.name
            if uid == projectCalendarUID { p.calendar = cal } else { p.calendars.append(cal) }
        }
        if p.calendar == nil { p.calendar = ProjectCalendar(name: "Standard") }

        // Tasks; the project summary (UID 0) is the project itself.
        for t in tree.child("Tasks")?.children("Task") ?? [] {
            guard let uid = t["UID"].flatMap(Int.init), uid != 0, t["IsNull"] != "1" else { continue }
            var task = ProjectTask(uid: uid, name: t["Name"] ?? "", start: dateOf(t["Start"]), finish: dateOf(t["Finish"]))
            task.rowID = t["ID"].flatMap(Int.init) ?? 0
            task.outlineLevel = t["OutlineLevel"].flatMap(Int.init) ?? 1
            task.wbs = t["WBS"]
            task.priority = t["Priority"].flatMap(Int.init) ?? 500
            task.manual = t["Manual"] == "1"
            let format = t["DurationFormat"].flatMap(Int.init) ?? 7
            task.estimated = t["Estimated"] == "1" || format >= 32
            task.durationUnits = unitLabel(format % 32 == 0 ? 7 : format % 32) ?? "d"
            if let m = t["Duration"].flatMap(parseDuration) { task.durationDays = Double(m) / Double(p.minutesPerDay) }
            // Project writes the task's total work, the sum of its assignments'
            // work rather than duration × units where a calendar took hours out.
            if let m = t["Work"].flatMap(parseDuration) { task.workHours = Double(m) / 60 }
            task.milestone = t["Milestone"] == "1"
            task.percentComplete = t["PercentComplete"].flatMap(Int.init) ?? 0
            task.actualStart = dateOf(t["ActualStart"])
            task.actualFinish = dateOf(t["ActualFinish"])
            let constraint = constraintLabel(t["ConstraintType"].flatMap(Int.init) ?? 0)
            task.constraint = constraint == "ASAP" ? nil : constraint
            task.constraintDate = dateOf(t["ConstraintDate"])
            task.deadline = dateOf(t["Deadline"])
            if let c = t["CalendarUID"].flatMap(Int.init), c >= 0 { task.calendar = calendarNames[c] }
            task.taskType = ["0": "fixed_units", "1": "fixed_duration", "2": "fixed_work"][t["Type"] ?? "0"] ?? "fixed_units"
            task.effortDriven = t["EffortDriven"] == "1"
            if let r = t.child("RecurringData") {
                task.recurrence = recurrencePattern(r, fallbackStart: task.start, minutesPerDay: p.minutesPerDay)
            }
            task.active = t["Active"].map { $0 == "1" } ?? true
            task.displayOnTimeline = t["DisplayOnTimeline"] == "1"
            task.ignoreResourceCalendars = t["IgnoreResourceCalendar"] == "1"
            task.earlyStart = dateOf(t["EarlyStart"])
            task.earlyFinish = dateOf(t["EarlyFinish"])
            task.levelAssignments = t["LevelAssignments"].map { $0 == "1" } ?? true
            task.levelingCanSplit = t["LevelingCanSplit"].map { $0 == "1" } ?? true
            let delayFormat = t["LevelingDelayFormat"].flatMap(Int.init) ?? 8
            task.levelingDelay = Double(t["LevelingDelay"].flatMap(Int.init) ?? 0) * levelingDelayMinutes(delayFormat, p)
            task.levelingDelayUnits = levelingDelayUnits(delayFormat)
            task.preleveledStart = dateOf(t["PreLeveledStart"])
            task.preleveledFinish = dateOf(t["PreLeveledFinish"])
            task.notes = t["Notes"] ?? ""
            for a in t.children("ExtendedAttribute") {
                if let id = a["FieldID"].flatMap(Int.init), let n = textNumber(id), let v = a["Value"] { task.text[n] = v }
            }
            for b in t.children("Baseline") {
                guard let n = b["Number"].flatMap(Int.init), (0...10).contains(n) else { continue }
                task.baselines[n] = Baseline(start: dateOf(b["Start"]), finish: dateOf(b["Finish"]),
                                             durationDays: Double(b["Duration"].flatMap(parseDuration) ?? 0) / Double(p.minutesPerDay),
                                             workHours: Double(b["Work"].flatMap(parseDuration) ?? 0) / 60)
            }
            let external = t["ExternalTask"] == "1"
            let subprojectFile = t["SubprojectName"]
                ?? (external ? t["ExternalTaskProject"] : nil)
            if let file = subprojectFile, !file.isEmpty {
                task.subproject = Subproject(file: file,
                                             readOnly: t["IsSubprojectReadOnly"] == "1",
                                             linked: t["IsSubproject"] != "0",
                                             external: external)
            }
            p.tasks.append(task)
        }
        // Predecessor links come after every task so a cross-project
        // predecessor can add its ghost row where the file has none.
        for t in tree.child("Tasks")?.children("Task") ?? [] {
            guard let uid = t["UID"].flatMap(Int.init), uid != 0, t["IsNull"] != "1" else { continue }
            for l in t.children("PredecessorLink") {
                guard let pred = l["PredecessorUID"].flatMap(Int.init) else { continue }
                let type = ["0": "FF", "1": "FS", "2": "SF", "3": "SS"][l["Type"] ?? "1"] ?? "FS"
                let units = unitLabel(l["LagFormat"].flatMap(Int.init) ?? 7) ?? "d"
                let raw = Double(l["LinkLag"].flatMap(Int.init) ?? 0)
                let lag = units.hasSuffix("%") ? raw / 10_000 : raw / 10 / Double(p.minutesPerDay)
                if l["CrossProject"] == "1", let name = l["CrossProjectName"], !name.isEmpty {
                    // Project writes "path\ID"; the ID is the task's in the
                    // other plan, and the row here is its ghost.
                    let split = name.lastIndex { $0 == "\\" || $0 == "/" }
                    let file = split.map { String(name[..<$0]) } ?? name
                    let id = split.flatMap { Int(name[name.index(after: $0)...]) }
                    if let i = p.tasks.firstIndex(where: { $0.uid == pred }) {
                        // The task row may already be here with the file but
                        // without the task's ID in it.
                        if p.tasks[i].subproject == nil {
                            p.tasks[i].subproject = Subproject(file: file, external: true, taskID: id)
                        } else if p.tasks[i].subproject?.taskID == nil {
                            p.tasks[i].subproject?.taskID = id
                        }
                    } else {
                        var ghost = ProjectTask(uid: pred, name: "External Task")
                        if let succ = p.task(uid: uid) {
                            ghost.outlineLevel = succ.outlineLevel
                            ghost.parentUID = succ.parentUID
                        }
                        ghost.subproject = Subproject(file: file, external: true, taskID: id)
                        if let i = p.tasks.firstIndex(where: { $0.uid == uid }) { p.tasks.insert(ghost, at: i) }
                        else { p.tasks.append(ghost) }
                    }
                }
                p.relations.append(Relation(predUID: pred, succUID: uid, type: type, lagDays: lag, lagUnits: units))
            }
        }
        p.normalizeOutline()

        for r in tree.child("Resources")?.children("Resource") ?? [] {
            guard let uid = r["UID"].flatMap(Int.init), uid != 0, let name = r["Name"], !name.isEmpty else { continue }
            var res = Resource(uid: uid, name: name)
            res.rowID = r["ID"].flatMap(Int.init) ?? 0
            res.initials = r["Initials"] ?? ""
            res.email = r["EmailAddress"] ?? ""
            res.group = r["Group"] ?? ""
            let isCost = r["IsCostResource"].map { $0 == "1" || $0.lowercased() == "true" } ?? false
            switch r["Type"] ?? "1" {
            case "0": res.type = isCost ? "cost" : "material"
            case "2": res.type = "cost"
            default: res.type = "work"
            }
            res.materialLabel = r["MaterialLabel"] ?? ""
            res.maxUnits = r["MaxUnits"].flatMap(Double.init) ?? 1
            for p in r.child("AvailabilityPeriods")?.children("AvailabilityPeriod") ?? [] {
                guard let from = dateOf(p["AvailableFrom"]), let to = dateOf(p["AvailableTo"]) else { continue }
                // Project writes the fraction (1 = 100%); older tools wrote a
                // percentage to `Units`, so accept both.
                let units = p["AvailableUnits"].flatMap(Double.init)
                    ?? p["Units"].flatMap(Double.init).map { $0 / 100 }
                    ?? res.maxUnits
                res.availability.append(ResourceAvailability(from: from, to: to, units: units))
            }
            if res.availability.isEmpty,
               let from = dateOf(r["AvailableFrom"]), let to = dateOf(r["AvailableTo"]) {
                res.availability = [ResourceAvailability(from: from, to: to, units: res.maxUnits)]
            }
            res.availability.sort { $0.from < $1.from }
            res.canLevel = r["CanLevel"].map { $0 == "1" } ?? true
            res.bookingType = r["BookingType"].flatMap(Int.init) == 1 ? .proposed : .committed
            p.resources.append(res)
        }
        let taskUIDs = Set(p.tasks.map(\.uid)), resourceUIDs = Set(p.resources.map(\.uid))
        for a in tree.child("Assignments")?.children("Assignment") ?? [] {
            guard let t = a["TaskUID"].flatMap(Int.init), let r = a["ResourceUID"].flatMap(Int.init),
                  taskUIDs.contains(t), resourceUIDs.contains(r) else { continue }
            var asg = Assignment(taskUID: t, resourceUID: r)
            asg.uid = a["UID"].flatMap(Int.init) ?? 0
            asg.units = a["Units"].flatMap(Double.init) ?? 1
            asg.workHours = Double(a["Work"].flatMap(parseDuration) ?? 0) / 60
            let delayFormat = a["LevelingDelayFormat"].flatMap(Int.init) ?? 7
            asg.levelingDelay = Double(a["LevelingDelay"].flatMap(Int.init) ?? 0) * levelingDelayMinutes(delayFormat, p)
            p.assignments.append(asg)
        }
        // A link to a task the file doesn't have, or from a task to itself (a file
        // from another tool didn't open at all), is no link Project holds.
        p.relations.removeAll { $0.predUID == $0.succUID || !taskUIDs.contains($0.predUID) || !taskUIDs.contains($0.succUID) }
        repairs.repairedFinishes = repairFinishes(&p)
        p.inferSplitGaps()
        // Microsoft Project takes dates to 31 December 2149, and an .mpp holds none later:
        // a calendar's exceptions end there, anything else is refused.
        p.trimCalendarsToLastDate()
        if let past = p.datePastLimit() { throw past }
        return p
    }

    /// Project opens a task that finishes before it starts by keeping its Start and working the
    /// Finish out from its Duration; a milestone finishes when it starts. Returns how many.
    private static func repairFinishes(_ p: inout Project) -> Int {
        let time = p.workingTimes()
        var count = 0
        for i in p.tasks.indices {
            let t = p.tasks[i]
            guard let start = t.start, let finish = t.finish, finish < start else { continue }
            let minutes = t.milestone ? 0 : Int.clamped(t.durationDays * Double(p.minutesPerDay))
            p.tasks[i].finish = minutes <= 0 ? start
                : t.isElapsed ? start.addingTimeInterval(Double(minutes) * 60) : time(t).advance(start, minutes: minutes)
            count += 1
        }
        return count
    }

    private static func workingTimes(_ node: XMLTree) -> [ClosedRange<Int>] {
        (node.child("WorkingTimes")?.children("WorkingTime") ?? []).compactMap { w in
            guard let a = w["FromTime"].flatMap(parseClock), var b = w["ToTime"].flatMap(parseClock) else { return nil }
            if b <= a { b += 1_440 }   // 00:00 as an end means midnight
            return a...b
        }
    }

    private static func exception(from node: XMLTree) -> CalendarException? {
        guard let period = node.child("TimePeriod"), let from = period["FromDate"].flatMap(parseDate),
              let to = period["ToDate"].flatMap(parseDate) else { return nil }
        let first = MPPTime.startOfDay(from), last = MPPTime.startOfDay(to)
        let hours = node["DayWorking"] == "1" ? workingTimes(node) : []
        let rec = recurrence(from: node)
        // Project 2003's legacy WeekDay has no flag and is never a recurrence.
        let entered = node["EnteredByOccurrences"].map { $0 == "1" } ?? (rec != nil)
        return CalendarException(start: first, finish: last == first ? nil : last, name: node["Name"] ?? "",
                                 working: hours, recurrence: rec,
                                 enteredByOccurrences: entered)
    }

    /// The recurrence numbers Project's XML writes; see `writeRecurrence`.
    /// Type 1 is an everyday range and therefore has no pattern.
    private static func recurrence(from node: XMLTree) -> CalendarRecurrence? {
        guard let type = node["Type"].flatMap(Int.init), type != 1 else { return nil }
        let occurrences = max(1, node["Occurrences"].flatMap(Int.init) ?? 1)
        let period = max(1, node["Period"].flatMap(Int.init) ?? 1)
        switch type {
        case 7:
            return CalendarRecurrence(frequency: .daily, interval: period, occurrences: occurrences)
        case 6:
            let mask = node["DaysOfWeek"].flatMap(Int.init) ?? 0
            let days = Set((0..<7).filter { mask & (1 << $0) != 0 }.map { $0 + 1 })
            return CalendarRecurrence(frequency: .weekly, interval: period,
                                      occurrences: occurrences, weeklyDays: days)
        case 5:
            let weekday = (node["MonthItem"].flatMap(Int.init) ?? 4) - 2
            let ordinal = (node["MonthPosition"].flatMap(Int.init) ?? 0) + 1
            guard (1...7).contains(weekday) else { return nil }
            return CalendarRecurrence(frequency: .monthly, interval: period,
                                      occurrences: occurrences, relative: true,
                                      dayNumber: ordinal, dayOfWeek: weekday)
        case 4:
            let day = node["MonthDay"].flatMap(Int.init) ?? 1
            return CalendarRecurrence(frequency: .monthly, interval: period,
                                      occurrences: occurrences, dayNumber: day)
        case 3:
            let weekday = (node["MonthItem"].flatMap(Int.init) ?? 4) - 2
            let ordinal = (node["MonthPosition"].flatMap(Int.init) ?? 0) + 1
            let month = (node["Month"].flatMap(Int.init) ?? 0) + 1
            guard (1...7).contains(weekday) else { return nil }
            return CalendarRecurrence(frequency: .yearly, occurrences: occurrences,
                                      relative: true, dayNumber: ordinal,
                                      dayOfWeek: weekday, monthNumber: month)
        case 2:
            let month = (node["Month"].flatMap(Int.init) ?? 0) + 1
            let day = node["MonthDay"].flatMap(Int.init) ?? 1
            return CalendarRecurrence(frequency: .yearly, occurrences: occurrences,
                                      dayNumber: day, monthNumber: month)
        default:
            return nil
        }
    }

    // MARK: Values

    /// `2026-11-19T08:00:00`: the date's wall clock (dates here are UTC-based
    /// wall times), whole seconds, as DateFormatter's `yyyy-MM-dd'T'HH:mm:ss`
    /// in en_US_POSIX and GMT wrote it.
    static func date(_ d: Date) -> String {
        // Seconds stay a Double, held to years 1 to 9999: past 2038 they don't fit
        // a 32-bit Int, and the web core's Int is 32 bits.
        let raw = d.timeIntervalSince1970
        let t = raw.isFinite ? min(max(raw, -62_135_596_800), 253_402_300_799).rounded(.down) : 0
        let days = Int((t / 86_400).rounded(.down))
        let s = Int(t - Double(days) * 86_400)
        let (y, m, day) = civil(days)
        return "\(pad(y, 4))-\(pad(m, 2))-\(pad(day, 2))T\(pad(s / 3600, 2)):\(pad(s % 3600 / 60, 2)):\(pad(s % 60, 2))"
    }

    /// The first 19 characters as `yyyy-MM-ddTHH:mm:ss` (a time zone or
    /// fraction after them is ignored, as before); nil when they aren't a date.
    static func parseDate(_ s: String) -> Date? {
        let c = Array(s.utf8.prefix(19))
        guard c.count == 19, c[4] == 0x2D, c[7] == 0x2D, c[10] == 0x54, c[13] == 0x3A, c[16] == 0x3A else { return nil }
        func num(_ r: Range<Int>) -> Int? {
            var v = 0
            for i in r { guard (0x30...0x39).contains(c[i]) else { return nil }; v = v * 10 + Int(c[i] - 0x30) }
            return v
        }
        guard let y = num(0..<4), let m = num(5..<7), let d = num(8..<10),
              let h = num(11..<13), let mi = num(14..<16), let se = num(17..<19),
              (1...12).contains(m), d >= 1, d <= daysIn(m, y), h < 24, mi < 60, se < 60 else { return nil }
        // A Double: seconds since 1970 pass 2³¹ in 2038, and Int is 32 bits in the web core.
        let seconds = Double(days(y, m, d)) * 86_400 + Double(h * 3600 + mi * 60 + se)
        return Date(timeIntervalSince1970: seconds)
    }

    static func clock(_ minutes: Int) -> String { "\(pad(minutes / 60, 2)):\(pad(minutes % 60, 2))" }

    /// Two decimals, exactly as `%.2f`: `1.00`, `0.50`, `0.12` for 0.125 (a tie
    /// goes to even), `2.67` for 2.675 (just under it in binary), `-0.00`.
    static func fixed2(_ v: Double) -> String {
        guard v.isFinite else { return "0.00" }
        let a = abs(v)
        var cents = (a * 100).rounded(.down)
        // Which side of the half-way point the exact a × 100 is: one rounding (fma), so its sign is exact.
        let past = (-(cents + 0.5)).addingProduct(a, 100)
        if past > 0 || (past == 0 && cents.truncatingRemainder(dividingBy: 2) == 1) { cents += 1 }
        // Int64, as an Int of 32 bits (WebAssembly) ends at 21 million; past 92 quadrillion it stops there.
        let c = cents < 9.2e18 ? Int64(cents) : 9_200_000_000_000_000_000
        return "\(v.sign == .minus ? "-" : "")\(c / 100).\(pad(Int(c % 100), 2))"
    }

    private static func pad(_ n: Int, _ width: Int) -> String {
        let s = String(abs(n))
        return (n < 0 ? "-" : "") + String(repeating: "0", count: max(0, width - s.count)) + s
    }

    // Days from 1970-01-01 and back, proleptic Gregorian (H. Hinnant's algorithms).
    static func days(_ y0: Int, _ m: Int, _ d: Int) -> Int {
        let y = m <= 2 ? y0 - 1 : y0
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let doy = (153 * (m + (m > 2 ? -3 : 9)) + 2) / 5 + d - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146_097 + doe - 719_468
    }
    static func civil(_ z0: Int) -> (Int, Int, Int) {
        let z = z0 + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let doe = z - era * 146_097
        let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let d = doy - (153 * mp + 2) / 5 + 1
        let m = mp < 10 ? mp + 3 : mp - 9
        return (yoe + era * 400 + (m <= 2 ? 1 : 0), m, d)
    }
    private static func daysIn(_ m: Int, _ y: Int) -> Int {
        if m == 2 { return (y % 4 == 0 && y % 100 != 0) || y % 400 == 0 ? 29 : 28 }
        return [4, 6, 9, 11].contains(m) ? 30 : 31
    }
    static func parseClock(_ s: String) -> Int? {
        let parts = s.split(separator: ":").compactMap { Int($0) }
        guard parts.count >= 2, (0...24).contains(parts[0]), (0...59).contains(parts[1]) else { return nil }
        let minutes = parts[0] * 60 + parts[1]
        return minutes <= 1_440 ? minutes : nil
    }

    /// `PT8H0M0S`, working (or elapsed) time.
    static func duration(minutes: Int) -> String {
        let m = abs(minutes)
        return "\(minutes < 0 ? "-" : "")PT\(m / 60)H\(m % 60)M0S"
    }

    static func parseDuration(_ s: String) -> Int? {
        var rest = Substring(s), sign = 1
        if rest.hasPrefix("-") { sign = -1; rest = rest.dropFirst() }
        guard rest.hasPrefix("PT") else { return nil }
        rest = rest.dropFirst(2)
        var minutes = 0.0, number = ""
        for ch in rest {
            if ch.isNumber || ch == "." { number.append(ch); continue }
            let v = Double(number) ?? 0
            switch ch {
            case "H": minutes += v * 60
            case "M": minutes += v
            case "S": minutes += v / 60
            default: break
            }
            number = ""
        }
        return sign * Int.clamped(minutes)
    }

    static func unitCode(_ label: String) -> Int {
        ["m": 3, "em": 4, "h": 5, "eh": 6, "d": 7, "ed": 8, "w": 9, "ew": 10, "mo": 11, "emo": 12, "%": 19, "e%": 20][label] ?? 7
    }
    static func unitLabel(_ code: Int) -> String? {
        [3: "m", 4: "em", 5: "h", 6: "eh", 7: "d", 8: "ed", 9: "w", 10: "ew", 11: "mo", 12: "emo", 19: "%", 20: "e%",
         35: "m", 36: "em", 37: "h", 38: "eh", 39: "d", 40: "ed", 41: "w", 42: "ew", 43: "mo", 44: "emo"][code]
    }
    static func constraintCode(_ c: String?) -> Int {
        ["ASAP": 0, "ALAP": 1, "MSO": 2, "MFO": 3, "SNET": 4, "SNLT": 5, "FNET": 6, "FNLT": 7][c ?? "ASAP"] ?? 0
    }
    static func constraintLabel(_ code: Int) -> String {
        ["ASAP", "ALAP", "MSO", "MFO", "SNET", "SNLT", "FNET", "FNLT"][min(max(code, 0), 7)]
    }

    // Recurring tasks. The pattern travels in a RecurringData element, with
    // the same words Project's .mpp keeps in its 76-byte recurrence record.
    static func recurrenceCode(_ f: RecurrenceFrequency) -> Int {
        [.daily: 1, .weekly: 4, .monthly: 8, .yearly: 16][f] ?? 1
    }

    static func recurrenceFrequency(_ code: Int) -> RecurrenceFrequency? {
        [1: .daily, 4: .weekly, 8: .monthly, 16: .yearly][code]
    }

    /// Sunday is bit 0, as Project's own weekly mask.
    static func recurrenceWeekdayMask(_ days: Set<Int>) -> Int {
        days.reduce(0) { $0 | (1 << (max(1, min(7, $1)) - 1)) }
    }

    static func recurrenceWeekdays(_ s: String) -> Set<Int> {
        let text = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if let mask = Int(text) {
            return Set((1...7).filter { mask & (1 << ($0 - 1)) != 0 })
        }
        let names = ["sunday": 1, "monday": 2, "tuesday": 3, "wednesday": 4,
                     "thursday": 5, "friday": 6, "saturday": 7]
        var out = Set<Int>()
        for part in text.split(whereSeparator: { $0 == "," || $0 == " " || $0 == ";" }) {
            let key = String(part).lowercased()
            if let day = Int(key), (0...6).contains(day) { out.insert(day + 1) }
            else if let day = names[key] { out.insert(day) }
        }
        return out
    }

    static func recurrencePattern(_ node: XMLTree, fallbackStart: Date?,
                                  minutesPerDay: Int) -> RecurrencePattern? {
        guard let start = (node["StartDate"] ?? node["Start"]).flatMap(parseDate) ?? fallbackStart else {
            return nil
        }
        let typeText = node["RecurrenceType"] ?? node["Type"]
        let frequency = typeText.flatMap(Int.init).flatMap(recurrenceFrequency)
            ?? typeText.flatMap(recurrenceFrequency(text:))
            ?? .daily
        var pattern = RecurrencePattern(frequency: frequency, start: start)
        pattern.interval = max(1, node["Frequency"].flatMap(Int.init) ?? node["Interval"].flatMap(Int.init) ?? 1)
        pattern.finish = (node["FinishDate"] ?? node["EndDate"] ?? node["Finish"]).flatMap(parseDate)
        pattern.occurrences = max(1, node["Occurrences"].flatMap(Int.init) ?? 1)
        pattern.useEndDate = node["UseEndDate"].map { $0 == "1" } ?? false
        pattern.workingDaysOnly = node["WorkingDaysOnly"].map { $0 == "1" } ?? false
        if let days = node["WeeklyDays"] ?? node["DaysOfWeek"] { pattern.weeklyDays = recurrenceWeekdays(days) }
        if !node.children("WeeklyDay").isEmpty {
            pattern.weeklyDays = Set(node.children("WeeklyDay").compactMap { $0["Day"].flatMap(Int.init) }
                .map { $0 == 0 ? 7 : $0 })
        }
        pattern.relative = node["Relative"].map { $0 == "1" } ?? false
        pattern.dayNumber = max(1, (node["DayNumber"] ?? node["DayOfMonth"] ?? node["MonthDay"])
            .flatMap(Int.init) ?? 1)
        if let day = (node["DayOfWeek"] ?? node["MonthItem"]).flatMap(Int.init) {
            pattern.dayOfWeek = day == 0 ? 1 : day
        }
        if let month = (node["MonthNumber"] ?? node["Month"] ?? node["MonthOfYear"]).flatMap(Int.init),
           (1...12).contains(month) {
            pattern.monthNumber = month
        }
        if let minutes = node["Duration"].flatMap(parseDuration) {
            pattern.durationDays = Double(minutes) / Double(max(1, minutesPerDay))
        }
        if let format = node["DurationFormat"].flatMap(Int.init) {
            pattern.durationUnits = unitLabel(format) ?? "d"
        }
        return pattern
    }

    static func recurrenceFrequency(text: String) -> RecurrenceFrequency? {
        switch text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "daily", "day": return .daily
        case "weekly", "week": return .weekly
        case "monthly", "month": return .monthly
        case "yearly", "annual", "year": return .yearly
        default: return nil
        }
    }

    // Project options, in the codes the MSPDI schema gives them.
    static func currencyPositionCode(_ p: ProjectOptions.CurrencyPosition) -> Int {
        [.before: 0, .after: 1, .beforeWithSpace: 2, .afterWithSpace: 3][p] ?? 0
    }
    static func currencyPositionLabel(_ code: Int) -> ProjectOptions.CurrencyPosition? {
        [0: .before, 1: .after, 2: .beforeWithSpace, 3: .afterWithSpace][code]
    }
    static func taskTypeCode(_ t: TaskType) -> Int {
        [.fixedUnits: 0, .fixedDuration: 1, .fixedWork: 2][t] ?? 0
    }
    static func taskTypeLabel(_ code: Int) -> TaskType? {
        [0: .fixedUnits, 1: .fixedDuration, 2: .fixedWork][code]
    }
    /// The entry units are the five working time units only (the file never
    /// stores an elapsed one), as `DurationFormat` codes.
    static func entryUnitCode(_ u: ProjectOptions.EntryUnit) -> Int {
        [.minutes: 3, .hours: 5, .days: 7, .weeks: 9, .months: 11][u] ?? 7
    }
    static func entryUnitLabel(_ code: Int) -> ProjectOptions.EntryUnit? {
        [3: .minutes, 5: .hours, 7: .days, 9: .weeks, 11: .months][code]
    }
    /// `WorkFormat` uses the .mpp's own work-unit codes, not `DurationFormat`'s:
    /// 1 minute, 2 hour, 3 day, 4 week, 5 month.
    static func workUnitCode(_ u: ProjectOptions.EntryUnit) -> Int {
        [.minutes: 1, .hours: 2, .days: 3, .weeks: 4, .months: 5][u] ?? 3
    }
    static func workUnitLabel(_ code: Int) -> ProjectOptions.EntryUnit? {
        [1: .minutes, 2: .hours, 3: .days, 4: .weeks, 5: .months][code]
    }
    static func earnedValueMethodCode(_ m: ProjectOptions.EarnedValueMethod) -> Int {
        m == .percentComplete ? 0 : 1
    }
    static func earnedValueMethodLabel(_ code: Int) -> ProjectOptions.EarnedValueMethod? {
        code == 0 ? .percentComplete : code == 1 ? .physicalPercentComplete : nil
    }
    /// `LevelingDelayFormat`'s code: even is elapsed, odd is working time. The
    /// model keeps only that much in `levelingDelayUnits` ("d" / "ed").
    static func levelingDelayUnits(_ code: Int) -> String { code.isMultiple(of: 2) ? "ed" : "d" }
    /// The minutes one `LevelingDelayFormat` unit is worth, for the plan's own
    /// day, week and month lengths. Minutes and hours use Project's fixed
    /// elapsed equivalents.
    static func levelingDelayMinutes(_ code: Int, _ p: Project) -> Double {
        switch code {
        case 3, 4, 19, 20, 35, 36, 51, 52: return 1
        case 5, 6, 37, 38: return 60
        case 7, 39, 53: return Double(p.minutesPerDay)
        case 8, 40: return 1_440
        case 9, 41: return Double(p.minutesPerWeek)
        case 10, 42: return 7 * 1_440
        case 11, 43: return Double(p.minutesPerDay * p.daysPerMonth)
        case 12, 44: return 30 * 1_440
        default: return Double(p.minutesPerDay)
        }
    }
    /// A levelling delay as MSPDI writes it: a whole count in the unit the
    /// format names, not tenths of a minute as the .mpp stores it. A part-day
    /// delay keeps its minutes (code 3/4) so nothing is rounded away.
    static func levelingDelayValue(_ minutes: Double, units: String, _ p: Project) -> (value: Int, format: Int) {
        let format = unitCode(units)
        let per = levelingDelayMinutes(format, p)
        let whole = minutes / per
        if abs(whole - whole.rounded()) < 1e-6 { return (Int.clamped(whole.rounded()), format) }
        return (Int.clamped(minutes.rounded()), units == "ed" ? 4 : 3)
    }

    /// Project's field ids for Text1...Text30 (`pjTaskText1` …).
    static let textFieldIDs: [Int] = [188_743_731, 188_743_734, 188_743_737, 188_743_740, 188_743_743,
                                      188_743_746, 188_743_747, 188_743_748, 188_743_749, 188_743_750]
        + (0..<20).map { 188_743_997 + $0 }
    static func textFieldID(_ n: Int) -> Int? { (1...30).contains(n) ? textFieldIDs[n - 1] : nil }
    static func textNumber(_ id: Int) -> Int? { textFieldIDs.firstIndex(of: id).map { $0 + 1 } }
}

// MARK: - XML plumbing

private struct XMLOut {
    var text = ""
    private var depth = 0
    mutating func raw(_ s: String) { text += s }
    mutating func open(_ tag: String, attrs: String = "") {
        text += String(repeating: "  ", count: depth) + "<\(tag)\(attrs.isEmpty ? "" : " " + attrs)>\n"
        depth += 1
    }
    mutating func close(_ tag: String) {
        depth -= 1
        text += String(repeating: "  ", count: depth) + "</\(tag)>\n"
    }
    mutating func leaf(_ tag: String, _ value: String) {
        text += String(repeating: "  ", count: depth) + "<\(tag)>\(Self.escape(value))</\(tag)>\n"
    }
    static func escape(_ s: String) -> String {
        var out = ""
        out.reserveCapacity(s.utf8.count)
        for ch in s.unicodeScalars {
            switch ch {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            default: out.unicodeScalars.append(ch)
            }
        }
        return out
    }
}

/// A small DOM, enough for MSPDI, from a reader of our own (no XMLParser, which
/// the WebAssembly build doesn't have). Well-formed XML only: elements, text,
/// the five named entities and character references, CDATA, comments,
/// processing instructions and a DOCTYPE (skipped, never resolved). Attributes
/// are read past and kept out of the tree, as before. Names keep any prefix.
final class XMLTree {
    let name: String
    var text = ""
    private(set) var kids: [XMLTree] = []
    init(name: String) { self.name = name }
    /// Freed without recursion, as it was read: a very deep file can't exhaust the stack.
    deinit {
        var rest = kids
        kids = []
        while let n = rest.popLast() { rest += n.kids; n.kids = [] }
    }

    func child(_ name: String) -> XMLTree? { kids.first { $0.name == name } }
    /// Sets a direct child's text, adding the child when there is none; nil removes it.
    func set(_ name: String, _ value: String?) {
        guard let value else { kids.removeAll { $0.name == name }; return }
        if let there = child(name) { there.text = value } else {
            let new = XMLTree(name: name)
            new.text = value
            kids.append(new)
        }
    }
    func children(_ name: String) -> [XMLTree] { kids.filter { $0.name == name } }
    /// The text of a direct child element: a leaf's exactly (a task name may
    /// end in a space), an element with children's trimmed of the layout.
    subscript(_ name: String) -> String? {
        child(name).map { $0.kids.isEmpty ? $0.text : Self.trimmed($0.text) }
    }
    static func trimmed(_ s: String) -> String {
        let blank: (Character) -> Bool = { $0.isWhitespace || $0.isNewline }
        guard let a = s.firstIndex(where: { !blank($0) }), let b = s.lastIndex(where: { !blank($0) }) else { return "" }
        return String(s[a...b])
    }

    struct Malformed: Error, CustomStringConvertible {
        let offset: Int, reason: String
        var description: String { "Not well-formed XML at byte \(offset): \(reason)" }
    }

    static func parse(_ data: Data) throws -> XMLTree {
        var reader = Reader(bytes: decode(data))
        return try reader.document()
    }

    /// UTF-8 bytes: UTF-16 (with its byte order mark) is converted, a UTF-8 BOM dropped.
    private static func decode(_ data: Data) -> [UInt8] {
        let b = [UInt8](data)
        if b.count >= 2, (b[0] == 0xFF && b[1] == 0xFE) || (b[0] == 0xFE && b[1] == 0xFF) {
            let little = b[0] == 0xFF
            var units: [UInt16] = []
            units.reserveCapacity(b.count / 2)
            var i = 2
            while i + 1 < b.count { units.append(little ? UInt16(b[i]) | UInt16(b[i + 1]) << 8 : UInt16(b[i]) << 8 | UInt16(b[i + 1])); i += 2 }
            return Array(String(decoding: units, as: UTF16.self).utf8)
        }
        if b.count >= 3, b[0] == 0xEF, b[1] == 0xBB, b[2] == 0xBF { return Array(b[3...]) }
        return b
    }

    private struct Reader {
        let bytes: [UInt8]
        var i = 0

        func fail(_ reason: String) -> Malformed { Malformed(offset: i, reason: reason) }
        func at(_ s: String) -> Bool {
            let u = Array(s.utf8)
            guard i + u.count <= bytes.count else { return false }
            for k in 0..<u.count where bytes[i + k] != u[k] { return false }
            return true
        }
        mutating func skip(past s: String) throws {
            while i < bytes.count { if at(s) { i += s.utf8.count; return }; i += 1 }
            throw fail("\(s) expected")
        }
        mutating func spaces() { while i < bytes.count, [0x20, 0x09, 0x0A, 0x0D].contains(bytes[i]) { i += 1 } }
        static func isNameByte(_ c: UInt8) -> Bool {
            c >= 0x80 || (c >= 0x61 && c <= 0x7A) || (c >= 0x41 && c <= 0x5A) || (c >= 0x30 && c <= 0x39)
                || c == 0x5F || c == 0x3A || c == 0x2D || c == 0x2E
        }
        mutating func name() throws -> String {
            let start = i
            while i < bytes.count, Self.isNameByte(bytes[i]) { i += 1 }
            guard i > start, !(0x30...0x39).contains(bytes[start]), bytes[start] != 0x2D, bytes[start] != 0x2E else { throw fail("a name expected") }
            return String(decoding: bytes[start..<i], as: UTF8.self)
        }

        /// Comments, processing instructions and a DOCTYPE, where markup may stand outside elements.
        mutating func misc() throws {
            while true {
                spaces()
                if at("<!--") { try skip(past: "-->") }
                else if at("<?") { try skip(past: "?>") }
                else if at("<!DOCTYPE") { try doctype() }
                else { return }
            }
        }
        mutating func doctype() throws {
            var depth = 0
            while i < bytes.count {
                let c = bytes[i]; i += 1
                if c == 0x5B { depth += 1 } else if c == 0x5D { depth -= 1 } else if c == 0x3E, depth <= 0 { return }
            }
            throw fail("the DOCTYPE isn't closed")
        }

        mutating func document() throws -> XMLTree {
            try misc()
            guard at("<") else { throw fail("no root element") }
            let root = try element()
            try misc()
            guard i == bytes.count else { throw fail("content after the root element") }
            return root
        }

        /// One element and everything in it, with an explicit stack (no recursion, any depth).
        mutating func element() throws -> XMLTree {
            var stack: [XMLTree] = []
            var root: XMLTree?
            var text: [UInt8] = []
            func flush() { if let top = stack.last, !text.isEmpty { top.text += String(decoding: text, as: UTF8.self); text.removeAll(keepingCapacity: true) } }
            repeat {
                guard i < bytes.count else { throw fail("<\(stack.last?.name ?? "?")> isn't closed") }
                if bytes[i] != 0x3C {
                    if bytes[i] == 0x26 { try reference(into: &text) } else { newline(into: &text) }
                    continue
                }
                if at("<!--") { try skip(past: "-->"); continue }
                if at("<![CDATA[") {
                    i += 9
                    while !at("]]>") {
                        guard i < bytes.count else { throw fail("the CDATA section isn't closed") }
                        newline(into: &text)
                    }
                    i += 3
                    continue
                }
                if at("<?") { try skip(past: "?>"); continue }
                if at("</") {
                    i += 2
                    let n = try name()
                    spaces()
                    guard i < bytes.count, bytes[i] == 0x3E else { throw fail("> expected after </\(n)") }
                    i += 1
                    guard let open = stack.last, open.name == n else { throw fail("</\(n)> doesn't close <\(stack.last?.name ?? "")>") }
                    flush()
                    stack.removeLast()
                    continue
                }
                guard !at("<!") else { throw fail("unexpected markup") }
                i += 1
                let node = XMLTree(name: try name())
                try attributes()
                flush()
                if let parent = stack.last { parent.kids.append(node) } else if root == nil { root = node }
                if at("/>") { i += 2 } else { i += 1; stack.append(node) }
            } while !stack.isEmpty
            return root!
        }

        /// One byte of text, with line ends read as XML says: CR LF and a lone CR are LF.
        mutating func newline(into out: inout [UInt8]) {
            if bytes[i] == 0x0D {
                out.append(0x0A); i += 1
                if i < bytes.count, bytes[i] == 0x0A { i += 1 }
            } else { out.append(bytes[i]); i += 1 }
        }

        /// Attributes, checked and skipped; the tag's end left at `>` or `/>`.
        mutating func attributes() throws {
            while true {
                let before = i
                spaces()
                guard i < bytes.count else { throw fail("the tag isn't closed") }
                if bytes[i] == 0x3E || at("/>") { return }
                guard i > before else { throw fail("space expected between attributes") }
                _ = try name()
                spaces()
                guard i < bytes.count, bytes[i] == 0x3D else { throw fail("= expected") }
                i += 1
                spaces()
                guard i < bytes.count, bytes[i] == 0x22 || bytes[i] == 0x27 else { throw fail("a quoted value expected") }
                let quote = bytes[i]
                i += 1
                while i < bytes.count, bytes[i] != quote { guard bytes[i] != 0x3C else { throw fail("< in an attribute") }; i += 1 }
                guard i < bytes.count else { throw fail("the attribute isn't closed") }
                i += 1
            }
        }

        /// `&amp;` and friends, `&#38;`, `&#x26;`. Any other entity is refused: none is ever resolved.
        mutating func reference(into out: inout [UInt8]) throws {
            let start = i
            i += 1
            while i < bytes.count, bytes[i] != 0x3B, i - start < 12 { i += 1 }
            guard i < bytes.count, bytes[i] == 0x3B else { i = start; throw fail("an & that isn't a reference") }
            let body = String(decoding: bytes[(start + 1)..<i], as: UTF8.self)
            i += 1
            let named: [String: UInt8] = ["amp": 0x26, "lt": 0x3C, "gt": 0x3E, "quot": 0x22, "apos": 0x27]
            if let c = named[body] { out.append(c); return }
            if body.hasPrefix("#") {
                let hex = body.hasPrefix("#x")
                if let v = UInt32(body.dropFirst(hex ? 2 : 1), radix: hex ? 16 : 10), v != 0, let u = Unicode.Scalar(v) {
                    out.append(contentsOf: Array(String(Character(u)).utf8)); return
                }
            }
            i = start
            throw fail("unknown entity &\(body);")
        }
    }
}

