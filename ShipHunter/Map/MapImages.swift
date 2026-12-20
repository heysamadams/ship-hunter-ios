import UIKit

extension UIColor {
    convenience init(hex: String) {
        var v: UInt64 = 0
        Scanner(string: hex.replacingOccurrences(of: "#", with: "")).scanHexInt64(&v)
        self.init(red: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255, blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }
    static let shBlue = UIColor(hex: "#0A6CFF")
    static let shMagenta = UIColor(hex: "#FF00FF")
    static let shGreen = UIColor(hex: "#34C759")
    static let shOrange = UIColor(hex: "#F08C3A")
}

/// Images drawn in code for the map's symbol layers (no font glyphs needed, so labels work offline).
enum MapImages {
    static func shipName(type: ShipType, moving: Bool, old: Bool, dark: Bool) -> String {
        "ship-\(type.rawValue)-\(moving ? "m" : "s")-\(old ? "o" : "n")-\(dark ? "d" : "l")"
    }

    /// Ship marker, same as the prototype: a 40 pt circle in the type colour with a 3 pt white
    /// (day) or black (night) ring and a soft shadow. Moving = white arrow (the whole image is
    /// rotated to the course on the map); stopped = white anchor.
    static let markerSize: CGFloat = 60
    static func ship(type: ShipType, moving: Bool, old: Bool, dark: Bool) -> UIImage {
        let S = markerSize
        return UIGraphicsImageRenderer(size: CGSize(width: S, height: S)).image { ctx in
            let c = ctx.cgContext
            let r = CGRect(x: (S - 40) / 2, y: (S - 40) / 2, width: 40, height: 40)
            c.saveGState()
            if old { c.setAlpha(0.45) }
            c.setShadow(offset: CGSize(width: 0, height: 3), blur: 8, color: UIColor.black.withAlphaComponent(0.3).cgColor)
            (dark ? UIColor.black : UIColor.white).setFill()
            UIBezierPath(ovalIn: r.insetBy(dx: -3, dy: -3)).fill()
            c.setShadow(offset: .zero, blur: 0, color: nil)
            let base = UIColor(hex: type.hex)
            (old ? desaturate(base) : base).setFill()
            UIBezierPath(ovalIn: r).fill()
            drawGlyph(in: r, moving: moving, color: .white)
            c.restoreGState()
        }
    }

    /// The white arrow (viewBox -12..12) or anchor glyph (viewBox 0..24) at 62% / 56% of the badge.
    static func drawGlyph(in r: CGRect, moving: Bool, color: UIColor) {
        guard let c = UIGraphicsGetCurrentContext() else { return }
        c.saveGState()
        if moving {
            let side = r.width * 0.62, k = side / 24
            c.translateBy(x: r.midX, y: r.midY); c.scaleBy(x: k, y: k)
            let p = UIBezierPath()
            p.move(to: CGPoint(x: 0, y: -9)); p.addLine(to: CGPoint(x: 6.5, y: 7))
            p.addLine(to: CGPoint(x: 0, y: 3.6)); p.addLine(to: CGPoint(x: -6.5, y: 7)); p.close()
            p.lineJoinStyle = .round; p.lineWidth = 1.6
            color.setFill(); color.setStroke(); p.fill(); p.stroke()
        } else {
            let side = r.width * 0.56, k = side / 24
            c.translateBy(x: r.midX - side / 2, y: r.midY - side / 2); c.scaleBy(x: k, y: k)
            let p = UIBezierPath(ovalIn: CGRect(x: 9.8, y: 2.8, width: 4.4, height: 4.4))
            p.move(to: CGPoint(x: 12, y: 7.2)); p.addLine(to: CGPoint(x: 12, y: 21))
            p.move(to: CGPoint(x: 7.5, y: 11)); p.addLine(to: CGPoint(x: 16.5, y: 11))
            p.move(to: CGPoint(x: 4.5, y: 14.5))
            p.addArc(withCenter: CGPoint(x: 12, y: 14.5), radius: 7.5, startAngle: .pi, endAngle: 0, clockwise: false)
            p.lineWidth = 2.4; p.lineCapStyle = .round; p.lineJoinStyle = .round
            color.setStroke(); p.stroke()
        }
        c.restoreGState()
    }

    private static func desaturate(_ col: UIColor) -> UIColor {
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        col.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        return UIColor(hue: h, saturation: s * 0.3, brightness: b, alpha: a)
    }

    /// Ring around the selected ship (drawn under the marker): day = ink ring outside the white edge, night = black.
    static func selectedRing(dark: Bool) -> UIImage {
        let S = markerSize
        return UIGraphicsImageRenderer(size: CGSize(width: S, height: S)).image { _ in
            let r = CGRect(x: (S - 54) / 2, y: (S - 54) / 2, width: 54, height: 54)
            (dark ? UIColor.black : UIColor(hex: "#1B2230")).setFill()
            UIBezierPath(ovalIn: r).fill()
        }
    }

    /// Dashed orange-red ring for old signals.
    static func oldRing() -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: markerSize, height: markerSize)).image { _ in
            let p = UIBezierPath(ovalIn: CGRect(x: 4, y: 4, width: 52, height: 52))
            p.lineWidth = 2.5
            p.setLineDash([5, 4], count: 2, phase: 0)
            UIColor(hex: "#D9480F").setStroke(); p.stroke()
        }
    }

    /// A text pill (ship names, ring tags "5 nm").
    /// Source dot: 12 pt circle with a 2 pt white edge (prototype `.mk .src`).
    static func dot(hex: String) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 16, height: 16)).image { _ in
            UIColor.white.setFill()
            UIBezierPath(ovalIn: CGRect(x: 0, y: 0, width: 16, height: 16)).fill()
            UIColor(hex: hex).setFill()
            UIBezierPath(ovalIn: CGRect(x: 2, y: 2, width: 12, height: 12)).fill()
        }
    }

    static func pill(_ text: String, dark: Bool, bold: Bool = true, size: CGFloat = 13, pad: CGSize = CGSize(width: 7, height: 2)) -> UIImage {
        let font = UIFont.systemFont(ofSize: size, weight: bold ? .bold : .regular)
        let fg = dark ? UIColor(hex: "#F2F3F5") : UIColor(hex: "#1B2230")
        let bg = dark ? UIColor(red: 30/255, green: 33/255, blue: 38/255, alpha: 0.88) : UIColor.white.withAlphaComponent(0.88)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: fg]
        let ts = (text as NSString).size(withAttributes: attrs)
        let sz = CGSize(width: ceil(ts.width) + pad.width * 2, height: ceil(ts.height) + pad.height * 2)
        return UIGraphicsImageRenderer(size: sz).image { _ in
            let r = CGRect(origin: .zero, size: sz)
            let p = UIBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), cornerRadius: min(12, sz.height / 2))
            bg.setFill(); p.fill()
            UIColor.black.withAlphaComponent(dark ? 0.6 : 0.25).setStroke(); p.lineWidth = 1; p.stroke()
            (text as NSString).draw(at: CGPoint(x: pad.width, y: pad.height), withAttributes: attrs)
        }
    }

    /// Depth label like the prototype's .dl: "50 m", semibold 10.5, blue text with a soft halo.
    static func depthLabel(_ lev: Int, dark: Bool) -> UIImage {
        let text = "\(lev) m" as NSString
        let font = UIFont.systemFont(ofSize: 10.5, weight: .semibold)
        let fg = UIColor(hex: dark ? "#8EC3F0" : "#2F6EA8")
        let halo = dark ? UIColor.black : UIColor.white
        let ts = text.size(withAttributes: [.font: font])
        let sz = CGSize(width: ceil(ts.width) + 8, height: ceil(ts.height) + 8)
        return UIGraphicsImageRenderer(size: sz).image { ctx in
            ctx.cgContext.setShadow(offset: .zero, blur: 3, color: halo.cgColor)
            for _ in 0..<3 { text.draw(at: CGPoint(x: 4, y: 4), withAttributes: [.font: font, .foregroundColor: fg]) }
        }
    }

    /// Small green triangle where a distance ring crosses the track line.
    static func ringArrow() -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 16, height: 14)).image { _ in
            let p = UIBezierPath()
            p.move(to: CGPoint(x: 8, y: 2.5)); p.addLine(to: CGPoint(x: 13.2, y: 10.5)); p.addLine(to: CGPoint(x: 2.8, y: 10.5)); p.close()
            p.lineJoinStyle = .round
            UIColor.white.setStroke(); p.lineWidth = 2; p.stroke()
            UIColor.shGreen.setFill(); p.fill()
        }
    }

    /// Saved-time dot.
    static func markDot() -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 18, height: 18)).image { _ in
            let p = UIBezierPath(ovalIn: CGRect(x: 2, y: 2, width: 14, height: 14))
            UIColor.white.setStroke(); p.lineWidth = 3; p.stroke()
            UIColor.shMagenta.setFill(); p.fill()
        }
    }
}
