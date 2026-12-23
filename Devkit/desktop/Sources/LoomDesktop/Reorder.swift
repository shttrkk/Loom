import CLoomHost
import Foundation
import LoomCore

final class Reorder {
    struct Move {
        let name: String
        let run: () -> Void
    }

    private enum Phase { case pressed, lifted, landing }

    private static let holdDelay = 0.35, catchUp = 0.2
    private static let spring = LoomSpringCurve(omega: 45.64, damping: 1)

    fileprivate private(set) weak var list: Element?
    private(set) weak var row: Element?
    fileprivate private(set) weak var line: Element?
    private weak var painter: Painter?
    private let runtime: LoomRuntime
    private let clock: Clock
    private let place: (Element) -> Affine
    private let layout: () -> Void
    private let horizontal: Bool
    private let mirrored: Bool
    private let holds: Bool
    private let duration: Double
    private let curve: LoomTimingCurve
    private let from: Int
    private var hole: Int
    private var order: [Int]?
    private var slots: [(low: Double, high: Double)] = []
    private var base = 0.0
    private var pitch = 0.0
    private var pointer: CGPoint
    private var grab = 0.0
    private var phase = Phase.pressed
    private var lead = (distance: 0.0, since: 0.0)
    private var slides: [ObjectIdentifier: (row: Element, steps: [(distance: Double, since: Double)])] = [:]
    private var cancelTimer: (() -> Void)?
    fileprivate var background = Ink.clear
    fileprivate var canvas: Canvas?

    init?(_ e: Element, at p: CGPoint, painter: Painter, runtime: LoomRuntime, clock: Clock, place: @escaping (Element) -> Affine, layout: @escaping () -> Void) {
        guard let (list, row) = Self.loop(around: e), let line = row.layoutChildren.first?.layoutParent, let index = Self.index(of: row, in: list),
              [.vstack, .list, .scroll].contains(line.kind) || Self.isHorizontal(line), !list.isLazyGrid, Self.allows(index, in: list) else { return nil }
        (self.list, self.row, self.line, self.painter) = (list, row, line, painter)
        (self.runtime, self.clock, self.place, self.layout) = (runtime, clock, place, layout)
        horizontal = Self.isHorizontal(line)
        mirrored = horizontal && row.layoutChildren.first?.mirroredInParent == true
        holds = list.style.hold
        duration = holds ? 0.2 : 0.25
        curve = LoomTimingCurve(.named(holds ? "easeOut" : "default"))
        (from, hole, pointer) = (index, index, p)
        guard let at = along(p), let slot = extent(row) else { return nil }
        grab = at - slot.low
        guard holds else { return }
        cancelTimer = clock.schedule(Self.holdDelay) { [weak self] in
            guard let self else { return }
            if abs(self.pointer.x - p.x) <= 2, abs(self.pointer.y - p.y) <= 2 { self.lift() } else { self.end() }
        }
    }

    private static func loop(around e: Element) -> (list: Element, row: Element)? {
        var next: Element? = e
        while let row = next {
            if row.kind == .group, let list = row.parent, list.kind == .forEach, list.style.onMove != nil { return (list, row) }
            next = row.parent
        }
        return nil
    }

    private static func isHorizontal(_ line: Element) -> Bool { [.hstack, .hlist, .hscroll].contains(line.kind) }

    private static func index(of row: Element, in list: Element) -> Int? {
        list.isLazy ? row.locals.last?.asInt : list.children.firstIndex { $0 === row }
    }

    private static func movable(_ row: Element) -> Bool {
        !row.style.moveDisabled && row.children.allSatisfy { [.conditional, .group, .bind].contains($0.kind) ? movable($0) : !$0.style.moveDisabled }
    }

    private static func allows(_ index: Int, in list: Element, realizing runtime: LoomRuntime? = nil) -> Bool {
        guard index >= 0, index < (list.isLazy ? list.rowCount : list.children.count), !list.gridSectionStart(index).header else { return false }
        guard list.isLazy else { return movable(list.children[index]) }
        guard let runtime else { return list.lazyRows?[index].map(movable) ?? true }
        return runtime.realize(list, row: index).map(movable) ?? false
    }

    static func moves(around e: Element, in runtime: LoomRuntime) -> [Move] {
        guard let (list, row) = loop(around: e), let index = index(of: row, in: list), allows(index, in: list) else { return [] }
        let across = row.layoutChildren.first?.layoutParent.map(isHorizontal) == true
        let steps = across ? [(-1, "MoveEarlier", "Move Earlier"), (1, "MoveLater", "Move Later")] : [(-1, "MoveUp", "Move Up"), (1, "MoveDown", "Move Down")]
        return steps.filter { allows(index + $0.0, in: list) }.map { step, name, title in
            let key = "VoiceOver.Common." + name, known = runtime.environment?.localized(key) ?? key
            return Move(name: known == key ? title : known) { [weak list, weak row] in
                guard let list, let row, row.parent === list, let from = Self.index(of: row, in: list), allows(from, in: list), allows(from + step, in: list, realizing: runtime),
                      runtime.moveRow(list, from: from, to: from + step) else { return }
                runtime.performMove(list, from: from, to: from + step)
            }
        }
    }

    var isLifted: Bool { phase != .pressed }
    fileprivate var isPlain: Bool { holds || horizontal }

    private func content(_ e: Element) -> Affine {
        e.kind.isScroll ? Affine.translation(-Double(e.scrollOffset.x), -Double(e.scrollOffset.y)).then(place(e)) : place(e)
    }

    private func along(_ p: CGPoint) -> Double? {
        guard let line, let local = content(line).inverse?.apply(p) else { return nil }
        return Double(mirrored ? -local.x : horizontal ? local.x : local.y)
    }

    fileprivate func slot(_ row: Element) -> CGRect? {
        guard let first = row.layoutChildren.first else { return nil }
        return row.layoutChildren.dropFirst().reduce(first.frame) { $0.union($1.frame) }
    }

    private func extent(_ row: Element) -> (low: Double, high: Double)? {
        guard let slot = slot(row) else { return nil }
        if mirrored { return (-Double(slot.maxX), -Double(slot.minX)) }
        return horizontal ? (Double(slot.minX), Double(slot.maxX)) : (Double(slot.minY), Double(slot.maxY))
    }

    private var scroller: Element? {
        var next = line
        while let e = next, e.kind != (horizontal ? .hscroll : .scroll) { next = e.parent }
        return next
    }

    private var isCurrent: Bool {
        guard let list, let row, row.parent === list, Self.index(of: row, in: list) == hole else { return false }
        return phase == .pressed || list.displayOrder == order
    }

    private var isShown: Bool {
        guard var e = row, !e.isInactiveAlternative else { return false }
        while !e.style.hidden {
            guard let parent = e.parent else { return e === runtime.root }
            e = parent
        }
        return false
    }

    private var target: Double? {
        guard let at = along(pointer) else { return nil }
        let edge: Element = scroller ?? runtime.root
        let start = CGPoint(x: mirrored ? max(edge.contentSize.width, edge.frame.width) : 0, y: 0)
        return max(along(content(edge).apply(start)) ?? at, at - grab)
    }

    private func lift() {
        guard let row, let slot = extent(row), let target else { return end() }
        phase = .lifted
        order = list?.displayOrder
        if let list, list.isLazy {
            base = slot.low - Double(list.rowOffsets.indices.contains(hole) ? list.rowOffsets[hole] : 0)
        } else if let list {
            slots = list.children.reduce(into: []) { found, row in
                let end = found.last?.high ?? 0
                found.append(extent(row) ?? (end, end))
            }
        }
        lead = (slot.low - target, clock.now)
        painter?.pressed = nil
        painter?.presses.end(at: clock.now)
        loom_host_redraw()
    }

    func drag(to p: CGPoint, held: Bool) -> Bool {
        guard held else {
            cancel()
            return false
        }
        pointer = p
        if phase == .pressed, !holds, let row, let at = along(p), let slot = extent(row), at < slot.low || at >= slot.high { lift() }
        guard phase == .lifted else { return false }
        scroll()
        makeRoom()
        loom_host_redraw()
        return true
    }

    private func scroll() {
        guard let scroller, let local = place(scroller).inverse?.apply(pointer) else { return }
        func moved(_ offset: CGFloat, _ at: CGFloat, _ length: CGFloat, _ limit: CGFloat) -> CGFloat {
            min(max(0, offset + (at < 0 ? at : max(0, at - length))), max(0, limit))
        }
        let before = scroller.scrollOffset
        if horizontal {
            scroller.scrollOffset.x = moved(before.x, local.x, scroller.frame.width, scroller.contentSize.width - scroller.frame.width)
        } else {
            scroller.scrollOffset.y = moved(before.y, local.y, scroller.frame.height, scroller.maxScrollOffset)
        }
        guard scroller.scrollOffset != before else { return }
        scroller.sticksToBottom = scroller.scrollOffset.y >= scroller.maxScrollOffset - 0.5
        painter?.scrolled = (scroller, clock.now)
        layout()
    }

    private func makeRoom() {
        guard let list, let index = destination(in: list), index != hole, isUpToDate() else { return }
        let before = starts(in: list), step = index < hole ? -1 : 1
        var reached = hole
        while reached != index, Self.allows(reached + step, in: list, realizing: runtime) { reached += step }
        if reached != hole { shift(to: reached, before) }
    }

    private func isUpToDate() -> Bool {
        layout()
        return isCurrent
    }

    private func destination(in list: Element) -> Int? {
        guard let at = along(pointer) else { return nil }
        if list.isLazy { return lazyDestination(at, in: list) }
        guard let first = slots.first, let last = slots.last else { return nil }
        if at < first.low { return 0 }
        if at >= last.high { return slots.count - 1 }
        return slots.firstIndex { at < $0.high }.flatMap { at >= slots[$0].low ? $0 : nil }
    }

    private func lazyDestination(_ at: Double, in list: Element) -> Int? {
        let offsets = list.rowOffsets, heights = list.rowHeightList
        guard let row, let own = extent(row), offsets.indices.contains(hole), heights.count == offsets.count else { return nil }
        func start(_ index: Int) -> Double {
            index < offsets.count ? Double(offsets[index]) : Double(offsets[index - 1] + heights[index - 1]) + pitch - (own.high - own.low)
        }
        if hole + 1 < offsets.count { pitch = start(hole + 1) - start(hole) }
        let at = at - base
        guard let index = list.lazyIndex(atMain: CGFloat(at)) else { return nil }
        if hole > from, index <= hole {
            guard at - pitch >= start(from), let passed = list.lazyIndex(atMain: CGFloat(at - pitch)) else { return min(index, from) }
            return min(passed, hole - 1) + 1
        }
        if hole < from, index >= hole {
            guard at + pitch < start(from + 1), let passed = list.lazyIndex(atMain: CGFloat(at + pitch)) else { return max(index, from) }
            return max(passed, hole + 1) - 1
        }
        return index
    }

    private func starts(in list: Element) -> [(row: Element, low: Double?)] { list.children.map { ($0, extent($0)?.low) } }

    private func shift(to index: Int, _ before: [(row: Element, low: Double?)]) {
        guard let list, runtime.moveRow(list, from: hole, to: index) else { return }
        hole = index
        order = list.displayOrder
        let scroller = scroller, offset = scroller?.scrollOffset, sticks = scroller?.sticksToBottom
        layout()
        if let scroller, let offset, let sticks { (scroller.scrollOffset, scroller.sticksToBottom) = (offset, sticks) }
        let now = clock.now
        for (row, old) in before {
            guard let old, let new = extent(row)?.low, new != old, (old - new).isFinite else { continue }
            slides[ObjectIdentifier(row), default: (row, [])].steps.append((old - new, now))
        }
    }

    func drop() -> Bool {
        guard phase == .lifted else {
            if phase == .pressed { end() }
            return false
        }
        lead = (rise(at: clock.now), clock.now)
        phase = .landing
        cancelTimer = clock.schedule(duration) { [weak self] in self?.land() }
        loom_host_redraw()
        return true
    }

    func sync(behind background: Ink) {
        self.background = background
        guard isCurrent, let row else { return end() }
        if !isShown || slot(row) == nil || !Self.movable(row) || (runtime.hasBusy && row.isInBusySubtree) {
            cancel()
        } else if phase == .lifted {
            makeRoom()
        }
    }

    func interrupt() {
        if !cancel() { land() }
    }

    private func land() {
        guard phase == .landing else { return }
        layout()
        end()
        if isCurrent, hole != from, let list { runtime.performMove(list, from: from, to: hole) }
    }

    @discardableResult
    func cancel() -> Bool {
        guard phase == .pressed || phase == .lifted else { return false }
        if hole != from, isUpToDate(), let list { shift(to: from, starts(in: list)) }
        end()
        return phase == .lifted
    }

    private func end() {
        cancelTimer?()
        if painter?.reorder === self { painter?.reorder = nil }
        loom_host_redraw()
    }

    private func left(_ step: (distance: Double, since: Double), at time: Double) -> Double { step.distance * (1 - curve.value(at: (time - step.since) / duration)) }

    private func rise(at time: Double) -> Double {
        guard phase == .lifted else { return left(lead, at: time) }
        guard let row, let slot = extent(row), let target else { return 0 }
        let age = max(0, time - lead.since)
        return target - slot.low + (age < Self.catchUp ? lead.distance * Self.spring.remaining(at: age) : 0)
    }

    fileprivate func isMoving(at time: Double) -> Bool {
        slides = slides.filter { $0.value.steps.contains { time - $0.since < duration } }
        return !slides.isEmpty || phase != .lifted || time - lead.since < Self.catchUp
    }

    private func moved(_ canvas: Canvas, by distance: Double) -> Canvas {
        guard distance != 0 else { return canvas }
        var canvas = canvas
        canvas.t = (horizontal ? Affine.translation(mirrored ? -distance : distance, 0) : .translation(0, distance)).then(canvas.t)
        return canvas
    }

    fileprivate func slid(_ row: Element, _ canvas: Canvas, at time: Double) -> Canvas {
        moved(canvas, by: slides[ObjectIdentifier(row)]?.steps.reduce(0) { $0 + left($1, at: time) } ?? 0)
    }

    fileprivate func raised(_ canvas: Canvas, at time: Double) -> Canvas { moved(canvas, by: rise(at: time)) }

    fileprivate func shape(_ slot: CGRect) -> (area: CGRect, radii: Radii) {
        var next = isPlain ? nil : line
        while let e = next, !e.style.clip || e.style.cornerRadius <= 0 { next = e.parent }
        guard let clip = next, let line, let inverse = content(line).inverse else { return (slot, Radii()) }
        let frame = place(clip).then(inverse).bounds(CGRect(origin: .zero, size: clip.frame.size)), area = slot.intersection(frame)
        guard !area.isNull else { return (slot, Radii()) }
        var radii = Radii(clip.style, clip.frame.size)
        let top = area.minY - frame.minY < 0.5, bottom = frame.maxY - area.maxY < 0.5, left = area.minX - frame.minX < 0.5, right = frame.maxX - area.maxX < 0.5
        if !top || !left { radii.tl = 0 }
        if !top || !right { radii.tr = 0 }
        if !bottom || !left { radii.bl = 0 }
        if !bottom || !right { radii.br = 0 }
        return (area, radii)
    }
}

extension Painter {
    private func card(around e: Element?) -> Element? {
        var next = e
        while let card = next, palette.ink(card.style.background) == nil { next = card.parent }
        return next
    }

    private func inks(behind e: Element?, over background: Ink) -> [Ink] {
        guard let card = card(around: e), let ink = palette.ink(card.style.background) else { return [background] }
        return (ink.a < 1 ? inks(behind: card.parent, over: background) : []) + [ink]
    }

    func carries(_ e: Element) -> Bool {
        guard let reorder, reorder.isLifted, let row = reorder.row else { return false }
        return below(e, row)
    }

    func carried(_ e: Element, _ canvas: Canvas) -> Canvas? {
        guard let reorder, reorder.isLifted else { return canvas }
        if e === reorder.list, !reorder.isPlain, let row = reorder.row, let slot = reorder.slot(row), let card = card(around: reorder.line) {
            let gap = reorder.slid(row, canvas, at: time)
            for ink in inks(behind: card.parent, over: reorder.background) { gap.fill(slot, ink) }
        }
        guard e.parent === reorder.list else { return canvas }
        guard e === reorder.row else { return reorder.slid(e, canvas, at: time) }
        reorder.canvas = canvas
        return nil
    }

    func lift(_ reorder: Reorder, in visible: Area) -> Bool {
        guard reorder.isLifted else { return false }
        if let row = reorder.row, let slot = reorder.slot(row), let below = reorder.canvas {
            var canvas = reorder.raised(below, at: time)
            canvas.clip = nil
            let (area, radii) = reorder.shape(slot)
            canvas.clipping(area, radii) { inner in
                if !reorder.isPlain { for ink in inks(behind: reorder.line, over: reorder.background) { inner.fill(slot, ink) } }
                drawChildren(row, inner, visible)
            }
        }
        reorder.canvas = nil
        return reorder.isMoving(at: time)
    }
}
