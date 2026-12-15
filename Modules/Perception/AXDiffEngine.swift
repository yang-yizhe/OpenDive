import CoreGraphics
import Foundation

/// Computes stable node ids and minimal ADDED / REMOVED / MODIFIED diffs
/// between consecutive AX snapshots.
public actor AXDiffEngine {
    private var previous: [AXElementSnapshot] = []
    private var previousAppKey: String?
    private var nextID = 1

    public init() {}

    public func reset() {
        previous = []
        previousAppKey = nil
    }

    public func process(
        nodes: [AXElementSnapshot],
        appName: String,
        bundleID: String,
        windowTitle: String,
        windowFrame: CGRect,
        viewportSize: CGSize,
        forceFull: Bool = false
    ) -> AXDiffPayload {
        let appKey = "\(bundleID)|\(appName)"
        let appChanged = previousAppKey != appKey
        let fullReset = forceFull || appChanged
        if fullReset {
            previous = []
        }
        let isFirstSnapshot = fullReset || previous.isEmpty
        let old = previous
        let new = nodes.map { snapshot in
            AXElementSnapshot(
                id: 0,
                role: snapshot.role,
                title: snapshot.title,
                value: snapshot.value,
                identifier: snapshot.identifier,
                frame: snapshot.frame,
                isInteractable: snapshot.isInteractable,
                isSecure: snapshot.isSecure,
                isEnabled: snapshot.isEnabled,
                element: snapshot.element
            )
        }

        var usedOld = Set<Int>()
        var matches: [Int: Int] = [:]

        // Pass 1: identical semantic signature. A unique match is retained even
        // when the element scrolled far away; duplicates match by proximity.
        for (newIndex, newNode) in new.enumerated() {
            let candidates = old.indices.filter { index in
                !usedOld.contains(index) && old[index].signatureKey == newNode.signatureKey
            }
            guard !candidates.isEmpty else { continue }
            let best: Int
            if candidates.count == 1 {
                best = candidates[0]
            } else {
                best = candidates.min { lhs, rhs in
                    centerDistance(old[lhs].frame, newNode.frame) < centerDistance(old[rhs].frame, newNode.frame)
                } ?? candidates[0]
            }
            matches[newIndex] = best
            usedOld.insert(best)
        }

        // Pass 2: same role and nearly the same geometry, or same non-empty
        // identifier. This retains the id when a label/value changes, producing
        // a MODIFIED diff instead of REMOVED+ADDED noise.
        for (newIndex, newNode) in new.enumerated() where matches[newIndex] == nil {
            let candidates = old.indices.filter { index in
                guard !usedOld.contains(index) else { return false }
                let oldNode = old[index]
                guard oldNode.role == newNode.role else { return false }
                if !oldNode.identifier.isEmpty, oldNode.identifier == newNode.identifier {
                    return true
                }
                return geometriesOverlap(oldNode.frame, newNode.frame)
            }
            guard let best = candidates.min(by: { lhs, rhs in
                centerDistance(old[lhs].frame, newNode.frame) < centerDistance(old[rhs].frame, newNode.frame)
            }) else {
                continue
            }
            matches[newIndex] = best
            usedOld.insert(best)
        }

        var assigned: [Int: AXElementSnapshot] = [:]
        var entries: [AXDiffEntry] = []

        for (newIndex, newNode) in new.enumerated() {
            if let oldIndex = matches[newIndex] {
                let oldNode = old[oldIndex]
                let assignedNode = newNode.replacingID(oldNode.id)
                assigned[oldNode.id] = assignedNode
                let semanticChanged = !semanticallyEqual(oldNode, assignedNode)
                let frameChanged = !framesEqual(oldNode.frame, assignedNode.frame)
                if semanticChanged || frameChanged {
                    entries.append(AXDiffEntry(kind: .modified, snapshot: assignedNode))
                }
            } else {
                let id = nextID
                nextID += 1
                let assignedNode = newNode.replacingID(id)
                assigned[id] = assignedNode
                entries.append(AXDiffEntry(kind: .added, snapshot: assignedNode))
            }
        }

        let removedNodes = old.indices
            .filter { !usedOld.contains($0) }
            .map { old[$0] }
        for removed in removedNodes {
            entries.append(AXDiffEntry(kind: .removed, snapshot: removed))
        }

        // Pure vertical scroll noise: all frame-only modifications that keep
        // their semantic content and size share the same y shift and no x shift.
        let frameOnlyPairs = old.indices.compactMap { oldIndex -> (AXElementSnapshot, AXElementSnapshot)? in
            guard usedOld.contains(oldIndex),
                  let newIndex = matches.first(where: { $0.value == oldIndex })?.key
            else {
                return nil
            }
            let oldNode = old[oldIndex]
            let newNode = new[newIndex].replacingID(oldNode.id)
            guard semanticallyEqual(oldNode, newNode),
                  framesEqualSize(oldNode.frame, newNode.frame),
                  !framesEqual(oldNode.frame, newNode.frame)
            else {
                return nil
            }
            return (oldNode, newNode)
        }

        var didSuppressScrollShift = false
        if frameOnlyPairs.count >= 2 {
            let baseDY = frameOnlyPairs[0].1.frame.minY - frameOnlyPairs[0].0.frame.minY
            let uniform = frameOnlyPairs.allSatisfy { pair in
                let dx = pair.1.frame.minX - pair.0.frame.minX
                let dy = pair.1.frame.minY - pair.0.frame.minY
                return abs(dx) <= 1 && abs(dy - baseDY) <= 2
            }
            if uniform, abs(baseDY) > 1 {
                let suppressedIDs = Set(frameOnlyPairs.map { $0.1.id })
                entries.removeAll { entry in
                    entry.kind == .modified && suppressedIDs.contains(entry.snapshot.id)
                }
                didSuppressScrollShift = true
            }
        }

        let order: [AXDiffKind: Int] = [.added: 0, .modified: 1, .removed: 2]
        entries.sort { lhs, rhs in
            let left = order[lhs.kind] ?? 3
            let right = order[rhs.kind] ?? 3
            if left != right { return left < right }
            return lhs.snapshot.id < rhs.snapshot.id
        }

        previous = assigned.values.sorted { $0.id < $1.id }
        previousAppKey = appKey

        return AXDiffPayload(
            status: .ok,
            appName: appName,
            bundleID: bundleID,
            windowTitle: windowTitle,
            windowFrame: windowFrame,
            viewportSize: viewportSize,
            entries: entries,
            nodeMap: assigned,
            activeNodeCount: assigned.count,
            didSuppressScrollShift: didSuppressScrollShift,
            isFirstSnapshot: isFirstSnapshot,
            privacyBlocked: false
        )
    }

    // MARK: - Matching helpers

    private func signatureKey(_ snapshot: AXElementSnapshot) -> String {
        snapshot.signatureKey
    }

    private func center(_ rect: CGRect) -> CGPoint {
        CGPoint(x: rect.midX, y: rect.midY)
    }

    private func centerDistance(_ lhs: CGRect, _ rhs: CGRect) -> CGFloat {
        let a = center(lhs)
        let b = center(rhs)
        return hypot(a.x - b.x, a.y - b.y)
    }

    private func geometriesOverlap(_ lhs: CGRect, _ rhs: CGRect) -> Bool {
        if centerDistance(lhs, rhs) <= 28 {
            return true
        }
        let intersection = lhs.intersection(rhs)
        guard !intersection.isNull, intersection.width > 0, intersection.height > 0 else {
            return false
        }
        let intersectionArea = intersection.width * intersection.height
        let unionArea = lhs.width * lhs.height + rhs.width * rhs.height - intersectionArea
        guard unionArea > 0 else { return false }
        return intersectionArea / unionArea >= 0.35
    }

    private func semanticallyEqual(_ lhs: AXElementSnapshot, _ rhs: AXElementSnapshot) -> Bool {
        lhs.role == rhs.role
            && lhs.title == rhs.title
            && lhs.value == rhs.value
            && lhs.identifier == rhs.identifier
            && lhs.isSecure == rhs.isSecure
            && lhs.isEnabled == rhs.isEnabled
    }

    private func framesEqual(_ lhs: CGRect, _ rhs: CGRect) -> Bool {
        abs(lhs.minX - rhs.minX) <= 0.5
            && abs(lhs.minY - rhs.minY) <= 0.5
            && abs(lhs.width - rhs.width) <= 0.5
            && abs(lhs.height - rhs.height) <= 0.5
    }

    private func framesEqualSize(_ lhs: CGRect, _ rhs: CGRect) -> Bool {
        abs(lhs.width - rhs.width) <= 0.5 && abs(lhs.height - rhs.height) <= 0.5
    }
}

extension AXElementSnapshot {
    fileprivate var signatureKey: String {
        "\(role)|\(title)|\(value)|\(identifier)|\(isSecure ? 1 : 0)|\(isEnabled ? 1 : 0)"
    }

    fileprivate func replacingID(_ id: Int) -> AXElementSnapshot {
        AXElementSnapshot(
            id: id,
            role: role,
            title: title,
            value: value,
            identifier: identifier,
            frame: frame,
            isInteractable: isInteractable,
            isSecure: isSecure,
            isEnabled: isEnabled,
            element: element
        )
    }
}
