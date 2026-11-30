import AppKit

// The live mouse picture (app/MousePage.cs, MousePicture): a mouse with its light glowing as the effect runs, and beside it the DPI,
// the stage and the report rate.
// The PRO family's shape (the G Pro Wireless, the PRO X SUPERLIGHTs), from a photo: a dome at each end, nearly straight sides, the
// buttons in grooves set in from the sides, the wheel in its slot, side buttons on both sides, the DPI dots and the light on the palm,
// drawn as G-Lite's logo. dex: the PRO X 2 DEX, right-handed, from its photo: narrower at the front than at the rear, a slight waist on
// the left below the side buttons. g502: the G502 family's, traced from a schematic of the G502 LIGHTSPEED: the buttons as blades
// either side of a strip with the wheel, the mode button and G9, G7 and G8 on the left, the thumb rest bulging at the left rear, the
// palm with the logo and the DPI lights, both lit in the mouse's colour. g305: the G305 and G304's (app/MouseShapes.cs, G305Shape), traced
// from its top view: straight front edges to sharp corners, sides splaying out with an inner line each, an egg-shaped palm, the strip
// with the wheel, the DPI button and the LED under it, the mouse's one light; side buttons along the left edge, two rings and the logo
// unlit. g203: the G203 and G102 on the G305's outline (G203Shape), the logo and the strip along the rear edge lit, no rings. Other mice
// get a plain rounded shape.
final class MousePicture: NSView {
    private static let textGap: CGFloat = 70, textWidth: CGFloat = 220
    private static let border = NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(rgb: 0x4A4A4A) : NSColor(rgb: 0xA8A8A8) }
    var pro = false, dex = false, g502 = false, g305 = false, g203 = false
    private var light: MouseLight?
    private var dpi = 0
    private var stage = "", rate = ""
    private let clock = Date()
    private var timer: Timer?

    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        heightAnchor.constraint(equalToConstant: 150).isActive = true
    }

    required init?(coder: NSCoder) { fatalError() }

    // light nil: no lighting known, drawn cycling as the Windows picture does.
    func display(_ newLight: MouseLight?, dpi newDpi: Int, stage newStage: String, rate newRate: String) {
        light = newLight
        dpi = newDpi
        stage = newStage
        rate = newRate
        needsDisplay = true
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        timer?.invalidate()
        timer = window == nil ? nil : Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            guard let self = self, self.window?.isVisible == true else { return }
            self.needsDisplay = true
        }
    }

    private func glow(_ seconds: Double) -> (Double, Double, Double) {
        guard let light = light else { return KeyPicture.hsv(seconds / 8, 1, 1) }
        let color = (Double(light.color >> 16 & 0xFF) / 255, Double(light.color >> 8 & 0xFF) / 255, Double(light.color & 0xFF) / 255)
        let brightness = Double(light.bright) / 100, period = max(1, Double(light.period) / 1000)
        func scale(_ rgb: (Double, Double, Double), _ factor: Double) -> (Double, Double, Double) {
            let f = max(0, min(1, factor))
            return (rgb.0 * f, rgb.1 * f, rgb.2 * f)
        }
        switch light.effect {
        case 0x01: return scale(color, brightness)
        case 0x0A: return scale(color, brightness * (0.5 - 0.5 * cos(2 * Double.pi * seconds / period)))
        case 0x03: return scale(KeyPicture.hsv(seconds / period, 1, 1), brightness)
        // One colour stands for them all: the first LED's.
        case MouseProtocol.eachLed:
            let first = light.leds?.first ?? light.color
            return scale((Double(first >> 16 & 0xFF) / 255, Double(first >> 8 & 0xFF) / 255, Double(first & 0xFF) / 255), brightness)
        default: return (0, 0, 0)
        }
    }

    // Points across (0 left, 1 right) and down (0 front, 1 rear) a box.
    private static func point(_ box: CGRect) -> (CGFloat, CGFloat) -> CGPoint {
        { across, down in CGPoint(x: box.minX + box.width * across, y: box.minY + box.height * down) }
    }

    private static func lines(_ path: NSBezierPath, _ points: [CGPoint]) { for point in points { path.line(to: point) } }

    // The outline in its box: the G502's, the DEX's, the PRO family's (a little wider at the rear), or a plain rounded one.
    private func body(_ box: CGRect) -> NSBezierPath {
        if g502 { return MousePicture.g502Body(box) }
        if g305 || g203 { return MousePicture.g305Body(box) }
        if !pro { return NSBezierPath(roundedRect: box, xRadius: box.width / 2, yRadius: box.width / 2) }
        if dex { return MousePicture.dexBody(box) }
        let at = MousePicture.point(box)
        let path = NSBezierPath()
        path.move(to: at(0.5, 0))
        path.curve(to: at(0.985, 0.22), controlPoint1: at(0.79, 0), controlPoint2: at(0.98, 0.07))
        path.line(to: at(1, 0.7))
        path.curve(to: at(0.5, 1), controlPoint1: at(1, 0.92), controlPoint2: at(0.78, 1))
        path.curve(to: at(0, 0.7), controlPoint1: at(0.22, 1), controlPoint2: at(0, 0.92))
        path.line(to: at(0.015, 0.22))
        path.curve(to: at(0.5, 0), controlPoint1: at(0.02, 0.07), controlPoint2: at(0.21, 0))
        path.close()
        return path
    }

    // The two button blades at the front with the strip's notch between them, the right side, the rear, and the left side's thumb rest
    // and side buttons back up to the left blade.
    private static func g502Body(_ box: CGRect) -> NSBezierPath {
        let at = point(box)
        let path = NSBezierPath()
        path.move(to: at(0.21, 0.095))
        lines(path, [at(0.477, 0.018), at(0.485, 0.093), at(0.64, 0.095), at(0.621, 0.002), at(0.858, 0.089)])
        path.curve(to: at(0.966, 0.292), controlPoint1: at(0.9, 0.12), controlPoint2: at(0.95, 0.2))
        lines(path, [at(0.992, 0.704), at(0.975, 0.745)])
        path.curve(to: at(0.533, 1), controlPoint1: at(0.96, 0.9), controlPoint2: at(0.75, 1))
        path.curve(to: at(0.025, 0.698), controlPoint1: at(0.35, 1), controlPoint2: at(0.18, 0.85))
        path.line(to: at(0.005, 0.67))
        path.curve(to: at(0.08, 0.453), controlPoint1: at(0, 0.55), controlPoint2: at(0.01, 0.47))
        lines(path, [at(0.1, 0.45), at(0.084, 0.382), at(0.115, 0.328), at(0.098, 0.28), at(0.21, 0.095)])
        path.close()
        return path
    }

    // Symmetric, clockwise from the front's middle, the strip within it.
    private static func g305Body(_ box: CGRect) -> NSBezierPath {
        let at = point(box)
        let path = NSBezierPath()
        path.move(to: at(0.5, 0.004))
        path.curve(to: at(0.575, 0.012), controlPoint1: at(0.535, 0.005), controlPoint2: at(0.56, 0.008))
        path.curve(to: at(0.895, 0.083), controlPoint1: at(0.7, 0.028), controlPoint2: at(0.83, 0.058))
        path.curve(to: at(0.912, 0.105), controlPoint1: at(0.905, 0.088), controlPoint2: at(0.91, 0.095))
        path.line(to: at(0.998, 0.48))
        path.curve(to: at(0.5, 1), controlPoint1: at(1.01, 0.82), controlPoint2: at(0.78, 1))
        path.curve(to: at(0.002, 0.48), controlPoint1: at(0.22, 1), controlPoint2: at(-0.01, 0.82))
        path.line(to: at(0.088, 0.105))
        path.curve(to: at(0.105, 0.083), controlPoint1: at(0.09, 0.095), controlPoint2: at(0.095, 0.088))
        path.curve(to: at(0.43, 0.012), controlPoint1: at(0.17, 0.058), controlPoint2: at(0.3, 0.028))
        path.curve(to: at(0.5, 0.004), controlPoint1: at(0.445, 0.008), controlPoint2: at(0.47, 0.005))
        path.close()
        return path
    }

    // The outline's leftmost x at a height, from its flattened points.
    private static func leftEdge(_ path: NSBezierPath, _ y: CGFloat) -> CGFloat {
        let flat = path.flattened
        var points: [CGPoint] = []
        var element = [CGPoint](repeating: .zero, count: 3)
        for index in 0..<flat.elementCount where flat.element(at: index, associatedPoints: &element) != .closePath { points.append(element[0]) }
        var left = CGFloat.greatestFiniteMagnitude
        for i in points.indices {
            let from = points[i], to = points[(i + 1) % points.count]
            if (y < from.y && y < to.y) || (y > from.y && y > to.y) { continue }
            let x = abs(to.y - from.y) < 0.001 ? min(from.x, to.x) : from.x + (to.x - from.x) * (y - from.y) / (to.y - from.y)
            left = min(left, x)
        }
        return left
    }

    private func drawG305(_ box: CGRect) {
        let at = MousePicture.point(box)
        let path = body(box)
        // The side buttons along the left edge, half out of it, each end shortened by the round cap so the gap between them shows.
        for button: (CGFloat, CGFloat) in [(0.338, 0.475), (0.496, 0.64)] {
            let top = box.minY + box.height * button.0 + 3.5, bottom = box.minY + box.height * button.1 - 3.5
            let edge = NSBezierPath()
            for step in 0...8 {
                let y = top + (bottom - top) * CGFloat(step) / 8, point = CGPoint(x: MousePicture.leftEdge(path, y) - 1.5, y: y)
                if step == 0 { edge.move(to: point) } else { edge.line(to: point) }
            }
            edge.lineCapStyle = .round
            edge.lineJoinStyle = .round
            for (color, width) in [(MousePicture.border, CGFloat(7)), (KeyPicture.keyOff, CGFloat(5))] {
                color.setStroke()
                edge.lineWidth = width
                edge.stroke()
            }
        }
        KeyPicture.keyOff.setFill()
        path.fill()
        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        KeyPicture.background.setStroke()
        // The buttons' rear edges, from the sides up to the strip, and the second line inside each side, which ends at them.
        MousePicture.line(at(0, 0.482), at(0.43, 0.403))
        MousePicture.line(at(0.575, 0.403), at(1, 0.482))
        MousePicture.line(at(0.126, 0.1), at(0.06, 0.471))
        MousePicture.line(at(0.874, 0.1), at(0.94, 0.471))
        // The strip from the front to below the LED, within the outline.
        let strip = CGRect(origin: at(0.43, -0.05), size: CGSize(width: box.width * 0.145, height: box.height * 0.532))
        MousePicture.fill(strip, strip.width * 0.45, KeyPicture.background)
        NSGraphicsContext.restoreGraphicsState()
        MousePicture.border.setStroke()
        path.lineWidth = 1
        path.stroke()
        // The wheel, ridged, and the DPI button.
        let wheel = CGRect(origin: at(0.447, 0.122), size: CGSize(width: box.width * 0.113, height: box.height * 0.187))
        MousePicture.fill(wheel, box.width * 0.03, MousePicture.border)
        KeyPicture.background.setStroke()
        for ridge in 1..<8 {
            let y = wheel.minY + wheel.height * CGFloat(ridge) / 8
            MousePicture.line(CGPoint(x: wheel.minX + 1, y: y), CGPoint(x: wheel.maxX - 1, y: y), 1)
        }
        MousePicture.fill(CGRect(origin: at(0.455, 0.338), size: CGSize(width: box.width * 0.092, height: box.height * 0.072)), box.width * 0.04,
                          KeyPicture.keyOff, MousePicture.border)
        // Two small rings behind the strip, then the logo, not lit (the G203's is its light).
        if g305 {
            MousePicture.border.setStroke()
            for down: CGFloat in [0.532, 0.561] {
                let ring = NSBezierPath(ovalIn: CGRect(x: at(0.503, down).x - 2, y: at(0.503, down).y - 2, width: 4, height: 4))
                ring.lineWidth = 1
                ring.stroke()
            }
            let logo = box.width * 0.105, palm = at(0.503, 0.791)
            if let context = NSGraphicsContext.current?.cgContext {
                Logo.paint(context, CGRect(x: palm.x - logo, y: palm.y - logo, width: 2 * logo, height: 2 * logo), MousePicture.border, KeyPicture.keyOff)
            }
        }
    }

    private static func dexBody(_ box: CGRect) -> NSBezierPath {
        let at = point(box)
        let path = NSBezierPath()
        path.move(to: at(0.5, 0))
        path.curve(to: at(0.93, 0.18), controlPoint1: at(0.78, 0), controlPoint2: at(0.92, 0.06))
        path.curve(to: at(0.995, 0.72), controlPoint1: at(0.95, 0.4), controlPoint2: at(0.99, 0.55))
        path.curve(to: at(0.5, 1), controlPoint1: at(1, 0.92), controlPoint2: at(0.78, 1))
        path.curve(to: at(0.005, 0.75), controlPoint1: at(0.2, 1), controlPoint2: at(0, 0.9))
        path.curve(to: at(0.07, 0.5), controlPoint1: at(0.01, 0.62), controlPoint2: at(0.07, 0.58))
        path.curve(to: at(0.05, 0.2), controlPoint1: at(0.07, 0.38), controlPoint2: at(0.04, 0.28))
        path.curve(to: at(0.5, 0), controlPoint1: at(0.06, 0.06), controlPoint2: at(0.22, 0))
        path.close()
        return path
    }

    private static func fill(_ rect: CGRect, _ radius: CGFloat, _ color: NSColor, _ edge: NSColor? = nil) {
        let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        color.setFill()
        path.fill()
        if let edge = edge { edge.setStroke(); path.lineWidth = 1; path.stroke() }
    }

    private static func line(_ from: CGPoint, _ to: CGPoint, _ width: CGFloat = 1.5) {
        let path = NSBezierPath()
        path.move(to: from)
        path.line(to: to)
        path.lineWidth = width
        path.lineJoinStyle = .round
        path.stroke()
    }

    // The wheel in its slot, ridged.
    private static func wheel(_ slot: CGRect, slotRound: CGFloat, width: CGFloat, round: CGFloat) {
        fill(slot, slot.width * slotRound, KeyPicture.background)
        let wheel = CGRect(x: slot.minX + slot.width * (1 - width) / 2, y: slot.minY + slot.height * 0.08, width: slot.width * width,
                           height: slot.height * 0.84)
        fill(wheel, wheel.width * round, border)
        KeyPicture.background.setStroke()
        for ridge in 1..<8 {
            let y = wheel.minY + wheel.height * CGFloat(ridge) / 8
            line(CGPoint(x: wheel.minX + 1, y: y), CGPoint(x: wheel.maxX - 1, y: y), 1)
        }
    }

    // The plain shape and the PRO family's: their outline, the buttons' grooves, the wheel and the PRO's side buttons and DPI dots.
    private func drawBody(_ box: CGRect) {
        let x = box.minX, y = box.minY, width = box.width, height = box.height
        // Where the buttons end.
        let split = height * (dex ? 0.46 : pro ? 0.45 : 0.4)
        // Side buttons: both sides on the G Pro's family (ambidextrous), the left only on the DEX.
        if pro {
            for side: CGFloat in dex ? [0] : [0, 1] {
                for buttonTop: CGFloat in dex ? [0.28, 0.45] : [0.44, 0.53] {
                    MousePicture.fill(CGRect(x: x + (dex ? width * 0.05 : side * width) - 2.5, y: y + height * buttonTop, width: 5,
                                             height: height * (dex ? 0.16 : 0.085)), 2, KeyPicture.keyOff, MousePicture.border)
                }
            }
        }
        let path = body(box)
        KeyPicture.keyOff.setFill()
        path.fill()
        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        KeyPicture.background.setStroke()
        MousePicture.line(CGPoint(x: x + width / 2, y: y), CGPoint(x: x + width / 2, y: y + split))
        if pro {
            // The buttons' outer grooves, from the notch near the front to where they end (the DEX's, from its photo); their rear
            // corners are rounded, as on the mouse.
            let notch: CGFloat = dex ? 0.12 : 0.1, leftTop: CGFloat = dex ? 0.12 : 0.07, leftBottom: CGFloat = dex ? 0.15 : 0.1
            let rightTop: CGFloat = dex ? 0.91 : 0.93, rightBottom: CGFloat = dex ? 0.89 : 0.9
            let corner = width * 0.06, left = x + width * leftBottom, right = x + width * rightBottom, bottom = y + split
            let grooves = NSBezierPath()
            grooves.move(to: CGPoint(x: x, y: y + height * notch))
            grooves.line(to: CGPoint(x: x + width * leftTop, y: y + height * notch))
            grooves.line(to: CGPoint(x: left, y: bottom - corner))
            grooves.curve(to: CGPoint(x: left + corner, y: bottom), controlPoint1: CGPoint(x: left, y: bottom - corner * 0.45),
                          controlPoint2: CGPoint(x: left + corner * 0.45, y: bottom))
            grooves.line(to: CGPoint(x: right - corner, y: bottom))
            grooves.curve(to: CGPoint(x: right, y: bottom - corner), controlPoint1: CGPoint(x: right - corner * 0.45, y: bottom),
                          controlPoint2: CGPoint(x: right, y: bottom - corner * 0.45))
            grooves.line(to: CGPoint(x: x + width * rightTop, y: y + height * notch))
            grooves.line(to: CGPoint(x: x + width, y: y + height * notch))
            grooves.lineWidth = 1.5
            grooves.stroke()
        } else {
            MousePicture.line(CGPoint(x: x, y: y + split), CGPoint(x: x + width, y: y + split))
        }
        NSGraphicsContext.restoreGraphicsState()
        NSColor.separatorColor.setStroke()
        path.lineWidth = 1
        path.stroke()
        if pro {
            let slot = dex ? CGRect(x: x + width * 0.43, y: y + height * 0.135, width: width * 0.15, height: height * 0.165)
                : CGRect(x: x + width * 0.415, y: y + height * 0.11, width: width * 0.17, height: height * 0.17)
            MousePicture.wheel(slot, slotRound: 0.35, width: 0.5, round: 0.5)
        }
        if pro && !dex {
            MousePicture.border.setFill()
            for dot in 0..<3 {
                NSBezierPath(ovalIn: CGRect(x: x + width / 2 - 1.5, y: y + height * (0.485 + CGFloat(dot) * 0.03), width: 3, height: 3)).fill()
            }
        }
        if !pro {
            MousePicture.fill(CGRect(x: x + width / 2 - 4, y: y + height * 0.12, width: 8, height: height * 0.17), 4, KeyPicture.background)
        }
    }

    // The G502, in points across its box, traced from the schematic.
    private func drawG502(_ box: CGRect) {
        let at = MousePicture.point(box)
        let path = body(box)
        KeyPicture.keyOff.setFill()
        path.fill()
        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        KeyPicture.background.setStroke()
        // The strip between the buttons, each button's rear edge, and its outer edge along G7 and G8.
        MousePicture.line(at(0.485, 0.093), at(0.523, 0.549))
        MousePicture.line(at(0.64, 0.095), at(0.658, 0.52))
        MousePicture.line(at(0.255, 0.563), at(0.52, 0.5))
        MousePicture.line(at(0.66, 0.47), at(0.905, 0.513))
        let edges = NSBezierPath()
        edges.move(to: at(0.234, 0.095)); MousePicture.lines(edges, [at(0.22, 0.43), at(0.255, 0.563)])
        // The palm: its front edge across to the right side, its rear edge round the logo, and the rear's split.
        edges.move(to: at(0.192, 0.624)); MousePicture.lines(edges, [at(0.659, 0.527), at(0.88, 0.546), at(0.878, 0.668)])
        edges.curve(to: at(0.975, 0.745), controlPoint1: at(0.9, 0.7), controlPoint2: at(0.95, 0.71))
        edges.move(to: at(0.209, 0.626))
        edges.curve(to: at(0.523, 0.833), controlPoint1: at(0.215, 0.72), controlPoint2: at(0.27, 0.78))
        edges.line(to: at(0.523, 1))
        edges.lineWidth = 1.5
        edges.lineJoinStyle = .round
        edges.stroke()
        MousePicture.line(at(0.105, 0.274), at(0.23, 0.262))
        MousePicture.line(at(0.109, 0.289), at(0.25, 0.561))
        MousePicture.line(at(0.586, 0.835), at(0.611, 1))
        NSGraphicsContext.restoreGraphicsState()
        NSColor.separatorColor.setStroke()
        path.lineWidth = 1
        path.stroke()
        // The wheel in its slot, then the mode button and G9 below it; the arrows either side for its tilt.
        let origin = at(0.505, 0.16)
        MousePicture.wheel(CGRect(x: origin.x, y: origin.y, width: box.width * 0.135, height: box.height * 0.175), slotRound: 0.3, width: 0.56, round: 0.3)
        for (corner, size) in [(at(0.515, 0.357), CGSize(width: box.width * 0.125, height: box.height * 0.066)),
                               (at(0.52, 0.435), CGSize(width: box.width * 0.12, height: box.height * 0.078))] {
            MousePicture.fill(CGRect(origin: corner, size: size), 2, KeyPicture.keyOff, KeyPicture.background)
        }
        MousePicture.border.setFill()
        for arrow in [[at(0.405, 0.25), at(0.44, 0.237), at(0.44, 0.263)], [at(0.73, 0.25), at(0.695, 0.237), at(0.695, 0.263)]] {
            let triangle = NSBezierPath()
            triangle.move(to: arrow[0]); MousePicture.lines(triangle, [arrow[1], arrow[2]]); triangle.close()
            triangle.fill()
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        // The mouse and its text centred together, the text counted at a fixed width so the picture doesn't move as the DPI does.
        let height = bounds.height - 16, width = height * (g502 ? 0.57 : g305 || g203 || dex ? 0.54 : pro ? 0.5 : 0.6), y: CGFloat = 8
        let x = max(8, (bounds.width - width - MousePicture.textGap - MousePicture.textWidth) / 2)
        let box = CGRect(x: x, y: y, width: width, height: height)
        if g502 { drawG502(box) } else if g305 || g203 { drawG305(box) } else { drawBody(box) }

        let rgb = glow(Date().timeIntervalSince(clock)), top = max(rgb.0, rgb.1, rgb.2)
        let radius = width * (g502 ? 0.09 : g305 ? 0.025 : g203 ? 0.105 : dex ? 0.1 : pro ? 0.12 : 0.17)
        let center = CGPoint(x: x + width * (g502 ? 0.4 : g305 || g203 ? 0.503 : 0.5),
                             y: y + height * (g502 ? 0.686 : g305 ? 0.436 : g203 ? 0.791 : dex ? 0.74 : pro ? 0.75 : 0.68))
        // The G305's LED is small: its glow reaches further for its size.
        let reach = radius * (g305 ? 5 : 2.4)
        var fill: NSColor = pro || g502 || g305 || g203 ? MousePicture.border : KeyPicture.background
        if top > 0 {
            let full = NSColor(srgbRed: CGFloat(rgb.0 / top), green: CGFloat(rgb.1 / top), blue: CGFloat(rgb.2 / top), alpha: 1)
            fill = KeyPicture.background.blended(withFraction: CGFloat(top), of: full) ?? full
            // The light's glow on the shell, fading out from the logo.
            NSGraphicsContext.saveGraphicsState()
            body(box).addClip()
            NSGradient(starting: full.withAlphaComponent(CGFloat(110.0 / 255 * top)), ending: full.withAlphaComponent(0))?
                .draw(fromCenter: center, radius: 0, toCenter: center, radius: reach, options: [])
            NSGraphicsContext.restoreGraphicsState()
        }
        if g502 {
            fill.setStroke()
            for dpiLight in 0..<3 {
                let path = NSBezierPath()
                path.move(to: CGPoint(x: x + width * 0.183, y: y + height * (0.459 + CGFloat(dpiLight) * 0.036)))
                path.line(to: CGPoint(x: x + width * 0.168, y: y + height * (0.483 + CGFloat(dpiLight) * 0.036)))
                path.lineWidth = 1.5
                path.lineCapStyle = .round
                path.stroke()
            }
        }
        let logo = CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius)
        if g203 {
            // The strip along the rear edge, from the sides by the side buttons round the back.
            NSGraphicsContext.saveGraphicsState()
            let outline = body(box)
            outline.addClip()
            NSBezierPath(rect: CGRect(x: box.minX - box.width, y: box.minY + box.height * 0.55, width: 3 * box.width, height: box.height)).addClip()
            fill.setStroke()
            outline.lineWidth = 5
            outline.stroke()
            NSGraphicsContext.restoreGraphicsState()
        }
        if (pro || g502 || g203), let context = NSGraphicsContext.current?.cgContext {
            Logo.paint(context, logo, fill, KeyPicture.keyOff)
        } else {
            fill.setFill()
            NSBezierPath(ovalIn: logo).fill()
        }

        let textX = x + width + MousePicture.textGap, textTop = bounds.height / 2 - 46
        let big = NSAttributedString(string: dpi > 0 ? "\(dpi)" : "–", attributes: [
            .font: NSFont.systemFont(ofSize: 34, weight: .semibold), .foregroundColor: NSColor.labelColor])
        big.draw(at: CGPoint(x: textX, y: textTop))
        NSAttributedString(string: "DPI", attributes: [.font: NSFont.systemFont(ofSize: 14, weight: .semibold),
                                                       .foregroundColor: NSColor.secondaryLabelColor])
            .draw(at: CGPoint(x: textX + big.size().width + 8, y: textTop + big.size().height - 22))
        let small: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.secondaryLabelColor]
        NSAttributedString(string: stage, attributes: small).draw(at: CGPoint(x: textX, y: textTop + 58))
        NSAttributedString(string: rate, attributes: small).draw(at: CGPoint(x: textX, y: textTop + 80))
    }
}
