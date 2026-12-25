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
import MPPCFB
import MPPModel

/// Reads the formats before MPP14: Project 2007 (MPP12) and Project
/// 2000–2003 (MPP9).
///
/// They share MPP14's compound-file layout. The differences are the project
/// storage name, where the field maps live (the project `Props` stream, not
/// each table's), the fact that every field is in one fixed block, and MPP9's
/// one-byte var-data field ids. Record offsets still come from the file's own
/// field map and flags from its own meta bitmap, so nothing is hard-coded to a
/// Project build.
struct LegacyReader {
    let file: MPP14File

    init(file: MPP14File) { self.file = file }

    private var root: CFBStorage { file.root }
    private var props: MPP.PropsStream { file.props }
    private var isMPP9: Bool { file.format == .mpp9 }
    private var storage: String { isMPP9 ? MPP.mpp9Storage : MPP.mpp12Storage }
    private var viewStorage: String { isMPP9 ? MPP.mpp9ViewStorage : MPP.mpp12ViewStorage }
    private var minutesPerDay: Int {
        guard let v = props.u32(MPP.PropsKey.minutesPerDay), v > 0, v <= 1_440 else { return 480 }
        return Int(v)
    }
    private var tenthsPerDay: Double { Double(minutesPerDay * 10) }

    /// Tenths of a minute to project days, rounded to four places.
    private func days(_ tenths: Int32) -> Double {
        (Double(tenths) / tenthsPerDay * 10_000).rounded() / 10_000
    }

    // MARK: - One entity table

    /// A task, resource, assignment or calendar table: its field map, fixed
    /// records and var-data entries.
    final class Table {
        let fieldMap: [UInt32: MPP.FieldItem]
        let bitIndex: [UInt32: MPP.MetaBit]
        var records: [[UInt8]] = []
        var metas: [[UInt8]] = []
        /// Fixed2 records; only calendars use them, for the calendar GUID.
        var records2: [[UInt8]] = []
        var varTable: [Int: [UInt32: Int]] = [:]
        var varData: [UInt8] = []

        init(root: CFBStorage, storage: String, fieldMapData: [UInt8],
             legacyFields: [UInt8: UInt32]?, metaSize: Int? = nil,
             secondMetaSize: Int? = nil) {
            let items = MPP.parseFieldMap(fieldMapData)
            var fm: [UInt32: MPP.FieldItem] = [:]
            for item in items where item.inFixed && fm[item.nativeID] == nil { fm[item.nativeID] = item }
            self.fieldMap = fm
            self.bitIndex = MPP.metaBits(items)

            // MPP12/MPP9 keep every field in FixedData, so the bitmap is one
            // bit per field map entry. Calendar rows are the one place where a
            // nine-entry map still carries a ten-byte item.
            let size = metaSize ?? MPP.legacyMetaItemSize(entryCount: items.count)
            if let meta = try? root.stream(path: "\(storage)/FixedMeta"),
               let data = try? root.stream(path: "\(storage)/FixedData"),
               let parsed = try? MPP.parseFixedMeta(meta, itemSize: size) {
                metas = MPP.declaredItems(parsed)
                records = MPP.splitFixedData(data, metaItems: metas)
            }
            if let secondMetaSize,
               let meta2 = try? root.stream(path: "\(storage)/Fixed2Meta"),
               let data2 = try? root.stream(path: "\(storage)/Fixed2Data"),
               let parsed2 = try? MPP.parseFixedMetaAuto(meta2, defaultItemSize: secondMetaSize) {
                records2 = MPP.splitFixedData(data2, metaItems: MPP.declaredItems(parsed2))
            }
            if let vm = try? root.stream(path: "\(storage)/VarMeta"),
               let vd = try? root.stream(path: "\(storage)/Var2Data") {
                varTable = MPP.parseVarMeta(vm, legacyFields: legacyFields).table
                varData = vd
            }
        }

        func u32(_ i: Int, _ id: UInt32) -> UInt32? {
            guard let it = fieldMap[id], i < records.count else { return nil }
            return BinaryReader(records[i]).u32(at: it.offset)
        }
        func i32(_ i: Int, _ id: UInt32) -> Int32? {
            guard let it = fieldMap[id], i < records.count else { return nil }
            return BinaryReader(records[i]).i32(at: it.offset)
        }
        func u16(_ i: Int, _ id: UInt32) -> UInt16? {
            guard let it = fieldMap[id], i < records.count else { return nil }
            return BinaryReader(records[i]).u16(at: it.offset)
        }
        func f64(_ i: Int, _ id: UInt32) -> Double? {
            guard let it = fieldMap[id], i < records.count else { return nil }
            return BinaryReader(records[i]).f64(at: it.offset)?.fromFile
        }
        func timestamp(_ i: Int, _ id: UInt32) -> Date? {
            guard let it = fieldMap[id], i < records.count else { return nil }
            return MPP.decodeTimestamp(records[i], offset: it.offset)
        }
        /// A boolean whose value is the meta bit the field map gives it.
        func flag(_ i: Int, _ id: UInt32) -> Bool {
            guard let idx = bitIndex[id], i < metas.count else { return false }
            return (MPP.metaBit(meta: metas[i], meta2: [], idx) ?? 0) != 0
        }
        func flag(_ i: Int, _ id: UInt32, default fallback: Bool) -> Bool {
            bitIndex[id] == nil ? fallback : flag(i, id)
        }

        func varBytes(_ uid: Int, _ id: UInt32) -> [UInt8]? {
            guard let off = varTable[uid]?[id] else { return nil }
            return MPP.readVar(varData, offset: off)
        }
        func text(_ uid: Int, _ id: UInt32) -> String {
            guard let raw = varBytes(uid, id), !raw.isEmpty else { return "" }
            return MPP.decodeUnicode(raw)
        }
    }

    private func fieldMapData(_ key: UInt32) -> [UInt8] {
        props[key] ?? []
    }

    private func legacyFields(_ kind: MPP.LegacyFieldKind) -> [UInt8: UInt32]? {
        guard isMPP9 else { return nil }
        switch kind {
        case .task: return MPP.LegacyField.task
        case .resource: return MPP.LegacyField.resource
        case .assignment: return MPP.LegacyField.assignment
        case .calendar: return MPP.LegacyField.calendar
        }
    }

    private func table(_ kind: MPP.LegacyFieldKind) -> Table {
        let (name, key) = kind.storageAndKey
        return Table(root: root, storage: "\(storage)/\(name)",
                     fieldMapData: fieldMapData(key),
                     legacyFields: legacyFields(kind),
                     metaSize: kind == .calendar ? 10 : nil,
                     secondMetaSize: kind == .calendar ? 9 : nil)
    }

    // MARK: - Reading

    func readProject() throws -> Project {
        let calendars = readCalendars()
        let tasks = readTasks(calendarNames: calendars.names)
        let resources = readResources()
        let (assignments, splits) = readAssignments()
        let relations = readRelations()

        let start = props[MPP.PropsKey.projectStartDate].flatMap {
            MPP.decodeTimestamp($0, offset: 0)
        } ?? tasks.compactMap { $0.start }.min() ?? Date()

        var project = Project(title: props.text(MPP.PropsKey.title) ?? "Project", start: start)
        project.finish = props[MPP.PropsKey.projectFinishDate].flatMap {
            MPP.decodeTimestamp($0, offset: 0)
        }
        project.levelFrom = props[MPP.PropsKey.levelFrom].flatMap { MPP.decodeTimestamp($0, offset: 0) }
        project.levelTo = props[MPP.PropsKey.levelTo].flatMap { MPP.decodeTimestamp($0, offset: 0) }
        project.tasks = tasks
        for i in project.tasks.indices where !project.tasks[i].manual {
            if let gaps = splits[project.tasks[i].uid] { project.tasks[i].splits = gaps }
        }
        project.resources = resources
        project.renumberRepeatedUIDs()
        let taskUIDs = Set(tasks.map(\.uid))
        project.assignments = assignments
        project.dropStrayAssignments()
        project.relations = relations.filter {
            taskUIDs.contains($0.predUID) && taskUIDs.contains($0.succUID)
        }
        project.calendar = calendars.standard
        project.calendars = calendars.base
        project.resourceCalendars = calendars.resource.map { cal in
            var cal = cal
            if cal.name.isEmpty, let r = resources.first(where: { $0.uid == cal.resourceUID }) {
                cal.name = r.name
            }
            return cal
        }
        project.defaultCalendar = props.text(MPP.PropsKey.defaultCalendarName)
        project.currencySymbol = props.text(MPP.PropsKey.currencySymbol)
        project.currencyCode = props.text(MPP.PropsKey.currencyCode)

        project.minutesPerDay = minutesPerDay
        project.inferSplitGaps()
        if let v = props.u32(MPP.PropsKey.minutesPerWeek), v > 0 { project.minutesPerWeek = Int(v) }
        if let raw = props[MPP.PropsKey.daysPerMonth], let v = BinaryReader(raw).u16(at: 0), v > 0 {
            project.daysPerMonth = Int(v)
        }
        if let raw = props[MPP.PropsKey.defaultStartTime], let v = BinaryReader(raw).u16(at: 0) {
            project.defaultStartTime = Int(v) / 10
        }
        if let raw = props[MPP.PropsKey.defaultFinishTime], let v = BinaryReader(raw).u16(at: 0) {
            project.defaultFinishTime = Int(v) / 10
        }
        if let raw = props[MPP.PropsKey.statusDate],
           let u = BinaryReader(raw).u32(at: 0), u != 0xFFFF_FFFF {
            project.statusDate = MPP.decodeTimestamp(raw, offset: 0)
        }
        if let raw = props[MPP.PropsKey.splitInProgressTasks], let v = BinaryReader(raw).u16(at: 0) {
            project.splitsInProgressTasks = v != 0
        }
        OptionItems.read(props, view: root.streamIfPresent(path: "\(viewStorage)/Props").map(MPP.parseProps),
                         into: &project)
        MPP14File.applyDocumentProperties(to: &project, root: root)
        // Baselines are not read from MPP12/MPP9 yet: their var ids and
        // baseline numbering differ from MPP14's.
        return project
    }

    // MARK: - Tasks

    private func readTasks(calendarNames: [Int: String]) -> [ProjectTask] {
        let k = table(.task)
        var out: [ProjectTask] = []
        for i in 0..<k.records.count {
            if i < k.metas.count, let flags = BinaryReader(k.metas[i]).u32(at: 0), flags & 0x02 != 0 { continue }
            guard let uid = k.u32(i, MPP.TaskField.uniqueID), uid != 0, uid < 0xFFFF_0000 else { continue }
            guard let start = k.timestamp(i, MPP.TaskField.start),
                  let finish = k.timestamp(i, MPP.TaskField.finish) else { continue }

            let tenths = k.i32(i, MPP.TaskField.duration) ?? 0
            let unitsWord = k.u16(i, MPP.TaskField.actualDurationUnits) ?? 0
            let unitCode = unitsWord & ~MPP.estimatedFlag
            let constraintName = k.u16(i, MPP.TaskField.constraintType)
                .flatMap { MPP.constraintTypes[$0] }

            var task = ProjectTask(uid: Int(uid), name: k.text(Int(uid), MPP.TaskField.name),
                                   start: start, finish: finish)
            task.rowID = Int(k.u32(i, MPP.TaskField.id) ?? 0)
            task.durationDays = days(tenths)
            task.outlineLevel = Int(k.u16(i, MPP.TaskField.outlineLevel) ?? 1)
            task.parentUID = Int(k.u32(i, MPP.TaskField.parentUID) ?? 0)
            task.summary = k.flag(i, MPP.TaskField.summary)
            task.milestone = k.flag(i, MPP.TaskField.milestone)
            task.durationUnits = MPP.unitCodes[unitCode] ?? "d"
            task.estimated = (unitsWord & MPP.estimatedFlag) != 0
            if let raw = k.varBytes(Int(uid), MPP.TaskField.notes), !raw.isEmpty {
                task.notes = MPP14File.decodeRTFNotes(raw)
            }
            let wbs = k.text(Int(uid), MPP.TaskField.wbs)
            task.wbs = wbs.isEmpty ? nil : wbs
            task.constraint = (constraintName == "ASAP") ? nil : constraintName
            if task.constraint != nil {
                task.constraintDate = k.timestamp(i, MPP.TaskField.constraintDate)
            }
            task.deadline = k.timestamp(i, MPP.TaskField.deadline)
            task.percentComplete = Int(k.u16(i, MPP.TaskField.percentComplete) ?? 0)
            task.lateStart = k.timestamp(i, MPP.TaskField.lateStart)
            task.lateFinish = k.timestamp(i, MPP.TaskField.lateFinish)
            task.earlyStart = k.timestamp(i, MPP.TaskField.earlyStart)
            task.earlyFinish = k.timestamp(i, MPP.TaskField.earlyFinish)
            task.actualStart = k.timestamp(i, MPP.TaskField.actualStart)
            task.actualFinish = k.timestamp(i, MPP.TaskField.actualFinish)
            task.workHours = Self.hours(k.f64(i, MPP.TaskField.work))
            task.priority = Int(k.u16(i, MPP.TaskField.priority) ?? 500)
            task.active = k.flag(i, MPP.TaskField.active, default: true)
            task.levelingDelay = Double(k.u32(i, MPP.TaskField.levelingDelay) ?? 0) / 10
            task.levelingDelayUnits = k.u16(i, MPP.TaskField.levelingDelayUnits)
                .flatMap { MPP.unitCodes[$0] } ?? "ed"
            task.levelingCanSplit = k.flag(i, MPP.TaskField.levelingCanSplit, default: true)
            task.levelAssignments = k.flag(i, MPP.TaskField.levelAssignments, default: true)
            task.taskType = k.u16(i, MPP.TaskField.taskType)
                .flatMap { MPP.taskTypes[$0] } ?? "fixed_units"
            task.effortDriven = k.flag(i, MPP.TaskField.effortDriven)
            task.fixedCost = (k.f64(i, MPP.TaskField.fixedCost) ?? 0) / 100
            task.fixedCostAccrual = MPP.accrual(k.u16(i, MPP.TaskField.fixedCostAccrual))
            task.cost = (k.f64(i, MPP.TaskField.cost) ?? 0) / 100
            task.actualCost = (k.f64(i, MPP.TaskField.actualCost) ?? 0) / 100
            task.created = k.timestamp(i, MPP.TaskField.created)
            if let cal = k.i32(i, MPP.TaskField.calendarUniqueID), cal > 0 {
                task.calendar = calendarNames[Int(cal)]
            }
            readCustomFields(k, uid: Int(uid),
                             text: &task.text, numbers: &task.numbers,
                             dates: &task.dateFields, flags: &task.flags)
            for (index, id) in MPP.CustomField.flag.enumerated() where task.flags[index + 1] == nil {
                if k.flag(i, id) { task.flags[index + 1] = true }
            }
            out.append(task)
        }
        return out.sorted { ($0.rowID, $0.uid) < ($1.rowID, $1.uid) }
    }

    /// Work doubles are thousandths of a minute: 60 000 to the hour.
    static func hours(_ raw: Double?) -> Double {
        guard let raw, raw > 0 else { return 0 }
        return (raw / (MPP.workScale * 60) * 10_000).rounded() / 10_000
    }

    // MARK: - Resources

    private func readResources() -> [Resource] {
        let k = table(.resource)
        var out: [Resource] = []
        for i in 0..<k.records.count {
            guard let uid = k.u32(i, MPP.ResourceField.uniqueID), uid != 0, uid < 0xFFFF_0000 else { continue }
            let name = k.text(Int(uid), MPP.ResourceField.name)
            if name.isEmpty { continue }

            var r = Resource(uid: Int(uid), name: name)
            r.rowID = Int(k.u32(i, MPP.ResourceField.id) ?? 0)
            r.initials = k.text(Int(uid), MPP.ResourceField.initials)
            r.email = k.text(Int(uid), MPP.ResourceField.emailAddress)
            let units = (k.f64(i, MPP.ResourceField.maxUnits) ?? MPP.percentScale) / MPP.percentScale
            r.maxUnits = (units * 10_000).rounded() / 10_000
            if let cal = k.i32(i, MPP.ResourceField.calendarUID), cal > 0 { r.calendarUID = Int(cal) }
            // MPP12/MPP9 keep the type flags in var data, not the fixed record.
            // Their bit 0x40 is the material flag (work resources carry 0x06 or
            // 0x0e), where MPP14 writes a plain 8 in field 70.
            let legacyFlags = k.varBytes(Int(uid), 85).flatMap { BinaryReader($0).u32(at: 0) }
            if let legacyFlags {
                if legacyFlags & 0x40 != 0 { r.type = "material" }
            } else if k.u32(i, MPP.ResourceField.typeFlags) == 8 {
                r.type = "material"
            }
            r.canLevel = k.flag(i, MPP.ResourceField.canLevel, default: true)
            r.costRateTables = Self.readCostRateTables(k, i: i, uid: Int(uid))
            r.accrueAt = MPP.accrual(k.u16(i, MPP.ResourceField.accrueAt))
            r.cost = (k.f64(i, MPP.ResourceField.cost) ?? 0) / 100
            r.actualCost = (k.f64(i, MPP.ResourceField.actualCost) ?? 0) / 100
            readCustomFields(k, uid: Int(uid), resource: true,
                             text: &r.text, numbers: &r.numbers,
                             dates: &r.dateFields, flags: &r.flags)
            for (index, id) in MPP.ResourceCustomField.flag.enumerated() where r.flags[index + 1] == nil {
                if k.flag(i, id) { r.flags[index + 1] = true }
            }
            out.append(r)
        }
        return out.sorted { ($0.rowID, $0.uid) < ($1.rowID, $1.uid) }
    }

    /// Cost rate tables A to E from var data, falling back on the resource's own
    /// rate fields. MPP12 and MPP9 store table A's rates in var data too.
    static func readCostRateTables(_ k: Table, i: Int, uid: Int) -> [[PayRate]] {
        let R = MPP.ResourceField.self
        var tables = R.costRateTables.map { k.varBytes(uid, $0).map(MPP.payRates) ?? [] }
        if tables[0].isEmpty, let std = k.f64(i, R.standardRate) {
            tables[0] = [PayRate(standardPerHour: std, overtimePerHour: k.f64(i, R.overtimeRate) ?? 0,
                                 costPerUse: (k.f64(i, R.costPerUse) ?? 0) / 100)]
        }
        let paid = tables.contains { $0.contains { $0.standardPerHour != 0 || $0.costPerUse != 0 } }
        return paid ? tables : []
    }

    // MARK: - Custom fields

    private func readCustomFields(_ k: Table, uid: Int, resource: Bool = false,
                                  text: inout [Int: String],
                                  numbers: inout [Int: Double],
                                  dates: inout [Int: Date],
                                  flags: inout [Int: Bool]) {
        let ids = resource
            ? (MPP.ResourceCustomField.text, MPP.ResourceCustomField.number,
               MPP.ResourceCustomField.date, MPP.ResourceCustomField.flag)
            : (MPP.CustomField.text, MPP.CustomField.number, MPP.CustomField.date, MPP.CustomField.flag)
        for (index, id) in ids.0.enumerated() {
            guard let raw = k.varBytes(uid, id), !raw.isEmpty else { continue }
            text[index + 1] = MPP.decodeUnicode(raw)
        }
        for (index, id) in ids.1.enumerated() {
            guard let raw = k.varBytes(uid, id), raw.count >= 8,
                  let v = BinaryReader(raw).f64(at: 0)?.fromFile else { continue }
            numbers[index + 1] = v
        }
        for (index, id) in ids.2.enumerated() {
            guard let raw = k.varBytes(uid, id) else { continue }
            if let d = MPP.decodeTimestamp(raw, offset: 0) { dates[index + 1] = d }
        }
        for (index, id) in ids.3.enumerated() {
            guard let raw = k.varBytes(uid, id) else { continue }
            if let v = BinaryReader(raw).i32(at: 0) { flags[index + 1] = v != 0 }
        }
    }

    // MARK: - Assignments

    private func readAssignments() -> ([Assignment], [Int: [TaskSplit]]) {
        let k = table(.assignment)
        var out: [Assignment] = []
        var splits: [Int: [TaskSplit]] = [:]
        for i in 0..<k.records.count {
            guard let taskUID = k.u32(i, MPP.AssignmentField.taskUniqueID),
                  let resourceUID = k.i32(i, MPP.AssignmentField.resourceUniqueID) else { continue }
            if taskUID != 0, splits[Int(taskUID)] == nil,
               let auid = k.u32(i, MPP.AssignmentField.uniqueID),
               let planned = k.varBytes(Int(auid), MPP.AssignmentField.plannedWork) {
                let done = k.varBytes(Int(auid), MPP.AssignmentField.actualWorkData)
                    .map(MPP.actualWorkMinutes) ?? 0
                let gaps = MPP.splitGaps(planned, done: done)
                if !gaps.isEmpty { splits[Int(taskUID)] = gaps }
            }
            if taskUID == 0 || resourceUID <= 0 { continue }
            var a = Assignment(taskUID: Int(taskUID), resourceUID: Int(resourceUID))
            let units = k.f64(i, MPP.AssignmentField.units)
            a.units = ((units ?? MPP.percentScale) / MPP.percentScale * 10_000).rounded() / 10_000
            a.workHours = Self.hours(k.f64(i, MPP.AssignmentField.work))
            a.levelingDelay = Double(k.u32(i, MPP.AssignmentField.levelingDelay) ?? 0) / 10
            a.start = k.timestamp(i, MPP.AssignmentField.start)
            a.finish = k.timestamp(i, MPP.AssignmentField.finish)
            a.costRateTable = min(4, Int(k.u16(i, MPP.AssignmentField.costRateTable) ?? 0))
            a.cost = (k.f64(i, MPP.AssignmentField.cost) ?? 0) / 100
            a.actualCost = (k.f64(i, MPP.AssignmentField.actualCost) ?? 0) / 100
            if let auid = k.u32(i, MPP.AssignmentField.uniqueID) {
                a.uid = Int(auid)
                if let raw = k.varBytes(Int(auid), MPP.AssignmentField.overtimeWork),
                   let minutes = BinaryReader(raw).f64(at: 0)?.fromFile {
                    a.overtimeWork = minutes / 60_000
                }
            }
            out.append(a)
        }
        return (out, splits)
    }

    // MARK: - Relations

    private func readRelations() -> [Relation] {
        let base = "\(storage)/TBkndCons"
        guard let metaRaw = try? root.stream(path: "\(base)/FixedMeta"),
              let dataRaw = try? root.stream(path: "\(base)/FixedData"),
              let parsed = try? MPP.parseFixedMetaAuto(metaRaw, defaultItemSize: MPP.relationMetaSize)
        else { return [] }
        let metas = MPP.declaredItems(parsed)
        var out: [Relation] = []
        var seen = Set<[UInt32]>()
        for (meta, rec) in zip(metas, MPP.splitFixedData(dataRaw, metaItems: metas)) {
            guard BinaryReader(meta).u16(at: 0) == 0 else { continue }
            guard rec.count >= 20 else { continue }
            let r = BinaryReader(rec)
            guard let pred = r.u32(at: 4), let succ = r.u32(at: 8), pred != 0, succ != 0, pred != succ,
                  seen.insert([pred, succ]).inserted else { continue }
            let kind = r.u16(at: 12).flatMap { MPP.relationTypes[$0] } ?? "FS"
            // Older files put the lag units before the lag, as 2010-era MPP14
            // files do.
            let lag = r.i32(at: 16) ?? 0
            let units = r.u16(at: 14).flatMap { MPP.unitCodes[$0] } ?? "d"
            let value = units.hasSuffix("%") ? Double(lag) / 10_000 : days(lag)
            out.append(Relation(predUID: Int(pred), succUID: Int(succ), type: kind,
                                lagDays: value, lagUnits: units))
        }
        return out
    }

    // MARK: - Calendars

    struct ReadCalendars {
        var standard: ProjectCalendar?
        var base: [ProjectCalendar] = []
        var resource: [ProjectCalendar] = []
        var names: [Int: String] = [:]
    }

    private func readCalendars() -> ReadCalendars {
        let table: Table = self.table(.calendar)
        var out = ReadCalendars()
        let defaultName = props.text(MPP.PropsKey.defaultCalendarName) ?? "Standard"
        for (i, row) in table.records.enumerated() {
            guard let rec = Self.calendarValues(row) else { continue }
            let uid = rec.uid
            var cal = ProjectCalendar()
            cal.uid = uid
            cal.name = table.payload(uid: uid, field: MPP.CalendarVar.name).map(MPP.decodeUnicode) ?? ""
            if i < table.records2.count { cal.guid = Array(table.records2[i].prefix(16)) }
            if let blob = table.payload(uid: uid, field: MPP.CalendarVar.data) {
                let decoded = Self.calendarData(blob, legacy: isMPP9)
                cal.week = decoded.week
                cal.exceptions = decoded.exceptions
                cal.workWeeks = decoded.workWeeks
            }
            if rec.base == nil && rec.resource == nil {
                out.names[uid] = cal.name
                if out.standard == nil && cal.name == defaultName {
                    out.standard = cal
                } else {
                    out.base.append(cal)
                }
            } else {
                cal.resourceUID = rec.resource
                cal.baseCalendarUID = rec.base
                out.resource.append(cal)
            }
        }
        return out
    }

    /// The three dwords of a calendar row: uid, base uid, resource uid, `-1`
    /// or 0 where not applicable. MPP12 and MPP9 keep them in that order; MPP9
    /// sometimes leaves extra bytes after them, so only the first three count.
    private static func calendarValues(_ rec: [UInt8]) -> (uid: Int, base: Int?, resource: Int?)? {
        guard rec.count >= 12 else { return nil }
        let r = BinaryReader(rec)
        guard let uid = r.i32(at: 0), let b = r.i32(at: 4), let c = r.i32(at: 8), uid > 0 else { return nil }
        return (Int(uid), b > 0 ? Int(b) : nil, c > 0 ? Int(c) : nil)
    }

    /// Working weeks and exceptions. MPP12 writes the MPP14 blob byte for byte.
    /// MPP9 writes the same seven day blocks after a four-byte header; its
    /// edit-days blobs (a calendar whose days were changed one at a time) use a
    /// different, property-bag layout that is not decoded here.
    private static func calendarData(_ blob: [UInt8], legacy: Bool) -> CalendarData.Decoded {
        // MPP12's blob is MPP14's, byte for byte. Only MPP9 needs the header
        // probe (and falls back to the default week for edit-days blobs).
        if !legacy { return CalendarData.parse(blob) }
        func looksLikeWeek(_ start: Int) -> Bool {
            guard blob.count >= start + 420 else { return false }
            let r = BinaryReader(blob)
            var found = false
            for block in 0..<7 {
                let base = start + block * 60
                guard let type = r.u16(at: base), let count = r.u16(at: base + 2) else { return false }
                if type > 1 || count > 5 { return false }
                if count > 0 { found = true }
            }
            return found
        }
        if looksLikeWeek(0) { return CalendarData.parse(blob) }
        if looksLikeWeek(4) { return CalendarData.parse(Array(blob.dropFirst(4))) }
        return CalendarData.Decoded(week: [:], exceptions: [])
    }
}

extension MPP {
    enum LegacyFieldKind {
        case task, resource, assignment, calendar

        var storageAndKey: (String, UInt32) {
            switch self {
            case .task: return ("TBkndTask", LegacyPropsKey.taskFieldMap)
            case .resource: return ("TBkndRsc", LegacyPropsKey.resourceFieldMap)
            case .assignment: return ("TBkndAssn", LegacyPropsKey.assignmentFieldMap)
            case .calendar: return ("TBkndCal", LegacyPropsKey.calendarFieldMap)
            }
        }
    }
}

extension LegacyReader.Table {
    func payload(uid: Int, field: UInt32) -> [UInt8]? {
        varBytes(uid, field)
    }
}
