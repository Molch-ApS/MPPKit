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

/// Wall-clock date arithmetic for the MPP format.
///
/// `.mpp` stores dates as a day count plus tenths of a minute with **no
/// timezone**: a 07:00 project start means 07:00 wherever the file is opened.
/// Foundation's `Date` is an absolute instant, so every conversion here goes
/// through a UTC calendar, which makes the wall-clock value round-trip exactly
/// and keeps comparisons stable regardless of the device's locale.
public enum MPPTime {
    /// The MPP day zero: 1983-12-31 00:00 wall-clock.
    public static let epoch: Date = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return cal.date(from: DateComponents(year: 1983, month: 12, day: 31))!
    }()

    private static let utc: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return cal
    }()

    /// Build a wall-clock date from the wire representation.
    /// - Parameters:
    ///   - days: days since 1983-12-31
    ///   - tenths: tenths of a minute since midnight
    public static func date(days: Int, tenths: Int) -> Date {
        epoch.addingTimeInterval(Double(days) * 86_400 + Double(tenths) * 6)
    }

    /// The wire representation of a wall-clock date.
    public static func wire(from date: Date) -> (days: Int, tenths: Int) {
        let delta = date.timeIntervalSince(epoch)
        let whole = delta.rounded(.down)
        let days = Int(whole / 86_400)
        let secondsIntoDay = whole - Double(days) * 86_400
        return (days, Int(secondsIntoDay / 6))
    }

    // Wall-clock dates are UTC instants with no daylight saving, so a day is
    // always 86 400 seconds: start of day, weekday and minute of day are
    // arithmetic. They used to go through `Calendar`, and the working-time
    // maths calls them for every day it steps over.

    /// Whole days since 2001-01-01 (a Monday), the reference date.
    @inline(__always) static func dayIndex(_ date: Date) -> Int {
        Int((date.timeIntervalSinceReferenceDate / 86_400).rounded(.down))
    }

    /// Midnight on the day containing `date`, in wall-clock terms.
    public static func startOfDay(_ date: Date) -> Date {
        Date(timeIntervalSinceReferenceDate: Double(dayIndex(date)) * 86_400)
    }

    /// A wall-clock date from its components, e.g. `MPPTime.date(2026, 3, 2, 8)`.
    public static func date(_ year: Int, _ month: Int, _ day: Int,
                            _ hour: Int = 0, _ minute: Int = 0) -> Date {
        utc.date(from: DateComponents(year: year, month: month, day: day,
                                      hour: hour, minute: minute))!
    }

    /// Minutes since wall-clock midnight.
    public static func minuteOfDay(_ date: Date) -> Int {
        let t = date.timeIntervalSinceReferenceDate
        return Int(((t - Double(dayIndex(date)) * 86_400) / 60).rounded(.down))
    }

    /// Foundation weekday of the wall-clock date: `1` = Sunday ... `7` = Saturday.
    public static func weekday(_ date: Date) -> Int {
        // Day index 0 is a Monday, Foundation's weekday 2.
        ((dayIndex(date) % 7 + 7) % 7 + 1) % 7 + 1
    }

    /// Whole days since the MPP epoch — the day number calendar exceptions use.
    public static func dayNumber(_ date: Date) -> Int {
        dayIndex(date) - epochIndex
    }
    private static let epochIndex = dayIndex(epoch)

    /// `date` moved by whole wall-clock days.
    public static func adding(days: Int, to date: Date) -> Date {
        date.addingTimeInterval(Double(days) * 86_400)
    }

    /// `yyyy-MM-dd` in wall-clock terms — the format Project itself displays.
    public static func iso(_ date: Date) -> String {
        let c = utc.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// `yyyy-MM-dd HH:mm` in wall-clock terms.
    public static func isoMinute(_ date: Date) -> String {
        let c = utc.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        return String(format: "%04d-%02d-%02d %02d:%02d",
                      c.year ?? 0, c.month ?? 0, c.day ?? 0, c.hour ?? 0, c.minute ?? 0)
    }

    /// The wall-clock year, month (1...12) and day of `date`.
    public static func yearMonthDay(_ date: Date) -> (year: Int, month: Int, day: Int) {
        let c = utc.dateComponents([.year, .month, .day], from: date)
        return (c.year ?? 1, c.month ?? 1, c.day ?? 1)
    }

    /// Days in a Gregorian month, used by the recurrence rules.
    public static func daysInMonth(_ year: Int, _ month: Int) -> Int {
        if month == 2 { return (year % 4 == 0 && year % 100 != 0) || year % 400 == 0 ? 29 : 28 }
        return [4, 6, 9, 11].contains(month) ? 30 : 31
    }
}


// MARK: - Project model

/// One saved snapshot of a task's schedule. Slot 0 is `Baseline`, 1...10 are
/// `Baseline1`...`Baseline10`; 11 and up are the app's own (`ExtraBaselines`).
public struct Baseline: Equatable, Sendable {
    public var start: Date?
    public var finish: Date?
    public var durationDays: Double = 0
    public var workHours: Double = 0
    /// In currency units, as `ProjectTask.cost`; the file holds hundredths.
    public var cost: Double = 0

    public init(start: Date? = nil, finish: Date? = nil, durationDays: Double = 0,
                workHours: Double = 0, cost: Double = 0) {
        self.start = start
        self.finish = finish
        self.durationDays = durationDays
        self.workHours = workHours
        self.cost = cost
    }
}

/// One value in an outline code's lookup table.
public struct OutlineCodeValue: Equatable, Sendable {
    /// 16 bytes, on-disk order. Stays the same across saves, so it is the
    /// way to refer to a value.
    public var guid: [UInt8]
    public var name: String
    public var description: String
    /// The value one level up, nil at the top.
    public var parent: [UInt8]?

    public init(guid: [UInt8], name: String, description: String = "", parent: [UInt8]? = nil) {
        self.guid = guid
        self.name = name
        self.description = description
        self.parent = parent
    }
}

/// A task outline code's lookup table: a tree of values, each level shown
/// after its parent with a "." between them. `values` is in table order,
/// each value after its parent; that order is the order Project lists them in.
public struct OutlineCodeDefinition: Equatable, Sendable {
    /// 16 bytes; ties the table to its field.
    public var listGUID: [UInt8]
    public var values: [OutlineCodeValue]

    public init(listGUID: [UInt8], values: [OutlineCodeValue] = []) {
        self.listGUID = listGUID
        self.values = values
    }

    public func value(_ guid: [UInt8]) -> OutlineCodeValue? { values.first { $0.guid == guid } }

    /// How deep a value sits: 1 at the top.
    public func level(of guid: [UInt8]) -> Int {
        var level = 0, current: [UInt8]? = guid, seen = Set<[UInt8]>()
        while let g = current, let v = value(g), seen.insert(g).inserted { level += 1; current = v.parent }
        return level
    }

    /// The value's path as Project shows it: "Ward A.Room 2".
    public func path(of guid: [UInt8]) -> String? {
        guard value(guid) != nil else { return nil }
        var names: [String] = [], current: [UInt8]? = guid, seen = Set<[UInt8]>()
        while let g = current, let v = value(g), seen.insert(g).inserted { names.insert(v.name, at: 0); current = v.parent }
        return names.joined(separator: ".")
    }

    /// The deepest level any value is at.
    public var depth: Int { values.map { level(of: $0.guid) }.max() ?? 0 }
}

/// How a task's duration, work and units relate when one of them changes.
public enum TaskType: String, CaseIterable, Sendable {
    case fixedUnits = "fixed_units"
    case fixedDuration = "fixed_duration"
    case fixedWork = "fixed_work"
}

/// Scheduling constraints, in the order Project numbers them.
public enum ConstraintType: String, CaseIterable, Sendable {
    /// As Soon As Possible — the default, so it is never stored on a `Task`.
    case asSoonAsPossible = "ASAP"
    case asLateAsPossible = "ALAP"
    case mustStartOn = "MSO"
    case mustFinishOn = "MFO"
    case startNoEarlierThan = "SNET"
    case startNoLaterThan = "SNLT"
    case finishNoEarlierThan = "FNET"
    case finishNoLaterThan = "FNLT"
}

/// A task or summary whose constraint and links disagree: `Scheduler` keeps
/// the constraint (while the plan honours constraint dates) and holds it at
/// its constraint date, while the links alone would give it `wantedDate`.
public struct ConstraintConflict: Equatable, Sendable {
    public var taskUID: Int
    /// `SNLT`, `FNLT`, `MSO` or `MFO`.
    public var constraint: String
    /// The start (for `SNLT` and `MSO`) or finish (for `FNLT` and `MFO`) the
    /// links alone would give the task.
    public var wantedDate: Date

    public init(taskUID: Int, constraint: String, wantedDate: Date) {
        self.taskUID = taskUID
        self.constraint = constraint
        self.wantedDate = wantedDate
    }
}

/// Dependency types.
public enum RelationType: String, CaseIterable, Sendable {
    case finishToFinish = "FF"
    case finishToStart = "FS"
    case startToFinish = "SF"
    case startToStart = "SS"
}

/// How a resource is booked: Project's Booking Type. A file without the
/// value means committed.
public enum BookingType: String, CaseIterable, Codable, Sendable {
    case committed
    case proposed
}

/// One rate of a resource's cost rate table, in force until `until` (the
/// last has none): standard and overtime pay per hour of work, and a cost
/// for each use.
public struct PayRate: Equatable, Sendable {
    public var standardPerHour: Double
    public var overtimePerHour: Double = 0
    public var costPerUse: Double = 0
    public var until: Date?
    public init(standardPerHour: Double, overtimePerHour: Double = 0, costPerUse: Double = 0, until: Date? = nil) {
        self.standardPerHour = standardPerHour
        self.overtimePerHour = overtimePerHour
        self.costPerUse = costPerUse
        self.until = until
    }
}

/// A gap in a split task: no work for `idleMinutes` of working time once
/// `workMinutes` of the task's own working time are done.
public struct TaskSplit: Equatable, Sendable {
    public var workMinutes: Int
    public var idleMinutes: Int
    public init(workMinutes: Int, idleMinutes: Int) {
        self.workMinutes = workMinutes
        self.idleMinutes = idleMinutes
    }
}

/// Another plan a task points at: a subproject inserted into this one, or a
/// task from that plan shown here as a ghost (an external task).
public struct Subproject: Equatable, Sendable {
    /// The other plan's path and file name.
    public var file: String
    /// Inserted read-only: changes are not written back to the other plan.
    public var readOnly: Bool = false
    /// Linked to the other plan rather than inserted as a static copy. This is
    /// MSPDI's `IsSubproject`; an `.mpp` has no separate field, so a task read
    /// from one is linked unless it is an external task.
    public var linked: Bool = true
    /// True for an external task: the row is a task of the other plan, not the
    /// inserted subproject itself.
    public var external: Bool = false
    /// For an external task, its ID in the other plan.
    public var taskID: Int?
    /// For an external task, its unique ID in the other plan.
    public var taskUniqueID: Int?
    /// The offset Project adds to the other plan's task unique IDs in this
    /// plan. Nil when the file has none (Project assigns it in inserted order).
    public var uniqueIDOffset: Int?

    public init(file: String, readOnly: Bool = false, linked: Bool = true,
                external: Bool = false, taskID: Int? = nil,
                taskUniqueID: Int? = nil, uniqueIDOffset: Int? = nil) {
        self.file = file
        self.readOnly = readOnly
        self.linked = linked
        self.external = external
        self.taskID = taskID
        self.taskUniqueID = taskUniqueID
        self.uniqueIDOffset = uniqueIDOffset
    }
}

public struct ProjectTask: Identifiable, Equatable, Sendable {
    public var uid: Int
    /// Project's `ID` column: the row number, assigned in outline order.
    public var rowID: Int = 0
    public var name: String
    public var start: Date?
    public var finish: Date?
    /// In project days (`Project.minutesPerDay`). Ignored by the writer for
    /// summary tasks, whose duration rolls up from their children.
    public var durationDays: Double = 1
    public var outlineLevel: Int = 1
    /// 0 means the project summary task.
    public var parentUID: Int = 0
    /// Display units: `m`, `h`, `d`, `w`, `mo`, or the elapsed `em`, `eh`,
    /// `ed`, `ew`, `emo`. An elapsed duration is wall-clock time, round the
    /// clock; `durationDays` then holds its minutes divided by
    /// `Project.minutesPerDay`, as the file stores it.
    public var durationUnits: String = "d"

    /// Duration counted in wall-clock time rather than working time.
    public var isElapsed: Bool { durationUnits.hasPrefix("e") }
    /// Shows the duration with a trailing `?`.
    public var estimated: Bool = false
    /// Read from the file. The writer derives it from the outline instead.
    public var summary: Bool = false
    /// Zero-duration tasks are always milestones; set this to flag a task with
    /// a duration as a milestone too.
    public var milestone: Bool = false
    /// The name of the task's own calendar, if it has one.
    public var calendar: String?
    public var notes: String = ""
    /// A custom WBS code; `nil` lets Project derive outline numbers.
    public var wbs: String?
    /// `ASAP`, `ALAP`, `MSO`, `MFO`, `SNET`, `SNLT`, `FNET` or `FNLT`; `nil` is ASAP.
    public var constraint: String?
    public var constraintDate: Date?
    public var deadline: Date?
    public var percentComplete: Int = 0
    /// The task's earned value method: `percentComplete` (% Complete) or
    /// `physicalPercentComplete` (Physical % Complete); `nil` means the plan's
    /// default (`ProjectOptions.earnedValueMethod`). A task set back to
    /// % Complete keeps an explicit `percentComplete`, not `nil`.
    public var earnedValueMethod: ProjectOptions.EarnedValueMethod?
    /// Physical % Complete, a whole percent, once the task has one set; `nil`
    /// means the file has no value for it.
    public var physicalPercentComplete: Int?
    public var actualStart: Date?
    public var actualFinish: Date?
    /// The latest dates the task can have without delaying the project, from
    /// `Scheduler`'s backward pass (or the file). Equal to start and finish on
    /// the critical path.
    public var lateStart: Date?
    public var lateFinish: Date?
    /// The earliest dates the network (links and "no earlier than"
    /// constraints) gives, before a "no later than" or "must" constraint holds
    /// the task elsewhere. Total and free slack are measured against these, not
    /// `start`/`finish`, so a task held earlier than its links shows negative
    /// slack. Equal to `start`/`finish` for a task with no binding constraint.
    public var earlyStart: Date?
    public var earlyFinish: Date?
    /// Total work, in hours.
    public var workHours: Double = 0
    /// 0...1000, where 500 is normal.
    public var priority: Int = 500
    /// Project's Active: an inactive task keeps its dates but does no work,
    /// and the scheduler passes its links on as if it took no time.
    public var active: Bool = true
    /// "Scheduling ignores resource calendars": the task is worked on its own
    /// calendar (or the project's) even when its resources have calendars of
    /// their own (#685).
    public var ignoreResourceCalendars: Bool = false
    /// Display on Timeline: whether the plan's timeline shows this task. Project
    /// keeps it with the Gantt view, not in the task's record (#1140).
    public var displayOnTimeline: Bool = false
    /// Resource levelling delay, in minutes; 0 by default. `levelingDelayUnits`
    /// says whether the minutes count wall-clock time ("ed", elapsed days) or
    /// working time ("d").
    public var levelingDelay: Double = 0
    /// The units the levelling delay is shown and counted in: "d" (days) or
    /// "ed" (elapsed days).
    public var levelingDelayUnits: String = "ed"
    /// "Leveling Can Split": levelling may split the task. On by default.
    public var levelingCanSplit: Bool = true
    /// "Level Assignments": level the task's assignments individually. On by
    /// default.
    public var levelAssignments: Bool = true
    /// The start the task had before a levelling run moved it, if the file says.
    /// Project writes these as it saves (after a levelling run, the dates
    /// before it; otherwise the task's own) and doesn't read them back, so
    /// they are kept as read, for other programs.
    public var preleveledStart: Date?
    /// The finish the task had before a levelling run moved it, if the file says.
    public var preleveledFinish: Date?
    /// `fixed_units`, `fixed_duration` or `fixed_work`.
    public var taskType: String = "fixed_units"
    public var effortDriven: Bool = false
    /// Manually scheduled rather than calculated by Project.
    public var manual: Bool = false
    /// Working minutes inside the task where no work happens: a task split in
    /// Project spans longer than its duration. Taken from the saved dates when
    /// the file is read, and kept by the scheduler so the task's span stays
    /// what Project showed. With `splits` known, it is their idle time.
    public var splitMinutes: Int = 0
    /// Where a split task's gaps fall, when the file says: each after so much
    /// of the task's working time. The scheduler moves them with the task and
    /// drops a gap the task no longer reaches; the writer lays the work out
    /// around them.
    public var splits: [TaskSplit] = []
    /// A cost on the task itself, apart from its resources' work, and when
    /// it falls due: `start`, `end` or `prorated` (as work is done).
    public var fixedCost: Double = 0
    public var fixedCostAccrual: String = "prorated"
    /// The costs Project calculated (read from the file), or MPPKit's
    /// (`Project.recalculateCosts`).
    public var cost: Double = 0
    public var actualCost: Double = 0
    /// Project's Remaining Cost: cost less actual cost.
    public var remainingCost: Double { cost - actualCost }
    public var created: Date?
    /// Text1...Text30, keyed by field number.
    public var text: [Int: String] = [:]
    /// Number1...Number20, keyed by field number.
    public var numbers: [Int: Double] = [:]
    /// Date1...Date10, keyed by field number.
    public var dateFields: [Int: Date] = [:]
    /// Flag1...Flag20, keyed by field number.
    public var flags: [Int: Bool] = [:]
    /// Outline codes such as `Outline Code1`, keyed by field number: the
    /// value's path as Project shows it, its levels joined by ".".
    public var outlineCodes: [Int: String] = [:]
    /// The value each task outline code is set to, by field number: the
    /// value's GUID in `Project.outlineCodeDefinitions[field]`. The writer
    /// writes these for every outline code the project defines.
    public var outlineCodeValues: [Int: [UInt8]] = [:]
    public var baselines: [Int: Baseline] = [:]
    /// 16 bytes in on-disk (little-endian) order; empty lets the writer mint one.
    public var guid: [UInt8] = []
    /// Another plan this task points at: an inserted subproject, or an
    /// external task from it. Nil otherwise.
    public var subproject: Subproject?
    /// A recurring task's pattern, on the summary row Project creates for it.
    /// The occurrences are the summary's child tasks, as Project stores them.
    public var recurrence: RecurrencePattern?

    public var id: Int { uid }
    /// An inserted subproject rather than an external task.
    public var isSubproject: Bool { subproject.map { !$0.external } ?? false }
    /// A task of another plan shown here as a ghost.
    public var isExternalTask: Bool { subproject?.external ?? false }
    /// Whether this task is the summary of a recurring task.
    public var isRecurring: Bool { recurrence != nil }
    /// Project's Recurring flag, in the model's terms: a pattern is present.
    public var recurring: Bool { recurrence != nil }

    public init(uid: Int, name: String = "", start: Date? = nil, finish: Date? = nil) {
        self.uid = uid
        self.name = name
        self.start = start
        self.finish = finish
    }
}

public struct Relation: Equatable, Sendable {
    public var predUID: Int
    public var succUID: Int
    /// `FF`, `FS`, `SF` or `SS`.
    public var type: String = "FS"
    /// In project days; negative is a lead. With elapsed `lagUnits` it is
    /// wall-clock minutes divided by `Project.minutesPerDay`; with `%` or `e%`
    /// it is a fraction of the predecessor's duration (0.5 is 50%).
    public var lagDays: Double = 0
    /// The units the lag is shown and counted in: `m`, `h`, `d`, `w`, `mo`,
    /// the elapsed `em`...`emo`, or `%` / `e%`.
    public var lagUnits: String = "d"

    public init(predUID: Int, succUID: Int, type: String = "FS", lagDays: Double = 0, lagUnits: String = "d") {
        self.predUID = predUID
        self.succUID = succUID
        self.type = type
        self.lagDays = lagDays
        self.lagUnits = lagUnits
    }

    /// The lag counts wall-clock time.
    public var lagIsElapsed: Bool { lagUnits.hasPrefix("e") }
    /// The lag is a share of the predecessor's duration.
    public var lagIsPercent: Bool { lagUnits.hasSuffix("%") }
}

/// A run of days in a calendar, both ends inclusive, that are non-working or
/// have their own working hours.
public struct CalendarException: Equatable, Sendable {
    /// Wall-clock midnight of the first day.
    public var start: Date
    /// Wall-clock midnight of the last day; `nil` means the same as `start`.
    public var finish: Date?
    public var name: String = ""
    /// Working hours on these days, as `startMinute...endMinute` ranges; empty
    /// for a non-working exception (a holiday).
    public var working: [ClosedRange<Int>] = []
    /// Project's recurrence pattern, when the exception repeats inside its
    /// range rather than covering every day from `start` to `finish`.
    public var recurrence: CalendarRecurrence?
    /// Whether the recurrence ends after `recurrence.occurrences` occurrences
    /// rather than on the range's last day. Project keeps this as its own
    /// record flag (at +8 in MPP14), separate from the pattern, so it also
    /// survives an everyday pattern whose words are just the range.
    public var enteredByOccurrences: Bool

    public init(start: Date, finish: Date? = nil, name: String = "", working: [ClosedRange<Int>] = [],
                recurrence: CalendarRecurrence? = nil, enteredByOccurrences: Bool? = nil) {
        self.start = start
        self.finish = finish
        self.name = name
        self.working = working
        self.recurrence = recurrence
        self.enteredByOccurrences = enteredByOccurrences ?? (recurrence != nil)
    }

    /// A holiday rather than changed working hours.
    public var isNonWorking: Bool { working.isEmpty }

    public var lastDay: Date { finish ?? start }
}

/// A working-week definition.
///
/// `week` maps a Foundation weekday (`1` = Sunday ... `7` = Saturday) to `nil`
/// for a non-working day or to a list of `startMinute...endMinute` ranges.
/// A weekday absent from the map keeps Project's built-in default
/// (Monday–Friday 08:00–12:00 and 13:00–17:00).
///
/// Deliberately not named `Calendar`: that would shadow `Foundation.Calendar`,
/// which this package's own date arithmetic depends on.
public struct ProjectCalendar: Equatable, Sendable {
    public var name: String = "Standard"
    public var week: [Int: [ClosedRange<Int>]?] = [:]
    public var exceptions: [CalendarException] = []
    /// The calendar's unique id in the file; the writer assigns its own.
    public var uid: Int = 0
    /// For a resource calendar, the resource it belongs to.
    public var resourceUID: Int?
    /// For a resource calendar, the base calendar it derives from.
    public var baseCalendarUID: Int?
    public var guid: [UInt8] = []
    /// The app's shifts for this calendar; empty when the week came from
    /// Project and has not been edited as shifts. `week` is what is saved.
    public var shifts: [Shift] = []
    /// The holiday sets the calendar follows. Their days are written into
    /// `exceptions` (see `syncHolidays`).
    public var holidays: [HolidaySelection] = []
    /// Named work weeks: a date range in which this calendar follows another
    /// week. They override the normal week but not an exception on a day.
    public var workWeeks: [CalendarWorkWeek] = []

    public init(name: String = "Standard",
                week: [Int: [ClosedRange<Int>]?] = [:],
                exceptions: [CalendarException] = []) {
        self.name = name
        self.week = week
        self.exceptions = exceptions
    }

    /// Project's built-in working day: 08:00–12:00 and 13:00–17:00.
    public static let defaultWorkingDay: [ClosedRange<Int>] = [480...720, 780...1020]

    /// The working ranges actually in force on `weekday`, with Project's
    /// defaults filled in for weekdays the calendar leaves unset.
    public func workingRanges(weekday: Int) -> [ClosedRange<Int>] {
        if let entry = week[weekday] { return entry ?? [] }
        return (2...6).contains(weekday) ? Self.defaultWorkingDay : []
    }

    /// Whether the wall-clock day containing `date` is covered by an exception.
    public func isException(_ date: Date) -> Bool {
        let day = MPPTime.dayNumber(date)
        return exceptions.contains {
            MPPTime.dayNumber($0.start) <= day && day <= MPPTime.dayNumber($0.lastDay)
        }
    }
}

/// Which side's resource details win when a sharer and its pool both define a
/// resource with the same name. Project's Share Resources dialog calls these
/// "Pool takes precedence" and "Sharer takes precedence".
public enum SharingPrecedence: String, Equatable, Sendable, CaseIterable {
    case pool
    case sharer

    /// Project's `pjPoolTakesPrecedence`.
    public static let poolTakesPrecedence = SharingPrecedence.pool
    /// Project's `pjSharersTakePrecedence`.
    public static let sharerTakesPrecedence = SharingPrecedence.sharer
}

/// A sharer plan's link to the resource pool that owns its resources: the
/// pool's file path and which side wins a resource both plans define.
public struct SharingLink: Equatable, Sendable {
    public var path: String
    public var precedence: SharingPrecedence

    public init(path: String, precedence: SharingPrecedence = .pool) {
        self.path = path
        self.precedence = precedence
    }
}

/// One row of a resource's availability table: Project's Available From,
/// Available To and Units. Between rows, and outside every row, the resource
/// is not available.
public struct ResourceAvailability: Equatable, Sendable, Codable {
    /// The first moment the resource is available.
    public var from: Date
    /// The last moment it is available, to the minute as Project stores it.
    public var to: Date
    /// 1.0 means 100%; this overrides Max Units while the row applies.
    public var units: Double

    public init(from: Date, to: Date, units: Double) {
        self.from = from
        self.to = to
        self.units = units
    }
}

public struct Resource: Identifiable, Equatable, Sendable {
    public var uid: Int
    /// Project's `ID` column.
    public var rowID: Int = 0
    public var name: String
    public var initials: String = ""
    public var email: String = ""
    /// 1.0 means 100%.
    public var maxUnits: Double = 1.0
    /// `work`, `material` or `cost`. A material resource carries a
    /// `materialLabel` such as "ton"; a cost resource is paid for its cost
    /// alone. Read and written in both MPP14 and MSPDI.
    public var type: String = "work"
    /// A material resource's unit of measure, Project's Material Label.
    public var materialLabel: String = ""
    /// Project's resource availability table: the periods the resource works,
    /// and at what units. Empty means it is available at Max Units for all
    /// time, as a resource with no table is.
    public var availability: [ResourceAvailability] = []
    /// Whether levelling may delay this resource's assignments. On by default.
    public var canLevel: Bool = true
    /// Committed (the default) or proposed.
    public var bookingType: BookingType = .committed
    /// Custom WBS-style code for the resource.
    public var code: String = ""
    /// Group name, as used for grouping in views.
    public var group: String = ""
    /// The resource's own calendar uid, as read from the file.
    public var calendarUID: Int?
    /// Cost rate tables A to E, each its pay rates in date order. Empty when
    /// the file has none.
    public var costRateTables: [[PayRate]] = []
    /// For a material resource in a plan built in code, whether a rate is
    /// charged for each day the assignment uses its units (a variable
    /// consumption rate) rather than once for the units it names (a fixed
    /// amount). A file stores the consumed quantity in the assignment's work,
    /// so a plan read from a file needs no switch.
    public var materialRatePerDay: Bool = false
    /// When a resource's cost falls due: `start`, `end` or `prorated`.
    public var accrueAt: String = "prorated"
    /// The total cost of this resource's assignments, in currency units, as
    /// `Project.recalculateCosts` sums it and Project shows it.
    public var cost: Double = 0
    public var actualCost: Double = 0
    /// Project's Remaining Cost: cost less actual cost.
    public var remainingCost: Double { cost - actualCost }
    public var guid: [UInt8] = []
    /// Text1...Text30, keyed by field number.
    public var text: [Int: String] = [:]
    /// Number1...Number20, keyed by field number.
    public var numbers: [Int: Double] = [:]
    /// Date1...Date10, keyed by field number.
    public var dateFields: [Int: Date] = [:]
    /// Flag1...Flag20, keyed by field number.
    public var flags: [Int: Bool] = [:]
    public var baselines: [Int: Baseline] = [:]

    public var id: Int { uid }

    public init(uid: Int, name: String = "") {
        self.uid = uid
        self.name = name
    }
}

public struct Assignment: Equatable, Sendable {
    /// Assigned by the writer; read back from the file.
    public var uid: Int = 0
    public var taskUID: Int
    public var resourceUID: Int
    /// 1.0 means 100%.
    public var units: Double = 1.0
    /// Read from the file; the writer derives work from the task's duration.
    public var workHours: Double = 0
    /// Overtime hours beyond the task's duration, if known; costed at the
    /// overtime rate in force. Read from the file as Overtime Work; the writer
    /// does not save a changed value yet.
    public var overtimeWork: Double?
    /// Resource levelling delay, in minutes; 0 by default.
    public var levelingDelay: Double = 0
    public var start: Date?
    public var finish: Date?
    /// Which of the resource's cost rate tables applies: 0 for A to 4 for E.
    public var costRateTable: Int = 0
    /// As Project calculated them (read from the file), or MPPKit's.
    public var cost: Double = 0
    public var actualCost: Double = 0
    /// Project's Remaining Cost: cost less actual cost.
    public var remainingCost: Double { cost - actualCost }
    public var baselines: [Int: Baseline] = [:]

    public init(taskUID: Int, resourceUID: Int, units: Double = 1.0) {
        self.taskUID = taskUID
        self.resourceUID = resourceUID
        self.units = units
    }
}

/// One view in Project's View bar (#1140): what it shows and the table it
/// puts beside it.
public struct ProjectView: Equatable, Sendable {
    /// The kind of view, as Project names it. A saved view of a kind (Detail
    /// Gantt, Tracking Gantt, …) has the kind's name here and its own in
    /// `screenType`.
    public enum Kind: String, Equatable, Sendable, CaseIterable {
        case ganttChart = "Gantt Chart"
        case networkDiagram = "Network Diagram"
        case relationshipDiagram = "Relationship Diagram"
        case taskForm = "Task Form"
        case taskSheet = "Task Sheet"
        case resourceForm = "Resource Form"
        case resourceSheet = "Resource Sheet"
        case resourceGraph = "Resource Graph"
        case teamPlanner = "Team Planner"
        case taskDetailsForm = "Task Details Form"
        case taskNameForm = "Task Name Form"
        case resourceNameForm = "Resource Name Form"
        case calendar = "Calendar"
        case taskUsage = "Task Usage"
        case resourceUsage = "Resource Usage"
        case timeline = "Timeline"
        case resourcePlan = "Resource Plan"

        /// The view kind for a file's own code, or nil for a code this reader
        /// does not know.
        public init?(code: UInt16) {
            switch code {
            case 1: self = .ganttChart
            case 2: self = .networkDiagram
            case 3: self = .relationshipDiagram
            case 4: self = .taskForm
            case 5: self = .taskSheet
            case 6: self = .resourceForm
            case 7: self = .resourceSheet
            case 8: self = .resourceGraph
            case 9: self = .teamPlanner
            case 10: self = .taskDetailsForm
            case 11: self = .taskNameForm
            case 12: self = .resourceNameForm
            case 13: self = .calendar
            case 14: self = .taskUsage
            case 15: self = .resourceUsage
            case 16: self = .timeline
            case 19: self = .resourcePlan
            default: return nil
            }
        }
    }

    /// The screen Project draws the view in: the same as `kind` for a plain
    /// view, and the saved view's own screen for the variants (Detail Gantt,
    /// Tracking Gantt, Gantt Chart with Timeline, Task Entry, …) when the file
    /// tells them apart.
    public enum ScreenType: String, Equatable, Sendable, CaseIterable {
        case calendar = "Calendar"
        case ganttChart = "Gantt Chart"
        case networkDiagram = "Network Diagram"
        case relationshipDiagram = "Relationship Diagram"
        case taskForm = "Task Form"
        case taskDetailsForm = "Task Details Form"
        case taskNameForm = "Task Name Form"
        case taskSheet = "Task Sheet"
        case resourceForm = "Resource Form"
        case resourceNameForm = "Resource Name Form"
        case resourceSheet = "Resource Sheet"
        case resourceGraph = "Resource Graph"
        case taskUsage = "Task Usage"
        case resourceUsage = "Resource Usage"
        case timeline = "Timeline"
        case teamPlanner = "Team Planner"
        case resourcePlan = "Resource Plan"
        case taskEntry = "Task Entry"
        case resourceAllocation = "Resource Allocation"
        case ganttChartWithTimeline = "Gantt Chart with Timeline"
        case detailGantt = "Detail Gantt"
        case levelingGantt = "Leveling Gantt"
        case multipleBaselinesGantt = "Multiple Baselines Gantt"
        case barRollup = "Bar Rollup"
        case milestoneDateRollup = "Milestone Date Rollup"
        case milestoneRollup = "Milestone Rollup"
        case trackingGantt = "Tracking Gantt"
        case descriptiveNetworkDiagram = "Descriptive Network Diagram"
    }

    /// The name Project shows, without the `&` that marks its menu key.
    public var name: String
    public var kind: Kind?
    public var screenType: ScreenType?
    /// The table the view shows, by name; nil when it shows none (a form, a
    /// calendar or the timeline).
    public var table: String?

    public init(name: String, kind: Kind? = nil, screenType: ScreenType? = nil, table: String? = nil) {
        self.name = name
        self.kind = kind
        self.screenType = screenType
        self.table = table
    }
}

/// One table Project can show (#1140): a named list of columns over the task
/// or resource rows.
public struct ProjectTable: Equatable, Sendable {
    public enum Kind: String, Equatable, Sendable {
        case task
        case resource
    }

    /// One column: the field it shows, how wide Project draws it, the heading
    /// when the file stores one, and its alignment.
    public struct Column: Equatable, Sendable {
        public enum Alignment: Int, Equatable, Sendable {
            case left = 0
            case center = 1
            case right = 2
        }

        /// Project's field id, class in the high word (`0x0B40` task,
        /// `0x0C40` resource) and the native id in the low word — as
        /// `MPP.TaskField` and `MPP.ResourceField` publish it.
        public var field: UInt32
        /// The width in characters.
        public var width: Int
        /// The heading Project shows, when the file stores one. A column that
        /// leaves its heading to Project has none here.
        public var title: String?
        public var alignment: Alignment

        public init(field: UInt32, width: Int, title: String? = nil, alignment: Alignment = .left) {
            self.field = field
            self.width = width
            self.title = title
            self.alignment = alignment
        }
    }

    /// The name Project shows, without the `&` that marks its menu key.
    public var name: String
    public var kind: Kind
    public var columns: [Column]

    public init(name: String, kind: Kind, columns: [Column] = []) {
        self.name = name
        self.kind = kind
        self.columns = columns
    }
}

/// A whole project, independent of which file format it came from.
public struct Project: Sendable, Equatable {
    public var title: String
    public var start: Date
    /// Read from the file; the writer computes it from the tasks.
    public var finish: Date?
    /// Opened without the right to save changes: the file has a write
    /// reservation password that was not given, or recommends read-only.
    /// `Project.open` sets it; a project built in the app starts false.
    public var isReadOnly: Bool = false
    public var tasks: [ProjectTask] = []
    public var relations: [Relation] = []
    public var resources: [Resource] = []
    public var assignments: [Assignment] = []
    /// The resource pool this sharer plan points at, if it shares one. A pool
    /// plan has no link of its own: its sharers point at it.
    public var sharingLink: SharingLink?
    /// The Standard calendar. The writer applies any week or exception edits.
    public var calendar: ProjectCalendar?
    /// Additional base calendars.
    public var calendars: [ProjectCalendar] = []
    /// Per-resource calendars, as read from the file.
    public var resourceCalendars: [ProjectCalendar] = []
    /// The project calendar's name; `Standard` unless changed.
    public var defaultCalendar: String?
    /// Base calendars read from the file and since deleted, by uid: the
    /// writer drops their rows.
    public var removedCalendarUIDs: Set<Int> = []

    // Calendar options. Durations in the model are in *project* days, so these
    // decide what "one day" means on disk.
    public var minutesPerDay: Int = 480
    public var minutesPerWeek: Int = 2_400
    public var daysPerMonth: Int = 20
    /// Default start and finish time of a working day, minutes from midnight.
    public var defaultStartTime: Int = 480
    public var defaultFinishTime: Int = 1_020

    // Document metadata, from the OLE property sets.
    public var author: String?
    public var subject: String?
    public var keywords: String?
    public var comments: String?
    public var manager: String?
    public var company: String?
    public var category: String?
    /// File > Properties > Custom: the user-defined text properties, by name.
    /// Properties of other types are kept in the file as they are. Microsoft
    /// Project drops a value over about 41.5 KB, and every property once they
    /// pass about 512 KB together, without a word: keep well under both.
    public var customProperties: [String: String] = [:]

    /// Task outline codes with a lookup table, by field number (1 for
    /// Outline Code1). The writer saves each one's table as the tree it is;
    /// outline codes the project doesn't define are kept as Project wrote them.
    public var outlineCodeDefinitions: [Int: OutlineCodeDefinition] = [:]

    public var statusDate: Date?
    /// The plan's levelling window: Level From and Level To, if set.
    public var levelFrom: Date?
    public var levelTo: Date?
    /// Project's "Split in-progress tasks" (on by default): when a started
    /// task's predecessor moves later, the part still to do moves after it
    /// and the done part stays. Off, a started task stays where it is.
    public var splitsInProgressTasks: Bool = true
    /// Project's "Tasks will always honor their constraint dates" (on by
    /// default): a Start or Finish No Later Than and Must Start/Finish On hold
    /// the task at its date even when a link would push it later, and the link
    /// shows negative slack. Off, the links win.
    public var honorsConstraintDates: Bool = true
    /// The conflicts `Scheduler.schedule` found between a task's constraint and
    /// the date its links alone would give it, for the app to warn with, in
    /// task order. Empty when the plan does not honour constraint dates or no
    /// constraint is pushed by a link.
    public var constraintConflicts: [ConstraintConflict] = []
    /// Project's "Tasks are critical if slack is less than or equal to", in
    /// days. 0 is Project's default.
    public var criticalSlackDays: Double = 0
    /// Project's "Calculate multiple critical paths" (off by default): a task
    /// with no successor may finish no later than it does, so the end of
    /// every chain is critical, not only the chain that ends the project.
    public var multipleCriticalPaths: Bool = false
    /// e.g. `"£"`.
    public var currencySymbol: String?
    /// e.g. `"GBP"`.
    public var currencyCode: String?
    /// The names given to task custom fields in Project ("UE / Sub" for Text1),
    /// keyed "text1", "number3", "date2", "flag10".
    public var fieldAliases: [String: String] = [:]
    /// The outline columns the file was last saved with, as the app names them
    /// ("id", "name", "text3"). Nil when the file does not say — a new
    /// document, or one last saved by Project — and the app picks its default.
    public var viewColumns: [String]?
    /// The views the plan offers, in View bar order (#1140). Empty when the
    /// file has none.
    public var views: [ProjectView] = []
    /// The tables the views show, by the file's order (#1140). Empty when the
    /// file has none.
    public var tables: [ProjectTable] = []
    /// Names, locks and saved dates of the baselines, by slot. Slots 0...10
    /// get their saved date from Project's own field; the rest is the app's
    /// (`ExtraBaselines`).
    public var baselineInfo: [Int: BaselineInfo] = [:]
    /// The baseline variance is measured against. Nil means slot 0 when it
    /// holds one, as in Project; see `effectiveBaseline`.
    public var currentBaseline: Int?
    /// The rest of Project's options for the plan, as the file has them.
    public var options = ProjectOptions()

    public init(title: String, start: Date) {
        self.title = title
        self.start = start
    }

    /// Tenths of a minute in one project day — the unit every on-disk duration
    /// and lag is counted in.
    public var tenthsPerDay: Int { minutesPerDay * 10 }

    public func task(uid: Int) -> ProjectTask? { tasks.first { $0.uid == uid } }
    public func resource(uid: Int) -> Resource? { resources.first { $0.uid == uid } }
}

// Codable, for copying tasks between documents (`TaskFragment`). Declared
// here because Swift synthesises the conformance only in the declaring file.
extension ProjectTask: Codable {}
extension TaskSplit: Codable {}
extension Subproject: Codable {}
extension PayRate: Codable {}
extension Relation: Codable {}
extension Assignment: Codable {}
extension Baseline: Codable {}
extension Resource: Codable {}
