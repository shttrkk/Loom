#if os(Windows) || os(Linux)
import CLoomBridge
import LoomBridge
import LoomCore
import LoomWireBytes
@testable import LoomRenderer
import XCTest

private struct Recording: Decodable {
    struct Page: Decodable {
        let loom: [String], width: Double, height: Double
    }

    struct Event: Decodable {
        enum Kind: String, Decodable { case down, move, up, key, replace }
        let at: Double, kind: Kind
        var clicks: Int?, modifiers: UInt32?, key: String?, text: String?
        var on: String?, `in`: Int?, x: Double?, y: Double?, dx: Double?

        func point(_ screen: Screen) throws -> CGPoint {
            guard let on else { return CGPoint(x: try XCTUnwrap(x), y: try XCTUnwrap(y)) }
            let root = try XCTUnwrap(screen.runtime.root)
            let element = try self.in.map { index in try XCTUnwrap(root.children.dropFirst(index).first) } ?? root
            let placed = screen.type.placed(element)
            let range = try XCTUnwrap(placed.text.range(of: on))
            let start = placed.text.utf8.distance(from: placed.text.startIndex, to: range.lowerBound)
            let rect = screen.window(element).bounds(try XCTUnwrap(placed.rects(start..<start + on.utf8.count).first))
            return CGPoint(x: x ?? rect.minX + rect.width * 0.3 + (dx ?? 0), y: y ?? rect.midY)
        }
    }

    let page: Page, frames: Int, events: [Event]
}

private func packet(_ fields: [Value]) -> [UInt8] {
    var bytes = Array("LPI1".utf8)
    func put(_ n: UInt64, _ count: Int) {
        for i in 0..<count { bytes.append(UInt8(truncatingIfNeeded: n >> (i * 8))) }
    }
    func write(_ value: Value) {
        switch value {
        case .null: bytes.append(0)
        case .bool(let b): bytes.append(b ? 2 : 1)
        case .int(let n):
            bytes.append(3)
            put(UInt64(bitPattern: Int64(n)), 8)
        case .double(let x):
            bytes.append(4)
            put(x.bitPattern, 8)
        case .string(let s):
            bytes.append(5)
            put(UInt64(s.utf8.count), 4)
            bytes.append(contentsOf: s.utf8)
        case .list(let items):
            bytes.append(6)
            put(UInt64(items.count), 4)
            items.forEach(write)
        case .record(let record) where record.isEmpty: bytes += [7, 0, 0, 0, 0]
        default: XCTFail("Unexpected page value")
        }
    }
    write(.list(fields))
    return bytes
}

private enum Measurer {
    @TaskLocal static var placed: [Int: Typesetter.Placed] = [:]

    static func answer(_ kind: UInt32, _ request: UInt64, _ length: Int) {
        var query = [UInt8](repeating: 0, count: length)
        guard loom_bridge_read(request, &query, length) else { return XCTFail("Unreadable request") }
        let result: [UInt8]
        switch kind {
        case 0:
            let text = placed.values.first { Data(query).range(of: Data($0.text.utf8)) != nil }
            guard let block = (placed.count == 1 ? placed.values.first : text)?.block else { return XCTFail("Unknown text") }
            result = packet([.double(block.size.width), .double(block.size.height)])
        case 1: result = packet([32, 32])
        case 10:
            let instance = Int(LoomWireBytes.u32(query.span, at: 0))
            guard let p = placed[instance] else { return XCTFail("Unknown text instance \(instance)") }
            let block = p.block
            var lines: [Value] = []
            for line in 0..<block.lines {
                let metrics = block.lineMetrics[line]
                let lead = block.lead(line, width: p.width, align: p.align)
                var glyphs: [Value] = []
                var offset = 0
                for c in p.text {
                    let end = offset + c.utf8.count
                    if offset >= block.start(line), end <= block.end(line) {
                        let edge = block.extent(line, offset..<end)
                        glyphs.append([.int(offset), .int(end), .double(edge.left), .double(edge.right), .bool(block.glyph(line, offset).backwards)])
                    }
                    offset = end
                }
                lines.append([.int(block.start(line)), .int(block.end(line)), .double(lead), .double(block.widths[line]),
                              .double(block.layout.middles[line]), .double(block.baselines[line]),
                              .double(metrics.descent - metrics.leading), .double(block.x(line, block.end(line))), .list(glyphs)])
            }
            result = packet([.double(block.size.height), .double(p.content.lineHeight ?? floor(block.ascent + block.descent)), .list(lines)])
        default: return
        }
        XCTAssertTrue(loom_page_answer(request, result, result.count))
    }
}

final class PageSelectionReplayTests: DesktopTextTestCase {
    func testRecordedPageSelection() throws {
        let saved = (Screen.copy, Screen.offerSelection)
        defer { (Screen.copy, Screen.offerSelection) = saved }
        Screen.offerSelection = nil
        var copied: String?
        Screen.copy = {
            copied = $0
            return true
        }
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../../Tests/Fixtures/events").standardizedFileURL
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("select-") && $0.pathExtension == "json" }
        XCTAssertFalse(files.isEmpty)
        let notInRustYet: Set<String> = []
        var missing = Set<String>()
        for file in files.sorted(by: { $0.path < $1.path }) {
            let name = file.deletingPathExtension().lastPathComponent
            let recording = try JSONDecoder().decode(Recording.self, from: Data(contentsOf: file))
            let source = recording.page.loom.joined(separator: "\n")
            let size = CGSize(width: recording.page.width, height: recording.page.height)
            let screen = try open(source, size: size, held: true)
            let root = try XCTUnwrap(screen.runtime.root)
            let elements = [root] + root.children
            func texts() -> [Int: Typesetter.Placed] {
                elements.enumerated().reduce(into: [:]) { result, item in
                    if item.element.kind == .text { result[item.offset] = screen.type.placed(item.element) }
                }
            }
            func surface(_ time: Double) -> Value { [.double(size.width), .double(size.height), .double(time), 1, 1, 0, .null, 0] }
            let doc = Array(screen.document.encoded())
            let config = packet([surface(0), [], [], .record(LoomRecord()), .null])
            let page = try Measurer.$placed.withValue(texts()) {
                try LoomBridgeObject(loom_page_open_hosted(doc, doc.count, 2, config, config.count, 1) { _, kind, request, length in
                    Measurer.answer(kind, request, length)
                })
            }
            var previous = 0.0
            for (index, event) in recording.events.enumerated() {
                let time = event.at
                XCTAssertGreaterThan(time, previous, name)
                XCTAssertLessThanOrEqual(time, Double(recording.frames) / 60 + 0.00001, name)
                previous = time
                screen.clock.advance(to: time)
                func send(_ row: Value, _ point: CGPoint, _ modifiers: UInt32) throws -> [UInt8] {
                    let context: Value = [.double(point.x), .double(point.y), .int(Int(modifiers))]
                    let input = packet([surface(time), [], context, [row]])
                    return try withExtendedLifetime(page) { try loom_page_input(page.id, input, input.count).bytes() }
                }
                let response = try Measurer.$placed.withValue(texts()) { () throws -> [UInt8] in
                    let mods = event.modifiers ?? 0
                    switch event.kind {
                    case .down:
                        let p = try event.point(screen), clicks = try XCTUnwrap(event.clicks)
                        screen.down(p, button: 0, clicks: clicks, modifiers: mods)
                        return try send([0, .double(p.x), .double(p.y), .int(clicks)], p, mods)
                    case .move:
                        let p = try event.point(screen)
                        screen.move(p, held: true)
                        return try send([6, .double(p.x), .double(p.y), 2], p, mods)
                    case .up:
                        let p = try event.point(screen)
                        screen.up(p, button: 0, clicks: try XCTUnwrap(event.clicks), modifiers: mods)
                        return try send([1, .double(p.x), .double(p.y), .null, false], p, mods)
                    case .key:
                        let key = try XCTUnwrap(event.key)
                        screen.key(key, modifiers: mods)
                        return try send([4, .string(key)], .zero, mods)
                    case .replace:
                        let text = try XCTUnwrap(event.text)
                        screen.runtime.set("message", .string(text))
                        screen.frame(size, scale: 1, time: time)
                        let slot = try XCTUnwrap(screen.document.slot(named: "message"))
                        let step = packet([surface(time), [], [[0, .int(slot), .string(text)]], []])
                        return try Measurer.$placed.withValue(texts()) {
                            try withExtendedLifetime(page) { try loom_page_step(page.id, step, step.count).bytes() }
                        }
                    }
                }
                copied = nil
                screen.key("c", modifiers: 18)
                let copy = try send([4, "c"], .zero, 18)
                let label = "\(name) #\(index) \(event.kind) at \(time)"
                func selection(_ bytes: [UInt8]) -> Int? {
                    guard bytes.starts(with: "LPU1".utf8), bytes.count >= 9 else { return nil }
                    let offset = 9 + 5 * Int(LoomWireBytes.u32(bytes.span, at: 5))
                    return bytes.dropFirst(offset).starts(with: "LPT1".utf8) ? offset + 4 : nil
                }
                let state = response.starts(with: "LPF1".utf8) ? copy : response
                guard let selected = screen.painter.selection, let element = selected.element else {
                    XCTAssertNil(selection(state), label)
                    XCTAssertNil(selection(copy), label)
                    continue
                }
                guard var offset = selection(state), let copyOffset = selection(copy) else {
                    missing.insert(name)
                    if notInRustYet.contains(name) {
                        XCTAssertNil(selection(state), label)
                        XCTAssertNil(selection(copy), label)
                        continue
                    }
                    XCTFail("No Rust selection for \(label), Swift selected \(selected.selected.debugDescription)")
                    continue
                }
                func integer() -> Int {
                    defer { offset += 4 }
                    return Int(LoomWireBytes.u32(state.span, at: offset))
                }
                func number() -> Double {
                    defer { offset += 8 }
                    return Double(bitPattern: LoomWireBytes.u64(state, at: offset))
                }
                let n = Int(LoomWireBytes.u32(copy.span, at: copyOffset))
                let value = String(decoding: copy.dropFirst(copyOffset + 4).prefix(n), as: UTF8.self)
                XCTAssertEqual(n == 0 ? nil : value, copied, label)
                let payload = integer()
                offset += payload
                let range = selected.text.units(selected.range)
                XCTAssertEqual(integer(), elements.firstIndex { $0 === element }, label)
                XCTAssertEqual(integer(), range.location, label)
                XCTAssertEqual(integer(), NSMaxRange(range), label)
                let length = integer()
                let text = String(decoding: state.dropFirst(offset).prefix(length), as: UTF8.self)
                XCTAssertEqual(text.isEmpty ? nil : text, screen.selectedText, label)
                offset += length
                let rects = screen.type.selectable(element).selectionRects(selected.range)
                let count = integer()
                XCTAssertEqual(count, rects.count, label)
                for r in rects.prefix(count) {
                    for side in [r.minX, r.minY, r.width, r.height] { XCTAssertEqual(number(), side, accuracy: 0.5, label) }
                }
            }
        }

        XCTAssertEqual(missing, notInRustYet)
    }
}
#endif
