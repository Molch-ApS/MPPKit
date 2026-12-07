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

/// Views and tables (#1140): which views a plan offers, what each shows and
/// the tables' columns.
///
/// Views live in `   214/CV_iew`, tables in `   214/CTable`, beside the Gantt
/// data the timeline is read from. Each fixed block is a run of plain records:
///
/// - a view record is 138 bytes (`Corpus/mpp14enterprise.mpp` CV_iew has 25 of
///   them, 3450 bytes; `mpp14timephasedsegmentsmanualoffsets.mpp` 6, 828
///   bytes). Its `u32` id at +0 is the view's uid; its UTF-16 name at +4 is at
///   most 84 bytes and marks the menu key with `&` (`&Gantt Chart`). The `u16`
///   at +112 is the view's kind — 1 Gantt Chart, 13 Calendar, 14 Task Usage,
///   15 Resource Usage, 16 Timeline, 7 Resource Sheet in those files — and the
///   GUID at +120 is the view's own.
/// - a table record is 230 bytes (`mpp14enterprise.mpp` CTable has 28, 6440
///   bytes). Its `u32` id at +0, name at +4, `u16` at +108 (0 task, 1 resource
///   — the column records' field class follows it) and GUID at +214.
///
/// Each view's detailed state is a `Props` value in `CV_iew` Var2Data field 6,
/// keyed by the view uid: key `0x2240_002A` is the full name without the menu
/// `&` (`Gantt Chart with Timeline`), `0x2240_000A` the table it shows
/// (`&Entry`), and `0x2240_0009` the view options, whose `u16` at +20 is the
/// screen Project draws (2 Gantt Chart, 15 Timeline, 18 Task Entry, 20 Gantt
/// Chart with Timeline). Project 2010 numbers some of these differently: 16 is
/// Resource Allocation (not Team Planner), 19 Gantt Chart with Timeline (not
/// Resource Allocation) and 20 is not used — `mpp14timephased2.mpp` is such a
/// file. The sample files' names, kinds and tables agree with the fixed
/// records; the screen code is unambiguous in them except 15, which Project
/// 2010 files use both for Timeline (`mpp14timephased2.mpp`) and for Task
/// Entry (`mpp14enterprise.mpp`).
///
/// A table's columns are `CTable` Var2Data field 6, keyed by the table id: a
/// 12-byte header (table id, `u16` column count − 1 at +4) then 115 bytes per
/// column. In a column record the `u32` field id is at +0, the width in
/// characters a `u8` at +4, the alignment a `u8` at +7 (0 left, 1 centre, 2
/// right; 0x20 also wraps the text) and a UTF-16 heading, when the file stores
/// one, from +13. `mpp14columns.mpp` table 1 is 12 + 252 × 115 = 28 992 bytes;
/// its columns are Project's whole task field list.
enum MPP14Views {
    static let storage = MPP.mpp14ViewStorage
    static let viewStorage = "\(storage)/CV_iew"
    static let tableStorage = "\(storage)/CTable"

    static let viewRecordSize = 138
    static let tableRecordSize = 230
    /// Where the fixed view record holds its kind.
    static let viewKindOffset = 112
    /// Where a view's definition holds its table name and screen.
    static let viewDefinitionField: UInt32 = 6
    static let viewScreenKey: UInt32 = 0x2240_0009
    static let viewNameKey: UInt32 = 0x2240_002a
    static let viewTableKey: UInt32 = 0x2240_000a
    static let viewScreenOffset = 20
    /// Where a table's fixed record says whether its rows are tasks or
    /// resources.
    static let tableKindOffset = 108
    /// A table's column records: header, then 115 bytes each.
    static let tableHeaderSize = 12
    static let tableColumnSize = 115
    static let tableColumnsField: UInt32 = 6

    static func read(root: CFBStorage, version: Int?) -> (views: [ProjectView], tables: [ProjectTable]) {
        let fixed = fixedViews(root)
        let definitions = viewDefinitions(root)
        let tables = tables(root)
        let tableNames = Set(tables.map(\.name))
        // A split view's definition names the view in its top pane rather than
        // a table: Gantt Chart with Timeline and Task Entry both say
        // "Gantt Chart". That view's own table is the one shown, so link it
        // once every name is known.
        typealias Entry = (id: Int, name: String, kind: UInt16, screen: UInt16?, tableRef: String?)
        var entries: [Entry] = []
        for id in Set(fixed.keys).union(definitions.keys).sorted() {
            let record = fixed[id]
            let definition = definitions[id]
            let name = definition?.name ?? nonEmpty(record?.name ?? "") ?? ""
            guard !name.isEmpty else { continue }
            entries.append((id, name, record?.kind ?? 0, definition?.screen, definition?.table))
        }
        var tableOf: [String: String] = [:]
        for entry in entries {
            if let ref = entry.tableRef, tableNames.contains(ref) { tableOf[entry.name] = ref }
        }
        var pending = entries.filter { $0.tableRef != nil && tableOf[$0.name] == nil }
        while !pending.isEmpty {
            var next: [Entry] = []
            for entry in pending {
                if let ref = entry.tableRef, let table = tableOf[ref] {
                    tableOf[entry.name] = table
                } else {
                    next.append(entry)
                }
            }
            if next.count == pending.count { break }
            pending = next
        }
        let views = entries.map {
            ProjectView(name: $0.name,
                        kind: $0.kind == 0 ? nil : ProjectView.Kind(code: $0.kind),
                        screenType: screenType($0.screen, version: version),
                        table: tableOf[$0.name])
        }
        return (views, tables)
    }

    // MARK: - Views

    private struct FixedView {
        let id: Int
        let name: String
        let kind: UInt16
    }

    private struct ViewDefinition {
        let name: String?
        let table: String?
        let screen: UInt16?
    }

    private static func fixedViews(_ root: CFBStorage) -> [Int: FixedView] {
        guard let data = try? root.stream(path: "\(viewStorage)/FixedData") else { return [:] }
        var out: [Int: FixedView] = [:]
        for record in records(data, size: viewRecordSize) {
            let r = BinaryReader(record)
            guard let id = r.u32(at: 0).map(Int.init), id != 0, out[id] == nil else { continue }
            out[id] = FixedView(id: id,
                                name: clean(text(record, at: 4, max: 84)),
                                kind: r.u16(at: viewKindOffset) ?? 0)
        }
        return out
    }

    private static func viewDefinitions(_ root: CFBStorage) -> [Int: ViewDefinition] {
        guard let meta = try? root.stream(path: "\(viewStorage)/VarMeta"),
              let data = try? root.stream(path: "\(viewStorage)/Var2Data") else { return [:] }
        var out: [Int: ViewDefinition] = [:]
        for entry in MPP.parseVarMeta(meta).entries
        where entry.field & 0xFFFF == viewDefinitionField {
            let raw = MPP.readVar(data, offset: entry.offset)
            guard raw.count >= 16 else { continue }
            let props = MPP.parseProps(raw)
            let name = props.values[viewNameKey].map { clean(MPP.decodeUnicode($0)) }.flatMap(nonEmpty)
            let table = props.values[viewTableKey].map { clean(MPP.decodeUnicode($0)) }.flatMap(nonEmpty)
            let screen = props.values[viewScreenKey].flatMap {
                $0.count >= viewScreenOffset + 2 ? BinaryReader($0).u16(at: viewScreenOffset) : nil
            }
            out[entry.uid] = ViewDefinition(name: name, table: table, screen: screen)
        }
        return out
    }

    /// The screen a view definition's own code names. Codes up to 15 are the
    /// same in every MPP14 file; Project 2010 numbered 16 and 19 differently
    /// from 2013 on. A code this reader has not seen is left out rather than
    /// guessed.
    private static func screenType(_ code: UInt16?, version: Int?) -> ProjectView.ScreenType? {
        guard let code else { return nil }
        let old = (version ?? 16) <= 14
        switch code {
        case 1: return .calendar
        case 2: return .ganttChart
        case 3: return .networkDiagram
        case 4: return .relationshipDiagram
        case 5: return .taskForm
        case 6: return .taskDetailsForm
        case 7: return .taskNameForm
        case 8: return .taskSheet
        case 9: return .resourceForm
        case 10: return .resourceNameForm
        case 11: return .resourceSheet
        case 12: return .resourceGraph
        case 13: return .taskUsage
        case 14: return .resourceUsage
        case 15: return .timeline
        case 16: return old ? .resourceAllocation : .teamPlanner
        case 18: return .taskEntry
        case 19: return old ? .ganttChartWithTimeline : .resourceAllocation
        case 20: return .ganttChartWithTimeline
        case 21: return .detailGantt
        case 22: return .levelingGantt
        case 23: return .multipleBaselinesGantt
        case 24: return .barRollup
        case 25: return .milestoneDateRollup
        case 26: return .milestoneRollup
        case 27: return .trackingGantt
        case 28: return .descriptiveNetworkDiagram
        default: return nil
        }
    }

    // MARK: - Tables

    private static func tables(_ root: CFBStorage) -> [ProjectTable] {
        guard let data = try? root.stream(path: "\(tableStorage)/FixedData") else { return [] }
        let columns = tableColumns(root)
        var out: [ProjectTable] = []
        for record in records(data, size: tableRecordSize) {
            let r = BinaryReader(record)
            guard let id = r.u32(at: 0).map(Int.init), id != 0 else { continue }
            let name = clean(text(record, at: 4, max: 84))
            guard !name.isEmpty else { continue }
            let tableColumns = columns[id] ?? []
            let flag = r.u16(at: tableKindOffset) ?? 0
            let kind: ProjectTable.Kind
            if flag == 1 {
                kind = .resource
            } else if flag == 0 {
                kind = .task
            } else if let first = tableColumns.first,
                      first.field >> 16 == UInt32(MPP.FieldClass.resource) {
                kind = .resource
            } else {
                kind = .task
            }
            out.append(ProjectTable(name: name, kind: kind, columns: tableColumns))
        }
        return out
    }

    private static func tableColumns(_ root: CFBStorage) -> [Int: [ProjectTable.Column]] {
        guard let meta = try? root.stream(path: "\(tableStorage)/VarMeta"),
              let data = try? root.stream(path: "\(tableStorage)/Var2Data") else { return [:] }
        var out: [Int: [ProjectTable.Column]] = [:]
        for entry in MPP.parseVarMeta(meta).entries
        where entry.field & 0xFFFF == tableColumnsField {
            let blob = MPP.readVar(data, offset: entry.offset)
            guard blob.count >= tableHeaderSize,
                  let last = BinaryReader(blob).u16(at: 4) else { continue }
            let declared = Int(last) + 1
            let fit = (blob.count - tableHeaderSize) / tableColumnSize
            let count = min(declared, max(0, fit))
            var columns: [ProjectTable.Column] = []
            columns.reserveCapacity(count)
            for i in 0..<count {
                let at = tableHeaderSize + i * tableColumnSize
                let record = Array(blob[at..<at + tableColumnSize])
                let r = BinaryReader(record)
                guard let field = r.u32(at: 0), field != 0, field != UInt32.max else { continue }
                let title = nonEmpty(text(record, at: 13, max: tableColumnSize - 13))
                columns.append(ProjectTable.Column(
                    field: field,
                    width: Int(record[4]),
                    title: title,
                    alignment: ProjectTable.Column.Alignment(rawValue: Int(record[7] & 0x03)) ?? .left))
            }
            out[entry.uid] = columns
        }
        return out
    }

    // MARK: - Bytes

    /// Fixed blocks are plain records with no length field of their own.
    private static func records(_ data: [UInt8], size: Int) -> [[UInt8]] {
        guard size > 0, data.count >= size else { return [] }
        return stride(from: 0, to: data.count - size + 1, by: size).map {
            Array(data[$0..<$0 + size])
        }
    }

    private static func text(_ bytes: [UInt8], at: Int, max: Int) -> String {
        guard at >= 0, at < bytes.count, max > 0 else { return "" }
        return MPP.decodeUnicode(Array(bytes[at..<min(bytes.count, at + max)]))
    }

    /// Project marks the menu key with `&`; the view or table is shown without
    /// it (`&Entry` is Entry). A doubled `&&` is a literal ampersand.
    private static func clean(_ text: String) -> String {
        var out = ""
        var iterator = text.makeIterator()
        while let character = iterator.next() {
            guard character == "&" else {
                out.append(character)
                continue
            }
            guard let next = iterator.next() else { break }
            out.append(next == "&" ? "&" : next)
        }
        return out
    }

    private static func nonEmpty(_ text: String) -> String? {
        text.isEmpty ? nil : text
    }
}
