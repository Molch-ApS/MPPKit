// MPPKit: Microsoft Project (.mpp) files in Swift
// Copyright (C) 2026 Henrik Petersen
//
// This program is free software: you can redistribute it and/or modify it
// under the terms of the GNU Affero General Public License version 3 as
// published by the Free Software Foundation. It is distributed WITHOUT ANY
// WARRANTY; see the LICENSE file for details. https://mppstudio.com
//
// SPDX-License-Identifier: AGPL-3.0-only

// MPX is Microsoft Project's text exchange format, the one Project 98 and
// earlier wrote and that many tools still export. It is a record per line,
// with the fields separated by a delimiter the first line itself names. The
// record and field numbers are the ones in Microsoft's published MPX file
// format description.
//
// The reader is deliberately quiet about values it cannot use: a bad date or
// number in one field leaves the model's default in place, as MSPDI does. A
// file that is not MPX at all, or whose quotes never close, is an error.
#if os(WASI)
import FoundationEssentials
#else
import Foundation
#endif

public enum MPX {
    public enum Failure: Error, Equatable, CustomStringConvertible {
        case empty
        case notMPX
        case unterminatedQuote(line: Int)
        case cannotSchedule(String)

        public var description: String {
            switch self {
            case .empty:
                return "The file is empty; an MPX file starts with its file creation record"
            case .notMPX:
                return "The file is not MPX: its first record must start with MPX and the delimiter"
            case .unterminatedQuote(let line):
                return "The MPX file has a quoted field that never closes (record \(line))"
            case .cannotSchedule(let reason):
                return "The MPX file could not be scheduled: \(reason)"
            }
        }
    }

    /// Read an MPX file into the model. The plan is scheduled afterwards, as
    /// Project does when it opens the file.
    public static func project(from data: Data) throws -> Project {
        let file = try read(data)
        return try build(file)
    }

    // MARK: Records

    /// The published record numbers, 0 through 13.
    private enum RecordType: Int {
        case fileCreation = 0
        case currency = 1
        case defaults = 2
        case dateTime = 3
        case calendar = 4
        case calendarHours = 5
        case calendarException = 6
        case projectHeader = 7
        case resourceTable = 8
        case resource = 9
        case taskTable = 10
        case task = 11
        case predecessor = 12
        case assignment = 13
    }

    private enum TaskField {
        case id, name, duration, start, finish, predecessors, priority, milestone
        case summary, percentComplete, fixedCost, type, constraintType, constraintDate
        case outlineLevel, notes, wbs, work, actualStart, actualFinish
    }

    private enum ResourceField {
        case id, name, initials, group, maxUnits, standardRate, overtimeRate
        case costPerUse, accrueAt, baseCalendar, code, email
    }

    private struct CalendarDefinition {
        var name: String
        var base: String
        /// Foundation weekday (1 Sunday ... 7 Saturday) to working.
        var working: [Int: Bool] = [:]
    }

    private struct TaskRow {
        var task: ProjectTask
        /// The record's ID column, which predecessor records and the task's
        /// own Predecessors field use.
        var id: Int
        var predecessorText: String?
    }

    private struct ResourceRow {
        var resource: Resource
        var id: Int
        var baseCalendar: String
    }

    private struct PendingRelation {
        var successorID: Int
        var predecessorID: Int
        var type: String
        var lag: String
    }

    private struct PendingAssignment {
        var taskID: Int
        var resourceID: Int
        var units: String
        var work: String
    }

    private struct ParsedFile {
        var title = ""
        var projectStart: Date?
        var projectFinish: Date?
        var scheduleFromStart: Bool?
        var headerCalendar = ""
        var statusDate: Date?

        var currencySymbol: String?
        var currencyPosition: ProjectOptions.CurrencyPosition?
        var currencyDigits: Int?
        var decimalSeparator: Character = "."
        var thousandsSeparator: Character = ","

        var dateOrder = 0          // 0 MDY, 1 DMY, 2 YMD
        var dateSeparator: Character = "/"
        var timeIs24Hour = false

        var minutesPerDay = 480
        var minutesPerWeek = 2_400
        var daysPerMonth = 20
        var defaultStartTime = 480
        var defaultFinishTime = 1_020
        var defaultDurationUnit = "d"
        var defaultWorkUnit: ProjectOptions.EntryUnit?
        var defaultDurationEntryUnit: ProjectOptions.EntryUnit?

        var calendars: [CalendarDefinition] = []
        var calendarHours: [String: [Int: [ClosedRange<Int>]]] = [:]
        var calendarExceptions: [String: [CalendarException]] = [:]

        var resources: [ResourceRow] = []
        var tasks: [TaskRow] = []
        var relations: [PendingRelation] = []
        var assignments: [PendingAssignment] = []

        var taskFields: [TaskField?] = []
        var resourceFields: [ResourceField?] = []
    }

    // MARK: Decoding

    private static let byteOrderMark: Character = "\u{FEFF}"

    /// Decode the file, first finding the delimiter and code page in the file
    /// creation record (both are ASCII, so they can be read before decoding the
    /// rest).
    private static func read(_ data: Data) throws -> ParsedFile {
        var bytes = [UInt8](data)
        if bytes.count >= 3, bytes[0] == 0xEF, bytes[1] == 0xBB, bytes[2] == 0xBF {
            bytes.removeFirst(3)
        }
        guard !bytes.isEmpty else { throw Failure.empty }

        // The first line is ASCII whatever the code page: the delimiter is the
        // character straight after "MPX".
        var lineEnd = 0
        while lineEnd < bytes.count, bytes[lineEnd] != 0x0A, bytes[lineEnd] != 0x0D { lineEnd += 1 }
        let firstLine = Array(bytes[0..<lineEnd])
        guard firstLine.count >= 4, firstLine[0] == 0x4D, firstLine[1] == 0x50, firstLine[2] == 0x58 else {
            throw Failure.notMPX
        }
        let delimiter = Character(UnicodeScalar(firstLine[3]))
        let head = String(decoding: firstLine, as: UTF8.self)
        let headFields = split(head, by: delimiter)

        var codePage = 1252
        if headFields.count > 3 {
            let text = headFields[3].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if text.contains("utf-8") || text.contains("utf8") {
                codePage = 65_001
            } else if let value = Int(text.filter { $0.isNumber }), value > 0 {
                codePage = value
            }
        }
        var text = decode(bytes, codePage: codePage)
        if text.first == byteOrderMark { text.removeFirst() }
        let records = try parseRecords(text, delimiter: delimiter)
        guard let first = records.first, first.fields.first == "MPX" else { throw Failure.notMPX }

        var file = ParsedFile()
        for record in records {
            try read(record, into: &file)
        }
        return file
    }

    private static func split(_ text: String, by delimiter: Character) -> [String] {
        var out: [String] = [], field = ""
        for ch in text {
            if ch == delimiter { out.append(field); field = "" } else { field.append(ch) }
        }
        out.append(field)
        return out
    }

    /// Windows-1252 is the format's default. Its 0x80...0x9F bytes are not
    /// Latin-1; the rest match it. UTF-8 is used when the file creation record
    /// names its code page.
    private static func decode(_ bytes: [UInt8], codePage: Int) -> String {
        if codePage == 65_001 {
            return String(decoding: bytes, as: UTF8.self)
        }
        let high: [UInt16] = [
            0x20AC, 0x0081, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021,
            0x02C6, 0x2030, 0x0160, 0x2039, 0x0152, 0x008D, 0x017D, 0x008F,
            0x0090, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014,
            0x02DC, 0x2122, 0x0161, 0x203A, 0x0153, 0x009D, 0x017E, 0x0178,
        ]
        var scalars = String.UnicodeScalarView()
        scalars.reserveCapacity(bytes.count)
        for b in bytes {
            if b >= 0x80, b <= 0x9F {
                scalars.append(UnicodeScalar(high[Int(b) - 0x80]) ?? UnicodeScalar(0xFFFD)!)
            } else {
                scalars.append(UnicodeScalar(b))
            }
        }
        return String(scalars)
    }

    /// Split into records, with CSV-style quoting: the delimiter inside quotes
    /// is text, "" is a quote, and a quoted field may span lines (Notes does).
    private static func parseRecords(_ text: String, delimiter: Character) throws -> [(line: Int, fields: [String])] {
        var records: [(line: Int, fields: [String])] = []
        var fields: [String] = []
        var field = ""
        var quoted = false
        var line = 1
        var recordLine = 1
        let chars = Array(text)
        var i = 0

        func endRecord() {
            fields.append(field)
            field = ""
            if !(fields.count == 1 && fields[0].isEmpty) {
                records.append((recordLine, fields))
            }
            fields = []
            recordLine = line
        }

        while i < chars.count {
            let ch = chars[i]
            if quoted {
                if ch == "\"" {
                    if i + 1 < chars.count, chars[i + 1] == "\"" {
                        field.append("\"")
                        i += 2
                        continue
                    }
                    quoted = false
                    i += 1
                    continue
                }
                if ch == "\r" {
                    field.append("\n")
                    if i + 1 < chars.count, chars[i + 1] == "\n" { i += 1 }
                    line += 1
                    i += 1
                    continue
                }
                if ch == "\n" {
                    field.append("\n")
                    line += 1
                    i += 1
                    continue
                }
                field.append(ch)
                i += 1
                continue
            }
            if ch == delimiter {
                fields.append(field)
                field = ""
                i += 1
                continue
            }
            if ch == "\"", field.isEmpty {
                quoted = true
                i += 1
                continue
            }
            if ch == "\r" || ch == "\n" {
                if ch == "\r", i + 1 < chars.count, chars[i + 1] == "\n" { i += 1 }
                i += 1
                line += 1
                endRecord()
                continue
            }
            field.append(ch)
            i += 1
        }
        if quoted { throw Failure.unterminatedQuote(line: recordLine) }
        if !field.isEmpty || !fields.isEmpty { endRecord() }
        return records
    }

    // MARK: Reading one record

    private static func read(_ record: (line: Int, fields: [String]), into file: inout ParsedFile) throws {
        guard let type = Int(record.fields[0].trimmingCharacters(in: .whitespacesAndNewlines)),
              let kind = RecordType(rawValue: type) else { return }
        let f = record.fields
        func field(_ n: Int) -> String { n < f.count ? f[n] : "" }

        switch kind {
        case .fileCreation:
            break

        case .currency:
            let symbol = field(1).trimmingCharacters(in: .whitespacesAndNewlines)
            if !symbol.isEmpty { file.currencySymbol = symbol }
            if let position = currencyPosition(field(2)) { file.currencyPosition = position }
            if let digits = integer(field(3), file), (0...9).contains(digits) { file.currencyDigits = digits }
            if let thousands = field(4).first, !field(4).trimmingCharacters(in: .whitespaces).isEmpty {
                file.thousandsSeparator = thousands
            }
            if let decimal = field(5).first, !field(5).trimmingCharacters(in: .whitespaces).isEmpty {
                file.decimalSeparator = decimal
            }

        case .defaults:
            if let unit = entryUnit(field(1)) {
                file.defaultDurationEntryUnit = unit
                file.defaultDurationUnit = unitLabel(unit)
            }
            let startText = field(5).trimmingCharacters(in: .whitespacesAndNewlines)
            if !startText.isEmpty, let start = clock(startText), start > 0 || startText.contains(":") {
                file.defaultStartTime = start
            }
            let finishText = field(6).trimmingCharacters(in: .whitespacesAndNewlines)
            if !finishText.isEmpty, let finish = clock(finishText), finish > 0 || finishText.contains(":") {
                file.defaultFinishTime = finish
            }
            if let value = integer(field(7), file), value > 0, value <= 1_440 { file.minutesPerDay = value }
            if let value = integer(field(8), file), value > 0, value <= 10_080 { file.minutesPerWeek = value }
            if let value = integer(field(9), file), value > 0, value <= 31 { file.daysPerMonth = value }
            if let unit = entryUnit(field(3)) { file.defaultWorkUnit = unit }

        case .dateTime:
            if let order = integer(field(1), file), (0...2).contains(order) { file.dateOrder = order }
            if let separator = field(2).first, !field(2).trimmingCharacters(in: .whitespaces).isEmpty {
                file.dateSeparator = separator
            }
            if let format = integer(field(3), file) { file.timeIs24Hour = format != 0 }

        case .calendar:
            let name = text(field(1), fallback: "Standard")
            var definition = CalendarDefinition(name: name, base: text(field(2)))
            for day in 1...7 {
                if let value = boolean(field(2 + day)) { definition.working[day] = value }
            }
            if let i = file.calendars.firstIndex(where: { $0.name == name }) {
                file.calendars[i] = definition
            } else {
                file.calendars.append(definition)
            }

        case .calendarHours:
            let name = text(field(1), fallback: "Standard")
            guard let day = weekday(field(2)) else { return }
            let ranges = workingRanges(f, from: 3)
            guard !ranges.isEmpty else { return }
            var byDay = file.calendarHours[name] ?? [:]
            byDay[day] = ranges
            file.calendarHours[name] = byDay

        case .calendarException:
            let name = text(field(1), fallback: "Standard")
            let exceptionName = field(2)
            guard let start = date(field(3), file) else { return }
            let finish = date(field(4), file)
            let working = boolean(field(5))
            let ranges = working == false ? [] : workingRanges(f, from: 6)
            let isWorking = working ?? !ranges.isEmpty
            let exception = CalendarException(start: MPPTime.startOfDay(start),
                                              finish: finish.map(MPPTime.startOfDay),
                                              name: exceptionName,
                                              working: isWorking ? ranges : [])
            file.calendarExceptions[name, default: []].append(exception)

        case .projectHeader:
            file.title = field(1)
            file.projectStart = date(field(2), file)
            file.projectFinish = date(field(3), file)
            if let raw = integer(field(4), file) {
                file.scheduleFromStart = raw == 0
            } else {
                switch field(4).trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
                case "start", "project start": file.scheduleFromStart = true
                case "finish", "project finish": file.scheduleFromStart = false
                default: break
                }
            }
            file.headerCalendar = text(field(5))
            if let status = date(field(6), file) { file.statusDate = status }

        case .resourceTable:
            file.resourceFields = f.dropFirst().map { resourceField($0) }
        case .taskTable:
            file.taskFields = f.dropFirst().map { taskField($0) }

        case .resource:
            readResource(f, into: &file)
        case .task:
            readTask(f, into: &file)
        case .predecessor:
            guard let successor = integer(field(1), file), let predecessor = integer(field(2), file) else { return }
            file.relations.append(PendingRelation(successorID: successor,
                                                  predecessorID: predecessor,
                                                  type: field(3),
                                                  lag: field(4)))
        case .assignment:
            guard let task = integer(field(1), file), let resource = integer(field(2), file) else { return }
            file.assignments.append(PendingAssignment(taskID: task, resourceID: resource,
                                                      units: field(3), work: field(4)))
        }
    }

    private static func readTask(_ f: [String], into file: inout ParsedFile) {
        func field(_ n: Int) -> String { n < f.count ? f[n] : "" }
        var values: [TaskField: String] = [:]
        for (i, fieldNumber) in file.taskFields.enumerated() where i + 1 < f.count {
            if let fieldNumber { values[fieldNumber] = f[i + 1] }
        }
        // A bare task record with no table definition would otherwise carry no
        // fields at all; the published default is ID, Name, Duration...
        if file.taskFields.isEmpty {
            let defaults: [TaskField] = [.id, .name, .duration, .start, .finish]
            for (i, fieldNumber) in defaults.enumerated() where i + 1 < f.count {
                values[fieldNumber] = f[i + 1]
            }
        }

        let rawID = integer(values[.id] ?? "", file) ?? 0
        let id = rawID > 0 ? rawID : nextTaskID(file)
        var task = ProjectTask(uid: id,
                               name: values[.name] ?? "",
                               start: date(values[.start] ?? "", file),
                               finish: date(values[.finish] ?? "", file))
        task.rowID = id
        if let level = integer(values[.outlineLevel] ?? "", file), level > 0 { task.outlineLevel = level }
        if let duration = duration(values[.duration] ?? "", file) {
            task.durationDays = duration.minutes / Double(max(1, file.minutesPerDay))
            task.durationUnits = duration.units
            task.estimated = duration.estimated
        }
        if let priority = integer(values[.priority] ?? "", file) {
            task.priority = min(1_000, max(0, priority))
        }
        if let milestone = boolean(values[.milestone] ?? "") { task.milestone = milestone }
        if let percent = percent(values[.percentComplete] ?? "", file) { task.percentComplete = percent }
        if let fixed = number(values[.fixedCost] ?? "", file) { task.fixedCost = fixed }
        if let constraint = constraintType(values[.constraintType] ?? ""), constraint != "ASAP" {
            task.constraint = constraint
        }
        task.constraintDate = date(values[.constraintDate] ?? "", file)
        task.notes = values[.notes] ?? ""
        if let wbs = values[.wbs], !wbs.isEmpty { task.wbs = wbs }
        if let work = duration(values[.work] ?? "", file) { task.workHours = work.minutes / 60 }
        task.actualStart = date(values[.actualStart] ?? "", file)
        task.actualFinish = date(values[.actualFinish] ?? "", file)
        if let type = taskType(values[.type] ?? "") { task.taskType = type }

        file.tasks.append(TaskRow(task: task, id: id, predecessorText: values[.predecessors]))
    }

    private static func nextTaskID(_ file: ParsedFile) -> Int {
        max(file.tasks.map(\.id).max() ?? 0, file.tasks.count) + 1
    }

    private static func readResource(_ f: [String], into file: inout ParsedFile) {
        func field(_ n: Int) -> String { n < f.count ? f[n] : "" }
        var values: [ResourceField: String] = [:]
        for (i, fieldNumber) in file.resourceFields.enumerated() where i + 1 < f.count {
            if let fieldNumber { values[fieldNumber] = f[i + 1] }
        }
        if file.resourceFields.isEmpty {
            let defaults: [ResourceField] = [.id, .name, .initials, .group, .maxUnits,
                                             .standardRate, .overtimeRate, .costPerUse,
                                             .accrueAt, .baseCalendar]
            for (i, fieldNumber) in defaults.enumerated() where i + 1 < f.count {
                values[fieldNumber] = f[i + 1]
            }
        }

        let name = values[.name] ?? ""
        guard !name.isEmpty else { return }
        let rawID = integer(values[.id] ?? "", file) ?? 0
        let id = rawID > 0 ? rawID : (file.resources.map(\.id).max() ?? 0) &+ 1
        var resource = Resource(uid: id, name: name)
        resource.rowID = id
        resource.initials = values[.initials] ?? ""
        resource.group = values[.group] ?? ""
        resource.code = values[.code] ?? ""
        resource.email = values[.email] ?? ""
        if let units = fraction(values[.maxUnits] ?? "", file), units >= 0 { resource.maxUnits = units }
        let standard = number(values[.standardRate] ?? "", file) ?? 0
        let overtime = number(values[.overtimeRate] ?? "", file) ?? 0
        let perUse = number(values[.costPerUse] ?? "", file) ?? 0
        if values[.standardRate] != nil || values[.overtimeRate] != nil || values[.costPerUse] != nil,
           standard != 0 || overtime != 0 || perUse != 0 {
            resource.costRateTables = [[PayRate(standardPerHour: standard,
                                                overtimePerHour: overtime,
                                                costPerUse: perUse)]]
        }
        if let accrue = accrueAt(values[.accrueAt] ?? "") { resource.accrueAt = accrue }
        let base = text(values[.baseCalendar] ?? "")
        file.resources.append(ResourceRow(resource: resource, id: id, baseCalendar: base))
    }

    // MARK: Building the model

    private static func build(_ file: ParsedFile) throws -> Project {
        let start = file.projectStart
            ?? file.tasks.compactMap(\.task.start).min()
            ?? Date()
        var project = Project(title: file.title.isEmpty ? "Project" : file.title, start: start)
        project.finish = file.projectFinish
        project.statusDate = file.statusDate
        project.currencySymbol = file.currencySymbol
        project.minutesPerDay = file.minutesPerDay
        project.minutesPerWeek = file.minutesPerWeek
        project.daysPerMonth = file.daysPerMonth
        project.defaultStartTime = file.defaultStartTime
        project.defaultFinishTime = file.defaultFinishTime

        var options = ProjectOptions()
        options.schedulesFromStart = file.scheduleFromStart
        options.currencyDigits = file.currencyDigits
        options.currencyPosition = file.currencyPosition
        options.durationUnit = file.defaultDurationEntryUnit
        options.workUnit = file.defaultWorkUnit
        project.options = options

        // Calendars: build each definition over its base calendar, with the
        // hours and exceptions the later records carry. A base is built first,
        // so a derived calendar inherits the hours its base ends up with.
        var built: [String: ProjectCalendar] = [:]
        var visiting: Set<String> = []
        func calendar(named name: String) -> ProjectCalendar {
            if let cached = built[name] { return cached }
            let definition = file.calendars.first { $0.name == name }
            if definition != nil, visiting.contains(name) { return ProjectCalendar(name: name) }
            if definition != nil { visiting.insert(name) }
            defer { if definition != nil { visiting.remove(name) } }

            var cal = ProjectCalendar(name: name)
            if let definition, !definition.base.isEmpty, definition.base != name,
               file.calendars.contains(where: { $0.name == definition.base }) {
                let base = calendar(named: definition.base)
                cal.week = base.week
                cal.exceptions = base.exceptions
            }
            for day in 1...7 {
                if let working = definition?.working[day] {
                    cal.week[day] = working ? .some(ProjectCalendar.defaultWorkingDay) : .some(nil)
                }
            }
            if let hours = file.calendarHours[name] {
                for (day, ranges) in hours { cal.week[day] = .some(ranges) }
            }
            cal.exceptions.append(contentsOf: file.calendarExceptions[name] ?? [])
            built[name] = cal
            return cal
        }

        // Every definition has a uid, and a calendar the header names that has
        // no definition is still the project calendar.
        var names = file.calendars.map(\.name)
        let defaultName = file.headerCalendar.isEmpty
            ? (names.contains("Standard") ? "Standard" : (names.first ?? "Standard"))
            : file.headerCalendar
        if !names.contains(defaultName) { names.append(defaultName) }
        for (i, name) in names.enumerated() {
            var cal = calendar(named: name)
            cal.uid = i + 1
            built[name] = cal
        }
        for name in names {
            guard let base = file.calendars.first(where: { $0.name == name })?.base,
                  !base.isEmpty, base != name, let baseUID = built[base]?.uid else { continue }
            built[name]?.baseCalendarUID = baseUID
        }
        let projectCalendar = built[defaultName] ?? ProjectCalendar(name: defaultName)
        project.calendar = projectCalendar
        project.defaultCalendar = projectCalendar.name
        project.calendars = names.compactMap { $0 == defaultName ? nil : built[$0] }

        project.tasks = file.tasks.map(\.task)
        var taskUIDByID: [Int: Int] = [:]
        for row in file.tasks { taskUIDByID[row.id] = row.task.uid }

        // Resources and the base calendars their rows name. A resource whose
        // base is the project calendar needs no calendar of its own.
        project.resources = file.resources.map(\.resource)
        var nextCalendarUID = (names.compactMap { built[$0]?.uid }.max() ?? 0) + 1
        for row in file.resources {
            guard !row.baseCalendar.isEmpty, row.baseCalendar != projectCalendar.name,
                  let base = built[row.baseCalendar],
                  let i = project.resources.firstIndex(where: { $0.uid == row.id }) else { continue }
            var own = ProjectCalendar(name: row.resource.name)
            own.uid = nextCalendarUID
            nextCalendarUID += 1
            own.resourceUID = row.id
            own.baseCalendarUID = base.uid
            own.week = base.week
            own.exceptions = base.exceptions
            project.resourceCalendars.append(own)
            project.resources[i].calendarUID = own.uid
        }

        // Links: record 12 and the task record's Predecessors field. The latter
        // is a list such as "3FS+2d,4SS-1d".
        var relations: [Relation] = []
        func append(successorID: Int, predecessorID: Int, type: String,
                    lagDays: Double, lagUnits: String) {
            guard let successor = taskUIDByID[successorID],
                  let predecessor = taskUIDByID[predecessorID] else { return }
            relations.append(Relation(predUID: predecessor, succUID: successor,
                                      type: type, lagDays: lagDays, lagUnits: lagUnits))
        }
        for pending in file.relations {
            let value = lag(pending.lag, file)
            append(successorID: pending.successorID, predecessorID: pending.predecessorID,
                   type: relationType(pending.type), lagDays: value.days, lagUnits: value.units)
        }
        for row in file.tasks {
            guard let text = row.predecessorText, !text.isEmpty else { continue }
            for (predecessorID, type, lagDays, lagUnits) in predecessorList(text, file) {
                append(successorID: row.id, predecessorID: predecessorID,
                       type: type, lagDays: lagDays, lagUnits: lagUnits)
            }
        }
        // A link named twice is one link, as Project shows it.
        var seen = Set<String>()
        project.relations = relations.filter {
            seen.insert("\($0.predUID)>\($0.succUID) \($0.type) \($0.lagDays) \($0.lagUnits)").inserted
        }
        project.renumberRepeatedUIDs()
        project.normalizeOutline()
        // A link whose tasks are gone (a deleted row) is not part of the plan;
        // Project ignores it too. Nor is a task's link to itself (MPP-Studio#1322).
        let taskUIDs = Set(project.tasks.map(\.uid))
        project.relations.removeAll { $0.predUID == $0.succUID || !taskUIDs.contains($0.predUID) || !taskUIDs.contains($0.succUID) }

        // Assignments, after the outline so a summary row's own assignment can
        // be left out.
        let resourceUIDByID = Dictionary(file.resources.map { ($0.id, $0.resource.uid) }, uniquingKeysWith: { a, _ in a })
        let summaryUIDs = Set(project.tasks.map(\.parentUID))
        var assignments: [Assignment] = []
        for pending in file.assignments {
            guard let task = taskUIDByID[pending.taskID],
                  let resource = resourceUIDByID[pending.resourceID],
                  !summaryUIDs.contains(task) else { continue }
            var assignment = Assignment(taskUID: task, resourceUID: resource)
            if let units = fraction(pending.units, file), units >= 0 { assignment.units = units }
            if let work = duration(pending.work, file) { assignment.workHours = work.minutes / 60 }
            assignments.append(assignment)
        }
        project.assignments = assignments
        for i in project.assignments.indices { project.assignments[i].uid = i + 1 }

        project.inferSplitGaps()
        project.trimCalendarsToLastDate()
        if let past = project.datePastLimit() { throw past }
        do {
            try Scheduler.schedule(&project)
        } catch {
            throw Failure.cannotSchedule("\(error)")
        }
        return project
    }

    // MARK: Field maps

    /// The published task field numbers. Fields the model does not use are
    /// mapped to nil, so a table may list the whole task sheet in any order.
    private static func taskField(_ raw: String) -> TaskField? {
        let token = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let number = Int(token) {
            switch number {
            case 1: return .id
            case 2: return .name
            case 3: return .duration
            case 4: return .start
            case 5: return .finish
            case 6: return .predecessors
            case 13: return .priority
            case 14: return .milestone
            case 15: return .summary
            case 16: return .percentComplete
            case 19: return .fixedCost
            case 21: return .work
            case 25: return .type
            case 26: return .constraintType
            case 27: return .constraintDate
            case 36: return .actualStart
            case 37: return .actualFinish
            case 39: return .outlineLevel
            case 41: return .notes
            case 44: return .wbs
            default: return nil
            }
        }
        switch normalized(token) {
        case "id": return .id
        case "name": return .name
        case "duration": return .duration
        case "start": return .start
        case "finish": return .finish
        case "predecessors": return .predecessors
        case "priority": return .priority
        case "milestone": return .milestone
        case "summary": return .summary
        case "percentcomplete", "complete": return .percentComplete
        case "fixedcost": return .fixedCost
        case "work": return .work
        case "type": return .type
        case "constrainttype": return .constraintType
        case "constraintdate": return .constraintDate
        case "actualstart": return .actualStart
        case "actualfinish": return .actualFinish
        case "outlinelevel": return .outlineLevel
        case "notes": return .notes
        case "wbs": return .wbs
        default: return nil
        }
    }

    /// The published resource field numbers.
    private static func resourceField(_ raw: String) -> ResourceField? {
        let token = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let number = Int(token) {
            switch number {
            case 1: return .id
            case 2: return .name
            case 3: return .initials
            case 4: return .group
            case 5: return .maxUnits
            case 6: return .standardRate
            case 7: return .overtimeRate
            case 8: return .costPerUse
            case 9: return .accrueAt
            case 10: return .baseCalendar
            case 11: return .code
            case 12: return .email
            default: return nil
            }
        }
        switch normalized(token) {
        case "id": return .id
        case "name": return .name
        case "initials": return .initials
        case "group": return .group
        case "maxunits": return .maxUnits
        case "standardrate": return .standardRate
        case "overtimerate": return .overtimeRate
        case "costperuse": return .costPerUse
        case "accrueat": return .accrueAt
        case "basecalendar": return .baseCalendar
        case "code": return .code
        case "email", "emailaddress": return .email
        default: return nil
        }
    }

    private static func normalized(_ raw: String) -> String {
        String(raw.lowercased().filter { $0.isLetter || $0.isNumber })
    }

    // MARK: Values

    private static func text(_ raw: String, fallback: String = "") -> String {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? fallback : value
    }

    private static func integer(_ raw: String, _ file: ParsedFile) -> Int? {
        number(raw, file).map { Int.clamped($0) }
    }

    /// A number in the plan's separators: "1.234,56" with a comma decimal
    /// separator, or "$1,234.56" with a dot. Currency signs and a trailing unit
    /// are ignored.
    private static func number(_ raw: String, _ file: ParsedFile) -> Double? {
        var text = ""
        for ch in raw.trimmingCharacters(in: .whitespacesAndNewlines) {
            if ch == file.thousandsSeparator { continue }
            if ch == file.decimalSeparator { text.append("."); continue }
            text.append(ch)
        }
        var out = ""
        var started = false
        for ch in text {
            if ch.isNumber {
                out.append(ch)
                started = true
            } else if ch == "." {
                out.append(started ? "." : "0.")
                started = true
            } else if (ch == "-" || ch == "+"), !started {
                out.append(ch)
            } else if (ch == "e" || ch == "E"), started {
                out.append(ch)
            } else if started {
                break
            }
        }
        guard started, let value = Double(out), value.isFinite else { return nil }
        return value
    }

    private static func boolean(_ raw: String) -> Bool? {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "1", "yes", "true", "y", "on": return true
        case "0", "no", "false", "n", "off": return false
        default: return nil
        }
    }

    /// A calendar day: the published number (1 Sunday ... 7 Saturday, 0 read as
    /// Sunday) or its English name.
    private static func weekday(_ raw: String) -> Int? {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let number = Int(value) { return number == 0 ? 1 : min(7, max(1, number)) }
        switch value {
        case "sunday": return 1
        case "monday": return 2
        case "tuesday": return 3
        case "wednesday": return 4
        case "thursday": return 5
        case "friday": return 6
        case "saturday": return 7
        default: return nil
        }
    }

    private static func percent(_ raw: String, _ file: ParsedFile) -> Int? {
        guard let value = number(raw, file) else { return nil }
        return min(100, max(0, Int.clamped(value)))
    }

    /// Units as Project stores them: 1.0 is 100 %. MPX writes either a
    /// percentage ("50", "50%") or a fraction ("0.5").
    private static func fraction(_ raw: String, _ file: ParsedFile) -> Double? {
        guard let value = number(raw, file) else { return nil }
        if raw.contains("%") { return value / 100 }
        return value > 2.5 ? value / 100 : value
    }

    private static func entryUnit(_ raw: String) -> ProjectOptions.EntryUnit? {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "0", "m", "minute", "minutes": return .minutes
        case "1", "h", "hour", "hours": return .hours
        case "2", "d", "day", "days": return .days
        case "3", "w", "week", "weeks": return .weeks
        case "4", "mo", "month", "months": return .months
        default: return nil
        }
    }

    private static func unitLabel(_ unit: ProjectOptions.EntryUnit) -> String {
        switch unit {
        case .minutes: return "m"
        case .hours: return "h"
        case .days: return "d"
        case .weeks: return "w"
        case .months: return "mo"
        }
    }

    private static func currencyPosition(_ raw: String) -> ProjectOptions.CurrencyPosition? {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "0", "before", "$1": return .before
        case "1", "after", "1$": return .after
        case "2", "before with space", "beforewithspace", "$ 1": return .beforeWithSpace
        case "3", "after with space", "afterwithspace", "1 $": return .afterWithSpace
        default: return nil
        }
    }

    private static func accrueAt(_ raw: String) -> String? {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "0", "start": return "start"
        case "1", "end": return "end"
        case "2", "prorated", "prorate": return "prorated"
        default: return nil
        }
    }

    private static func taskType(_ raw: String) -> String? {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "0", "fixed units", "fixedunits": return "fixed_units"
        case "1", "fixed duration", "fixedduration": return "fixed_duration"
        case "2", "fixed work", "fixedwork": return "fixed_work"
        default: return nil
        }
    }

    private static func constraintType(_ raw: String) -> String? {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let code = Int(value) {
            return ["ASAP", "ALAP", "MSO", "MFO", "SNET", "SNLT", "FNET", "FNLT"][min(7, max(0, code))]
        }
        let letters = value.filter { $0.isLetter }
        switch letters {
        case "asap", "assoonaspossible": return "ASAP"
        case "alap", "aslateaspossible": return "ALAP"
        case "muststarton", "mso": return "MSO"
        case "mustfinishon", "mfo": return "MFO"
        case "startnoearlierthan", "snet": return "SNET"
        case "startnolaterthan", "snlt": return "SNLT"
        case "finishnoearlierthan", "fnet": return "FNET"
        case "finishnolaterthan", "fnlt": return "FNLT"
        default: return nil
        }
    }

    private static func relationType(_ raw: String) -> String {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let code = Int(value) {
            return ["FF", "FS", "SF", "SS"][min(3, max(0, code))]
        }
        switch value.filter({ $0.isLetter }) {
        case "ff", "finishtofinish": return "FF"
        case "sf", "starttofinish": return "SF"
        case "ss", "starttostart": return "SS"
        default: return "FS"
        }
    }

    /// A duration with its unit: "5d", "8h", "2w", "1mo", "3ed", a trailing ?
    /// for estimated. No unit uses the plan's default duration unit.
    private static func duration(_ raw: String, _ file: ParsedFile)
        -> (minutes: Double, units: String, estimated: Bool)? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        var estimated = false
        if text.hasSuffix("?") {
            estimated = true
            text.removeLast()
        }
        text = text.filter { !$0.isWhitespace }
        guard !text.isEmpty else { return nil }

        var numeric = ""
        var suffix = ""
        var readingNumber = true
        for ch in text {
            if readingNumber, ch.isNumber || ch == "-" || ch == "+" || ch == "." || ch == "," {
                numeric.append(ch)
            } else {
                readingNumber = false
                suffix.append(ch)
            }
        }
        guard let value = number(numeric, file) else { return nil }
        var unit = suffix.lowercased()
        var elapsed = false
        if unit.hasPrefix("e") {
            elapsed = true
            unit = String(unit.dropFirst())
        }
        switch unit {
        case "": unit = file.defaultDurationUnit
        case "m", "min", "mins", "minute", "minutes": unit = "m"
        case "h", "hr", "hrs", "hour", "hours": unit = "h"
        case "d", "day", "days": unit = "d"
        case "w", "wk", "wks", "week", "weeks": unit = "w"
        case "mo", "mon", "mons", "month", "months": unit = "mo"
        default: return nil
        }
        let per: Double
        if elapsed {
            switch unit {
            case "m": per = 1
            case "h": per = 60
            case "d": per = 1_440
            case "w": per = 10_080
            default: per = 30 * 1_440
            }
        } else {
            switch unit {
            case "m": per = 1
            case "h": per = 60
            case "d": per = Double(file.minutesPerDay)
            case "w": per = Double(file.minutesPerWeek)
            default: per = Double(file.minutesPerDay * file.daysPerMonth)
            }
        }
        return (value * per, elapsed ? "e\(unit)" : unit, estimated)
    }

    /// A link's lag: a duration, or a share of the predecessor's duration
    /// ("50%").
    private static func lag(_ raw: String, _ file: ParsedFile) -> (days: Double, units: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return (0, "d") }
        if text.contains("%") {
            let value = number(text, file) ?? 0
            return (value / 100, text.lowercased().hasPrefix("e") ? "e%" : "%")
        }
        if let value = duration(text, file) {
            return (value.minutes / Double(max(1, file.minutesPerDay)), value.units)
        }
        return (0, "d")
    }

    /// "3FS+2d,4SS-1d": each predecessor link as the task's Predecessors field
    /// writes it.
    private static func predecessorList(_ raw: String, _ file: ParsedFile)
        -> [(id: Int, type: String, lagDays: Double, lagUnits: String)] {
        var out: [(Int, String, Double, String)] = []
        for item in raw.split(whereSeparator: { $0 == "," || $0 == ";" }) {
            let text = String(item).filter { !$0.isWhitespace }
            guard !text.isEmpty else { continue }
            var rest = text
            var digits = ""
            while let first = rest.first, first.isNumber {
                digits.append(first)
                rest.removeFirst()
            }
            guard let id = Int(digits) else { continue }
            let upper = rest.uppercased()
            var type = "FS"
            for candidate in ["FF", "FS", "SF", "SS"] where upper.hasPrefix(candidate) {
                type = candidate
                rest.removeFirst(2)
                break
            }
            let parsed = lag(rest, file)
            out.append((id, type, parsed.days, parsed.units))
        }
        return out
    }

    /// A clock time as minutes from midnight, with "8:00 AM", "08:00",
    /// "17:00:00" and a bare "8:00" alike.
    private static func clock(_ raw: String) -> Int? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !text.isEmpty else { return nil }
        var afternoon = false, morning = false
        if text.hasSuffix("pm") {
            afternoon = true
            text.removeLast(2)
        } else if text.hasSuffix("am") {
            morning = true
            text.removeLast(2)
        }
        text = text.trimmingCharacters(in: .whitespaces)
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        var hour = 0, minute = 0
        if parts.count >= 2 {
            hour = Int(parts[0].filter { $0.isNumber }) ?? 0
            minute = Int(parts[1].filter { $0.isNumber }) ?? 0
        } else if let value = Int(text.filter { $0.isNumber }) {
            if value >= 100 { hour = value / 100; minute = value % 100 } else { hour = value }
        } else {
            return nil
        }
        if afternoon, hour < 12 { hour += 12 }
        if morning, hour == 12 { hour = 0 }
        guard (0...24).contains(hour), (0...59).contains(minute) else { return nil }
        let total = hour * 60 + minute
        guard total <= 1_440 else { return nil }
        return total
    }

    /// A date in the plan's order and separator, with an optional time. ISO
    /// dates are accepted whatever the settings say.
    private static func date(_ raw: String, _ file: ParsedFile) -> Date? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        var timeText: String?
        if let split = text.firstIndex(where: { $0 == " " || $0 == "T" }) {
            let dateText = String(text[..<split])
            let rest = String(text[text.index(after: split)...]).trimmingCharacters(in: .whitespaces)
            if !dateText.isEmpty, !rest.isEmpty {
                text = dateText
                timeText = rest
            }
        }
        let separators: [Character] = ["/", "-", "."]
        guard let separator = separators.first(where: { text.contains($0) }) else { return nil }
        let parts = text.split(separator: separator).map(String.init)
        guard parts.count == 3,
              let a = Int(parts[0].trimmingCharacters(in: .whitespaces)),
              let b = Int(parts[1].trimmingCharacters(in: .whitespaces)),
              let c = Int(parts[2].trimmingCharacters(in: .whitespaces)) else { return nil }

        var year: Int, month: Int, day: Int
        if parts[0].count == 4 {
            (year, month, day) = (a, b, c)
        } else {
            switch file.dateOrder {
            case 1:
                (day, month, year) = (a, b, c)
            case 2:
                (year, month, day) = (a, b, c)
            default:
                (month, day, year) = (a, b, c)
            }
        }
        if year < 100 { year += year < 30 ? 2_000 : 1_900 }
        // A day/month pair the chosen order cannot hold is the other order.
        if !(1...12).contains(month), (1...12).contains(day) { swap(&month, &day) }
        guard (1...9_999).contains(year), (1...12).contains(month), (1...31).contains(day),
              day <= daysIn(month, year) else { return nil }

        var minutes = 0
        if let timeText, let value = clock(timeText) { minutes = value }
        return MPPTime.date(year, month, day).addingTimeInterval(Double(minutes) * 60)
    }

    private static func daysIn(_ month: Int, _ year: Int) -> Int {
        if month == 2 { return (year % 4 == 0 && year % 100 != 0) || year % 400 == 0 ? 29 : 28 }
        return [4, 6, 9, 11].contains(month) ? 30 : 31
    }

    /// Working ranges from a record's times: From/To pairs until the fields
    /// run out. "00:00" as an end means midnight.
    private static func workingRanges(_ fields: [String], from start: Int) -> [ClosedRange<Int>] {
        var out: [ClosedRange<Int>] = []
        var i = start
        while i + 1 < fields.count {
            let from = fields[i].trimmingCharacters(in: .whitespacesAndNewlines)
            let to = fields[i + 1].trimmingCharacters(in: .whitespacesAndNewlines)
            i += 2
            guard !from.isEmpty, !to.isEmpty, let a = clock(from), var b = clock(to) else { continue }
            if b <= a { b += 1_440 }
            out.append(a...b)
        }
        return out
    }
}

extension Project {
    /// Read an MPX file, as `MPX.project(from:)` does.
    public init(mpx data: Data) throws {
        self = try MPX.project(from: data)
    }
}
