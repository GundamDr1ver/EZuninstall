import AppKit
import SwiftUI

struct MainView: View {
    @EnvironmentObject var state: AppState
    @State private var hoverLink = false

    var body: some View {
        VStack(spacing: 16) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 96, height: 96)

            VStack(spacing: 4) {
                Text(AppMeta.name).font(.title2.bold())
                Text("版本 \(AppMeta.version)").font(.callout).foregroundStyle(.secondary)
            }

            Link(destination: AppMeta.repoURL) {
                HStack(spacing: 6) {
                    GitHubMark().frame(width: 16, height: 16)
                    Text("GitHub")
                }
                .foregroundStyle(.primary)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Capsule().fill(Color.primary.opacity(hoverLink ? 0.14 : 0.08)))
            }
            .buttonStyle(.plain)
            .onHover { hoverLink = $0 }
            .help(AppMeta.repoURL.absoluteString)

            Divider()

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(state.monitoringEnabled ? Color.green : Color.secondary.opacity(0.5))
                            .frame(width: 8, height: 8)
                        Text(state.monitoringEnabled ? "运行中" : "已停止")
                            .font(.headline)
                    }
                    Text(state.monitoringEnabled ? "关闭窗口后保持后台监控" : "关闭窗口后退出进程")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if state.monitoringEnabled {
                    Button("停止") {
                        state.monitoringEnabled = false
                    }
                } else {
                    Button("启动") {
                        state.monitoringEnabled = true
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        }
        .padding(.top, 8)  // 另有约 28pt 的标题栏安全区
        .padding([.horizontal, .bottom], 24)
        .frame(width: 340)
    }
}

/// GitHub Octicon（mark-github）
struct GitHubMark: Shape {
    private static let d = "M8 0C3.58 0 0 3.58 0 8c0 3.54 2.29 6.53 5.47 7.59.4.07.55-.17.55-.38 0-.19-.01-.82-.01-1.49-2.01.37-2.53-.49-2.69-.94-.09-.23-.48-.94-.82-1.13-.28-.15-.68-.52-.01-.53.63-.01 1.08.58 1.23.82.72 1.21 1.87.87 2.33.66.07-.52.28-.87.51-1.07-1.78-.2-3.64-.89-3.64-3.95 0-.87.31-1.59.82-2.15-.08-.2-.36-1.02.08-2.12 0 0 .67-.21 2.2.82.64-.18 1.32-.27 2-.27.68 0 1.36.09 2 .27 1.53-1.04 2.2-.82 2.2-.82.44 1.1.16 1.92.08 2.12.51.56.82 1.27.82 2.15 0 3.07-1.87 3.75-3.65 3.95.29.25.54.73.54 1.48 0 1.07-.01 1.93-.01 2.2 0 .21.15.46.55.38A8.013 8.013 0 0 0 16 8c0-4.42-3.58-8-8-8z"
    private static let cgPath = SVGPath.parse(d)

    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height) / 16
        let t = CGAffineTransform(translationX: rect.midX - 8 * s, y: rect.midY - 8 * s).scaledBy(x: s, y: s)
        return Path(Self.cgPath).applying(t)
    }
}

/// 极简 SVG path 解析（支持 M L H V C S Q A Z 及其相对形式）
enum SVGPath {
    private enum Token { case cmd(Character), num(CGFloat) }

    private static func tokenize(_ d: String) -> [Token] {
        var tokens: [Token] = []
        let chars = Array(d)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if c.isLetter, c != "e", c != "E" {
                tokens.append(.cmd(c)); i += 1
            } else if c.isNumber || c == "-" || c == "+" || c == "." {
                var s = String(c); i += 1
                var seenDot = c == "."
                var seenExp = false
                while i < chars.count {
                    let n = chars[i]
                    if n.isNumber { s.append(n) }
                    else if n == ".", !seenDot, !seenExp { seenDot = true; s.append(n) }
                    else if (n == "e" || n == "E"), !seenExp { seenExp = true; s.append(n) }
                    else if (n == "-" || n == "+"), let last = s.last, last == "e" || last == "E" { s.append(n) }
                    else { break }
                    i += 1
                }
                tokens.append(.num(CGFloat(Double(s) ?? 0)))
            } else {
                i += 1
            }
        }
        return tokens
    }

    static func parse(_ d: String) -> CGPath {
        let path = CGMutablePath()
        let tokens = tokenize(d)
        var i = 0
        var cmd: Character = "M"
        var cur = CGPoint.zero, start = CGPoint.zero, lastCtrl: CGPoint?

        func n() -> CGFloat {
            defer { i += 1 }
            if i < tokens.count, case let .num(v) = tokens[i] { return v }
            return 0
        }
        func pt(_ rel: Bool) -> CGPoint {
            let x = n(), y = n()
            return rel ? CGPoint(x: cur.x + x, y: cur.y + y) : CGPoint(x: x, y: y)
        }

        while i < tokens.count {
            if case let .cmd(c) = tokens[i] {
                cmd = c; i += 1
                if c == "z" || c == "Z" { path.closeSubpath(); cur = start; lastCtrl = nil; continue }
            }
            guard i < tokens.count, case .num = tokens[i] else { continue }
            let rel = cmd.isLowercase
            switch Character(cmd.uppercased()) {
            case "M":
                let p = pt(rel); path.move(to: p); cur = p; start = p; lastCtrl = nil
                cmd = rel ? "l" : "L"
            case "L":
                let p = pt(rel); path.addLine(to: p); cur = p; lastCtrl = nil
            case "H":
                let x = n(); cur.x = rel ? cur.x + x : x; path.addLine(to: cur); lastCtrl = nil
            case "V":
                let y = n(); cur.y = rel ? cur.y + y : y; path.addLine(to: cur); lastCtrl = nil
            case "C":
                let c1 = pt(rel), c2 = pt(rel), p = pt(rel)
                path.addCurve(to: p, control1: c1, control2: c2); cur = p; lastCtrl = c2
            case "S":
                let c1 = lastCtrl.map { CGPoint(x: 2 * cur.x - $0.x, y: 2 * cur.y - $0.y) } ?? cur
                let c2 = pt(rel), p = pt(rel)
                path.addCurve(to: p, control1: c1, control2: c2); cur = p; lastCtrl = c2
            case "Q":
                let c = pt(rel), p = pt(rel)
                path.addQuadCurve(to: p, control: c); cur = p; lastCtrl = nil
            case "A":
                let rx = n(), ry = n(), rot = n(), large = n() != 0, sweep = n() != 0
                let p = pt(rel)
                addArc(path, from: cur, to: p, rx: rx, ry: ry, angle: rot, large: large, sweep: sweep)
                cur = p; lastCtrl = nil
            default:
                i += 1
            }
        }
        return path
    }

    private static func addArc(_ path: CGMutablePath, from p0: CGPoint, to p1: CGPoint,
                               rx rx0: CGFloat, ry ry0: CGFloat, angle: CGFloat, large: Bool, sweep: Bool) {
        var rx = abs(rx0), ry = abs(ry0)
        guard rx > 0, ry > 0, p0 != p1 else { path.addLine(to: p1); return }
        let phi = angle * .pi / 180, cosP = cos(phi), sinP = sin(phi)
        let dx = (p0.x - p1.x) / 2, dy = (p0.y - p1.y) / 2
        let x1 = cosP * dx + sinP * dy, y1 = -sinP * dx + cosP * dy
        let lambda = x1 * x1 / (rx * rx) + y1 * y1 / (ry * ry)
        if lambda > 1 { rx *= sqrt(lambda); ry *= sqrt(lambda) }
        let num = rx * rx * ry * ry - rx * rx * y1 * y1 - ry * ry * x1 * x1
        let den = rx * rx * y1 * y1 + ry * ry * x1 * x1
        let coef = (large != sweep ? 1 : -1) * sqrt(max(0, num / den))
        let cxp = coef * rx * y1 / ry, cyp = -coef * ry * x1 / rx
        let cx = cosP * cxp - sinP * cyp + (p0.x + p1.x) / 2
        let cy = sinP * cxp + cosP * cyp + (p0.y + p1.y) / 2
        func ang(_ ux: CGFloat, _ uy: CGFloat, _ vx: CGFloat, _ vy: CGFloat) -> CGFloat {
            atan2(ux * vy - uy * vx, ux * vx + uy * vy)
        }
        let ux = (x1 - cxp) / rx, uy = (y1 - cyp) / ry
        let vx = (-x1 - cxp) / rx, vy = (-y1 - cyp) / ry
        let theta1 = ang(1, 0, ux, uy)
        var delta = ang(ux, uy, vx, vy)
        if !sweep && delta > 0 { delta -= 2 * .pi }
        if sweep && delta < 0 { delta += 2 * .pi }
        let t = CGAffineTransform(translationX: cx, y: cy).rotated(by: phi).scaledBy(x: rx, y: ry)
        path.addArc(center: .zero, radius: 1, startAngle: theta1, endAngle: theta1 + delta,
                    clockwise: delta < 0, transform: t)
    }
}
