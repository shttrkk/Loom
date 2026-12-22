import Foundation

public enum LoomModalLayout {
    public static func contentSize(_ requested: CGSize) -> CGSize {
        CGSize(width: max(requested.width, 2), height: max(requested.height, 2))
    }

    public static func containerSize(content: CGSize, hasBorder: Bool) -> CGSize {
        hasBorder ? CGSize(width: content.width + 2, height: content.height + 2) : content
    }

    public static func contentFrame(in container: CGSize, hasBorder: Bool) -> CGRect {
        let frame = CGRect(origin: .zero, size: container)
        return hasBorder ? frame.insetBy(dx: 1, dy: 1) : frame
    }

    public static func centered(_ size: CGSize, in bounds: CGSize) -> CGRect {
        CGRect(x: ((bounds.width - size.width) / 2).rounded(), y: ((bounds.height - size.height) / 2).rounded(), width: size.width, height: size.height)
    }

    public static func footer(height: CGFloat, in content: CGSize) -> CGRect {
        let height = min(height, content.height)
        return CGRect(x: 0, y: content.height - height, width: content.width, height: height)
    }
}
