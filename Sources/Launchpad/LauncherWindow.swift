import AppKit
import SwiftUI
import Carbon.HIToolbox
import UniformTypeIdentifiers

final class LauncherPanel: NSPanel {
    weak var store: LaunchpadStore?
    private var selectingClick = false

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown || event.type == .rightMouseDown {
            store?.gridClip?.syncHitTesting()
        }
        if event.type == .leftMouseDown {
            if store?.drag != nil { store?.cancelDrag() }
            selectingClick = false
            if event.modifierFlags.contains(.command), let store, store.isShown,
               !store.showingList, store.openFolderID == nil, !store.showingOrganizer,
               store.tabDraft == nil, store.drag == nil, let contentView {
                let location = contentView.convert(event.locationInWindow, from: nil)
                let point = CGPoint(x: location.x, y: contentView.isFlipped ? location.y : contentView.bounds.height - location.y)
                if let entry = store.page(store.currentPage).first(where: {
                    store.cellFrame($0.id, inFolder: false)?.contains(point) == true
                }) {
                    selectingClick = true
                    store.mark(entry)
                    return
                }
            }
        }
        if selectingClick && event.type == .leftMouseDragged { return }
        if selectingClick && event.type == .leftMouseUp { selectingClick = false; return }
        // The original cell can disappear during reordering or a page/folder change.
        // Keep forwarding events to SwiftUI so its press recognizer also resets.
        if (event.type == .leftMouseDragged || event.type == .leftMouseUp),
           let store, store.drag != nil, let contentView {
            let p = contentView.convert(event.locationInWindow, from: nil)
            let point = CGPoint(x: p.x, y: contentView.isFlipped ? p.y : contentView.bounds.height - p.y)
            if event.type == .leftMouseUp { store.endDrag(at: point) }
            else { store.updateDrag(to: point) }
        }
        super.sendEvent(event)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

/// Owns the full-screen launcher window: showing, hiding, and keyboard / scroll handling.
@MainActor
final class LauncherController {
    let store: LaunchpadStore
    private let panel: LauncherPanel
    private var monitors: [Any] = []
    private var swipeAccum: CGFloat = 0
    private var swipeAxisHorizontal: Bool?
    private var lastWheelPage: TimeInterval = 0
    private var lastWheelDirection = 0
    private var swipeVelocity: CGFloat = 0
    private var lastSample: TimeInterval = 0
    private var hiding = false
    private var optionJiggle = false

    var isVisible: Bool { panel.isVisible && !hiding }

    init(store: LaunchpadStore) {
        self.store = store
        panel = LauncherPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
                              backing: .buffered, defer: false)
        panel.store = store
        // Sit just under the Dock so it stays visible, like the original Launchpad.
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) - 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none

        panel.contentView = Self.blurredHost(LaunchpadView(store: store))

        store.animatePage = { [weak self] page in self?.settle(on: page) }
        store.dismiss = { [weak self] in self?.hide() }
        store.chooseApps = { [weak self] in self?.chooseApps() }
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    func toggle() { isVisible ? hide() : show() }

    /// Sizes the window and the grid for a screen. Called on open and whenever displays change.
    private func fit(to screen: NSScreen) {
        panel.setFrame(screen.frame, display: true)
        // The menu bar auto-hides while open, so only the camera notch (if any) limits the top.
        // Measure the Dock before our presentation options hide it, and keep at least that much room.
        let dock = max(screen.visibleFrame.minY - screen.frame.minY, store.screenInsets.bottom)
        store.screenInsets = EdgeInsets(top: screen.safeAreaInsets.top, leading: 0, bottom: dock, trailing: 0)
        let grid = GridLayout.fittingGrid(size: screen.frame.size, insets: store.screenInsets)
        store.setGrid(columns: grid.columns, rows: grid.rows)
    }

    @objc private func screensChanged() {
        guard isVisible else { return }
        let screen = panel.screen ?? NSScreen.main ?? NSScreen.screens[0]
        fit(to: screen)
    }

    /// SwiftUI content over a frosted-glass blur of whatever is on screen behind the window.
    private static func blurredHost(_ view: some View) -> NSView {
        let blur = ClearGlassView()
        let host = NSHostingView(rootView: view)
        host.translatesAutoresizingMaskIntoConstraints = false
        host.sizingOptions = []
        blur.addSubview(host)
        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo: blur.leadingAnchor),
            host.trailingAnchor.constraint(equalTo: blur.trailingAnchor),
            host.topAnchor.constraint(equalTo: blur.topAnchor),
            host.bottomAnchor.constraint(equalTo: blur.bottomAnchor),
        ])
        return blur
    }

    func show() {
        hiding = false
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main ?? NSScreen.screens[0]
        store.screenInsets = EdgeInsets()
        fit(to: screen)

        store.query = ""
        store.openFolderID = nil
        store.showingOrganizer = false
        store.clearUndo()
        resetSwipe()
        lastWheelDirection = 0
        store.swipeOffset = 0
        store.refreshRunning()
        store.refreshInBackground()

        panel.alphaValue = 0
        NSApp.activate()
        // macOS only lets the menu bar hide together with the Dock; the Dock still slides up on hover.
        NSApp.presentationOptions = [.autoHideMenuBar, .autoHideDock]
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(nil) // keep the search field idle until the user types
        DispatchQueue.main.async { [panel] in (panel.contentView as? ClearGlassView)?.stripTint() }
        installMonitors()
        withAnimation(.snappy(duration: 0.3)) { store.isShown = true }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            panel.animator().alphaValue = 1
        }
    }

    private weak var attachedSettings: NSWindow?

    func presentSettings(_ window: NSWindow) {
        NSApp.activate()
        if isVisible && window.parent !== panel {
            // Keep the settings above the elevated launcher, on its display.
            if !window.isVisible {
                window.setFrameOrigin(NSPoint(x: panel.frame.midX - window.frame.width / 2,
                                              y: panel.frame.midY - window.frame.height / 2))
            }
            window.level = panel.level
            panel.addChildWindow(window, ordered: .above)
            attachedSettings = window
        }
        window.makeKeyAndOrderFront(nil)
    }

    func detachSettings() {
        guard let window = attachedSettings else { return }
        if window.parent === panel { panel.removeChildWindow(window) }
        window.level = .normal
        attachedSettings = nil
        if isVisible && NSApp.isActive { panel.makeKey() }
    }

    func hide() {
        guard panel.isVisible, !hiding else { return }
        hiding = true
        detachSettings()
        stopPagingFrames()
        removeMonitors()
        store.tabDraft = nil
        store.cancelDrag()
        store.cancelSelection()
        if store.showHidden { store.toggleHidden() }
        store.isEditing = false
        store.closeFolder()
        withAnimation(.easeIn(duration: 0.16)) { store.isShown = false }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.16
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.hiding else { return }
                self.panel.orderOut(nil)
                NSApp.presentationOptions = []
                self.hiding = false
                if NSApp.isActive && !NSApp.windows.contains(where: { $0.isVisible && $0 !== self.panel && $0.level == .normal }) {
                    NSApp.hide(nil) // return focus to the previous app
                }
            }
        })
    }

    /// "Add Application…": pick apps from anywhere on disk to put on the grid.
    private func chooseApps() {
        let open = NSOpenPanel()
        open.message = ui("Select apps to add to Launchpad Plus", "Выберите приложения для добавления в Launchpad Plus")
        open.prompt = ui("Add", "Добавить")
        open.allowedContentTypes = [.applicationBundle]
        open.allowsMultipleSelection = true
        open.treatsFilePackagesAsDirectories = false
        open.directoryURL = URL(fileURLWithPath: NSHomeDirectory() + "/Downloads")
        open.level = NSWindow.Level(rawValue: panel.level.rawValue + 1) // above the full-screen launcher
        open.begin { [weak self] response in
            guard response == .OK, let self else { return }
            withAnimation(.spring(duration: 0.35)) { _ = self.store.addApps(open.urls) }
        }
    }

    // MARK: Event handling

    private func installMonitors() {
        removeMonitors()
        monitors.append(NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.panel else { return event }
            return self.handleKey(event) ? nil : event
        } as Any)
        // Holding Option jiggles the icons, like the original Launchpad.
        monitors.append(NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            guard let self, event.window === self.panel, !self.store.locked, !self.store.editingFolderName, !self.store.selecting else { return event }
            let option = event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .option
            if option != self.optionJiggle, self.store.drag == nil {
                self.optionJiggle = option
                withAnimation(.spring(duration: 0.3)) { self.store.isEditing = option }
            }
            return event
        } as Any)
        monitors.append(NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self, event.window === self.panel else { return event }
            return self.handleScroll(event) ? nil : event
        } as Any)
    }

    private func removeMonitors() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        if store.tabDraft != nil {
            if Int(event.keyCode) == kVK_Escape { store.tabDraft = nil; return true }
            return false
        }
        if store.selecting {
            switch Int(event.keyCode) {
            case kVK_Escape: store.cancelSelection()
            case kVK_Return, kVK_ANSI_KeypadEnter: store.groupMarked()
            case kVK_LeftArrow, kVK_RightArrow:
                guard !(panel.firstResponder is NSText) else { return false }
                store.navigate(to: store.currentPage + (Int(event.keyCode) == kVK_LeftArrow ? -1 : 1))
            default: return false
            }
            return true
        }
        let searching = store.showingList
        let columns = store.gridColumns
        switch Int(event.keyCode) {
        case kVK_Escape:
            if store.drag != nil { store.cancelDrag() }
            else if store.showingOrganizer { withAnimation(.spring(duration: 0.3)) { store.showingOrganizer = false } }
            else if store.isEditing { withAnimation(.spring(duration: 0.3)) { store.isEditing = false } }
            else if store.openFolderID != nil { withAnimation(.spring(duration: 0.34, bounce: 0.05)) { store.closeFolder() } }
            else if !store.query.isEmpty { store.query = "" }
            else if store.showHidden { store.toggleHidden() }
            else if store.order != .manual { store.setOrder(.manual) }
            else { hide() }
            return true
        case kVK_LeftArrow where !searching && store.openFolderID == nil && !store.editingFolderName:
            settle(on: store.currentPage - 1)
            return true
        case kVK_RightArrow where !searching && store.openFolderID == nil && !store.editingFolderName:
            settle(on: store.currentPage + 1)
            return true
        case kVK_LeftArrow where searching: return moveSelection(-1)
        case kVK_RightArrow where searching: return moveSelection(1)
        case kVK_UpArrow where searching: return moveSelection(-columns)
        case kVK_DownArrow where searching: return moveSelection(columns)
        case kVK_Tab where searching: return moveSelection(event.modifierFlags.contains(.shift) ? -1 : 1)
        case kVK_Return where searching:
            store.launchSelection()
            return true
        case kVK_ANSI_Comma where event.modifierFlags.contains(.command):
            store.openSettings?()
            return true
        case kVK_ANSI_W where event.modifierFlags.contains(.command):
            hide()
            return true
        default:
            return typeIntoSearch(event)
        }
    }

    /// Type-to-search: while the search field isn't focused, typed characters go straight into the query and
    /// the field is asked to take focus, so nothing is lost while focus moves over.
    private func typeIntoSearch(_ event: NSEvent) -> Bool {
        guard !(panel.firstResponder is NSText), // a field is already being edited
              store.openFolderID == nil, !store.showingOrganizer,
              event.modifierFlags.intersection([.command, .control]).isEmpty,
              let chars = event.characters, let first = chars.unicodeScalars.first,
              !(0xF700...0xF8FF).contains(first.value), // arrow / function keys
              !chars.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
              !(store.query.isEmpty && chars.trimmingCharacters(in: .whitespaces).isEmpty)
        else { return false }
        store.query += chars
        store.searchFocusRequest += 1
        return true
    }

    private func moveSelection(_ delta: Int) -> Bool {
        let count = store.searchResults.count
        guard count > 0 else { return true }
        store.selection = max(0, min(count - 1, store.selection + delta))
        store.keyboardSelectionRequest &+= 1
        return true
    }

    private var pagingLink: CADisplayLink?
    private var pagingUntil: CFTimeInterval = 0
    private var lastFrame: CFTimeInterval = 0
    private var settling = false
    private var wheelDeadline: CFTimeInterval?
    private var gestureOrigin: CGFloat = 0

    private func settle(on page: Int) {
        let width = store.gridViewport?.width ?? panel.frame.width
        let previous = store.currentPage
        let offset = store.swipeOffset
        store.goToPage(page)
        store.swipeOffset = offset + CGFloat(store.currentPage - previous) * width
        settling = true
        wheelDeadline = nil
        requestPagingFrames()
    }

    // Edge settling runs at the display cadence. Keep the high refresh request
    // alive for the settling animation only, never while the launcher is idle.
    private func requestPagingFrames() {
        pagingUntil = CACurrentMediaTime() + 0.85
        guard pagingLink == nil else { return }
        let link = panel.displayLink(target: self, selector: #selector(pagingFrame(_:)))
        let fps = Float(max(1, panel.screen?.maximumFramesPerSecond ?? 60))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: min(60, fps), maximum: fps, preferred: fps)
        link.add(to: .main, forMode: .common)
        pagingLink = link
    }

    @objc private func pagingFrame(_ link: CADisplayLink) {
        let now = link.targetTimestamp
        let dt = lastFrame == 0 ? link.duration : now - lastFrame
        lastFrame = now
        if let deadline = wheelDeadline, now >= deadline {
            let width = max(1, store.gridViewport?.width ?? panel.frame.width)
            let pages = store.swipeOffset / width
            let step = abs(pages) >= 0.15 && abs(pages) < 0.5 ? (pages > 0 ? 1 : -1) : Int(pages.rounded())
            settle(on: store.currentPage - step)
        }
        if settling {
            // Exponential decay in seconds keeps the same feel at 60 and 120 Hz.
            let next = store.swipeOffset * exp(-min(max(dt, 0), 0.05) * 19)
            if abs(next) < 0.45 {
                store.swipeOffset = 0
                settling = false
            } else { store.swipeOffset = next }
        }
        if now >= pagingUntil && !settling && wheelDeadline == nil { stopPagingFrames() }
    }

    private func stopPagingFrames() {
        pagingLink?.invalidate()
        pagingLink = nil
        settling = false
        wheelDeadline = nil
        lastFrame = 0
    }

    private func resetSwipe() {
        swipeAccum = 0
        swipeVelocity = 0
        swipeAxisHorizontal = nil
        lastSample = 0
    }

    private func handleScroll(_ event: NSEvent) -> Bool {
        guard store.drag == nil, store.tabDraft == nil, !store.showingList, store.openFolderID == nil, !store.showingOrganizer else {
            resetSwipe()
            stopPagingFrames()
            if store.swipeOffset != 0 { store.swipeOffset = 0 }
            return false
        }
        // Finish a gesture even if the pointer has crossed onto the tabs.
        guard !store.overTabBar || swipeAxisHorizontal != nil else { return false }
        guard event.momentumPhase.isEmpty else { return true }
        let width = max(1, store.gridViewport?.width ?? panel.frame.width)
        func bounded(_ x: CGFloat) -> CGFloat {
            let lower = -CGFloat(store.pageCount - 1 - store.currentPage) * width
            let upper = CGFloat(store.currentPage) * width
            let limit = min(upper, max(lower, x))
            let excess = x - limit
            return limit + excess * 0.35 / (1 + abs(excess) / (width * 0.35))
        }
        if event.hasPreciseScrollingDeltas && event.phase.isEmpty {
            let x = event.scrollingDeltaX, y = event.scrollingDeltaY
            settling = false
            store.swipeOffset = bounded(store.swipeOffset + (abs(x) > abs(y) ? x : y))
            wheelDeadline = CACurrentMediaTime() + 0.12
            requestPagingFrames()
            return true
        }
        if event.hasPreciseScrollingDeltas && !event.phase.isEmpty {
            if event.phase == .began {
                resetSwipe()
                gestureOrigin = store.swipeOffset
                settling = false
                wheelDeadline = nil
            }
            if event.phase == .began || event.phase == .changed {
                let x = event.scrollingDeltaX, y = event.scrollingDeltaY
                if swipeAxisHorizontal == nil, max(abs(x), abs(y)) > 0.1 {
                    swipeAxisHorizontal = abs(x) >= abs(y)
                }
                guard let horizontal = swipeAxisHorizontal else { return true }
                let delta = horizontal ? x : y
                let dt = event.timestamp - lastSample
                if dt > 0 && dt < 0.08 {
                    swipeVelocity = 0.6 * swipeVelocity + 0.4 * delta / max(dt, 0.004)
                } else { swipeVelocity = 0 }
                lastSample = event.timestamp
                swipeAccum += delta
                requestPagingFrames()
                store.swipeOffset = bounded(gestureOrigin + swipeAccum)
            } else if event.phase == .ended || event.phase == .cancelled {
                // A short, quick flick can turn a page. A pause or cancellation removes momentum.
                let velocity = event.timestamp - lastSample < 0.08 ? swipeVelocity : 0
                let projected = swipeAccum + min(width * 0.12, max(-width * 0.12, velocity * 0.09))
                var target = store.currentPage
                if event.phase == .ended, abs(swipeAccum) >= 24, abs(projected) >= width * 0.12,
                   projected * swipeAccum > 0 {
                    target += projected < 0 ? 1 : -1
                }
                if event.phase == .ended && abs(store.swipeOffset) > width * 1.5 {
                    target = store.currentPage - Int((store.swipeOffset / width).rounded())
                }
                settle(on: target)
                resetSwipe()
            }
            return true
        }

        // Coalesce bursts from high-resolution wheels, but never block a reversal.
        let delta = event.scrollingDeltaY != 0 ? event.scrollingDeltaY : event.scrollingDeltaX
        let direction = delta < 0 ? 1 : -1
        let now = ProcessInfo.processInfo.systemUptime
        guard abs(delta) > 0.5,
              direction != lastWheelDirection || now - lastWheelPage >= 0.095 else { return true }
        let target = store.currentPage + direction
        guard (0..<store.pageCount).contains(target) else { lastWheelDirection = 0; return true }
        lastWheelPage = now
        lastWheelDirection = direction
        settle(on: target)
        return true
    }
}

/// A behind-window blur with the system tint removed, so the background keeps its true colors.
final class ClearGlassView: NSVisualEffectView {
    var blurRadius: CGFloat = 36

    override init(frame: NSRect) {
        super.init(frame: frame)
        material = .fullScreenUI
        blendingMode = .behindWindow
        state = .active
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func layout() {
        super.layout()
        stripTint()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        stripTint()
    }

    // The material's layers are (re)built lazily when the view draws, so strip after every update.
    override func updateLayer() {
        super.updateLayer()
        stripTint()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        stripTint()
    }

    /// The material is a backdrop layer (blur + saturation) under "fill", "tone" and chameleon tint layers.
    /// Keep only the blur.
    /// Only the material layer (the one holding the CABackdropLayer) is touched; sibling layers,
    /// like the SwiftUI content's, are left alone.
    func stripTint() {
        for material in layer?.sublayers ?? [] {
            let parts = material.sublayers ?? []
            guard parts.contains(where: { String(describing: type(of: $0)) == "CABackdropLayer" }) else { continue }
            for part in parts {
                let kind = String(describing: type(of: part))
                if kind == "CABackdropLayer" {
                    let filters = (part.filters ?? []).compactMap { $0 as? NSObject }
                    let blur = filters.filter { ($0.value(forKey: "name") as? String) == "gaussianBlur" }
                    for filter in blur where (filter.value(forKey: "inputRadius") as? NSNumber)?.doubleValue != Double(blurRadius) {
                        filter.setValue(blurRadius, forKey: "inputRadius")
                    }
                    if blur.count != filters.count { part.filters = blur }
                } else if (part.name == "fill" || part.name == "tone" || kind.contains("Chameleon")) && !part.isHidden {
                    part.isHidden = true
                }
            }
        }
    }
}
