import SwiftUI

struct HemicycleView: View {
    let parties: [PartyResult]
    let totalSeats: Int

    var body: some View {
        Canvas { ctx, size in
            let layout = Hemicycle.layout(total: totalSeats, in: size)
            var colors: [Color] = []
            for p in parties where p.seats > 0 {
                let c = Color(hex: p.colorHex ?? PartyColors.hex(for: p.acronym))
                colors.append(contentsOf: Array(repeating: c, count: p.seats))
            }
            let r = layout.dotRadius
            for (i, pt) in layout.points.enumerated() {
                let color = i < colors.count ? colors[i] : Color.gray.opacity(0.25)
                ctx.fill(Path(ellipseIn: CGRect(x: pt.x - r, y: pt.y - r, width: r * 2, height: r * 2)), with: .color(color))
            }
        }
        .aspectRatio(2, contentMode: .fit)
        .accessibilityLabel("Hemiciclo con \(totalSeats) escaños")
    }
}

enum Hemicycle {
    struct Layout {
        var points: [CGPoint]
        var dotRadius: CGFloat
    }

    /// Reparte los escaños en filas concéntricas y los ordena de izquierda a derecha por ángulo.
    static func layout(total: Int, in size: CGSize) -> Layout {
        guard total > 0, size.width > 0, size.height > 0 else { return Layout(points: [], dotRadius: 0) }
        // ~10 filas para 350 escaños, como el hemiciclo real
        let rows = max(2, Int((Double(total) / 3.5).squareRoot().rounded()))
        let outer0 = min(size.width / 2, size.height) * 0.97
        let inner0 = outer0 * 0.36
        // Separación radial y separación media a lo largo de cada fila
        let radialGap = (outer0 - inner0) / CGFloat(rows - 1)
        let meanR = (outer0 + inner0) / 2
        let arcGap = .pi * meanR * CGFloat(rows) / CGFloat(max(total - rows, 1))
        let dot = min(radialGap, arcGap) * 0.40
        let outer = outer0 - dot
        let inner = inner0
        let center = CGPoint(x: size.width / 2, y: size.height - dot)

        let radii: [CGFloat] = (0..<rows).map { inner + (outer - inner) * CGFloat($0) / CGFloat(rows - 1) }
        let sum = radii.reduce(0, +)
        var counts = radii.map { Int((CGFloat(total) * $0 / sum).rounded(.down)) }
        var remaining = total - counts.reduce(0, +)
        var idx = rows - 1
        while remaining > 0 {
            counts[idx] += 1
            remaining -= 1
            idx = idx == 0 ? rows - 1 : idx - 1
        }

        var seats: [(angle: CGFloat, radius: CGFloat, point: CGPoint)] = []
        for (ri, r) in radii.enumerated() {
            let n = counts[ri]
            guard n > 0 else { continue }
            for k in 0..<n {
                let a: CGFloat = n == 1 ? .pi / 2 : .pi * CGFloat(k) / CGFloat(n - 1)
                let p = CGPoint(x: center.x - r * cos(a), y: center.y - r * sin(a))
                seats.append((a, r, p))
            }
        }
        seats.sort { abs($0.angle - $1.angle) > 0.0001 ? $0.angle < $1.angle : $0.radius < $1.radius }
        return Layout(points: seats.map { $0.point }, dotRadius: dot)
    }
}
