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
@testable import MPP14
@testable import MPPModel
import MPPKit

/// Display on Timeline (#1140): Project keeps it in the Gantt view's timeline
/// data, not in the task's record.
final class TimelineTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private func corpus(_ name: String) throws -> URL? {
        let dir = ProcessInfo.processInfo.environment["MPP_CORPUS"].map { URL(fileURLWithPath: $0) }
            ?? Self.root.appendingPathComponent("Corpus")
        let url = dir.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    private func sample(_ name: String) -> URL {
        Self.root.appendingPathComponent("Samples/\(name).mpp")
    }

    /// The timeline XML Project saved in the corpus, and its empty `<tskSet>`:
    /// `   214/CV_iew` Var2Data field 47, at offset 108168, is
    /// `<TLViewData …><tskSet><t … uid="4294967295" … onTL="0"/></tskSet>…`.
    func testCorpusTimelineDataIsRead() throws {
        guard let url = try corpus("mpp14timephasedsegmentsmanualoffsets.mpp") else {
            throw XCTSkip("no mpp14timephasedsegmentsmanualoffsets.mpp in Corpus")
        }
        let bytes = [UInt8](try Data(contentsOf: url))
        let file = try MPP14File(bytes: bytes)
        let project = try file.readProject()
        XCTAssertFalse(project.tasks.contains(where: \.displayOnTimeline))

        let meta = try file.root.stream(path: "   214/CV_iew/VarMeta")
        let data = try file.root.stream(path: "   214/CV_iew/Var2Data")
        let entry = try XCTUnwrap(MPP.parseVarMeta(meta).entries.first { $0.field & 0xFFFF == 47 })
        XCTAssertEqual(entry.offset, 108_168)
        let xml = MPP.decodeUnicode(MPP.readVar(data, offset: entry.offset))
        XCTAssertTrue(xml.hasPrefix("<TLViewData"))
        XCTAssertTrue(xml.contains("<tskSet><t id=\"{00000000-0000-0000-0000-000000000000}\""
                                    + " uid=\"4294967295\" uidSrc=\"0\" onTL=\"0\""))
    }

    /// The corpus file saved over itself with a task put on its timeline: the
    /// flag comes back from the view's data, and only that task.
    func testCorpusTimelineFlagWritesAndReadsBack() throws {
        guard let url = try corpus("mpp14timephasedsegmentsmanualoffsets.mpp") else {
            throw XCTSkip("no mpp14timephasedsegmentsmanualoffsets.mpp in Corpus")
        }
        let bytes = [UInt8](try Data(contentsOf: url))
        var project = try MPP14File(bytes: bytes).readProject()
        let uid = try XCTUnwrap(project.tasks.first { !$0.summary }?.uid)
        let index = try XCTUnwrap(project.tasks.firstIndex { $0.uid == uid })
        project.tasks[index].displayOnTimeline = true

        let written = try MPP14Writer(template: bytes).build(project)
        let back = try MPP14File(bytes: written).readProject()
        XCTAssertEqual(back.task(uid: uid)?.displayOnTimeline, true)
        XCTAssertEqual(back.tasks.filter(\.displayOnTimeline).map(\.uid), [uid])

        let xml = try timelineXML(in: written)
        XCTAssertTrue(xml.contains("uid=\"\(uid)\" uidSrc=\"0\" onTL=\"1\""), xml)
    }

    /// Writing a template with timeline data, then taking a task off again:
    /// the entry goes, as Project would leave no task on the timeline.
    func testTimelineFlagTogglesBothWays() throws {
        let template = [UInt8](try Data(contentsOf: sample("Blank-Template")))
        var project = try MPP14File(bytes: template).readProject()
        let uids = project.tasks.map(\.uid)
        XCTAssertEqual(uids.count, 3)
        project.tasks[0].displayOnTimeline = true
        project.tasks[2].displayOnTimeline = true

        var written = try MPP14Writer(template: template).build(project)
        var back = try MPP14File(bytes: written).readProject()
        XCTAssertEqual(back.tasks.filter(\.displayOnTimeline).map(\.uid), [uids[0], uids[2]])
        XCTAssertTrue(try timelineXML(in: written).contains("uid=\"\(uids[0])\" uidSrc=\"0\" onTL=\"1\""))

        project.tasks[0].displayOnTimeline = false
        written = try MPP14Writer(template: template).build(project)
        back = try MPP14File(bytes: written).readProject()
        XCTAssertEqual(back.tasks.filter(\.displayOnTimeline).map(\.uid), [uids[2]])
        XCTAssertFalse(try timelineXML(in: written).contains("uid=\"\(uids[0])\""))
    }

    /// The timeline tree itself: a task already listed keeps its bar format
    /// when it goes on, a milestone goes into `<mlSet>`, and taking a task off
    /// removes its entry.
    func testTimelineXMLKeepsExistingEntriesAndUsesTheMilestoneSet() throws {
        let xml = "<TLViewData><mlSet><m id=\"{0}\" uid=\"4294967295\" uidSrc=\"0\" onTL=\"0\""
            + " fmt=\"2\" x=\"0\" y=\"20\" top=\"0\" barid=\"4294967295\"/></mlSet>"
            + "<tskSet><t id=\"{0}\" uid=\"4294967295\" uidSrc=\"0\" onTL=\"0\" fmt=\"0\""
            + " ch=\"4294967295\" barid=\"4294967295\"/>"
            + "<t id=\"{1}\" uid=\"7\" uidSrc=\"0\" onTL=\"0\" fmt=\"3\" ch=\"9\" barid=\"8\"/>"
            + "</tskSet></TLViewData>"
        var task = ProjectTask(uid: 7, name: "Task")
        var milestone = ProjectTask(uid: 8, name: "Milestone")
        milestone.durationDays = 0
        milestone.milestone = true
        task.displayOnTimeline = true
        milestone.displayOnTimeline = true

        let updated = try XCTUnwrap(MPP14Timeline.updated(xml, tasks: [task, milestone]))
        XCTAssertTrue(updated.contains("uid=\"7\" uidSrc=\"0\" onTL=\"1\" fmt=\"3\" ch=\"9\" barid=\"8\""), updated)
        XCTAssertTrue(updated.contains("<m id=") && updated.contains("uid=\"8\" uidSrc=\"0\" onTL=\"1\""), updated)
        XCTAssertFalse(updated.contains("fmt=\"0\" ch=\"4294967295\" barid=\"4294967295\"/><t id=\"{1}\""
                                        + " uid=\"7\" uidSrc=\"0\" onTL=\"0\""), updated)

        task.displayOnTimeline = false
        let off = try XCTUnwrap(MPP14Timeline.updated(updated, tasks: [task, milestone]))
        XCTAssertFalse(off.contains("uid=\"7\""), off)
        XCTAssertTrue(off.contains("uid=\"8\""), off)
    }

    /// A milestone built in code goes into the Timeline view's milestone set
    /// and comes back on the timeline.
    func testMilestoneOnTimelineRoundTrips() throws {
        let template = [UInt8](try Data(contentsOf: sample("Blank-Template")))
        var project = Project(title: "Milestone timeline", start: MPPTime.date(2026, 3, 2, 8))
        var task = ProjectTask(uid: 1, name: "Work")
        task.durationDays = 2
        var milestone = ProjectTask(uid: 2, name: "Go-live")
        milestone.durationDays = 0
        milestone.milestone = true
        milestone.displayOnTimeline = true
        project.tasks = [task, milestone]
        try Scheduler.schedule(&project)

        let written = try MPP14Writer(template: template).build(project)
        let back = try MPP14File(bytes: written).readProject()
        XCTAssertEqual(back.tasks.filter(\.displayOnTimeline).map(\.uid), [2])
        let xml = try timelineXML(in: written)
        XCTAssertTrue(xml.contains("<mlSet><m id="), xml)
        XCTAssertTrue(xml.contains("uid=\"2\" uidSrc=\"0\" onTL=\"1\""), xml)
    }

    /// MSPDI carries the same flag as `<DisplayOnTimeline>` on the task.
    func testMSPDICarriesTheFlag() throws {
        var project = Project(title: "Timeline", start: MPPTime.date(2026, 3, 2, 8))
        project.calendar = ProjectCalendar(name: "Standard")
        project.tasks = [
            ProjectTask(uid: 1, name: "On the timeline"),
            ProjectTask(uid: 2, name: "Off the timeline"),
        ]
        project.tasks[0].displayOnTimeline = true

        let data = MSPDI.data(project)
        let root = try XMLTree.parse(data)
        let tasks = try XCTUnwrap(root.child("Tasks")?.children("Task"))
        XCTAssertEqual(tasks[0]["DisplayOnTimeline"], "1")
        XCTAssertEqual(tasks[1]["DisplayOnTimeline"], "0")

        let back = try MSPDI.project(from: data)
        XCTAssertEqual(back.tasks.map(\.displayOnTimeline), [true, false])
    }

    /// The current `   214/CV_iew` timeline value of a written file.
    private func timelineXML(in bytes: [UInt8]) throws -> String {
        let file = try MPP14File(bytes: bytes)
        let meta = try file.root.stream(path: "   214/CV_iew/VarMeta")
        let data = try file.root.stream(path: "   214/CV_iew/Var2Data")
        let entry = try XCTUnwrap(MPP.parseVarMeta(meta).entries.first { $0.field & 0xFFFF == 47 })
        return MPP.decodeUnicode(MPP.readVar(data, offset: entry.offset))
    }
}
