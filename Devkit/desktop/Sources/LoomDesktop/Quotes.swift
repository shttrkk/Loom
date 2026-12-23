import Foundation
import LoomCore

struct Quoted: Hashable {
    var range: Range<Int>
    let quote: LoomQuote
    let title: Span?
}

final class QuotedText: TextBlock {
    struct Box {
        var frame: CGRect
        let quote: LoomQuote
        let title: TextBlock?

        var header: CGRect? { title == nil ? nil : CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: 22) }
    }

    private struct Part {
        let start: Int
        var end: Int
        let quote: Int?
    }

    let boxes: [Box]
    private let blocks: [TextBlock]
    private let rows: [Row]
    private let tops: [Double]

    init(_ key: Typesetter.Key, _ type: Typesetter) {
        let parts = Self.parts(key), length = key.spans.reduce(0) { $0 + $1.text.utf8.count }
        let unboxed = key.limit > 0 && key.truncation != 3 ? key.limit - 1 : .max
        var boxes: [Box] = [], blocks: [TextBlock] = [], rows: [Row] = [], tops: [Double] = [], widths: [Double] = []
        var baselines: [Double] = [], top = 0.0, widest = 0.0
        for (index, part) in parts.enumerated() where key.limit <= 0 || rows.count < key.limit {
            let quoted = part.quote.map { key.quotes[$0] }, space = quoted?.quote.space ?? 0
            let room = quoted == nil ? 0 : space * 2 + 20, width = max(0, key.width - room)
            let stop = index + 1 < parts.count ? part.end + 1 : max(part.end, min(length, part.start + 1))
            let block = type.block(Typesetter.Key(spans: Self.cut(key.spans, part.start..<stop), width: width, limit: key.limit > 0 ? key.limit - rows.count : 0,
                                                  truncation: key.truncation, lineHeight: key.lineHeight))
            blocks.append(block)
            let height = blocks[0].height, line = key.lineHeight ?? (blocks[0].ascent + blocks[0].descent).rounded(.down), spacing = height - line
            let title = quoted?.title.map { type.block(Typesetter.Key(spans: [$0], width: width, limit: 1)) }
            if quoted != nil { top += space + spacing + (title != nil && rows.count < unboxed ? 20 : 0) }
            for i in 0..<block.lines where block.start(i) <= part.end - part.start {
                let baseline = (top + line - spacing * 2).rounded(.down), wide = block.widths[i].rounded(.up)
                widest = max(widest, wide + room)
                if let quoted, rows.count < unboxed {
                    let header = title != nil && i == 0 ? 20.0 : 0
                    let frame = CGRect(x: 0, y: baseline - line - header, width: max(wide, Double(title?.size.width ?? 0)) + room,
                                       height: line + space * 2 + header)
                    if i == 0 { boxes.append(Box(frame: frame, quote: quoted.quote, title: title)) }
                    boxes[boxes.count - 1].frame = boxes[boxes.count - 1].frame.union(frame)
                }
                rows.append(Row(id: block.id, line: UInt32(i), byte: part.start, inset: space * 2))
                tops.append(top)
                baselines.append(baseline)
                widths.append(block.widths[i])
                top += height
            }
            if quoted != nil, rows.count <= unboxed { top += space * 1.5 }
        }
        let widestBox = boxes.map(\.frame.width).max() ?? 0
        for i in boxes.indices { boxes[i].frame.size.width = widestBox }
        self.boxes = boxes
        self.blocks = blocks
        self.rows = rows
        self.tops = tops
        super.init(size: CGSize(width: max(widest, Double(widestBox)), height: top), truncated: blocks.contains(where: \.truncated),
                   baselines: baselines, widths: widths, metrics: blocks[0])
    }

    private static func parts(_ key: Typesetter.Key) -> [Part] {
        let text = key.spans.flatMap { Array($0.text.utf8) }
        var parts: [Part] = [], start = 0, next = 0
        while start < text.count {
            let end = text[start...].firstIndex(of: 10) ?? text.count
            while next < key.quotes.count, key.quotes[next].range.lowerBound < max(end, start + 1) { next += 1 }
            let quote = next > 0 && key.quotes[next - 1].range.upperBound > start ? next - 1 : nil
            if let last = parts.last, last.quote == quote {
                parts[parts.count - 1].end = end
            } else {
                parts.append(Part(start: start, end: end, quote: quote))
            }
            start = end + 1
        }
        return parts
    }

    private static func cut(_ spans: [Span], _ range: Range<Int>) -> [Span] {
        var at = 0
        return spans.compactMap { span in
            let bytes = span.text.utf8, shared = range.clamped(to: at..<(at + bytes.count))
            defer { at += bytes.count }
            guard !shared.isEmpty else { return nil }
            var part = span
            part.text = String(Substring(bytes.dropFirst(shared.lowerBound - at).prefix(shared.count)))
            return part
        }
    }

    override func row(_ line: Int) -> Row { rows[line] }

    override func line(at y: Double) -> Int { tops.lastIndex { $0 <= y } ?? 0 }

    override func lead(_ line: Int, width: Double, align: Align) -> Double { shift(width, align) + (rows.indices.contains(line) ? rows[line].inset : 0) }

    func shift(_ width: Double, _ align: Align) -> Double {
        let free = max(0, width - Double(size.width))
        return align == .center ? (free / 2).rounded() : align == .end ? free : 0
    }
}

extension LoomRun {
    var opensHeader: Bool { quote.map { $0.link != nil && $0.header?.isEmpty == false } ?? false }
}

extension Typesetter.Placed {
    var headers: [(text: String, target: String, frame: CGRect)] {
        guard let quoted = block as? QuotedText else { return [] }
        let left = Double(origin.x) + quoted.shift(width, align)
        return quoted.boxes.compactMap { box in
            guard let target = box.quote.link, let frame = box.header else { return nil }
            return (box.quote.header ?? "", target, frame.offsetBy(dx: left, dy: origin.y))
        }
    }
}

extension Typesetter {
    func quote(_ quote: LoomQuote, _ bytes: Range<Int>, _ font: FontSpec, into quotes: inout [Quoted]) {
        if let last = quotes.last, last.quote == quote, last.range.upperBound == bytes.lowerBound {
            quotes[quotes.count - 1].range = last.range.lowerBound..<bytes.upperBound
            return
        }
        var font = font
        font.weight = "medium"
        let title = quote.header.flatMap { $0.isEmpty ? nil : Span(text: $0, face: palette.face(font)) }
        quotes.append(Quoted(range: bytes, quote: quote, title: title))
    }
}

extension Painter {
    func quotes(_ block: TextBlock, _ c: Canvas, x: Double, y: Double, width: Double, align: Align) {
        guard let quoted = block as? QuotedText else { return }
        for box in quoted.boxes {
            let frame = box.frame.offsetBy(dx: x + quoted.shift(width, align), dy: y), color = palette.ink(box.quote.color, "accent")
            let fill = box.quote.code ? palette.ink(box.quote.tertiary) ?? color : color
            c.fill(frame, Radii(3), fill.faded(box.quote.code ? 0.25 : 0.1))
            if let title = box.title, let header = box.header {
                var corners = Radii(3)
                corners.bl = 0
                corners.br = 0
                c.fill(CGRect(origin: frame.origin, size: header.size), corners, color.faded(0.2))
                let top = ((22 - (title.ascent + title.descent).rounded(.up)) / 2).rounded(.down) - 1 + title.ascent.rounded(.up)
                c.text(title, x: Double(frame.minX) + 8, y: Double(frame.minY) + top - (title.baselines.first ?? 0), width: Double(title.size.width), align: .start, tint: color)
            }
            c.clipping(CGRect(x: frame.minX, y: frame.minY, width: 3, height: frame.height), Radii()) { $0.fill(frame, Radii(3), color) }
        }
    }
}
