import AppKit

/// 输入框、标注几何和成图都以画布逻辑点排版。软换行只由框宽决定，不改写用户输入的文字。
package struct AnnotationTextLayout {
    private static let options: NSString.DrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
    private let font: NSFont
    private let capsule: Bool
    private var wrapWidth: CGFloat?
    package let padX: CGFloat
    package let padY: CGFloat

    init(fontSize: CGFloat, capsule: Bool) {
        self.font = NSFont.systemFont(ofSize: fontSize, weight: .semibold)
        self.capsule = capsule
        padX = capsule ? max(9, round(fontSize * 0.52)) : 2
        padY = capsule ? max(5, round(fontSize * 0.28)) : 1
    }

    package init(_ style: AnnotationStyle, editing previous: Annotation? = nil) {
        self.init(fontSize: style.fontSize, capsule: style.textCapsule)
        // 已折行的标注向左移后，双击重编辑仍沿用原来的行宽。单行文字可继续向右输入。
        if let previous, case .text(_, let value, let size, _) = previous.payload, size.width > 0,
           size.width < AnnotationTextLayout(previous.style).measure(value, maxWidth: .greatestFiniteMagnitude).width {
            wrapWidth = size.width
        }
    }

    func measure(_ text: String, maxWidth: CGFloat) -> CGSize {
        func bounds(_ width: CGFloat) -> CGSize {
            (text as NSString).boundingRect(
                with: CGSize(width: width, height: .greatestFiniteMagnitude),
                options: Self.options, attributes: [.font: font]
            ).size
        }
        let natural = bounds(.greatestFiniteMagnitude)
        // 混排中文标点和表情时，系统输入控件的字形取整可能比字符串测量多出不到一点。
        let width = min(maxWidth, ceil(max(capsule ? 24 : 12, natural.width + 2 * padX + 1)))
        let inner = max(1, width - 2 * padX)
        // 折行后保留实际排版宽度，不能再收窄到最长一行的笔画宽度。
        let height = natural.width > inner ? bounds(inner).height : natural.height
        return CGSize(width: width, height: ceil(max(font.pointSize * (capsule ? 1.5 : 1.25), height + 2 * padY)))
    }

    /// 常规输入从左上角开始，拖动缩放柄时固定对角。贴底时整框上移，不压扁最后一行。
    package func frame(_ text: String, at anchor: CGPoint, within limit: CGRect?,
                       fromRight: Bool = false, fromBottom: Bool = false) -> CGRect {
        guard let limit, !limit.isEmpty else {
            return CGRect(origin: anchor, size: measure(text, maxWidth: .greatestFiniteMagnitude))
        }
        let space = fromRight ? anchor.x - limit.minX : limit.maxX - anchor.x
        let width = min(limit.width, max(80, font.pointSize + 2 * padX, min(wrapWidth ?? space, space)))
        var size = measure(text, maxWidth: width)
        // 靠边的窄列装不下时，优先利用另一侧空白，仍放不下也保留完整文字和高度。
        if size.height > limit.height && width < limit.width {
            let wider = measure(text, maxWidth: limit.width)
            if wider.height < size.height { size = wider }
        }
        let x = fromRight ? anchor.x - size.width : anchor.x
        let y = fromBottom ? anchor.y - size.height : anchor.y
        let rect = CGRect(origin: CGPoint(x: x, y: y), size: size)
        return CGRect(origin: Geometry.clampRect(rect, within: limit).origin, size: size)
    }

    func draw(_ text: String, in box: CGRect, attributes: [NSAttributedString.Key: Any]) {
        let origin = capsule ? CGPoint(x: box.minX + padX, y: box.minY + padY) : box.origin
        let rect = CGRect(origin: origin, size: CGSize(width: max(1, box.width - 2 * padX), height: box.height))
        (text as NSString).draw(with: rect, options: Self.options, attributes: attributes)
    }
}
