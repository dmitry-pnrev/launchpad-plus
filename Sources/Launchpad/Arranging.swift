import SwiftUI

/// The icon being dragged: where it came from, where the pointer is, and where the icon sits relative to it.
struct DragState: Equatable {
    enum Source: Equatable {
        case grid
        case folder(UUID)
    }

    var id: String              // top-level entry id, or the app path when dragging inside a folder
    var source: Source
    var grabOffset: CGSize      // icon center minus pointer
    var iconSize: CGFloat
    let wasEditing: Bool
}

/// The pointer during a drag. Kept apart from the store's other state so that moving the mouse only
/// re-renders the floating icon, never the grid.
@MainActor @Observable
final class DragPointer {
    var location: CGPoint = .zero   // in the "launchpad" coordinate space
    var settling = false            // true while the icon glides into its final slot
}

/// Coordinate space shared by the drag gesture, cell frames and the floating icon.
let launchpadSpace = "launchpad"

extension EnvironmentValues {
    /// Namespace for the folder open/close morph (folder ↔ panel, mini icon ↔ full icon).
    @Entry var launchpadNamespace: Namespace.ID? = nil
}

// MARK: - Drag engine

extension LaunchpadStore {
    static func frameKey(_ id: String, inFolder: Bool) -> String { (inFolder ? "f:" : "g:") + id }

    // Grid cells are uniform. Resolve a slot only when a click or drag needs it,
    // instead of observing every icon as the entire strip moves.
    func cellFrame(_ id: String, inFolder: Bool) -> CGRect? {
        if inFolder { return cellFrames[Self.frameKey(id, inFolder: true)] }
        guard let index = index(of: id), let grid = gridFrame(for: index / perPage) else { return nil }
        return slotRect(in: grid, column: index % gridColumns, row: (index % perPage) / gridColumns)
    }

    private func slotRect(in grid: CGRect, column: Int, row: Int) -> CGRect {
        let width = grid.width / CGFloat(gridColumns), height = grid.height / CGFloat(gridRows)
        return CGRect(x: grid.minX + CGFloat(column) * width, y: grid.minY + CGFloat(row) * height,
                      width: width, height: height)
    }

    /// Center of the icon inside a cell (the label sits below it).
    static func iconCenter(in frame: CGRect, iconSize: CGFloat) -> CGPoint {
        let labelBlock = 7 + iconSize * 0.155 * 1.25
        return CGPoint(x: frame.midX, y: frame.midY - labelBlock / 2)
    }

    func beginDrag(_ id: String, source: DragState.Source, at start: CGPoint, iconSize: CGFloat) {
        guard !locked, drag == nil else { return }
        let inFolder = source != .grid
        let frame = cellFrame(id, inFolder: inFolder) ?? CGRect(origin: start, size: .zero)
        let center = Self.iconCenter(in: frame, iconSize: iconSize)
        folderTargetID = nil
        pointer.location = start
        pointer.settling = false
        drag = DragState(id: id, source: source,
                         grabOffset: CGSize(width: center.x - start.x, height: center.y - start.y), iconSize: iconSize, wasEditing: isEditing)
        if !isEditing { withAnimation(.snappy(duration: 0.25)) { isEditing = true } }
    }

    func updateDrag(to point: CGPoint) {
        guard let current = drag, !pointer.settling else { return }
        pointer.location = point

        switch current.source {
        case .folder(let folderID):
            // Leaving the panel pulls the app out onto the grid and closes the folder, like the original.
            if folderPanelFrame != .zero, !folderPanelFrame.insetBy(dx: -16, dy: -16).contains(point) {
                cancelPending()
                withAnimation(.spring(duration: 0.38, bounce: 0.1)) {
                    removeFromFolder(folderID, app: current.id)
                    closeFolder()
                }
                drag?.source = .grid
                // Closing the folder removes the cell that owns the drag gesture, and SwiftUI then cancels
                // the gesture without calling onEnded: the icon would freeze in mid-air until Launchpad
                // closed. Keep the drag going from window-level mouse events instead.
                followMouseUntilRelease()
                return
            }
            guard let target = hit(point, inFolder: true), target != current.id else { cancelPending(); return }
            schedule("f:\(target)", after: 0.12) { [weak self] in
                withAnimation(.snappy(duration: 0.28)) { self?.moveInFolder(folderID, app: current.id, to: target) }
            }

        case .grid:
            // Rest at a screen edge to flip pages.
            if point.x < 56 || point.x > viewportWidth - 56 {
                let direction = point.x < 56 ? -1 : 1
                schedule("edge\(direction)", after: 0.6, repeats: true) { [weak self] in
                    guard let self else { return }
                    withAnimation(.snappy(duration: 0.32)) { self.goToPage(self.currentPage + direction) }
                }
                return
            }
            // Targets are grid slots, not icons: the slot under the pointer (empty ones included) is where
            // the icon will land. Icons only make room once the pointer rests, so you can pick a place first.
            guard let slot = slot(at: point) else { cancelPending(); clearFolderTarget(); return }
            let occupant = slot.index < entries.count ? entries[slot.index].id : nil
            guard occupant != current.id else { cancelPending(); clearFolderTarget(); return }

            let rx = (point.x - slot.rect.minX) / slot.rect.width
            let ry = (point.y - slot.rect.minY) / slot.rect.height
            let overIcon = rx > 0.25 && rx < 0.75 && ry > 0.08 && ry < 0.7
            if let occupant, overIcon, !current.id.hasPrefix("folder:") {
                // Resting on an icon's face makes (or adds to) a folder.
                schedule("merge:\(occupant)", after: 0.4) { [weak self] in
                    withAnimation(.snappy(duration: 0.22, extraBounce: 0.1)) { self?.folderTargetID = occupant }
                }
            } else {
                clearFolderTarget()
                let index = min(slot.index, entries.count - 1)
                schedule("slot:\(index)", after: 0.22) { [weak self] in
                    withAnimation(.snappy(duration: 0.3)) { self?.moveEntry(current.id, toIndex: index) }
                }
            }
        }
    }

    func endDrag() {
        cancelPending()
        stopFollowingMouse()
        guard let current = drag else { return }
        if !current.wasEditing { isEditing = false }
        var landing = cellFrame(current.id, inFolder: current.source != .grid)
        if current.source == .grid, let target = folderTargetID {
            landing = cellFrame(target, inFolder: false)
            withAnimation(.snappy(duration: 0.3, extraBounce: 0.08)) { merge(current.id, into: target) }
        }
        folderTargetID = nil
        save()

        // Glide the floating icon into its slot, then hand over to the real cell.
        guard let landing else { drag = nil; return }
        let center = Self.iconCenter(in: landing, iconSize: current.iconSize)
        withAnimation(.snappy(duration: 0.2)) {
            pointer.settling = true
            pointer.location = CGPoint(x: center.x - current.grabOffset.width, y: center.y - current.grabOffset.height)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            guard let self, self.pointer.settling else { return }
            self.drag = nil
            self.pointer.settling = false
        }
    }

    func cancelDrag() {
        cancelPending()
        stopFollowingMouse()
        if drag?.wasEditing == false { isEditing = false }
        drag = nil
        pointer.settling = false
        folderTargetID = nil
    }

    // MARK: Helpers

    /// Feeds the drag from the window's own mouse events until the button is released.
    private func followMouseUntilRelease() {
        guard mouseFollower == nil else { return }
        mouseFollower = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDragged, .leftMouseUp]) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self, self.drag != nil, let content = event.window?.contentView else { return }
                // The launchpad space is the full-screen content view with a top-left origin.
                let p = content.convert(event.locationInWindow, from: nil)
                let point = CGPoint(x: p.x, y: content.isFlipped ? p.y : content.bounds.height - p.y)
                if event.type == .leftMouseUp { self.endDrag() } else { self.updateDrag(to: point) }
            }
            return event
        }
    }

    private func stopFollowingMouse() {
        if let mouseFollower { NSEvent.removeMonitor(mouseFollower) }
        mouseFollower = nil
    }

    private func hit(_ point: CGPoint, inFolder: Bool) -> String? {
        let prefix = inFolder ? "f:" : "g:"
        return cellFrames.first { key, frame in
            key.hasPrefix(prefix) && frame.contains(point) && frame.minX >= -1 && frame.maxX <= viewportWidth + 1
        }.map { String($0.key.dropFirst(2)) }
    }

    /// The grid slot under a point on the current page: its index in `entries` and its rectangle.
    /// Points a little outside the grid clamp to the nearest edge slot.
    private func slot(at point: CGPoint) -> (index: Int, rect: CGRect)? {
        guard let grid = gridFrame(for: currentPage), grid.insetBy(dx: -48, dy: -48).contains(point) else { return nil }
        let cellWidth = grid.width / CGFloat(gridColumns), cellHeight = grid.height / CGFloat(gridRows)
        let column = min(max(Int((point.x - grid.minX) / cellWidth), 0), gridColumns - 1)
        let row = min(max(Int((point.y - grid.minY) / cellHeight), 0), gridRows - 1)
        let rect = slotRect(in: grid, column: column, row: row)
        return (currentPage * perPage + row * gridColumns + column, rect)
    }

    private func clearFolderTarget() {
        if folderTargetID != nil { withAnimation(.spring(duration: 0.25)) { folderTargetID = nil } }
    }

    /// Runs `action` once the pointer has rested on the same target for `delay`.
    private func schedule(_ key: String, after delay: TimeInterval, repeats: Bool = false, _ action: @escaping @MainActor () -> Void) {
        guard pendingKey != key else { return }
        cancelPending()
        pendingKey = key
        func arm() {
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.pendingKey == key, self.drag != nil else { return }
                MainActor.assumeIsolated { action() }
                if repeats { arm() } else { self.pendingKey = nil }
            }
            pendingWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        }
        arm()
    }

    private func cancelPending() {
        pendingWork?.cancel()
        pendingWork = nil
        pendingKey = nil
    }
}

// MARK: - View helpers

extension View {
    /// Reports this cell's frame so the drag engine can hit-test it.
    func reportsFrame(_ key: String, to store: LaunchpadStore) -> some View {
        modifier(CellFrameReporter(key: key, store: store))
    }

    /// One recognizer owns the press so small pointer movements cannot fall between tap and drag.
    func arrangeGesture(_ store: LaunchpadStore, id: String, source: DragState.Source,
                        iconSize: CGFloat, activate: @escaping () -> Void) -> some View {
        let threshold: CGFloat = 10
        return simultaneousGesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .named(launchpadSpace))
                .onChanged { value in
                    guard !store.locked, !store.selecting else { return }
                    guard store.drag != nil || hypot(value.translation.width, value.translation.height) >= threshold else { return }
                    let origin = source == .grid ? store.gridFrame(for: 0)?.origin ?? .zero : .zero
                    func screenPoint(_ p: CGPoint) -> CGPoint {
                        CGPoint(x: p.x + origin.x, y: p.y + origin.y)
                    }
                    store.beginDrag(id, source: source, at: screenPoint(value.startLocation), iconSize: iconSize)
                    store.updateDrag(to: screenPoint(value.location))
                }
                .onEnded { value in
                    if let drag = store.drag, !store.pointer.settling {
                        if drag.id == id { store.endDrag() }
                    } else if !store.isEditing && hypot(value.translation.width, value.translation.height) < threshold {
                        activate()
                    }
                }
        )
    }

    /// The classic Launchpad jiggle while arranging.
    func wiggle(_ active: Bool, seed: String) -> some View {
        modifier(Wiggle(active: active, seed: seed))
    }
}

private struct CellFrameReporter: ViewModifier {
    let key: String
    let store: LaunchpadStore
    @State private var last: CellPosition?

    func body(content: Content) -> some View {
        // The occupant can change without moving the slot. A departing cell must
        // not erase the position already reported by a different slot.
        content.onGeometryChange(for: CellPosition.self) {
            CellPosition(key: key, frame: $0.frame(in: .named(launchpadSpace)))
        } action: { new in
            clearPosition()
            last = new
            store.cellFrames[new.key] = new.frame
        }
        .onDisappear { clearPosition() }
    }

    private func clearPosition() {
        if let last, store.cellFrames[last.key] == last.frame { store.cellFrames[last.key] = nil }
    }
}

private struct CellPosition: Equatable {
    let key: String
    let frame: CGRect
}

private struct Wiggle: ViewModifier {
    let active: Bool
    let seed: String

    private struct Pose {
        var angle: Double = 0
        var lift: Double = 0
    }

    func body(content: Content) -> some View {
        // Apple's jiggle: a small tilt (about 1.2°) on a roughly half-second cycle, with a slight vertical
        // bob out of step with it. Each icon gets its own period and direction so the grid never moves in
        // lockstep. Keyframes only drive the transform, so nothing is redrawn while it plays.
        let hash = abs(seed.hashValue)
        let half = 0.23 + Double(hash % 7) * 0.008          // 0.23 to 0.28 s per swing
        let tilt = (hash % 2 == 0 ? 1.0 : -1.0) * 1.2
        let bob = 0.6
        // When inactive the animator rests at the initial (upright) pose, without changing view identity.
        content.keyframeAnimator(initialValue: Pose(), repeating: active) { view, pose in
            view
                .rotationEffect(.degrees(pose.angle))
                .offset(y: pose.lift)
        } keyframes: { _ in
            KeyframeTrack(\.angle) {
                CubicKeyframe(tilt, duration: half / 2)
                CubicKeyframe(-tilt, duration: half)
                CubicKeyframe(0, duration: half / 2)
            }
            KeyframeTrack(\.lift) {
                CubicKeyframe(-bob, duration: half * 0.75)
                CubicKeyframe(bob, duration: half)
                CubicKeyframe(0, duration: half * 0.25)
            }
        }
    }
}

/// The lifted icon that follows the pointer.
struct DragGhost: View {
    let store: LaunchpadStore
    let drag: DragState

    var body: some View {
        let pointer = store.pointer
        let center = CGPoint(x: pointer.location.x + drag.grabOffset.width, y: pointer.location.y + drag.grabOffset.height)
        Group {
            if drag.id.hasPrefix("folder:"), let folder = store.entries.lazy.compactMap(\.folder).first(where: { "folder:" + $0.id.uuidString == drag.id }) {
                FolderIcon(store: store, folder: folder, size: drag.iconSize, matched: false)
            } else {
                Image(nsImage: IconCache.shared.icon(for: drag.id))
                    .resizable()
                    .interpolation(.high)
                    .frame(width: drag.iconSize, height: drag.iconSize)
            }
        }
        .scaleEffect(pointer.settling ? 1 : 1.1)
        .position(center)
        .allowsHitTesting(false)
    }
}
