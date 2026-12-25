import AppKit
import QuartzCore
import SwiftUI

@MainActor
enum HUDContentClipping {
    static func apply(to view: NSView) {
        view.clipsToBounds = true
        view.wantsLayer = true
        view.layer?.masksToBounds = true
    }
}

struct FloatingWindowConfigurator: NSViewRepresentable {
    let configuration: HUDPanelConfiguration
    let content: AnyView
    let horizontal: (size: CGSize, content: AnyView)?
    var railSize: CGSize? = nil
    var horizontalRailSize: CGSize? = nil
    var preventsAutoCollapse: Bool = false
    let onCollapse: () -> Void

    func makeNSView(context: Context) -> HUDWindowView { HUDWindowView() }

    func updateNSView(_ view: HUDWindowView, context: Context) {
        view.submit(self)
    }

    static func dismantleNSView(_ view: HUDWindowView, coordinator: Void) {
        view.stop()
    }
}

@MainActor
final class HUDWindowView: NSView, NSWindowDelegate {
    private let canvas = HUDPanelCanvas()
    private var applied: HUDPanelConfiguration?
    private var pending: FloatingWindowConfigurator?
    private var source: FloatingWindowConfigurator?
    private var needsRealignment = false
    private var updateScheduled = false
    private var transition: Task<Void, Never>?
    private var destination: CGRect?
    private var collapseTask: Task<Void, Never>?
    private var tracking: NSTrackingArea?
    private var inputMonitor: Any?
    private var trackingMenu = false
    private var hover = HUDHoverSession()
    private var edge: HUDSnapEdge = .right
    private var dragStart: (press: CGPoint, restore: CGRect)?
    private var dragging: Bool { dragStart != nil }
    private var preview: HUDSnapPreview?
    private var displayLink: CADisplayLink?
    private var snap: Snap?

    private struct Snap {
        let from: CGPoint
        let to: CGPoint
        let started: CFTimeInterval
        let duration: TimeInterval
    }

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        addSubview(canvas)
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            scheduleUpdate()
        } else {
            stop()
        }
    }

    func submit(_ input: FloatingWindowConfigurator) {
        pending = input
        scheduleUpdate()
    }

    private func scheduleUpdate() {
        guard !updateScheduled, !dragging else { return }
        updateScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.updateScheduled = false
            guard !self.dragging, let window = self.window, let input = self.pending else { return }
            self.pending = nil
            self.apply(input, to: window)
        }
    }

    func collapseDetails() {
        if applied?.collapsed == false { source?.onCollapse() }
    }

    func stop() {
        dragStart = nil
        dismissPreview()
        monitorInput(false)
        interruptSnap()
        canvas.reset()
        transition?.cancel()
        transition = nil
        collapseTask?.cancel()
        collapseTask = nil
        NotificationCenter.default.removeObserver(self, name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NotificationCenter.default.removeObserver(self, name: NSApplication.didResignActiveNotification, object: nil)
        NSWorkspace.shared.notificationCenter.removeObserver(self, name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        source = nil
        needsRealignment = false
        pending = nil
        applied = nil
        hover = HUDHoverSession()
        destination = nil
    }

    private func prepare(_ window: NSWindow) {
        window.delegate = self
        window.title = "Codex Usage HUD"
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.animationBehavior = .none
        window.isMovableByWindowBackground = false
        window.isMovable = false
        if let content = window.contentView {
            HUDContentClipping.apply(to: content)
            content.layer?.backgroundColor = NSColor.clear.cgColor
        }
        NotificationCenter.default.addObserver(self, selector: #selector(applicationResigned(_:)),
            name: NSApplication.didResignActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(screenParametersChanged(_:)),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(screenParametersChanged(_:)),
            name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        edge = HUDSnapEdge(rawValue: UserDefaults.standard.string(forKey: DefaultsKey.snapEdge) ?? "") ?? .right
    }

    private func configureFocus(_ window: NSWindow, detail: Bool) {
        guard let hud = window as? HUDWindow, hud.acceptsKeyboard != detail else { return }
        hud.acceptsKeyboard = detail
        hud.acceptsMouseMovedEvents = detail
        if detail {
            hud.makeKeyAndOrderFront(nil)
        } else if NSApp.keyWindow === hud {
            hud.makeFirstResponder(nil)
            // Drop the key role in the same display transaction. Calling
            // resignKey directly leaves NSApp.keyWindow pointing at the rail.
            hud.orderOut(nil)
            hud.orderFrontRegardless()
            if NSApp.isActive && NSApp.keyWindow == nil { NSApp.deactivate() }
        }
    }

    private func apply(
        _ input: FloatingWindowConfigurator, to window: NSWindow,
        turningTo drop: HUDDropTarget? = nil
    ) {
        let previous = applied
        let protectionChanged = source?.preventsAutoCollapse != input.preventsAutoCollapse
        if previous == nil { prepare(window) }
        source = input
        var next = input.configuration
        next.edge = drop?.edge ?? edge
        let horizontal = next.collapsed && next.edge.isHorizontal ? input.horizontal : nil
        if let horizontal { next.contentSize = horizontal.size }
        let content = horizontal?.content ?? input.content
        if previous?.light != next.light {
            window.appearance = NSAppearance(named: next.light ? .aqua : .darkAqua)
            canvas.setLight(next.light)
        }

        if drop == nil, previous?.windowSize == next.windowSize, previous?.collapsed == next.collapsed {
            applied = next
            canvas.updateContent(content)
            if next.reducesMotion {
                finishTransition()
                if snap != nil { finishSnap() }
            }
            if protectionChanged { updateHover() }
            return
        }

        let current = destination ?? window.frame
        let interrupted = destination != nil
        transition?.cancel()
        transition = nil
        interruptSnap()
        collapseTask?.cancel()
        collapseTask = nil
        if previous?.collapsed != next.collapsed {
            hover = HUDHoverSession()
            if !next.collapsed && current.contains(NSEvent.mouseLocation) { hover.visit() }
            monitorInput(!next.collapsed)
            if next.collapsed { configureFocus(window, detail: false) }
        }
        let oldEdge = previous?.edge ?? edge
        edge = next.edge
        let visible = visibleFrame(for: window)
        let defaults = UserDefaults.standard
        func position(_ key: String) -> CGFloat? {
            guard defaults.object(forKey: key) != nil else { return nil }
            let value = defaults.double(forKey: key)
            return value.isFinite ? CGFloat(value) : nil
        }
        let savedY = position(DefaultsKey.railMidY)
        let savedX = position(DefaultsKey.railMidX)
        let midY = next.collapsed ? (savedY ?? (previous == nil ? visible.midY : current.midY)) : current.midY
        let midX = next.collapsed ? (savedX ?? visible.midX) : current.midX
        let resizingDetail = previous?.collapsed == false && !next.collapsed
        let target = drop?.frame ?? (resizingDetail
            ? HUDWindowPlacement.resizedDetail(current, size: next.windowSize, edge: edge, visible: visible)
            : HUDWindowPlacement.frame(size: next.windowSize, edge: edge, midY: midY, visible: visible, midX: midX))
        let stage = window.frame.union(target)
        let sample = interrupted ? canvas.sample(from: window.frame, to: stage, returningSize: next.contentSize) : nil
        applied = next
        destination = target
        if resizingDetail {
            canvas.updateContent(content)
        } else {
            canvas.install(content, size: next.contentSize, reversing: interrupted)
        }
        let duration = HUDWindowMotion.duration(isCollapsed: next.collapsed, reducesMotion: next.reducesMotion)
        guard let previous, duration > 0, !current.isEmpty, current != target else {
            finishTransition()
            return
        }

        // Reserve the union for one transition. The previous panel stays at its
        // exact screen coordinates until the new outline and content take over.
        let from = HUDWindowPlacement.contentRect(
            window: current, canvas: stage, shoulder: previous.shoulder, edge: oldEdge)
        let to = HUDWindowPlacement.contentRect(
            window: target, canvas: stage, shoulder: next.shoulder, edge: edge)
        let distance = HUDWindowPlacement.gap(current, edge: oldEdge, visible: visible)
        let attachment = previous.collapsed ? HUDWindowMotion.attachment(distance: distance) : 0
        window.setFrame(stage, display: false)
        canvas.morph(
            size: stage.size, from: from, to: to, fromEdge: oldEdge, toEdge: edge,
            fromAttachment: attachment, collapsed: next.collapsed, duration: duration,
            sample: sample, resizingDetail: resizingDetail)
        transition = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(duration)) } catch { return }
            self?.finishTransition()
        }
    }

    private func finishTransition() {
        guard let destination, let applied, let window else { return }
        transition?.cancel()
        transition = nil
        let rect = HUDWindowPlacement.contentRect(
            window: destination, canvas: destination, shoulder: applied.shoulder, edge: edge)
        window.setFrame(destination, display: false)
        if !applied.collapsed { configureFocus(window, detail: true) }
        canvas.settle(size: destination.size, rect: rect, edge: edge, attached: applied.collapsed)
        self.destination = nil
        if needsRealignment { realign() }
        // Only a real drop changes the preference. A wider loading state
        // or a brief change to the Dock must not replace the user's anchor.
        if !applied.collapsed {
            if window.frame.contains(NSEvent.mouseLocation) { hover.visit() }
            updateHover()
        }
    }

    private func visibleFrame(for window: NSWindow, pointer: CGPoint? = nil) -> CGRect {
        let hovered = pointer.flatMap { point in NSScreen.screens.first { $0.frame.contains(point) } }
        guard let screen = hovered ?? window.screen ?? NSScreen.main else { return window.frame }
        return HUDWindowPlacement.usableFrame(screen: screen.frame, visible: screen.visibleFrame)
    }

    private func saveRail(_ frame: CGRect, at target: HUDSnapEdge? = nil) {
        let edge = target ?? self.edge
        let defaults = UserDefaults.standard
        if defaults.string(forKey: DefaultsKey.snapEdge) != edge.rawValue {
            defaults.set(edge.rawValue, forKey: DefaultsKey.snapEdge)
        }
        let key = edge.isHorizontal ? DefaultsKey.railMidX : DefaultsKey.railMidY
        let position = Double(edge.isHorizontal ? frame.midX : frame.midY)
        if defaults.object(forKey: key) as? Double != position {
            defaults.set(position, forKey: key)
        }
    }

    // MARK: - Direct manipulation

    func setPressed(_ pressed: Bool) {
        canvas.setPressed(pressed && applied?.collapsed == true)
        if pressed {
            // Freeze the target under the pointer. A cancelled click must
            // still resume the trip instead of stranding the rail in midair.
            displayLink?.invalidate()
            displayLink = nil
        } else if !dragging, displayLink == nil, let snap {
            animateSnap(to: snap.to)
        }
    }

    func beginDrag(at press: CGPoint) {
        guard let window, !dragging else { return }
        finishTransition()
        dragStart = (press, CGRect(origin: snap?.to ?? window.frame.origin, size: window.frame.size))
        interruptSnap()
        canvas.setPressed(false)
        monitorInput(true)
        collapseTask?.cancel()
        collapseTask = nil
    }

    private func dropTarget(at pointer: CGPoint, panel: CGRect, visible: CGRect) -> HUDDropTarget? {
        guard let applied, let source, let dragStart else { return nil }
        let side = applied.collapsed
            ? HUDWindowPlacement.snapEdge(at: pointer, visible: visible, current: edge)
            : HUDWindowPlacement.detailEdge(
                at: pointer, from: dragStart.press, panel: panel, visible: visible, current: edge)
        let size = side.isHorizontal
            ? source.horizontalRailSize ?? source.horizontal?.size
            : source.railSize ?? (source.configuration.collapsed ? source.configuration.contentSize : nil)
        guard let size else { return nil }
        let turn = applied.collapsed && side.isHorizontal != edge.isHorizontal
        return HUDWindowPlacement.dropTarget(
            edge: side, contentSize: size, visible: visible, panel: panel, pivot: turn ? pointer : nil)
    }

    func drag(to origin: CGPoint, pointer: CGPoint) {
        guard let window, dragging else { return }
        let visible = visibleFrame(for: window, pointer: pointer)
        let proposed = HUDWindowPlacement.clampedOrigin(origin, size: window.frame.size, visible: visible)
        if window.frame.origin != proposed { window.setFrameOrigin(proposed) }
        guard let target = dropTarget(at: pointer, panel: window.frame, visible: visible),
              visible.contains(target.frame) else {
            dismissPreview()
            return
        }
        if preview == nil { preview = HUDSnapPreview() }
        preview?.show(target, over: window)
        guard applied?.collapsed == true else { return }
        // The actual layout stays under the pointer until release. Replacing
        // the hosting view while crossing an axis would drop the drag handle.
        guard target.edge.isHorizontal == edge.isHorizontal else {
            canvas.setAttachment(0, edge: edge)
            return
        }
        let distance = HUDWindowPlacement.gap(window.frame, edge: target.edge, visible: visible)
        canvas.setAttachment(HUDWindowMotion.attachment(distance: distance), edge: target.edge)
    }

    func endDrag(at pointer: CGPoint) {
        guard dragging, let window, let applied else { return }
        let visible = visibleFrame(for: window, pointer: pointer)
        guard let target = dropTarget(at: pointer, panel: window.frame, visible: visible),
              visible.contains(target.frame) else {
            cancelDrag()
            return
        }
        releaseDrag()
        saveRail(target.frame, at: target.edge)
        if !applied.collapsed {
            edge = target.edge
            self.applied?.edge = edge
            updateHover()
        } else if target.edge.isHorizontal != edge.isHorizontal, let source {
            apply(source, to: window, turningTo: target)
        } else {
            edge = target.edge
            self.applied?.edge = edge
            animateSnap(to: target.frame.origin)
        }
        if needsRealignment { realign() }
    }

    private func dismissPreview() {
        preview?.orderOut(nil)
        preview = nil
    }

    private func releaseDrag() {
        dragStart = nil
        dismissPreview()
        monitorInput(applied?.collapsed == false)
        if pending != nil { scheduleUpdate() }
    }

    func cancelDrag() {
        guard let dragStart else { return }
        window?.setFrame(dragStart.restore, display: false)
        if applied?.collapsed == true { canvas.setAttachment(1, edge: edge) }
        releaseDrag()
        if needsRealignment { realign() }
        updateHover()
    }

    private func animateSnap(to target: CGPoint) {
        guard let window, let applied else { return }
        interruptSnap()
        let from = window.frame.origin
        let distance = hypot(target.x - from.x, target.y - from.y)
        let duration = HUDWindowMotion.snapDuration(distance: distance, reducesMotion: applied.reducesMotion)
        snap = Snap(from: from, to: target, started: CACurrentMediaTime(), duration: duration)
        guard duration > 0, distance > 0.5 else {
            finishSnap()
            return
        }
        let link = window.displayLink(target: self, selector: #selector(stepSnap(_:)))
        displayLink = link
        link.add(to: .main, forMode: .common)
    }

    @objc private func stepSnap(_ link: CADisplayLink) {
        guard let snap, let window else { interruptSnap(); return }
        let t = (link.targetTimestamp - snap.started) / snap.duration
        if t >= 1 { finishSnap(); return }

        let progress = HUDWindowMotion.snapProgress(t)
        let point = CGPoint(
            x: snap.from.x + (snap.to.x - snap.from.x) * progress,
            y: snap.from.y + (snap.to.y - snap.from.y) * progress)
        window.setFrameOrigin(point)
        let distance = edge.isHorizontal ? abs(snap.to.y - point.y) : abs(snap.to.x - point.x)
        let contact = HUDWindowMotion.attachment(distance: distance)
        // A short stretch on contact, then settle flush against the edge.
        let stretch = max(0, 1 - abs(t - 0.8) / 0.2)
        canvas.setAttachment(contact * (1 + 0.11 * stretch), edge: edge)
    }

    private func interruptSnap() {
        displayLink?.invalidate()
        displayLink = nil
        snap = nil
    }

    private func finishSnap() {
        guard let snap, let window else { interruptSnap(); return }
        interruptSnap()
        window.setFrameOrigin(snap.to)
        canvas.setAttachment(1, edge: edge)
        if needsRealignment { realign() }
    }

    // MARK: - Hover and display changes

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(
            rect: .zero, options: [.inVisibleRect, .activeAlways, .mouseEnteredAndExited],
            owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        if destination == nil { hover.visit() }
        updateHover()
    }

    override func mouseExited(with event: NSEvent) {
        // Keyboard navigation may have started with the pointer already
        // inside. Leaving is a new pointer action even without another enter.
        if destination == nil { hover.visit() }
        if NSEvent.pressedMouseButtons == 0 { hover.mouseUp() }
        updateHover()
    }

    // Local to this app and only installed during a drag or an open detail.
    // No global input tap or timer polling the mouse while it is held down.
    private func monitorInput(_ enabled: Bool) {
        if !enabled {
            if let inputMonitor { NSEvent.removeMonitor(inputMonitor) }
            inputMonitor = nil
            trackingMenu = false
            NotificationCenter.default.removeObserver(self, name: NSMenu.didBeginTrackingNotification, object: nil)
            NotificationCenter.default.removeObserver(self, name: NSMenu.didEndTrackingNotification, object: nil)
            return
        }
        guard inputMonitor == nil else { return }
        for name in [NSMenu.didBeginTrackingNotification, NSMenu.didEndTrackingNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(menuTrackingChanged(_:)), name: name, object: nil)
        }
        inputMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.keyDown, .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp]
        ) { [weak self] event in
            guard let self, let window = self.window else { return event }
            let ownEvent = event.window === window
            switch event.type {
            case .keyDown:
                guard ownEvent || (event.window == nil && NSApp.keyWindow === window),
                      !self.trackingMenu, window.attachedSheet == nil, NSApp.modalWindow == nil,
                      !(window.firstResponder is NSTextView) else { return event }
                let bareEscape = event.keyCode == 53 &&
                    event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty
                if bareEscape {
                    if !event.isARepeat {
                        if self.dragging { self.cancelDrag() }
                        else if self.applied?.collapsed == false { self.source?.onCollapse() }
                    }
                    return nil
                }
                self.hover.keyboardInput()
                self.updateHover()
            case .leftMouseDown, .rightMouseDown:
                guard ownEvent else { return event }
                self.hover.mouseDown()
                self.updateHover()
            case .leftMouseUp, .rightMouseUp:
                self.hover.mouseUp()
                self.updateHover()
            default: break
            }
            return event
        }
    }

    private var mayCollapse: Bool {
        guard !dragging, !trackingMenu, destination == nil, applied?.collapsed == false, let window else { return false }
        return hover.allowsCollapse(
            inside: window.frame.contains(NSEvent.mouseLocation),
            protected: (pending ?? source)?.preventsAutoCollapse == true,
            assistiveInput: NSWorkspace.shared.isVoiceOverEnabled || NSWorkspace.shared.isSwitchControlEnabled)
    }

    @objc private func menuTrackingChanged(_ notification: Notification) {
        trackingMenu = notification.name == NSMenu.didBeginTrackingNotification
        if !trackingMenu { hover.mouseUp() }
        updateHover()
    }

    private func updateHover() {
        collapseTask?.cancel()
        collapseTask = nil
        guard mayCollapse else { return }
        collapseTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: HUDWindowMotion.collapseDelay) } catch { return }
            guard let self, self.mayCollapse else { return }
            self.collapseTask = nil
            self.source?.onCollapse()
        }
    }

    @objc private func applicationResigned(_ notification: Notification) {
        cancelDrag()
        trackingMenu = false
        setPressed(false)
        resumeDismissal()
    }

    func windowDidResignKey(_ notification: Notification) { resumeDismissal() }

    private func resumeDismissal() {
        guard applied?.collapsed == false else { return }
        hover.mouseUp()
        hover.visit()
        updateHover()
    }

    func windowWillClose(_ notification: Notification) { stop() }

    func windowDidChangeScreen(_ notification: Notification) {
        realign()
    }

    @objc private func screenParametersChanged(_ notification: Notification) {
        // Moving/resizing the Dock can change visibleFrame without changing
        // the display. Re-read it after AppKit has processed the notification.
        cancelDrag()
        needsRealignment = true
        DispatchQueue.main.async { [weak self] in self?.realign() }
    }

    private func realign() {
        guard !dragging, destination == nil, snap == nil, let window, let applied else { return }
        needsRealignment = false
        let target = HUDWindowPlacement.frame(
            size: applied.windowSize, edge: edge, midY: window.frame.midY,
            visible: visibleFrame(for: window), midX: window.frame.midX)
        if window.frame != target { window.setFrame(target, display: false) }
    }
}
