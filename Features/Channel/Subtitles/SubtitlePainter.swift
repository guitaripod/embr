import EmbrCore
import UIKit

/// Lays out and draws subtitles: one rounded back for each page, its rows in the middle of it.
struct SubtitlePainter: Equatable {
    var blocks: [SubtitleStage.Block]
    var style: SubtitleStyle
    /// The type size in points.
    var points: CGFloat

    private var font: UIFont { style.font(of: points) }
    private var rowHeight: CGFloat { (font.lineHeight * 1.06).rounded(.up) }
    private var padding: CGSize { CGSize(width: (points * 0.52).rounded(), height: (points * 0.2).rounded()) }
    private var gap: CGFloat { (points * 0.24).rounded() }
    /// Room around the backs for light that reaches past them.
    private var margin: CGFloat { style.glow == nil ? 3 : (points * 0.9).rounded(.up) }

    /// The room everything needs, light included.
    var size: CGSize {
        guard !blocks.isEmpty else { return .zero }
        let sizes = blocks.map(size(of:))
        return CGSize(
            width: (sizes.map(\.width).max() ?? 0) + 2 * margin,
            height: sizes.reduce(0) { $0 + $1.height } + gap * CGFloat(sizes.count - 1) + 2 * margin
        )
    }

    /// How far the drawing reaches past the backs on each side.
    var bleed: CGFloat { margin }

    func draw(in bounds: CGRect) {
        var top = bounds.minY + margin
        for block in blocks {
            let size = size(of: block)
            let frame = CGRect(x: bounds.midX - size.width / 2, y: top, width: size.width, height: size.height)
            drawBack(in: frame)
            drawRows(of: block, in: frame)
            top = frame.maxY + gap
        }
    }

    private func size(of block: SubtitleStage.Block) -> CGSize {
        let widest = block.rows.map(width(of:)).max() ?? 0
        return CGSize(width: widest + 2 * padding.width, height: rowHeight * CGFloat(block.rows.count) + 2 * padding.height)
    }

    private func width(of row: String) -> CGFloat {
        (row as NSString).size(withAttributes: [.font: font]).width.rounded(.up)
    }

    private func drawBack(in frame: CGRect) {
        guard style.back.cgColor.alpha > 0 else { return }
        style.back.setFill()
        UIBezierPath(roundedRect: frame, cornerRadius: min(points * style.corner, frame.height / 2)).fill()
    }

    private func drawRows(of block: SubtitleStage.Block, in frame: CGRect) {
        var said = style.pace == .words ? Int((block.said * Double(block.rows.reduce(0) { $0 + $1.count })).rounded(.up)) : .max
        for (index, row) in block.rows.enumerated() {
            let origin = CGPoint(
                x: frame.midX - width(of: row) / 2,
                y: frame.minY + padding.height + rowHeight * CGFloat(index) + (rowHeight - font.lineHeight) / 2
            )
            drawUnder(row, at: origin)
            text(row, said: said).draw(at: origin)
            if said != .max { said = max(0, said - row.count) }
        }
    }

    /// The outline, relief, shadow or glow a row stands on.
    private func drawUnder(_ row: String, at origin: CGPoint) {
        let offset = max(1, points * 0.055)
        switch style.edge {
        case .none:
            break
        case .outline:
            NSAttributedString(string: row, attributes: [.font: font, .strokeColor: style.edgeColor, .strokeWidth: 16, .foregroundColor: style.edgeColor]).draw(at: origin)
        case .shadow:
            shadowed(row, color: style.edgeColor.withAlphaComponent(0.9), blur: points * 0.16, offset: CGSize(width: 0, height: offset)).draw(at: origin)
        case .raised:
            NSAttributedString(string: row, attributes: [.font: font, .foregroundColor: style.edgeColor]).draw(at: CGPoint(x: origin.x + offset, y: origin.y + offset))
        case .depressed:
            NSAttributedString(string: row, attributes: [.font: font, .foregroundColor: style.edgeColor]).draw(at: CGPoint(x: origin.x - offset, y: origin.y - offset))
        }
        guard let glow = style.glow else { return }
        for blur in [0.7, 0.3] {
            shadowed(row, color: glow, blur: points * blur, offset: .zero).draw(at: origin)
        }
    }

    private func shadowed(_ row: String, color: UIColor, blur: CGFloat, offset: CGSize) -> NSAttributedString {
        let shadow = NSShadow()
        shadow.shadowColor = color
        shadow.shadowBlurRadius = blur
        shadow.shadowOffset = offset
        return NSAttributedString(string: row, attributes: [.font: font, .foregroundColor: style.text, .shadow: shadow])
    }

    /// The row with the words from letter `said` on dimmed; a word lights up whole as its first letter is said.
    private func text(_ row: String, said: Int) -> NSAttributedString {
        let text = NSMutableAttributedString(string: row, attributes: [.font: font, .foregroundColor: style.text])
        guard said < row.count else { return text }
        let start = row.index(row.startIndex, offsetBy: max(0, said))
        let lit = said > 0 ? row[start...].firstIndex(of: " ") ?? row.endIndex : start
        text.addAttribute(.foregroundColor, value: style.text.withAlphaComponent(style.text.cgColor.alpha * 0.42), range: NSRange(lit..., in: row))
        return text
    }
}
