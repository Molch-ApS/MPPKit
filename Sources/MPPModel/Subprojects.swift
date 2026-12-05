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

extension Project {
    /// The plan with each linked subproject's tasks shown under the task that
    /// inserts it, as Project shows an expanded master: one plan for viewing
    /// and scheduling. `loader` returns the project at a path (the caller
    /// decides where files are found and how they are cached).
    ///
    /// Project keeps each subproject's unique IDs apart by adding an offset to
    /// every task UID: `0x00800000` for the first subproject, then another
    /// `0x00400000` for each. An insertion task read from a file carries its
    /// own offset; one built in code gets the next free one. Links inside the
    /// subproject are remapped with its tasks, and the outline is rebuilt so
    /// the subproject's tasks sit under their insertion task.
    ///
    /// An inserted subproject stays in the result as the summary row above its
    /// tasks. A subproject that is not linked (a static copy) is left alone,
    /// and so are resources and assignments: this is the task network Project
    /// schedules, not a merge of the plans' resource pools.
    public func expandingSubprojects(loader: (String) throws -> Project) rethrows -> Project {
        var result = self
        let insertions = result.tasks.filter { t in
            guard let sp = t.subproject, !sp.external, sp.linked else { return false }
            return !sp.file.isEmpty
        }
        guard !insertions.isEmpty else { return result }

        var used = Set(insertions.compactMap { $0.subproject?.uniqueIDOffset })
        var nextOffset = 0x0080_0000
        func offset(for task: ProjectTask) -> Int {
            if let own = task.subproject?.uniqueIDOffset, own != 0 { return own }
            while used.contains(nextOffset) { nextOffset += 0x0040_0000 }
            let value = nextOffset
            used.insert(value)
            nextOffset += 0x0040_0000
            return value
        }

        var children: [Int: [ProjectTask]] = [:]
        var extraRelations: [Relation] = []
        for insertion in insertions {
            guard let sp = insertion.subproject else { continue }
            var sub = try loader(sp.file)
            sub.normalizeOutline()
            let offset = offset(for: insertion)
            if let i = result.tasks.firstIndex(where: { $0.uid == insertion.uid }) {
                result.tasks[i].subproject?.uniqueIDOffset = offset
            }

            var remap: [Int: Int] = [:]
            for task in sub.tasks where task.uid > 0 { remap[task.uid] = offset + task.uid }
            var rows: [ProjectTask] = []
            for var task in sub.tasks {
                guard let uid = remap[task.uid] else { continue }
                task.uid = uid
                task.outlineLevel = insertion.outlineLevel + max(1, task.outlineLevel)
                task.parentUID = task.parentUID == 0 ? insertion.uid : remap[task.parentUID] ?? insertion.uid
                task.rowID = 0
                rows.append(task)
            }
            children[insertion.uid] = rows
            for relation in sub.relations {
                guard let pred = remap[relation.predUID], let succ = remap[relation.succUID] else { continue }
                extraRelations.append(Relation(predUID: pred, succUID: succ, type: relation.type,
                                               lagDays: relation.lagDays, lagUnits: relation.lagUnits))
            }
        }

        var tasks: [ProjectTask] = []
        for task in result.tasks {
            tasks.append(task)
            tasks.append(contentsOf: children[task.uid] ?? [])
        }
        result.tasks = tasks
        result.relations.append(contentsOf: extraRelations)
        result.normalizeOutline()
        return result
    }
}
