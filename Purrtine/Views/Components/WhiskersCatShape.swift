import SwiftUI

/// The strokes of the Whiskers cat, in a 100 x 120 drawing space. The tail and the eyes are separate
/// parts because they move on their own.
nonisolated struct WhiskersCatShape: Shape {
    enum Part {
        case outline
        case eyes
        case tail
    }

    let part: Part

    func path(in rect: CGRect) -> Path {
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + rect.width * x / 100, y: rect.minY + rect.height * y / 120)
        }
        var path = Path()
        func move(_ x: CGFloat, _ y: CGFloat) {
            path.move(to: point(x, y))
        }
        func line(_ x: CGFloat, _ y: CGFloat) {
            path.addLine(to: point(x, y))
        }
        func curve(to x: CGFloat, _ y: CGFloat, control controlX: CGFloat, _ controlY: CGFloat) {
            path.addQuadCurve(to: point(x, y), control: point(controlX, controlY))
        }

        switch part {
        case .outline:
            // Head.
            move(24, 40)
            curve(to: 50, 18, control: 26, 18)
            curve(to: 76, 40, control: 74, 18)
            curve(to: 50, 62, control: 78, 62)
            curve(to: 24, 40, control: 22, 62)
            // Ears.
            move(26, 28)
            line(27, 6)
            line(43, 19)
            move(74, 28)
            line(73, 6)
            line(57, 19)
            // Nose and mouth.
            move(47.5, 45)
            line(52.5, 45)
            line(50, 48)
            path.closeSubpath()
            move(50, 48)
            line(50, 51)
            curve(to: 44, 52, control: 47, 55)
            move(50, 51)
            curve(to: 56, 52, control: 53, 55)
            // Whiskers.
            move(38, 47)
            line(14, 41)
            move(62, 47)
            line(86, 41)
            move(38, 47)
            line(14, 51)
            move(62, 47)
            line(86, 51)
            // Body and front paws.
            move(36, 60)
            curve(to: 24, 100, control: 20, 80)
            line(66, 100)
            curve(to: 64, 60, control: 80, 80)
            move(42, 100)
            line(42, 84)
            move(54, 100)
            line(54, 84)
        case .eyes:
            for x: CGFloat in [39, 61] {
                let center = point(x, 38)
                path.addEllipse(in: CGRect(
                    x: center.x - rect.width * 0.028,
                    y: center.y - rect.height * 0.04,
                    width: rect.width * 0.056,
                    height: rect.height * 0.08
                ))
            }
        case .tail:
            move(66, 98)
            path.addCurve(to: point(94, 66), control1: point(90, 104), control2: point(100, 82))
        }
        return path
    }
}
