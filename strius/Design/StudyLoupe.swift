import SwiftUI

/// 読み込み中の挿絵。レンズと記号を同じ座標系で動かす。
struct StudyLoupe: View {
    var mathematics = false
    var width: CGFloat = 320
    var photo: UIImage? = nil
    var photoSize: CGSize = .zero
    @Environment(\.struisAnimatesWaiting) private var animates
    @State private var start = Date()

    @State private var route: Route?
    private static let targets = [CGPoint(x: 151, y: 103), CGPoint(x: 220, y: 62),
                               CGPoint(x: 226, y: 131), CGPoint(x: 105, y: 151),
                               CGPoint(x: 72, y: 73)]

    // 同じ秒数だけ進めば、記号の間隔にかかわらず同じ距離だけ進む。
    struct Route {
        static let speed = 60.0
        static let period = 12.0
        private let points: [CGPoint]
        private let distances: [Double]

        init() {
            let sites = StudyLoupe.targets + [CGPoint(x: 146, y: 57), CGPoint(x: 166, y: 158),
                                               CGPoint(x: 64, y: 128)]
            let length = Self.speed * Self.period
            var best: [CGPoint] = []
            var error = Double.infinity
            // 各記号の手前でカーブに入り、次の直線と同じ向きで抜ける。
            for _ in 0..<512 {
                var stops = [StudyLoupe.targets.randomElement()!]
                while stops.count < 9 {
                    let choices = sites.filter { p in
                        let last = stops.last!
                        if Self.distance(last,p) < 55 || stops.suffix(3).contains(p) { return false }
                        if stops.count > 1 && !Self.valid(stops[stops.count-2],last,p) { return false }
                        if stops.count < 8 { return true }
                        return Self.distance(p,stops[0]) >= 55 &&
                            Self.valid(last,p,stops[0]) && Self.valid(p,stops[0],stops[1])
                    }
                    guard let next = choices.randomElement() else { break }
                    stops.append(next)
                }
                guard stops.count == 9 && StudyLoupe.targets.allSatisfy(stops.contains) else { continue }
                let path = Self.rounded(stops)
                let miss = abs(Self.lengths(path).last! - length)
                if miss < error { best = path; error = miss }
                if miss < 18 { break }
            }
            if error > 18 {
                let order = [2,0,4,3,6,1,4,7,6]
                best = Self.rounded(order.map { sites[$0] })
                if Bool.random() { best.reverse() }
            }
            let scale = length / Self.lengths(best).last!
            points = best.map { CGPoint(x: 151 + ($0.x-151)*scale, y: 108 + ($0.y-108)*scale) }
            distances = Self.lengths(points)
        }

        private static func distance(_ a: CGPoint, _ b: CGPoint) -> Double {
            hypot(a.x-b.x, a.y-b.y)
        }

        private static func valid(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint) -> Bool {
            let dot = (b.x-a.x)*(c.x-b.x) + (b.y-a.y)*(c.y-b.y)
            return dot > -0.76 * distance(a,b) * distance(b,c)
        }

        private static func lengths(_ points: [CGPoint]) -> [Double] {
            var result = [0.0]
            for (a,b) in zip(points, points.dropFirst()) {
                result.append(result.last! + distance(a,b))
            }
            return result
        }

        private static func rounded(_ stops: [CGPoint]) -> [CGPoint] {
            var path: [CGPoint] = []
            for (i,p) in stops.enumerated() {
                func trim(_ q: CGPoint) -> CGPoint {
                    let t = 24 / distance(p,q)
                    return CGPoint(x: p.x+(q.x-p.x)*t, y: p.y+(q.y-p.y)*t)
                }
                let a = trim(stops[(i+stops.count-1)%stops.count])
                let b = trim(stops[(i+1)%stops.count])
                for k in 0...64 {
                    let t = Double(k) / 64, u = 1-t
                    path.append(CGPoint(x: u*u*a.x + 2*u*t*p.x + t*t*b.x,
                                        y: u*u*a.y + 2*u*t*p.y + t*t*b.y))
                }
            }
            return path + [path[0]]
        }

        func position(at time: Double) -> CGPoint {
            let d = (max(0,time)*Self.speed + 18).truncatingRemainder(dividingBy: distances.last!)
            var lo = 0, hi = points.count-1
            while hi-lo > 1 {
                let mid = (lo+hi)/2
                if distances[mid] <= d { lo = mid } else { hi = mid }
            }
            let t = (d-distances[lo]) / (distances[hi]-distances[lo])
            let a = points[lo], b = points[hi]
            return CGPoint(x: a.x+(b.x-a.x)*t, y: a.y+(b.y-a.y)*t)
        }
    }

    var body: some View {
        TimelineView(.animation(paused: !animates)) { timeline in
            Artwork(math: mathematics, point: animates
                    ? route?.position(at: timeline.date.timeIntervalSince(start)) ?? Self.targets[0]
                    : Self.targets[0], photo: photo, photoSize: photoSize)
        }
        .frame(width: 320, height: 224)
        .scaleEffect(width / 320)
        .frame(width: width, height: width * 0.7)
        // 秒数や進捗の更新ごとに経路を作り直さない。
        .onChange(of: animates, initial: true) { _, active in
            if active, route == nil { route = Route() }
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    struct Artwork: View {
        let math: Bool
        let point: CGPoint
        var photo: UIImage? = nil
        var photoSize: CGSize = .zero
        private let copper = Color(red: 0.68, green: 0.36, blue: 0.15)
        private let ink = Color(red: 0.17, green: 0.13, blue: 0.10)
        private var targets: [CGPoint] { StudyLoupe.targets }
        private let diameter = 96.0

        var body: some View {
            let x = point.x, y = point.y
            let angle = 40 - (y - 100) * 0.28 + (x - 150) * 0.04
            let zoom = 1.62
            ZStack(alignment: .topLeading) {
                if photo == nil { symbols(focused: false) }
                handle
                    .rotationEffect(.degrees(angle), anchor: .leading)
                    .position(x: x + 50, y: y)
                Group {
                    if let photo {
                        Image(uiImage: photo).resizable()
                            .frame(width: photoSize.width, height: photoSize.height)
                            .frame(width: 320, height: 224)
                    } else {
                        symbols(focused: true)
                    }
                }
                    .scaleEffect(zoom, anchor: UnitPoint(x: x / 320, y: y / 224))
                    .offset(x: 160 - x, y: 112 - y)
                    .frame(width: diameter, height: diameter)
                    .clipShape(Circle())
                    .background {
                        glass.background {
                            Circle().fill(Color(red: 0.90, green: 0.87, blue: 0.81))
                                .shadow(color: ink.opacity(0.20), radius: 5, x: 1, y: 5)
                        }
                    }
                    .overlay {
                        Circle().strokeBorder(ink.opacity(0.42), lineWidth: 1)
                        Circle().inset(by: 1.6).stroke(copper.opacity(0.60), lineWidth: 1)
                        Circle().inset(by: 3.4).stroke(.white.opacity(0.8), lineWidth: 1.8)
                        Circle().inset(by: 6).trim(from: 0.56, to: 0.70)
                            .stroke(.white, style: StrokeStyle(lineWidth: 3.4, lineCap: .round))
                        Circle().inset(by: 6).trim(from: 0.05, to: 0.12)
                            .stroke(.white.opacity(0.9), style: StrokeStyle(lineWidth: 2.1, lineCap: .round))
                    }
                    .position(x: x, y: y)
            }
            .frame(width: 320, height: 224)
        }

        @ViewBuilder private var glass: some View {
            if #available(iOS 26, *) {
                Color.clear.frame(width: diameter, height: diameter)
                    .glassEffect(.clear, in: .circle)
            } else {
                Circle().strokeBorder(.white.opacity(0.9), lineWidth: 3)
                    .shadow(color: ink.opacity(0.16), radius: 4, y: 3)
            }
        }

        private var handle: some View {
            ZStack(alignment: .leading) {
                Capsule().fill(ink).frame(width: 18, height: 8).offset(x: 44)
                Capsule().fill(copper).frame(width: 47, height: 13)
                    .overlay { Capsule().strokeBorder(ink.opacity(0.22), lineWidth: 1) }
                    .overlay(alignment: .top) {
                        Capsule().fill(.white.opacity(0.44)).frame(width: 33, height: 1.3).padding(.top, 2)
                    }
                    .offset(x: 53)
                RoundedRectangle(cornerRadius: 2).fill(ink)
                    .frame(width: 6, height: 13).offset(x: 53)
                Rectangle().fill(.white.opacity(0.7)).frame(width: 1, height: 11).offset(x: 59)
            }
            .frame(width: 100, height: 14, alignment: .leading)
            .shadow(color: ink.opacity(0.20), radius: 3, y: 4)
        }

        private func symbols(focused: Bool) -> some View {
            Canvas { ctx, _ in
                let dark = GraphicsContext.Shading.color(ink.opacity(focused ? 1 : 0.72))
                let accent = GraphicsContext.Shading.color(copper.opacity(focused ? 1 : 0.87))
                func word(_ value: String, _ point: CGPoint, _ size: CGFloat, italic: Bool = false, accentuated: Bool = false) {
                    let font = Font.system(size: size, weight: .medium, design: .serif)
                    let text = Text(verbatim: value).font(italic ? font.italic() : font)
                        .foregroundColor((accentuated ? copper : ink).opacity(focused ? 1 : 0.72))
                    ctx.draw(text, at: point)
                }
                func stroke(_ points: [CGPoint], _ color: GraphicsContext.Shading, _ width: CGFloat = 1.5) {
                    var p = Path()
                    p.addLines(points)
                    ctx.stroke(p, with: color, style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
                }
                func dot(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) {
                    ctx.fill(Path(ellipseIn: CGRect(x: x-r, y: y-r, width: r*2, height: r*2)), with: accent)
                }
                word("x²", targets[0], 32, italic: true)
                if math {
                    word("∫", targets[1], 38, italic: true, accentuated: true)
                    word("π", targets[2], 34, italic: true)
                } else {
                    for i in 0..<3 {
                        var orbit = ctx
                        orbit.translateBy(x: targets[1].x, y: targets[1].y)
                        orbit.rotate(by: .degrees(30 + Double(i)*60))
                        orbit.stroke(Path(ellipseIn: CGRect(x: -21, y: -7, width: 42, height: 14)),
                                     with: dark, lineWidth: 1.35)
                    }
                    dot(220, 62, 3.4)
                    word("Aa", targets[2], 27)
                }
                // 三角形と、振り子または放物線。
                stroke([.init(x: 54, y: 87), .init(x: 54, y: 58), .init(x: 91, y: 87), .init(x: 54, y: 87)], dark, 1.8)
                stroke([.init(x: 54, y: 80), .init(x: 61, y: 80), .init(x: 61, y: 87)], accent)
                dot(54, 58, 2.4)
                if math {
                    stroke([.init(x: 105, y: 130), .init(x: 105, y: 171)], dark, 1)
                    stroke([.init(x: 84, y: 151), .init(x: 126, y: 151)], dark, 1)
                    var curve = Path()
                    curve.move(to: .init(x: 87, y: 136))
                    curve.addQuadCurve(to: .init(x: 123, y: 136), control: .init(x: 105, y: 191))
                    ctx.stroke(curve, with: accent, lineWidth: 2)
                } else {
                    let pivot = CGPoint(x: 105, y: 134)
                    stroke([.init(x: 94, y: 134), .init(x: 116, y: 134)], dark, 2)
                    stroke([pivot, .init(x: 88, y: 161)], dark, 1.6)
                    var arc = Path()
                    arc.addArc(center: pivot, radius: 32, startAngle: .degrees(58), endAngle: .degrees(122), clockwise: false)
                    ctx.stroke(arc, with: dark, style: StrokeStyle(lineWidth: 1, dash: [2, 2.5]))
                    dot(88, 161, 5.5)
                }
                word(math ? "√2" : "π", .init(x: 144, y: 39), 21, italic: true, accentuated: true)
                word(math ? "Σ" : "∫", .init(x: 166, y: 162), 23, italic: true)
                word("+", .init(x: 44, y: 132), 20, accentuated: true)
                dot(186, 86, 1.65)
                dot(105, 99, 1.65)
                dot(240, 99, 1.65)
                word("÷", .init(x: 277, y: 91), 22)
            }
            .frame(width: 320, height: 224)
            .background(focused ? Color.clear : Color(red: 245/255, green: 240/255, blue: 230/255))
        }
    }
}
