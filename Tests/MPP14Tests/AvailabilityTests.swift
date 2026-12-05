// MPPKit: Microsoft Project (.mpp) files in Swift
// Copyright (C) 2026 Henrik Petersen
//
// This program is free software: you can redistribute it and/or modify it
// under the terms of the GNU Affero General Public License version 3 as
// published by the Free Software Foundation. It is distributed WITHOUT ANY
// WARRANTY; see the LICENSE file for details. https://mppstudio.com
//
// SPDX-License-Identifier: AGPL-3.0-only

import XCTest
import Foundation
@testable import MPPModel
import MPPKit

/// Resource kinds and availability: Project's material label, cost resources,
/// and the Available From/To/Units table, read and written in MPP14 and MSPDI.
/// Checked on Project-saved corpus files, with the field bytes shown.
final class AvailabilityTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private func corpus(_ name: String) throws -> [UInt8] {
        let dir = ProcessInfo.processInfo.environment["MPP_CORPUS"].map { URL(fileURLWithPath: $0) }
            ?? Self.root.appendingPathComponent("Corpus")
        let url = dir.appendingPathComponent(name)
        guard let data = try? Data(contentsOf: url) else {
            throw XCTSkip("no \(name) in \(dir.path) — run Tools/ci/fetch-corpus.sh")
        }
        return [UInt8](data)
    }

    private func template() throws -> [UInt8] {
        [UInt8](try Data(contentsOf: Self.root.appendingPathComponent("Samples/Blank-Template.mpp")))
    }

    /// `mpp14availability.mpp`, resource 2, field 276 (152 bytes):
    /// header count 6 at offset 0, rows at 12, 32, 52, 72, 92 and 112, and
    /// the sentinel 0x14B12AF7 at 132. Rows 0, 3 and 5 have units 0 and mark
    /// gaps; rows 1, 2 and 4 hold 10000, 6000 and 7500 (100%, 60%, 75%).
    /// Their starts are 133689600, 134136000 and 134841600 tenths. The fixed
    /// fields 57/58 at offsets 20/24 hold 2009-06-01 00:00 and
    /// 2009-08-30 23:59, the first period's start and the last one's end.
    func testAvailabilityTableFromAProjectFile() throws {
        let p = try MPP14File(bytes: try corpus("mpp14availability.mpp")).readProject()
        XCTAssertEqual(p.resources.count, 2)
        XCTAssertTrue(p.resources[0].availability.isEmpty, "Resource One has no table")

        let rows = p.resources[1].availability
        XCTAssertEqual(rows.count, 3)
        XCTAssertEqual(rows[0].from, MPPTime.date(2009, 6, 1))
        XCTAssertEqual(rows[0].to, MPPTime.date(2009, 7, 1, 23, 59))
        XCTAssertEqual(rows[0].units, 1, accuracy: 1e-9)
        XCTAssertEqual(rows[1].from, MPPTime.date(2009, 7, 2))
        XCTAssertEqual(rows[1].to, MPPTime.date(2009, 8, 1, 23, 59))
        XCTAssertEqual(rows[1].units, 0.6, accuracy: 1e-9)
        XCTAssertEqual(rows[2].from, MPPTime.date(2009, 8, 20))
        XCTAssertEqual(rows[2].to, MPPTime.date(2009, 8, 30, 23, 59))
        XCTAssertEqual(rows[2].units, 0.75, accuracy: 1e-9)
    }

    /// `mpp14resource.mpp`, resource 4 is Concrete, a material resource whose
    /// Material Label is "ton" (field 299 var data). Its FixedMeta byte 9 is
    /// 0x24 (work bit 0x02 clear), where the work resources' is 0x16; its
    /// Fixed2Meta byte 8 bit 0x10 (cost) is clear.
    func testMaterialResourceAndLabel() throws {
        let p = try MPP14File(bytes: try corpus("mpp14resource.mpp")).readProject()
        let concrete = try XCTUnwrap(p.resource(uid: 4))
        XCTAssertEqual(concrete.type, "material")
        XCTAssertEqual(concrete.materialLabel, "ton")
        XCTAssertEqual(p.resources.filter { $0.type == "work" }.map(\.uid), [1, 2, 3])
    }

    /// The cost lab's Project-saved plan: Travel is a cost resource. Its
    /// Fixed2Meta byte 8 has bit 0x10 set; the Material Label is empty.
    func testCostResourceFromAProjectFile() throws {
        let url = Self.root.appendingPathComponent("Tests/Files/Costs/cost-resource.mpp")
        let p = try MPP14File(bytes: [UInt8](try Data(contentsOf: url))).readProject()
        XCTAssertEqual(p.resources.map(\.name), ["Travel"])
        XCTAssertEqual(p.resources.map(\.type), ["cost"])
        XCTAssertEqual(p.resources[0].materialLabel, "")
    }

    /// The table Project wrote comes back from a file MPPKit writes; an edit
    /// to one row keeps the other rows' dates and units. The unchanged file's
    /// field 276 bytes are kept exactly, as `KeepTests` also checks.
    func testAvailabilityRoundTripAndEdit() throws {
        let original = try corpus("mpp14availability.mpp")
        var p = try MPP14File(bytes: original).readProject()
        let unchanged = try MPP14Writer(template: original).build(p)
        XCTAssertEqual(try vars(unchanged, uid: 2)[276], try vars(original, uid: 2)[276],
                       "an unchanged availability table keeps Project's bytes")

        p.resources[1].availability[1].units = 0.5
        let saved = try MPP14Writer(template: original).build(p)
        let back = try MPP14File(bytes: saved).readProject()
        let rows = try XCTUnwrap(back.resource(uid: 2)).availability
        XCTAssertEqual(rows.map(\.from), p.resources[1].availability.map(\.from))
        XCTAssertEqual(rows.map(\.to), p.resources[1].availability.map(\.to))
        XCTAssertEqual(rows.map(\.units), [1, 0.5, 0.75])
        // 5000 is 50% in Project's f64.
        XCTAssertEqual(Array(try vars(saved, uid: 2)[276]![56..<64]),
                       [0x00, 0x00, 0x00, 0x00, 0x00, 0x88, 0xB3, 0x40])
    }

    /// Material and cost resources built in code round-trip through MPP14,
    /// and the availability table is written on a resource that had none.
    func testKindsAndNewAvailabilityRoundTrip() throws {
        var p = Project(title: "Kinds", start: MPPTime.date(2026, 3, 2, 8))
        p.calendar = ProjectCalendar(name: "Standard")
        p.tasks = [ProjectTask(uid: 1, name: "Work", start: MPPTime.date(2026, 3, 2, 8),
                               finish: MPPTime.date(2026, 3, 2, 17))]
        var steel = Resource(uid: 1, name: "Steel")
        steel.type = "material"
        steel.materialLabel = "ton"
        steel.availability = [
            ResourceAvailability(from: MPPTime.date(2026, 3, 1), to: MPPTime.date(2026, 3, 15, 23, 59), units: 0.5),
            ResourceAvailability(from: MPPTime.date(2026, 3, 20), to: MPPTime.date(2026, 3, 31, 23, 59), units: 1),
        ]
        var licence = Resource(uid: 2, name: "Licence")
        licence.type = "cost"
        p.resources = [steel, licence]
        p.assignments = [Assignment(taskUID: 1, resourceUID: 1, units: 0.5)]

        let saved = try MPP14Writer(template: try template()).build(p)
        let back = try MPP14File(bytes: saved).readProject()
        XCTAssertEqual(back.resources.map(\.type), ["material", "cost"])
        XCTAssertEqual(back.resources[0].materialLabel, "ton")
        XCTAssertEqual(back.resources[0].availability, steel.availability)
        XCTAssertTrue(back.resources[1].availability.isEmpty)
    }

    /// MSPDI writes Project's `Type`, `MaterialLabel`, `IsCostResource` and
    /// `AvailabilityPeriods/AvailableUnits` elements, and reads them back.
    func testMSPDIKindsAndAvailability() throws {
        var p = Project(title: "Kinds", start: MPPTime.date(2026, 3, 2, 8))
        p.calendar = ProjectCalendar(name: "Standard")
        p.tasks = [ProjectTask(uid: 1, name: "Work", start: MPPTime.date(2026, 3, 2, 8),
                               finish: MPPTime.date(2026, 3, 2, 17))]
        var steel = Resource(uid: 1, name: "Steel")
        steel.type = "material"
        steel.materialLabel = "ton"
        steel.availability = [ResourceAvailability(from: MPPTime.date(2026, 3, 2),
                                                   to: MPPTime.date(2026, 3, 6, 23, 59), units: 0.4)]
        var licence = Resource(uid: 2, name: "Licence")
        licence.type = "cost"
        p.resources = [steel, licence]
        p.assignments = [Assignment(taskUID: 1, resourceUID: 1, units: 0.4)]

        let data = MSPDI.data(p)
        let back = try MSPDI.project(from: data)
        XCTAssertEqual(back.resources.map(\.type), ["material", "cost"])
        XCTAssertEqual(back.resources[0].materialLabel, "ton")
        XCTAssertEqual(back.resources[0].availability, steel.availability)

        let root = try XMLTree.parse(data)
        let resources = try XCTUnwrap(root.child("Resources")?.children("Resource"))
        XCTAssertEqual(resources[0]["Type"], "0")
        XCTAssertEqual(resources[0]["MaterialLabel"], "ton")
        XCTAssertEqual(resources[0].child("AvailabilityPeriods")?
            .children("AvailabilityPeriod").first?["AvailableUnits"], "0.40")
        XCTAssertEqual(resources[1]["Type"], "0")
        XCTAssertEqual(resources[1]["IsCostResource"], "1")
    }

    /// Var-data payloads for one resource, field id to bytes.
    private func vars(_ bytes: [UInt8], uid: Int) throws -> [UInt32: [UInt8]] {
        let file = try MPP14File(bytes: bytes)
        let base = "\(MPP.projectStorage)/TBkndRsc"
        let meta = MPP.parseVarMeta(try file.root.stream(path: "\(base)/VarMeta"))
        let data = try file.root.stream(path: "\(base)/Var2Data")
        var out: [UInt32: [UInt8]] = [:]
        for (field, offset) in meta.table[uid] ?? [:] {
            out[field] = MPP.readVar(data, offset: offset)
        }
        return out
    }
}
