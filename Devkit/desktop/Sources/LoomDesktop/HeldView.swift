import LoomCore

struct HeldView {
    private(set) var element: Element
    private let origin: Element
    private weak var rows: Element?
    private var key = Value.null
    private var path: [Int] = []

    init(_ element: Element, in runtime: LoomRuntime) {
        self.element = element
        origin = element
        var x = element, steps: [Int] = []
        while let parent = x.parent {
            if parent.isLazy {
                rows = parent
                key = runtime.rowKey(of: x) ?? .null
                path = steps.reversed()
                return
            }
            guard let i = parent.children.firstIndex(where: { $0 === x }) else { return }
            steps.append(i)
            x = parent
        }
    }

    mutating func follow(in runtime: LoomRuntime) -> Element {
        guard key != .null, !isShown(element, in: runtime) else { return element }
        var x = rows?.children.first { runtime.rowKey(of: $0) == key }
        for i in path { x = x.flatMap { $0.children.indices.contains(i) ? $0.children[i] : nil } }
        element = x.flatMap { $0.node == origin.node && isShown($0, in: runtime) ? $0 : nil } ?? origin
        return element
    }

    private func isShown(_ element: Element, in runtime: LoomRuntime) -> Bool {
        var x = element, row: Element?
        while let parent = x.parent {
            if row == nil, parent.isLazy { row = x }
            x = parent
        }
        return x === runtime.root && row.flatMap { runtime.rowKey(of: $0) } == key
    }
}
