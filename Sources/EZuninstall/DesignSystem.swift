import AppKit
import SwiftUI

/// EZuninstall 主窗口、清理面板和 Spotlight 浮层共用的颜色与基础控件。
enum EZTheme {
    static let accent = Color(red: 0.11, green: 0.45, blue: 0.94)
    static let teal = Color(red: 0.09, green: 0.71, blue: 0.63)
    static let success = Color(red: 0.12, green: 0.66, blue: 0.37)
    static let warning = Color(red: 0.94, green: 0.58, blue: 0.14)
    static let danger = Color(red: 0.87, green: 0.24, blue: 0.25)
    static let purple = Color(red: 0.55, green: 0.40, blue: 0.90)

    static let secondaryText = Color(nsColor: .secondaryLabelColor)
    static let tertiaryText = Color(nsColor: .tertiaryLabelColor)
    static let hairline = Color.primary.opacity(0.07)
    static let panelFill = Color.primary.opacity(0.045)

    static let heroGradient = LinearGradient(
        colors: [Color(red: 0.10, green: 0.43, blue: 0.93),
                 Color(red: 0.10, green: 0.69, blue: 0.64)],
        startPoint: .topLeading, endPoint: .bottomTrailing
    )
}

private struct EZCardModifier: ViewModifier {
    let padding: CGFloat

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
                    .shadow(color: Color.black.opacity(0.055), radius: 9, x: 0, y: 4)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(EZTheme.hairline, lineWidth: 1)
            )
    }
}

extension View {
    func ezCard(padding: CGFloat = 18) -> some View {
        modifier(EZCardModifier(padding: padding))
    }
}

struct EZIconTile: View {
    let symbol: String
    let tint: Color
    var dimension: CGFloat = 40

    var body: some View {
        RoundedRectangle(cornerRadius: dimension * 0.29, style: .continuous)
            .fill(
                LinearGradient(
                    colors: [tint.opacity(0.23), tint.opacity(0.10)],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                )
            )
            .frame(width: dimension, height: dimension)
            .overlay(
                Image(systemName: symbol)
                    .font(.system(size: dimension * 0.43, weight: .semibold))
                    .foregroundStyle(tint)
            )
    }
}

struct EZSectionTitle: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(EZTheme.secondaryText)
            .padding(.leading, 4)
    }
}

/// 自绘开关：比系统开关更稳定地呈现 EZuninstall 的品牌强调色。
struct EZSwitchToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(configuration.isOn ? EZTheme.accent : Color.primary.opacity(0.14))
                    .overlay(Capsule().strokeBorder(EZTheme.hairline, lineWidth: 1))
                Circle()
                    .fill(Color.white)
                    .frame(width: 17, height: 17)
                    .shadow(color: Color.black.opacity(0.18), radius: 1.5, x: 0, y: 1)
                    .padding(2)
                    .offset(x: configuration.isOn ? 15 : 0)
            }
            .frame(width: 36, height: 21)
            .contentShape(Capsule())
            .animation(.easeOut(duration: 0.14), value: configuration.isOn)
        }
        .buttonStyle(.plain)
        .accessibilityValue(configuration.isOn ? "开启" : "关闭")
        .accessibilityAddTraits(.isButton)
    }
}

/// GitHub Octicon（mark-github）。使用矢量路径，避免在 App 包里引入位图资源。
struct GitHubMark: Shape {
    private static let d = "M8 0C3.58 0 0 3.58 0 8c0 3.54 2.29 6.53 5.47 7.59.4.07.55-.17.55-.38 0-.19-.01-.82-.01-1.49-2.01.37-2.53-.49-2.69-.94-.09-.23-.48-.94-.82-1.13-.28-.15-.68-.52-.01-.53.63-.01 1.08.58 1.23.82.72 1.21 1.87.87 2.33.66.07-.52.28-.87.51-1.07-1.78-.2-3.64-.89-3.64-3.95 0-.87.31-1.59.82-2.15-.08-.2-.36-1.02.08-2.12 0 0 .67-.21 2.2.82.64-.18 1.32-.27 2-.27.68 0 1.36.09 2 .27 1.53-1.04 2.2-.82 2.2-.82.44 1.1.16 1.92.08 2.12.51.56.82 1.27.82 2.15 0 3.07-1.87 3.75-3.65 3.95.29.25.54.73.54 1.48 0 1.07-.01 1.93-.01 2.2 0 .21.15.46.55.38A8.013 8.013 0 0 0 16 8c0-4.42-3.58-8-8-8z"
    private static let path = SVGPath.parse(d)

    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / 16
        let transform = CGAffineTransform(translationX: rect.midX - 8 * scale, y: rect.midY - 8 * scale)
            .scaledBy(x: scale, y: scale)
        return Path(Self.path).applying(transform)
    }
}

/// 极简 SVG path 解析（支持 M L H V C S Q A Z 及其相对形式）。
enum SVGPath {
    private enum Token { case command(Character), number(CGFloat) }

    private static func tokenize(_ definition: String) -> [Token] {
        var tokens: [Token] = []
        let characters = Array(definition)
        var index = 0
        while index < characters.count {
            let character = characters[index]
            if character.isLetter, character != "e", character != "E" {
                tokens.append(.command(character))
                index += 1
            } else if character.isNumber || character == "-" || character == "+" || character == "." {
                var text = String(character)
                index += 1
                var seenDot = character == "."
                var seenExponent = false
                while index < characters.count {
                    let next = characters[index]
                    if next.isNumber {
                        text.append(next)
                    } else if next == ".", !seenDot, !seenExponent {
                        seenDot = true
                        text.append(next)
                    } else if (next == "e" || next == "E"), !seenExponent {
                        seenExponent = true
                        text.append(next)
                    } else if (next == "-" || next == "+"), let last = text.last, last == "e" || last == "E" {
                        text.append(next)
                    } else {
                        break
                    }
                    index += 1
                }
                tokens.append(.number(CGFloat(Double(text) ?? 0)))
            } else {
                index += 1
            }
        }
        return tokens
    }

    static func parse(_ definition: String) -> CGPath {
        let path = CGMutablePath()
        let tokens = tokenize(definition)
        var index = 0
        var command: Character = "M"
        var current = CGPoint.zero
        var start = CGPoint.zero
        var lastControl: CGPoint?

        func nextNumber() -> CGFloat {
            defer { index += 1 }
            if index < tokens.count, case let .number(value) = tokens[index] { return value }
            return 0
        }
        func point(relative: Bool) -> CGPoint {
            let x = nextNumber(), y = nextNumber()
            return relative ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
        }

        while index < tokens.count {
            if case let .command(value) = tokens[index] {
                command = value
                index += 1
                if value == "z" || value == "Z" {
                    path.closeSubpath()
                    current = start
                    lastControl = nil
                    continue
                }
            }
            guard index < tokens.count, case .number = tokens[index] else { continue }
            let relative = command.isLowercase
            switch Character(command.uppercased()) {
            case "M":
                let value = point(relative: relative)
                path.move(to: value)
                current = value
                start = value
                lastControl = nil
                command = relative ? "l" : "L"
            case "L":
                let value = point(relative: relative)
                path.addLine(to: value)
                current = value
                lastControl = nil
            case "H":
                let x = nextNumber()
                current.x = relative ? current.x + x : x
                path.addLine(to: current)
                lastControl = nil
            case "V":
                let y = nextNumber()
                current.y = relative ? current.y + y : y
                path.addLine(to: current)
                lastControl = nil
            case "C":
                let first = point(relative: relative), second = point(relative: relative)
                let end = point(relative: relative)
                path.addCurve(to: end, control1: first, control2: second)
                current = end
                lastControl = second
            case "S":
                let first = lastControl.map {
                    CGPoint(x: 2 * current.x - $0.x, y: 2 * current.y - $0.y)
                } ?? current
                let second = point(relative: relative), end = point(relative: relative)
                path.addCurve(to: end, control1: first, control2: second)
                current = end
                lastControl = second
            case "Q":
                let control = point(relative: relative), end = point(relative: relative)
                path.addQuadCurve(to: end, control: control)
                current = end
                lastControl = nil
            case "A":
                let rx = nextNumber(), ry = nextNumber(), rotation = nextNumber()
                let large = nextNumber() != 0, sweep = nextNumber() != 0
                let end = point(relative: relative)
                addArc(path, from: current, to: end, rx: rx, ry: ry,
                       angle: rotation, large: large, sweep: sweep)
                current = end
                lastControl = nil
            default:
                index += 1
            }
        }
        return path
    }

    private static func addArc(_ path: CGMutablePath, from start: CGPoint, to end: CGPoint,
                               rx rawRX: CGFloat, ry rawRY: CGFloat, angle: CGFloat,
                               large: Bool, sweep: Bool) {
        var rx = abs(rawRX), ry = abs(rawRY)
        guard rx > 0, ry > 0, start != end else {
            path.addLine(to: end)
            return
        }
        let phi = angle * .pi / 180
        let cosPhi = cos(phi), sinPhi = sin(phi)
        let dx = (start.x - end.x) / 2, dy = (start.y - end.y) / 2
        let x1 = cosPhi * dx + sinPhi * dy, y1 = -sinPhi * dx + cosPhi * dy
        let lambda = x1 * x1 / (rx * rx) + y1 * y1 / (ry * ry)
        if lambda > 1 {
            rx *= sqrt(lambda)
            ry *= sqrt(lambda)
        }
        let numerator = rx * rx * ry * ry - rx * rx * y1 * y1 - ry * ry * x1 * x1
        let denominator = rx * rx * y1 * y1 + ry * ry * x1 * x1
        let coefficient = (large != sweep ? 1 : -1) * sqrt(max(0, numerator / denominator))
        let centerX = coefficient * rx * y1 / ry
        let centerY = -coefficient * ry * x1 / rx
        let cx = cosPhi * centerX - sinPhi * centerY + (start.x + end.x) / 2
        let cy = sinPhi * centerX + cosPhi * centerY + (start.y + end.y) / 2

        func angleBetween(_ ux: CGFloat, _ uy: CGFloat, _ vx: CGFloat, _ vy: CGFloat) -> CGFloat {
            atan2(ux * vy - uy * vx, ux * vx + uy * vy)
        }
        let ux = (x1 - centerX) / rx, uy = (y1 - centerY) / ry
        let vx = (-x1 - centerX) / rx, vy = (-y1 - centerY) / ry
        let startAngle = angleBetween(1, 0, ux, uy)
        var delta = angleBetween(ux, uy, vx, vy)
        if !sweep && delta > 0 { delta -= 2 * .pi }
        if sweep && delta < 0 { delta += 2 * .pi }
        let transform = CGAffineTransform(translationX: cx, y: cy)
            .rotated(by: phi)
            .scaledBy(x: rx, y: ry)
        path.addArc(center: .zero, radius: 1, startAngle: startAngle, endAngle: startAngle + delta,
                    clockwise: delta < 0, transform: transform)
    }
}
