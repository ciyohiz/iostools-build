import SwiftUI
import Foundation

// MARK: - 计算引擎

enum CalcError: Error {
    case syntax
    case divideByZero
}

enum CalculatorEngine {

    static func evaluate(_ expression: String) throws -> Double {
        var parser = Parser(expression: expression)
        let value = try parser.parse().value
        if value.isNaN || value.isInfinite { throw CalcError.syntax }
        return value
    }

    /// 表达式是否已经可以求值（末尾不是运算符 / 左括号 / 小数点）
    static func isComplete(_ expression: String) -> Bool {
        guard let last = expression.last else { return false }
        return last.isNumber || last == ")" || last == "%"
    }

    static func format(_ value: Double) -> String {
        if value == 0 { return "0" }
        let absValue = abs(value)
        if absValue >= 1e15 {
            return String(format: "%.6e", value)
        }
        let rounded = (value * 1e10).rounded() / 1e10
        if rounded == rounded.rounded() {
            return String(format: "%.0f", rounded)
        }
        return String(format: "%.10g", rounded)
    }

    // MARK: 递归下降解析

    private struct Operand {
        var value: Double
        /// 若这个项是 X% 形式，记录 X，便于处理「100 + 10% = 110」这类语义
        var percentBase: Double?
    }

    private struct Parser {
        let chars: [Character]
        var index = 0

        init(expression: String) {
            self.chars = Array(expression)
        }

        mutating func parse() throws -> Operand {
            let value = try parseExpression()
            guard index == chars.count else { throw CalcError.syntax }
            return value
        }

        mutating func parseExpression() throws -> Operand {
            var left = try parseTerm()
            while index < chars.count {
                let c = chars[index]
                if c == "+" {
                    index += 1
                    left.value += try additiveAmount(left: left.value)
                    left.percentBase = nil
                } else if c == "−" || c == "-" {
                    index += 1
                    left.value -= try additiveAmount(left: left.value)
                    left.percentBase = nil
                } else {
                    break
                }
            }
            return left
        }

        /// 处理加法/减法右侧项：X% 解释为「左侧值的 X%」
        private mutating func additiveAmount(left: Double) throws -> Double {
            let right = try parseTerm()
            if let base = right.percentBase {
                return left * base / 100
            }
            return right.value
        }

        mutating func parseTerm() throws -> Operand {
            var value = try parseUnary()
            while index < chars.count {
                let c = chars[index]
                if c == "×" || c == "*" {
                    index += 1
                    let rhs = try parseUnary()
                    value.value *= rhs.value
                    value.percentBase = nil
                } else if c == "÷" || c == "/" {
                    index += 1
                    let rhs = try parseUnary()
                    if rhs.value == 0 { throw CalcError.divideByZero }
                    value.value /= rhs.value
                    value.percentBase = nil
                } else {
                    break
                }
            }
            return value
        }

        mutating func parseUnary() throws -> Operand {
            if index < chars.count, chars[index] == "−" || chars[index] == "-" {
                index += 1
                var inner = try parseUnary()
                inner.value = -inner.value
                if let base = inner.percentBase {
                    inner.percentBase = -base
                }
                return inner
            }
            return try parsePostfix()
        }

        mutating func parsePostfix() throws -> Operand {
            var value = try parsePrimary()
            while index < chars.count, chars[index] == "%" {
                index += 1
                if value.percentBase == nil {
                    value.percentBase = value.value
                }
                value.value /= 100
            }
            return value
        }

        mutating func parsePrimary() throws -> Operand {
            if index < chars.count, chars[index] == "(" {
                index += 1
                let inner = try parseExpression()
                guard index < chars.count, chars[index] == ")" else { throw CalcError.syntax }
                index += 1
                return Operand(value: inner.value, percentBase: nil)
            }

            let start = index
            var sawDot = false
            while index < chars.count {
                let c = chars[index]
                if c.isNumber {
                    index += 1
                } else if c == "." && !sawDot {
                    sawDot = true
                    index += 1
                } else {
                    break
                }
            }
            guard index > start else { throw CalcError.syntax }
            var text = String(chars[start..<index])
            if text.hasSuffix(".") { text += "0" }
            guard let number = Double(text) else { throw CalcError.syntax }
            return Operand(value: number, percentBase: nil)
        }
    }
}

// MARK: - 计算器页面

struct CalculatorView: View {

    private enum CalcKey: Equatable {
        case digit(String)
        case op(String)
        case percent
        case dot
        case openParen
        case closeParen
        case clear
        case backspace
        case equals
    }

    private struct CalcButton: Identifiable {
        enum Style: Equatable {
            case digit
            case function
            case clear
            case operatorKey
            case equals
        }

        let title: String
        let key: CalcKey
        let style: Style

        var id: String { title }
    }

    @State private var expr = ""
    @State private var justEvaluated = false
    @State private var errorText: String?

    private let operatorChars: [Character] = ["+", "−", "×", "÷"]

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 4)

    private let buttons: [CalcButton] = [
        CalcButton(title: "AC", key: .clear, style: .clear),
        CalcButton(title: "(", key: .openParen, style: .function),
        CalcButton(title: ")", key: .closeParen, style: .function),
        CalcButton(title: "÷", key: .op("÷"), style: .operatorKey),

        CalcButton(title: "7", key: .digit("7"), style: .digit),
        CalcButton(title: "8", key: .digit("8"), style: .digit),
        CalcButton(title: "9", key: .digit("9"), style: .digit),
        CalcButton(title: "×", key: .op("×"), style: .operatorKey),

        CalcButton(title: "4", key: .digit("4"), style: .digit),
        CalcButton(title: "5", key: .digit("5"), style: .digit),
        CalcButton(title: "6", key: .digit("6"), style: .digit),
        CalcButton(title: "−", key: .op("−"), style: .operatorKey),

        CalcButton(title: "1", key: .digit("1"), style: .digit),
        CalcButton(title: "2", key: .digit("2"), style: .digit),
        CalcButton(title: "3", key: .digit("3"), style: .digit),
        CalcButton(title: "+", key: .op("+"), style: .operatorKey),

        CalcButton(title: "%", key: .percent, style: .function),
        CalcButton(title: "0", key: .digit("0"), style: .digit),
        CalcButton(title: ".", key: .dot, style: .digit),
        CalcButton(title: "=", key: .equals, style: .equals)
    ]

    var body: some View {
        VStack(spacing: 12) {
            displayPanel
            Spacer(minLength: 4)
            keypad
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 12)
        .background(Theme.page.ignoresSafeArea())
        .navigationTitle("计算器")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarHidden(false)
    }

    // MARK: 显示区

    private var displayText: String {
        expr.isEmpty ? "0" : expr
    }

    private var preview: (text: String, isError: Bool)? {
        guard !justEvaluated, !expr.isEmpty, CalculatorEngine.isComplete(expr) else { return nil }
        do {
            let value = try CalculatorEngine.evaluate(expr)
            return ("= " + CalculatorEngine.format(value), false)
        } catch CalcError.divideByZero {
            return ("除数不能为 0", true)
        } catch {
            return nil
        }
    }

    private var displayPanel: some View {
        VStack(alignment: .trailing, spacing: 6) {
            HStack {
                Spacer()
                Button {
                    handle(.backspace)
                } label: {
                    Image(systemName: "delete.left")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundColor(expr.isEmpty ? Color(UIColor.tertiaryLabel) : .secondary)
                        .frame(width: 36, height: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PlainButtonStyle())
                .disabled(expr.isEmpty)
            }

            Text(displayText)
                .font(.system(size: 46, weight: .bold, design: .rounded))
                .foregroundColor(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.3)
                .frame(maxWidth: .infinity, alignment: .trailing)

            if let errorText = errorText {
                Text(errorText)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundColor(Theme.danger)
                    .lineLimit(1)
            } else if let preview = preview {
                Text(preview.text)
                    .font(.system(size: 21, weight: .medium, design: .rounded))
                    .foregroundColor(preview.isError ? Theme.danger : .secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
            } else {
                Text(" ")
                    .font(.system(size: 21))
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 10)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Theme.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(Theme.hairline, lineWidth: 0.6)
        )
    }

    // MARK: 键盘

    private var keypad: some View {
        LazyVGrid(columns: columns, spacing: 10) {
            ForEach(buttons) { item in
                Button {
                    handle(item.key)
                } label: {
                    Text(item.title)
                        .font(.system(size: item.style == .digit ? 25 : 23,
                                      weight: .semibold,
                                      design: .rounded))
                        .foregroundColor(foregroundColor(for: item.style))
                        .frame(maxWidth: .infinity)
                        .frame(height: 58)
                        .background(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(backgroundColor(for: item.style))
                        )
                }
                .buttonStyle(PlainButtonStyle())
            }
        }
    }

    private func foregroundColor(for style: CalcButton.Style) -> Color {
        switch style {
        case .digit: return .primary
        case .function: return Theme.accent
        case .clear: return Theme.danger
        case .operatorKey, .equals: return .white
        }
    }

    private func backgroundColor(for style: CalcButton.Style) -> Color {
        switch style {
        case .digit: return Theme.card
        case .function: return Theme.accent.opacity(0.14)
        case .clear: return Theme.danger.opacity(0.14)
        case .operatorKey: return Theme.accent
        case .equals: return Theme.accentLight
        }
    }

    // MARK: 输入处理

    private func handle(_ key: CalcKey) {
        errorText = nil

        switch key {
        case .clear:
            expr = ""
            justEvaluated = false

        case .backspace:
            justEvaluated = false
            if !expr.isEmpty { expr.removeLast() }

        case .equals:
            guard !expr.isEmpty, !justEvaluated, CalculatorEngine.isComplete(expr) else { return }
            do {
                let value = try CalculatorEngine.evaluate(expr)
                expr = CalculatorEngine.format(value)
                justEvaluated = true
            } catch CalcError.divideByZero {
                errorText = "除数不能为 0"
            } catch {
                errorText = "表达式错误"
            }

        case .digit(let digit):
            if justEvaluated {
                expr = ""
                justEvaluated = false
            }
            if expr.count >= 48 { return }
            if trailingNumber() == "0" {
                expr.removeLast()
            }
            expr.append(contentsOf: digit)

        case .dot:
            if justEvaluated {
                expr = "0."
                justEvaluated = false
                return
            }
            if expr.count >= 48 { return }
            let tail = trailingNumber()
            if tail.contains(".") { return }
            if tail.isEmpty {
                expr.append("0.")
            } else {
                expr.append(".")
            }

        case .op(let symbol):
            justEvaluated = false
            if expr.isEmpty {
                if symbol == "−" { expr = "−" }
                return
            }
            guard let last = expr.last else { return }
            if operatorChars.contains(last) {
                expr.removeLast()
                expr.append(Character(symbol))
                return
            }
            if last == "(" {
                if symbol == "−" { expr.append(Character(symbol)) }
                return
            }
            if last == "." {
                expr.append("0")
            }
            if expr.count >= 48 { return }
            expr.append(Character(symbol))

        case .openParen:
            if justEvaluated {
                expr = ""
                justEvaluated = false
            }
            if expr.count >= 48 { return }
            if let last = expr.last, last.isNumber || last == ")" || last == "%" {
                expr.append("×")
            }
            expr.append("(")

        case .closeParen:
            if justEvaluated { return }
            guard openParenCount() > closeParenCount() else { return }
            guard let last = expr.last, last.isNumber || last == ")" || last == "%" else { return }
            if expr.count >= 48 { return }
            expr.append(")")

        case .percent:
            if justEvaluated { justEvaluated = false }
            guard let last = expr.last, last.isNumber || last == ")" || last == "%" else { return }
            if expr.count >= 48 { return }
            expr.append("%")
        }
    }

    /// 表达式末尾正在输入的那个数字（可能包含小数点）
    private func trailingNumber() -> String {
        var reversed = ""
        for ch in expr.reversed() {
            if ch.isNumber || ch == "." {
                reversed.append(ch)
            } else {
                break
            }
        }
        return String(reversed.reversed())
    }

    private func openParenCount() -> Int {
        expr.filter { $0 == "(" }.count
    }

    private func closeParenCount() -> Int {
        expr.filter { $0 == ")" }.count
    }
}
