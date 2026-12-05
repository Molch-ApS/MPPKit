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

/// Shared resource pools (roadmap #1146 phase 3).
///
/// A sharer plan keeps the pool's path and reads its resources from the pool;
/// its assignments name those pool resources. Project matches a sharer's local
/// resource to a pool resource by name, so a plan that has been linked to a
/// pool keeps working when the pool's unique ids differ from the ids the
/// sharer last saw.
public extension Project {

    /// This sharer's plan with the pool's resources in place of its own.
    ///
    /// A resource with the same name as one in the pool becomes the pool's
    /// resource and its assignments move to the pool's `uid`. Resources only
    /// the sharer has stay local; a `uid` that would collide with a pool
    /// resource gets a new one. `precedence` decides whose details (Max Units,
    /// calendar, rates, …) a matched resource carries: the pool's when it is
    /// `.pool`, the sharer's when it is `.sharer`. In both cases the resource
    /// keeps the pool's `uid`, because that is the identity the pool owns.
    ///
    /// Task dates and the pool's own assignments are not brought over: this is
    /// the sharer read through the pool, as Project opens a sharer file.
    func sharingResources(from pool: Project,
                          precedence: SharingPrecedence = .pool) -> Project {
        var result = self
        var byName: [String: Resource] = [:]
        for resource in pool.resources where byName[Self.sharingName(resource.name)] == nil {
            byName[Self.sharingName(resource.name)] = resource
        }

        var resources = pool.resources
        var indexByUID: [Int: Int] = [:]
        for (index, resource) in resources.enumerated() { indexByUID[resource.uid] = index }
        var usedUIDs = Set(resources.map(\.uid))
        var nextUID = (usedUIDs.max() ?? 0) + 1
        var resourceUIDs: [Int: Int] = [:]

        for local in self.resources {
            if let pooled = byName[Self.sharingName(local.name)] {
                resourceUIDs[local.uid] = pooled.uid
                if precedence == .sharer, let index = indexByUID[pooled.uid] {
                    // The pool keeps ownership of the row; the sharer supplies
                    // the details Project synchronized into it.
                    var merged = local
                    merged.uid = pooled.uid
                    resources[index] = merged
                }
                continue
            }

            // A resource the pool does not have is local to this plan. Keep
            // its uid unless a pool resource already uses it.
            var localOnly = local
            if local.uid <= 0 || usedUIDs.contains(local.uid) {
                while usedUIDs.contains(nextUID) { nextUID += 1 }
                localOnly.uid = nextUID
                nextUID += 1
            }
            usedUIDs.insert(localOnly.uid)
            resourceUIDs[local.uid] = localOnly.uid
            indexByUID[localOnly.uid] = resources.count
            resources.append(localOnly)
        }

        result.resources = resources
        result.assignments = self.assignments.map { assignment in
            var assignment = assignment
            if let uid = resourceUIDs[assignment.resourceUID] {
                assignment.resourceUID = uid
            }
            return assignment
        }
        return result
    }

    /// The name Project compares when it matches a sharer resource to a pool
    /// resource. Resource names are not case-sensitive in Project.
    private static func sharingName(_ name: String) -> String {
        name.lowercased()
    }
}
