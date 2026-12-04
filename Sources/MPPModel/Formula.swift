// MPPKit: Microsoft Project (.mpp) files in Swift
// Copyright (C) 2026 Henrik Petersen
//
// This program is free software: you can redistribute it and/or modify it
// under the terms of the GNU Affero General Public License version 3 as
// published by the Free Software Foundation. It is distributed WITHOUT ANY
// WARRANTY; see the LICENSE file for details. https://mppstudio.com
//
// SPDX-License-Identifier: AGPL-3.0-only

#if os(WASI)
import FoundationEssentials
#else
import Foundation
#endif

/// A value in a Microsoft Project custom field formula.
///
/// Durations and work are minutes and costs are currency units, as Project
/// holds them; dates are wall-clock (see `MPPTime`). `null` is an empty field,
/// which Project shows as blank — or "NA" in a date field — and `error` is what
/// Project shows as "#ERROR".
public enum FormulaValue: Equatable, Sendable {
    case number(Double)
    case string(String)
    case date(Date)
    case boolean(Bool)
    case null
    case error

    /// Whether Project would show "#ERROR" for this value.
    public var isError: Bool { self == .error }

    /// The custom field kind a formula's result is shown in.
    public enum FieldType: String, CaseIterable, Sendable {
        case text, number, date, duration, cost, flag
    }

    /// The text Project shows for the value in a field of `type`.
    ///
    /// A blank date shows "NA", as Project shows an empty date. `minutesPerDay`
    /// is the plan's day, used when a duration is shown; `currency` is its
    /// symbol. The defaults are the values Project uses for a new plan.
    public func display(as type: FieldType = .text, minutesPerDay: Int = 480,
                        currency: String? = nil) -> String {
        if self == .error { return "#ERROR" }
        if self == .null {
            return type == .date ? "NA" : ""
        }
        switch type {
        case .text:
            return FormulaSupport.string(self)
        case .number:
            return FormulaSupport.string(self)
        case .date:
            return FormulaSupport.shortDate(FormulaSupport.date(self) ?? MPPTime.epoch)
        case .duration:
            let minutes = FormulaSupport.number(self) ?? 0
            return FormulaSupport.durationText(minutes, minutesPerDay: minutesPerDay)
        case .cost:
            let value = FormulaSupport.number(self) ?? 0
            let symbol = currency ?? ""
            return symbol + FormulaSupport.fixed(value, decimals: 2)
        case .flag:
            return (FormulaSupport.number(self) ?? 0) != 0 ? "Yes" : "No"
        }
    }
}

/// How summary tasks get their value when a formula is evaluated for a plan.
public enum FormulaSummary: String, CaseIterable, Sendable {
    /// Evaluate the formula on every task, summaries included.
    case own
    /// Add up the values of the summary's leaf tasks.
    case sum
    /// The largest value among the leaves.
    case max
    /// The smallest value among the leaves.
    case min
    /// The mean of the leaves' values.
    case average
    /// Project's Count All: how many tasks are under the summary, summaries
    /// included, whatever their own formula gives.
    case count
}

/// One test in a custom field's graphical indicators. Project checks them in
/// order and shows the first indicator whose test the field's value passes.
public enum FormulaIndicatorTest: String, CaseIterable, Sendable {
    case equals
    case doesNotEqual
    case greaterThan
    case greaterThanOrEqual
    case lessThan
    case lessThanOrEqual
    case isWithin
    case isNotWithin
    case contains
    case doesNotContain
}

/// One graphical indicator: a test, the value (or range) it compares against,
/// and the indicator id Project shows when the test passes.
public struct FormulaIndicator: Equatable, Sendable {
    public var test: FormulaIndicatorTest
    public var value: FormulaValue
    /// The end of a range for "is within" and "is not within"; ignored by the
    /// other tests.
    public var to: FormulaValue?
    /// The indicator's id, as Project numbers them (1 is the first).
    public var indicator: Int

    public init(test: FormulaIndicatorTest, value: FormulaValue,
                to: FormulaValue? = nil, indicator: Int) {
        self.test = test
        self.value = value
        self.to = to
        self.indicator = indicator
    }

    /// Whether `candidate` passes this test. Text tests ignore case, as
    /// Project's field criteria do.
    public func matches(_ candidate: FormulaValue) -> Bool {
        guard candidate != .null, candidate != .error else { return false }
        switch test {
        case .contains:
            return FormulaSupport.containsIgnoringCase(FormulaSupport.string(candidate),
                                                       FormulaSupport.string(value))
        case .doesNotContain:
            return !FormulaSupport.containsIgnoringCase(FormulaSupport.string(candidate),
                                                        FormulaSupport.string(value))
        case .isWithin, .isNotWithin:
            guard let low = compare(candidate, value), let high = compare(candidate, to ?? value) else {
                return false
            }
            return test == .isWithin ? low >= 0 && high <= 0 : low < 0 || high > 0
        case .equals:
            return compare(candidate, value) == 0
        case .doesNotEqual:
            return (compare(candidate, value) ?? 0) != 0
        case .greaterThan:
            return (compare(candidate, value) ?? 0) > 0
        case .greaterThanOrEqual:
            return (compare(candidate, value) ?? 0) >= 0
        case .lessThan:
            return (compare(candidate, value) ?? 0) < 0
        case .lessThanOrEqual:
            return (compare(candidate, value) ?? 0) <= 0
        }
    }

    /// Text and dates compare in their own order; everything else as numbers.
    private func compare(_ a: FormulaValue, _ b: FormulaValue) -> Int? {
        if case .date = a, let bd = FormulaSupport.date(b) {
            guard let ad = FormulaSupport.date(a) else { return nil }
            return ad == bd ? 0 : (ad < bd ? -1 : 1)
        }
        if case .date = b, let ad = FormulaSupport.date(a) {
            guard let bd = FormulaSupport.date(b) else { return nil }
            return ad == bd ? 0 : (ad < bd ? -1 : 1)
        }
        if case .string = a {
            let sa = FormulaSupport.string(a), sb = FormulaSupport.string(b)
            let r = FormulaSupport.compareIgnoringCase(sa, sb)
            return r == 0 ? 0 : (r < 0 ? -1 : 1)
        }
        guard let na = FormulaSupport.number(a), let nb = FormulaSupport.number(b) else { return nil }
        return na == nb ? 0 : (na < nb ? -1 : 1)
    }
}

/// The first indicator, in Project's order, whose test `value` passes.
extension Array where Element == FormulaIndicator {
    public func indicator(for value: FormulaValue) -> Int? {
        first { $0.matches(value) }?.indicator
    }
}

/// A Microsoft Project custom field formula: the parser and evaluator for the
/// expression language Project documents for custom fields.
///
/// Field names go in square brackets (`[Duration]`, `[Baseline Finish]`,
/// `[Text1]`, or a renamed field by its alias). Dates are written between
/// number signs (`#1/4/2027#`). A formula that will not parse, or whose
/// evaluation fails, gives `FormulaValue.error` — what Project shows as
/// "#ERROR" — rather than throwing.
///
/// The operators and their precedence follow Project's formula language:
/// `^`, unary `+`/`-`, `*`/`/`, `\`, `Mod`, `+`/`-`, `&`, the comparisons,
/// `Not`, `And`, `Or`, `Xor`, `Eqv`, `Imp`. Dates follow Project's (VBA's)
/// date arithmetic: a date plus or minus a number moves by that many days,
/// and one date minus another is the number of days between them.
public struct Formula: Sendable {
    /// The text as written, kept for callers that show it.
    public let source: String
    private let expression: FormulaExpression?

    /// Parse `source`. A syntax error is remembered and evaluates to `error`,
    /// so a bad formula in a field never stops a plan from being read.
    public init(_ source: String) {
        self.source = source
        var parser = FormulaParser(source)
        self.expression = parser.parse()
    }

    /// Whether the formula parsed.
    public var isValid: Bool { expression != nil }

    /// Evaluate against one task.
    public func evaluate(on task: ProjectTask, in project: Project) -> FormulaValue {
        evaluate(task: task, resource: nil, project: project)
    }

    /// Evaluate against one resource.
    public func evaluate(on resource: Resource, in project: Project) -> FormulaValue {
        evaluate(task: nil, resource: resource, project: project)
    }

    private func evaluate(task: ProjectTask?, resource: Resource?, project: Project) -> FormulaValue {
        guard let expression else { return .error }
        let scope = FormulaScope(project: project, task: task, resource: resource)
        return scope.value(of: expression)
    }
}

extension Project {
    /// Evaluate `formula` for every task without changing the plan, keyed by
    /// task uid.
    ///
    /// With `.own` each task — summaries included — evaluates its own formula.
    /// With `sum`, `max`, `min`, `average` or `count`, a summary gets the
    /// aggregate of its leaf tasks' values, as a custom field set to summarise
    /// does in Project; leaves always get their own formula.
    public func formulaValues(_ formula: Formula, summary: FormulaSummary = .own) -> [Int: FormulaValue] {
        var children: [Int: [Int]] = [:]
        for t in tasks where t.parentUID != 0 { children[t.parentUID, default: []].append(t.uid) }
        var leafCache: [Int: [Int]] = [:]
        func leaves(_ uid: Int) -> [Int] {
            guard let kids = children[uid], !kids.isEmpty else { return [uid] }
            if let cached = leafCache[uid] { return cached }
            let all = kids.flatMap(leaves)
            leafCache[uid] = all
            return all
        }
        var descendantCache: [Int: [Int]] = [:]
        func descendants(_ uid: Int) -> [Int] {
            guard let kids = children[uid], !kids.isEmpty else { return [] }
            if let cached = descendantCache[uid] { return cached }
            let all = kids.flatMap { [$0] + descendants($0) }
            descendantCache[uid] = all
            return all
        }

        guard summary != .own else {
            var out: [Int: FormulaValue] = [:]
            out.reserveCapacity(tasks.count)
            for t in tasks { out[t.uid] = formula.evaluate(on: t, in: self) }
            return out
        }

        var out: [Int: FormulaValue] = [:]
        out.reserveCapacity(tasks.count)
        for t in tasks where children[t.uid] == nil { out[t.uid] = formula.evaluate(on: t, in: self) }
        for t in tasks where children[t.uid] != nil {
            if summary == .count {
                out[t.uid] = .number(Double(descendants(t.uid).count))
                continue
            }
            let values = leaves(t.uid).compactMap { out[$0] }
            out[t.uid] = FormulaSupport.rollUp(values, as: summary)
        }
        return out
    }
}

// MARK: - Parser

private indirect enum FormulaExpression: Sendable {
    case number(Double)
    case string(String)
    case date(Date)
    case boolean(Bool)
    case null
    case field(String)
    case unary(String, FormulaExpression)
    case binary(String, FormulaExpression, FormulaExpression)
    case call(String, [FormulaExpression])
}

private enum FormulaToken: Equatable {
    case number(Double)
    case string(String)
    case date(Date)
    case field(String)
    case identifier(String)
    case symbol(String)
}

private struct FormulaParser {
    private let tokens: [FormulaToken]
    private var index = 0

    init(_ source: String) {
        self.tokens = FormulaSupport.tokenize(source) ?? []
    }

    mutating func parse() -> FormulaExpression? {
        guard !tokens.isEmpty, let expression = parseImp(), index == tokens.count else { return nil }
        return expression
    }

    private var current: FormulaToken? { index < tokens.count ? tokens[index] : nil }

    private mutating func advance() -> FormulaToken? {
        guard index < tokens.count else { return nil }
        let token = tokens[index]
        index += 1
        return token
    }

    private mutating func matchSymbol(_ symbols: String...) -> String? {
        guard case .symbol(let symbol)? = current, symbols.contains(symbol) else { return nil }
        index += 1
        return symbol
    }

    private mutating func matchWord(_ words: String...) -> String? {
        guard case .identifier(let word)? = current, words.contains(word.lowercased()) else { return nil }
        index += 1
        return word.lowercased()
    }

    private mutating func parseImp() -> FormulaExpression? {
        guard var lhs = parseEqv() else { return nil }
        while matchWord("imp") != nil {
            guard let rhs = parseEqv() else { return nil }
            lhs = .binary("imp", lhs, rhs)
        }
        return lhs
    }

    private mutating func parseEqv() -> FormulaExpression? {
        guard var lhs = parseXor() else { return nil }
        while matchWord("eqv") != nil {
            guard let rhs = parseXor() else { return nil }
            lhs = .binary("eqv", lhs, rhs)
        }
        return lhs
    }

    private mutating func parseXor() -> FormulaExpression? {
        guard var lhs = parseOr() else { return nil }
        while matchWord("xor") != nil {
            guard let rhs = parseOr() else { return nil }
            lhs = .binary("xor", lhs, rhs)
        }
        return lhs
    }

    private mutating func parseOr() -> FormulaExpression? {
        guard var lhs = parseAnd() else { return nil }
        while matchWord("or") != nil {
            guard let rhs = parseAnd() else { return nil }
            lhs = .binary("or", lhs, rhs)
        }
        return lhs
    }

    private mutating func parseAnd() -> FormulaExpression? {
        guard var lhs = parseNot() else { return nil }
        while matchWord("and") != nil {
            guard let rhs = parseNot() else { return nil }
            lhs = .binary("and", lhs, rhs)
        }
        return lhs
    }

    private mutating func parseNot() -> FormulaExpression? {
        if matchWord("not") != nil {
            guard let operand = parseNot() else { return nil }
            return .unary("not", operand)
        }
        return parseComparison()
    }

    private mutating func parseComparison() -> FormulaExpression? {
        guard var lhs = parseConcat() else { return nil }
        while let op = matchSymbol("=", "<>", "<", ">", "<=", ">=") {
            guard let rhs = parseConcat() else { return nil }
            lhs = .binary(op, lhs, rhs)
        }
        return lhs
    }

    private mutating func parseConcat() -> FormulaExpression? {
        guard var lhs = parseAdd() else { return nil }
        while matchSymbol("&") != nil {
            guard let rhs = parseAdd() else { return nil }
            lhs = .binary("&", lhs, rhs)
        }
        return lhs
    }

    private mutating func parseAdd() -> FormulaExpression? {
        guard var lhs = parseMod() else { return nil }
        while let op = matchSymbol("+", "-") {
            guard let rhs = parseMod() else { return nil }
            lhs = .binary(op, lhs, rhs)
        }
        return lhs
    }

    private mutating func parseMod() -> FormulaExpression? {
        guard var lhs = parseIntDiv() else { return nil }
        while matchWord("mod") != nil {
            guard let rhs = parseIntDiv() else { return nil }
            lhs = .binary("mod", lhs, rhs)
        }
        return lhs
    }

    private mutating func parseIntDiv() -> FormulaExpression? {
        guard var lhs = parseMul() else { return nil }
        while matchSymbol("\\") != nil {
            guard let rhs = parseMul() else { return nil }
            lhs = .binary("\\", lhs, rhs)
        }
        return lhs
    }

    private mutating func parseMul() -> FormulaExpression? {
        guard var lhs = parseUnary() else { return nil }
        while let op = matchSymbol("*", "/") {
            guard let rhs = parseUnary() else { return nil }
            lhs = .binary(op, lhs, rhs)
        }
        return lhs
    }

    private mutating func parseUnary() -> FormulaExpression? {
        if let op = matchSymbol("+", "-") {
            guard let operand = parseUnary() else { return nil }
            return .unary(op, operand)
        }
        return parsePower()
    }

    private mutating func parsePower() -> FormulaExpression? {
        guard var lhs = parsePrimary() else { return nil }
        if matchSymbol("^") != nil {
            guard let rhs = parseUnary() else { return nil }
            lhs = .binary("^", lhs, rhs)
        }
        return lhs
    }

    private mutating func parsePrimary() -> FormulaExpression? {
        guard let token = advance() else { return nil }
        switch token {
        case .number(let value):
            return .number(value)
        case .string(let value):
            return .string(value)
        case .date(let value):
            return .date(value)
        case .field(let name):
            return .field(name)
        case .symbol("("):
            guard let inner = parseImp(), matchSymbol(")") != nil else { return nil }
            return inner
        case .identifier(let name):
            let lower = name.lowercased()
            switch lower {
            case "true": return .boolean(true)
            case "false": return .boolean(false)
            case "null": return .null
            default: break
            }
            var arguments: [FormulaExpression] = []
            if matchSymbol("(") != nil {
                if matchSymbol(")") == nil {
                    repeat {
                        guard let argument = parseImp() else { return nil }
                        arguments.append(argument)
                    } while matchSymbol(",") != nil
                    guard matchSymbol(")") != nil else { return nil }
                }
            } else if !FormulaSupport.zeroArgumentFunctions.contains(lower) {
                return nil
            }
            return .call(lower, arguments)
        default:
            return nil
        }
    }
}

// MARK: - Evaluation

private struct FormulaScope {
    let project: Project
    let task: ProjectTask?
    let resource: Resource?

    func value(of expression: FormulaExpression) -> FormulaValue {
        switch expression {
        case .number(let value): return .number(value)
        case .string(let value): return .string(value)
        case .date(let value): return .date(value)
        case .boolean(let value): return .boolean(value)
        case .null: return .null
        case .field(let name): return field(named: name)
        case .unary(let op, let operand):
            let value = self.value(of: operand)
            guard value != .error else { return .error }
            switch op {
            case "not": return .boolean(!FormulaSupport.boolean(value))
            case "-":
                guard let number = FormulaSupport.number(value) else { return .error }
                return .number(-number)
            case "+":
                guard let number = FormulaSupport.number(value) else { return .error }
                return .number(number)
            default: return .error
            }
        case .binary(let op, let left, let right):
            let a = value(of: left), b = value(of: right)
            return binary(op, a, b)
        case .call(let name, let arguments):
            return call(name, arguments.map { value(of: $0) })
        }
    }

    // MARK: Fields

    private func field(named rawName: String) -> FormulaValue {
        let name = FormulaSupport.normalize(rawName)
        if name.isEmpty { return .error }

        // A renamed field: the alias is matched first, as Project does. The
        // model keeps task field aliases, so this applies to a task.
        if task != nil {
            for (key, alias) in project.fieldAliases where FormulaSupport.normalize(alias) == name {
                if let key = FormulaSupport.customField(named: key) { return value(of: key) }
            }
        }
        if let key = FormulaSupport.customField(named: name) { return value(of: key) }
        if let key = FormulaSupport.baselineField(named: name) { return value(of: key) }

        switch name {
        case "id": return number(task?.rowID ?? resource?.rowID)
        case "unique id": return number(task?.uid ?? resource?.uid)
        case "name": return text(task?.name ?? resource?.name)
        case "notes": return task.map { $0.notes.isEmpty ? .null : .string($0.notes) } ?? .null
        case "duration": return task.map { .number($0.durationDays * Double(project.minutesPerDay)) } ?? .null
        case "work": return work
        case "cost": return cost
        case "actual cost": return number(task?.actualCost ?? resourceActualCost)
        case "fixed cost": return number(task?.fixedCost)
        case "start": return date(task?.start)
        case "finish": return date(task?.finish)
        case "actual start": return date(task?.actualStart)
        case "actual finish": return date(task?.actualFinish)
        case "early start": return date(task?.earlyStart)
        case "early finish": return date(task?.earlyFinish)
        case "late start": return date(task?.lateStart)
        case "late finish": return date(task?.lateFinish)
        case "% complete", "percent complete", "complete": return number(task?.percentComplete)
        case "outline level": return number(task?.outlineLevel)
        case "summary": return boolean(task?.summary)
        case "milestone": return boolean(task?.milestone)
        case "critical": return task.map { .boolean(project.isCritical(uid: $0.uid)) } ?? .null
        case "total slack", "total float": return float(project.totalFloatMinutes(uid:))
        case "free slack", "free float": return float(project.freeFloatMinutes(uid:))
        case "constraint type":
            guard let task else { return .null }
            let raw = task.constraint ?? "ASAP"
            return .string(ConstraintType(rawValue: raw)?.label ?? raw)
        case "constraint date": return date(task?.constraintDate)
        case "deadline": return date(task?.deadline)
        case "priority": return number(task?.priority)
        case "task type": return text(FormulaSupport.taskType(task?.taskType))
        case "effort driven": return boolean(task?.effortDriven)
        case "manual": return boolean(task?.manual)
        case "active": return task.map { .boolean($0.active) } ?? .null
        case "calendar": return task.flatMap { $0.calendar }.map { .string($0) } ?? .null
        case "created": return date(task?.created)
        case "leveling delay": return number(task?.levelingDelay)

        // Resource fields.
        case "initials": return text(resource?.initials)
        case "email address", "e-mail address": return text(resource?.email)
        case "max units": return resource.map { .number($0.maxUnits * 100) } ?? .null
        case "standard rate": return number(FormulaSupport.currentRate(resource)?.standardPerHour)
        case "overtime rate": return number(FormulaSupport.currentRate(resource)?.overtimePerHour)
        case "cost per use": return number(FormulaSupport.currentRate(resource)?.costPerUse)
        case "group": return text(resource?.group)
        case "code": return text(resource?.code)
        case "type": return resource.map { .string($0.type == "material" ? "Material" : "Work") } ?? .null
        case "booking type": return resource.map { .string($0.bookingType == .proposed ? "Proposed" : "Committed") } ?? .null
        case "can level": return boolean(resource?.canLevel)
        default: return .error
        }
    }

    private func value(of key: FormulaSupport.FieldKey) -> FormulaValue {
        switch key {
        case .text(let n):
            if let task {
                guard let value = task.text[n], !value.isEmpty else { return .null }
                return .string(value)
            }
            guard let resource, let value = resource.text[n], !value.isEmpty else { return .null }
            return .string(value)
        case .number(let n):
            if let task {
                guard let value = task.numbers[n] else { return .null }
                return .number(value)
            }
            guard let resource, let value = resource.numbers[n] else { return .null }
            return .number(value)
        case .date(let n):
            if let task {
                guard let value = task.dateFields[n] else { return .null }
                return .date(value)
            }
            guard let resource, let value = resource.dateFields[n] else { return .null }
            return .date(value)
        case .flag(let n):
            if let task { return .boolean(task.flags[n] ?? false) }
            guard let resource else { return .null }
            return .boolean(resource.flags[n] ?? false)
        case .outlineCode(let n):
            guard let task, let value = task.outlineCodes[n], !value.isEmpty else { return .null }
            return .string(value)
        case .baseline(let slot, let part):
            guard let baseline = task?.baselines[slot] else { return .null }
            switch part {
            case .start: return date(baseline.start)
            case .finish: return date(baseline.finish)
            case .duration: return .number(baseline.durationDays * Double(project.minutesPerDay))
            case .work: return .number(baseline.workHours * 60)
            case .cost: return .number(baseline.cost)
            }
        }
    }

    private var work: FormulaValue {
        if let task { return .number(task.workHours * 60) }
        guard let resource else { return .null }
        let hours = project.assignments.filter { $0.resourceUID == resource.uid }.reduce(0) { $0 + $1.workHours }
        return .number(hours * 60)
    }

    private var cost: FormulaValue {
        if let task { return .number(task.cost) }
        guard let resource else { return .null }
        let total = project.assignments.filter { $0.resourceUID == resource.uid }.reduce(0) { $0 + $1.cost }
        return .number(total)
    }

    private var resourceActualCost: Double? {
        guard let resource else { return nil }
        return project.assignments.filter { $0.resourceUID == resource.uid }.reduce(0) { $0 + $1.actualCost }
    }

    private func number(_ value: Int?) -> FormulaValue {
        value.map { .number(Double($0)) } ?? .null
    }

    private func number(_ value: Double?) -> FormulaValue {
        value.map { .number($0) } ?? .null
    }

    private func text(_ value: String?) -> FormulaValue {
        value.map { .string($0) } ?? .null
    }

    private func date(_ value: Date?) -> FormulaValue {
        value.map { .date($0) } ?? .null
    }

    private func boolean(_ value: Bool?) -> FormulaValue {
        value.map { .boolean($0) } ?? .null
    }

    private func float(_ value: (Int) -> Int?) -> FormulaValue {
        guard let task, let minutes = value(task.uid) else { return .null }
        return .number(Double(minutes))
    }

    // MARK: Operators

    private func binary(_ op: String, _ a: FormulaValue, _ b: FormulaValue) -> FormulaValue {
        guard a != .error, b != .error else { return .error }

        switch op {
        case "&":
            return .string(FormulaSupport.string(a) + FormulaSupport.string(b))
        case "=", "<>", "<", ">", "<=", ">=":
            guard let order = compare(a, b) else { return .error }
            switch op {
            case "=": return .boolean(order == 0)
            case "<>": return .boolean(order != 0)
            case "<": return .boolean(order < 0)
            case ">": return .boolean(order > 0)
            case "<=": return .boolean(order <= 0)
            default: return .boolean(order >= 0)
            }
        case "and", "or", "xor", "eqv", "imp":
            let x = FormulaSupport.boolean(a), y = FormulaSupport.boolean(b)
            switch op {
            case "and": return .boolean(x && y)
            case "or": return .boolean(x || y)
            case "xor": return .boolean(x != y)
            case "eqv": return .boolean(x == y)
            default: return .boolean(!x || y)
            }
        case "+":
            // A date plus a number moves by whole days, as Project's VBA
            // date arithmetic does.
            if case .date(let date) = a {
                guard let days = FormulaSupport.number(b) else { return .error }
                return .date(date.addingTimeInterval(days * 86_400))
            }
            if case .date(let date) = b {
                guard let days = FormulaSupport.number(a) else { return .error }
                return .date(date.addingTimeInterval(days * 86_400))
            }
            guard let x = FormulaSupport.number(a), let y = FormulaSupport.number(b) else { return .error }
            return .number(x + y)
        case "-":
            if case .date(let date) = a, case .date(let other) = b {
                return .number(date.timeIntervalSince(other) / 86_400)
            }
            if case .date(let date) = a {
                guard let days = FormulaSupport.number(b) else { return .error }
                return .date(date.addingTimeInterval(-days * 86_400))
            }
            guard let x = FormulaSupport.number(a), let y = FormulaSupport.number(b) else { return .error }
            return .number(x - y)
        case "*", "/", "\\", "mod", "^":
            guard let x = FormulaSupport.number(a), let y = FormulaSupport.number(b) else { return .error }
            switch op {
            case "*": return .number(x * y)
            case "/":
                guard y != 0 else { return .error }
                return .number(x / y)
            case "\\":
                guard y != 0 else { return .error }
                return .number((x / y).rounded(.towardZero))
            case "mod":
                guard y != 0 else { return .error }
                return .number(x.truncatingRemainder(dividingBy: y))
            default:
                return .number(FormulaSupport.power(x, y))
            }
        default:
            return .error
        }
    }

    private func compare(_ a: FormulaValue, _ b: FormulaValue) -> Int? {
        if case .date = a, let other = FormulaSupport.date(b) {
            guard let mine = FormulaSupport.date(a) else { return nil }
            return mine == other ? 0 : (mine < other ? -1 : 1)
        }
        if case .date = b, let other = FormulaSupport.date(a) {
            guard let theirs = FormulaSupport.date(b) else { return nil }
            return other == theirs ? 0 : (other < theirs ? -1 : 1)
        }
        if case .string = a {
            let x = FormulaSupport.string(a), y = FormulaSupport.string(b)
            let result = FormulaSupport.compareIgnoringCase(x, y)
            return result == 0 ? 0 : (result < 0 ? -1 : 1)
        }
        if case .string = b {
            let x = FormulaSupport.string(a), y = FormulaSupport.string(b)
            let result = FormulaSupport.compareIgnoringCase(x, y)
            return result == 0 ? 0 : (result < 0 ? -1 : 1)
        }
        guard let x = FormulaSupport.number(a), let y = FormulaSupport.number(b) else { return nil }
        return x == y ? 0 : (x < y ? -1 : 1)
    }

    // MARK: Functions

    private func call(_ rawName: String, _ values: [FormulaValue]) -> FormulaValue {
        let name = rawName.lowercased()
        if values.contains(.error), !["iif", "switch", "choose", "iserror"].contains(name) {
            return .error
        }

        switch name {
        case "iif":
            guard values.count == 3, values[0] != .error else { return .error }
            return FormulaSupport.boolean(values[0]) ? values[1] : values[2]
        case "switch":
            guard values.count >= 2, values.count % 2 == 0 else { return .error }
            var i = 0
            while i + 1 < values.count {
                if values[i] == .error { return .error }
                if FormulaSupport.boolean(values[i]) { return values[i + 1] }
                i += 2
            }
            return .null
        case "choose":
            guard values.count >= 1, values[0] != .error else { return .error }
            let index = Int.clamped(FormulaSupport.number(values[0]) ?? 0)
            return index >= 1 && index < values.count ? values[index] : .null
        case "isnull":
            guard values.count == 1 else { return .error }
            return .boolean(values[0] == .null)
        case "iserror":
            guard values.count == 1 else { return .error }
            return .boolean(values[0] == .error)
        case "isnumeric":
            guard values.count == 1 else { return .error }
            switch values[0] {
            case .number: return .boolean(true)
            case .string(let text): return .boolean(Double(text.trimmedWhitespace) != nil)
            default: return .boolean(false)
            }
        case "isdate":
            guard values.count == 1 else { return .error }
            switch values[0] {
            case .date: return .boolean(true)
            case .string(let text): return .boolean(FormulaSupport.parseDate(text) != nil)
            default: return .boolean(false)
            }

        case "abs":
            guard let n = number(values) else { return .error }
            return .number(abs(n))
        case "int":
            guard let n = number(values) else { return .error }
            return .number(n.rounded(.down))
        case "fix":
            guard let n = number(values) else { return .error }
            return .number(n.rounded(.towardZero))
        case "round":
            guard values.count >= 1, let n = FormulaSupport.number(values[0]) else { return .error }
            let digits = values.count > 1 ? Int.clamped(FormulaSupport.number(values[1]) ?? 0) : 0
            let factor = FormulaSupport.power(10, Double(digits))
            return .number((n * factor).rounded(.toNearestOrEven) / factor)
        case "sgn":
            guard let n = number(values) else { return .error }
            return .number(n == 0 ? 0 : (n < 0 ? -1 : 1))
        case "sqr":
            guard let n = number(values), n >= 0 else { return .error }
            return .number(n.squareRoot())
        case "exp":
            guard let n = number(values) else { return .error }
            return .number(FormulaSupport.exp(n))
        case "log":
            guard let n = number(values), n > 0 else { return .error }
            return .number(FormulaSupport.log(n))

        case "len":
            guard values.count == 1 else { return .error }
            return .number(Double(FormulaSupport.string(values[0]).count))
        case "left":
            guard values.count == 2, let n = number(values[1]) else { return .error }
            let s = FormulaSupport.string(values[0])
            return .string(String(s.prefix(max(0, Int.clamped(n)))))
        case "right":
            guard values.count == 2, let n = number(values[1]) else { return .error }
            let s = FormulaSupport.string(values[0])
            let count = max(0, min(s.count, Int.clamped(n)))
            return .string(String(s.suffix(count)))
        case "mid":
            guard values.count == 2 || values.count == 3, let start = number(values[1]) else { return .error }
            let s = FormulaSupport.string(values[0])
            let from = Int.clamped(start)
            guard from >= 1 else { return .error }
            if from > s.count { return .string("") }
            let offset = s.index(s.startIndex, offsetBy: from - 1)
            if values.count == 3 {
                guard let length = number(values[2]) else { return .error }
                let end = s.index(offset, offsetBy: max(0, Int.clamped(length)), limitedBy: s.endIndex) ?? s.endIndex
                return .string(String(s[offset..<end]))
            }
            return .string(String(s[offset...]))
        case "instr":
            if values.count == 2 {
                return .number(Double(FormulaSupport.stringIndex(values[1], in: values[0], from: 1)))
            }
            guard values.count == 3 || values.count == 4, let start = number(values[0]) else { return .error }
            return .number(Double(FormulaSupport.stringIndex(values[2], in: values[1],
                                                            from: max(1, Int.clamped(start)))))
        case "lcase", "ucase", "trim", "ltrim", "rtrim":
            guard values.count == 1 else { return .error }
            let s = FormulaSupport.string(values[0])
            switch name {
            case "lcase": return .string(s.lowercased())
            case "ucase": return .string(s.uppercased())
            case "ltrim": return .string(String(s.drop(while: { $0 == " " })))
            case "rtrim": return .string(String(s.reversed().drop(while: { $0 == " " }).reversed()))
            default: return .string(s.trimmedWhitespace)
            }
        case "format":
            guard values.count == 2 else { return .error }
            return .string(FormulaSupport.format(values[0], FormulaSupport.string(values[1]), project: project))

        case "cstr":
            guard values.count == 1 else { return .error }
            return .string(FormulaSupport.string(values[0]))
        case "cdbl":
            guard values.count == 1, let n = FormulaSupport.number(values[0]) else { return .error }
            return .number(n)
        case "cint":
            guard values.count == 1, let n = FormulaSupport.number(values[0]) else { return .error }
            return .number(n.rounded(.toNearestOrEven))
        case "cdate":
            guard values.count == 1, let d = FormulaSupport.date(values[0]) else { return .error }
            return .date(d)
        case "val":
            guard values.count == 1 else { return .error }
            return .number(FormulaSupport.leadingNumber(FormulaSupport.string(values[0])))
        case "str":
            guard values.count == 1, let n = FormulaSupport.number(values[0]) else { return .error }
            return .string(FormulaSupport.str(n))

        case "now":
            guard values.isEmpty else { return .error }
            return .date(Date())
        case "date":
            guard values.isEmpty else { return .error }
            return .date(MPPTime.startOfDay(Date()))
        case "year", "month", "day", "weekday", "hour", "minute", "second":
            guard !values.isEmpty, let date = FormulaSupport.date(values[0]) else { return .error }
            let components = FormulaSupport.components(date)
            switch name {
            case "year": return .number(Double(components.year ?? 0))
            case "month": return .number(Double(components.month ?? 0))
            case "day": return .number(Double(components.day ?? 0))
            case "hour": return .number(Double(components.hour ?? 0))
            case "minute": return .number(Double(components.minute ?? 0))
            case "second": return .number(Double(components.second ?? 0))
            default:
                let first = values.count > 1 ? Int.clamped(FormulaSupport.number(values[1]) ?? 1) : 1
                return .number(Double(FormulaSupport.weekday(date, firstDay: first)))
            }
        case "dateadd":
            guard values.count == 3, let interval = FormulaSupport.interval(values[0]),
                  let amount = FormulaSupport.number(values[1]),
                  let date = FormulaSupport.date(values[2]),
                  let result = FormulaSupport.dateAdd(interval, amount, date) else { return .error }
            return .date(result)
        case "datediff":
            guard values.count >= 3, let interval = FormulaSupport.interval(values[0]),
                  let from = FormulaSupport.date(values[1]), let to = FormulaSupport.date(values[2]),
                  let result = FormulaSupport.dateDiff(interval, from, to) else { return .error }
            return .number(result)
        case "datepart":
            guard values.count >= 2, let interval = FormulaSupport.interval(values[0]),
                  let date = FormulaSupport.date(values[1]),
                  let result = FormulaSupport.datePart(interval, date) else { return .error }
            return .number(result)
        case "dateserial":
            guard values.count == 3, let y = FormulaSupport.number(values[0]),
                  let m = FormulaSupport.number(values[1]), let d = FormulaSupport.number(values[2]),
                  let result = FormulaSupport.dateSerial(year: Int.clamped(y), month: Int.clamped(m),
                                                         day: Int.clamped(d)) else { return .error }
            return .date(result)
        case "datevalue":
            guard values.count == 1, let date = FormulaSupport.date(values[0]) else { return .error }
            return .date(MPPTime.startOfDay(date))

        case "projdateadd", "projdatesub", "projdatediff":
            guard let time = FormulaSupport.workingTime(values.count > 2 ? values[2] : nil, project: project)
            else { return .error }
            switch name {
            case "projdateadd":
                guard values.count >= 2, let date = FormulaSupport.date(values[0]),
                      let minutes = FormulaSupport.number(values[1]) else { return .error }
                let m = Int.clamped(minutes)
                return .date(m >= 0 ? time.advance(date, minutes: m) : time.retreat(date, minutes: -m))
            case "projdatesub":
                guard values.count >= 2, let date = FormulaSupport.date(values[0]),
                      let minutes = FormulaSupport.number(values[1]) else { return .error }
                let m = Int.clamped(minutes)
                return .date(m >= 0 ? time.retreat(date, minutes: m) : time.advance(date, minutes: -m))
            default:
                guard values.count >= 2, let from = FormulaSupport.date(values[0]),
                      let to = FormulaSupport.date(values[1]) else { return .error }
                return .number(Double(time.signedMinutes(from: from, to: to)))
            }

        case "projdurconv":
            guard values.count == 2, let units = FormulaSupport.durationUnit(FormulaSupport.string(values[1]))
            else { return .error }
            let minutes = FormulaSupport.duration(FormulaSupport.string(values[0]),
                                                  minutesPerDay: project.minutesPerDay,
                                                  minutesPerWeek: project.minutesPerWeek,
                                                  daysPerMonth: project.daysPerMonth)
            return .number(FormulaSupport.durationValue(minutes, in: units, project: project))
        case "projdurvalue":
            guard values.count == 1 else { return .error }
            return .number(FormulaSupport.duration(FormulaSupport.string(values[0]),
                                                   minutesPerDay: project.minutesPerDay,
                                                   minutesPerWeek: project.minutesPerWeek,
                                                   daysPerMonth: project.daysPerMonth))
        default:
            return .error
        }
    }

    private func number(_ values: [FormulaValue]) -> Double? {
        guard values.count == 1 else { return nil }
        return FormulaSupport.number(values[0])
    }

    private func number(_ value: FormulaValue) -> Double? {
        FormulaSupport.number(value)
    }
}

// MARK: - Shared conversions and formatting

private enum FormulaSupport {
    enum FieldKey {
        case text(Int)
        case number(Int)
        case date(Int)
        case flag(Int)
        case outlineCode(Int)
        case baseline(Int, BaselinePart)
    }

    enum BaselinePart { case start, finish, duration, work, cost }

    enum DurationUnit: String {
        case minute = "m"
        case hour = "h"
        case day = "d"
        case week = "w"
        case month = "mo"
        case year = "y"
    }

    static let zeroArgumentFunctions: Set<String> = ["now", "date"]

    static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }()

    private static let monthNames = ["January", "February", "March", "April", "May", "June",
                                     "July", "August", "September", "October", "November", "December"]
    private static let dayNames = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]

    /// Lowercase and collapse runs of spaces so a field matches however it is
    /// written.
    static func normalize(_ text: String) -> String {
        text.lowercased().split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    /// A custom field by its Project name, with or without the space
    /// (`Text1`, `Text 1`), for tasks and resources.
    static func customField(named name: String) -> FieldKey? {
        let compact = name.lowercased().removing(" ")
        let families: [(String, ClosedRange<Int>, (Int) -> FieldKey)] = [
            ("text", 1...30, FieldKey.text),
            ("number", 1...20, FieldKey.number),
            ("date", 1...10, FieldKey.date),
            ("flag", 1...20, FieldKey.flag),
        ]
        for (prefix, range, make) in families {
            if compact.hasPrefix(prefix), let n = Int(compact.dropFirst(prefix.count)),
               range.contains(n) {
                return make(n)
            }
        }
        if compact.hasPrefix("outlinecode"), let n = Int(compact.dropFirst("outlinecode".count)),
           (1...20).contains(n) {
            return .outlineCode(n)
        }
        return nil
    }

    /// `Baseline Start`, `Baseline 2 Finish`, `Baseline1 Finish` (slot 1) and
    /// `Baseline Finish` (slot 0).
    static func baselineField(named name: String) -> FieldKey? {
        let compact = name.removing(" ")
        guard compact.hasPrefix("baseline") else { return nil }
        var rest = String(compact.dropFirst("baseline".count))
        var slot = 0
        let digits = rest.prefix { $0.isNumber }
        if !digits.isEmpty, let n = Int(digits), (1...10).contains(n) {
            slot = n
            rest = String(rest.dropFirst(digits.count))
        }
        switch rest {
        case "start": return .baseline(slot, .start)
        case "finish": return .baseline(slot, .finish)
        case "duration": return .baseline(slot, .duration)
        case "work": return .baseline(slot, .work)
        case "cost": return .baseline(slot, .cost)
        default: return nil
        }
    }

    static func taskType(_ raw: String?) -> String? {
        switch raw {
        case "fixed_duration": return "Fixed Duration"
        case "fixed_work": return "Fixed Work"
        case "fixed_units": return "Fixed Units"
        default: return nil
        }
    }

    static func currentRate(_ resource: Resource?) -> PayRate? {
        guard let resource else { return nil }
        guard let table = resource.costRateTables.first, !table.isEmpty else { return nil }
        return table.last
    }

    // MARK: Value coercion

    /// A number for arithmetic: True is -1, a date is its OLE automation day
    /// number, an empty value is 0 and a string must read as a number.
    static func number(_ value: FormulaValue) -> Double? {
        switch value {
        case .number(let n): return n
        case .boolean(let b): return b ? -1 : 0
        case .date(let d): return serial(d)
        case .string(let s):
            let text = s.trimmedWhitespace
            return text.isEmpty ? 0 : Double(text)
        case .null: return 0
        case .error: return nil
        }
    }

    static func boolean(_ value: FormulaValue) -> Bool {
        switch value {
        case .boolean(let b): return b
        case .number(let n): return n != 0
        case .string(let s): return !s.isEmpty && s.lowercased() != "false" && s != "0"
        case .date: return true
        case .null, .error: return false
        }
    }

    static func date(_ value: FormulaValue) -> Date? {
        switch value {
        case .date(let d): return d
        case .string(let s): return parseDate(s)
        case .number(let n): return date(fromSerial: n)
        case .null, .error: return nil
        default: return nil
        }
    }

    /// The text a value shows in a text field.
    static func string(_ value: FormulaValue) -> String {
        switch value {
        case .number(let n): return general(n)
        case .string(let s): return s
        case .date(let d): return shortDate(d)
        case .boolean(let b): return b ? "True" : "False"
        case .null: return ""
        case .error: return "#ERROR"
        }
    }

    static func general(_ value: Double) -> String {
        guard value.isFinite else { return "#ERROR" }
        if value == value.rounded(), abs(value) < 1e15 {
            return fixed(value, decimals: 0)
        }
        return generalFormat(value, precision: 10)
    }

    /// `%.Nf`: the value with `decimals` digits after the point, a tie going
    /// to even as `printf` rounds it.
    static func fixed(_ value: Double, decimals: Int) -> String {
        guard value.isFinite else { return nonFinite(value) }
        let places = max(0, decimals)
        let scale = power(10, Double(places))
        let a = abs(value)
        // From 2^53 every Double is a whole number, so the decimals are zeros;
        // the product would otherwise lose them (or overflow).
        if a >= 9_007_199_254_740_992 || !scale.isFinite || !(a * scale).isFinite {
            let out = integerDigits(a) + (places > 0 ? "." + String(repeating: "0", count: places) : "")
            return (value.sign == .minus ? "-" : "") + out
        }
        var units = (a * scale).rounded(.down)
        // Which side of the half-way point the exact a × scale is: one
        // rounding (fma), so its sign is exact.
        let past = (-(units + 0.5)).addingProduct(a, scale)
        if past > 0 || (past == 0 && units.truncatingRemainder(dividingBy: 2) == 1) { units += 1 }
        let text = integerDigits(units)
        let width = places + 1
        let digits = String(repeating: "0", count: max(0, width - text.count)) + text
        let split = digits.count - places
        var out = String(digits.prefix(max(0, split)))
        if places > 0 { out += "." + String(digits.suffix(places)) }
        return (value.sign == .minus ? "-" : "") + out
    }

    /// `%.Pg`: `precision` significant digits, then the shorter of plain and
    /// scientific notation without trailing zeros.
    static func generalFormat(_ value: Double, precision: Int) -> String {
        guard value.isFinite else { return nonFinite(value) }
        let negative = value.sign == .minus
        let p = max(1, precision)
        if value == 0 { return (negative ? "-" : "") + "0" }
        var mantissa = abs(value)
        var exponent = 0
        while mantissa >= 10 { mantissa /= 10; exponent += 1 }
        while mantissa < 1 { mantissa *= 10; exponent -= 1 }
        let scale = power(10, Double(p - 1))
        var units = (mantissa * scale).rounded(.toNearestOrEven)
        if units >= scale * 10 { units /= 10; exponent += 1 }
        let text = integerDigits(units)
        let digits = String(repeating: "0", count: max(0, p - text.count)) + text
        var out: String
        if exponent < -4 || exponent >= p {
            var fraction = String(digits.dropFirst())
            while fraction.hasSuffix("0") { fraction.removeLast() }
            out = String(digits.prefix(1))
            if !fraction.isEmpty { out += "." + fraction }
            out += "e" + (exponent < 0 ? "-" : "+") + pad(abs(exponent), 2)
        } else if exponent >= 0 {
            let split = exponent + 1
            var fraction = split < digits.count ? String(digits.dropFirst(split)) : ""
            while fraction.hasSuffix("0") { fraction.removeLast() }
            out = String(digits.prefix(split))
            if !fraction.isEmpty { out += "." + fraction }
        } else {
            var fraction = digits
            while fraction.hasSuffix("0") { fraction.removeLast() }
            out = "0." + String(repeating: "0", count: -exponent - 1) + fraction
        }
        return (negative ? "-" : "") + out
    }

    /// `%e`: scientific notation with `precision` digits after the point, the
    /// exponent at least two digits.
    static func scientific(_ value: Double, precision: Int = 6) -> String {
        guard value.isFinite else { return nonFinite(value) }
        let negative = value.sign == .minus
        let p = max(0, precision)
        if value == 0 {
            return (negative ? "-" : "") + "0." + String(repeating: "0", count: p) + "e+00"
        }
        var mantissa = abs(value)
        var exponent = 0
        while mantissa >= 10 { mantissa /= 10; exponent += 1 }
        while mantissa < 1 { mantissa *= 10; exponent -= 1 }
        let scale = power(10, Double(p))
        var units = (mantissa * scale).rounded(.toNearestOrEven)
        if units >= scale * 10 { units /= 10; exponent += 1 }
        let text = integerDigits(units)
        let digits = String(repeating: "0", count: max(0, p + 1 - text.count)) + text
        var out = String(digits.prefix(1))
        if p > 0 { out += "." + String(digits.dropFirst()) }
        out += "e" + (exponent < 0 ? "-" : "+") + pad(abs(exponent), 2)
        return (negative ? "-" : "") + out
    }

    private static func nonFinite(_ value: Double) -> String {
        value.isNaN ? "nan" : (value.sign == .minus ? "-inf" : "inf")
    }

    /// The decimal digits of a whole, nonnegative `Double`, without an
    /// exponent; Foundation's number formatting is not in FoundationEssentials.
    private static func integerDigits(_ value: Double) -> String {
        if value < 9_007_199_254_740_992 { return String(Int64(value)) }
        let text = String(value)
        guard let e = text.firstIndex(where: { $0 == "e" || $0 == "E" }) else {
            return text.hasSuffix(".0") ? String(text.dropLast(2)) : text
        }
        let mantissa = String(text[..<e])
        let exponent = Int(text[text.index(after: e)...]) ?? 0
        var digits = mantissa.filter { $0 != "." }
        let whole = mantissa.firstIndex(of: ".").map {
            mantissa.distance(from: mantissa.startIndex, to: $0)
        } ?? mantissa.count
        let zeros = exponent - (digits.count - whole)
        if zeros > 0 { digits += String(repeating: "0", count: zeros) }
        return digits
    }

    /// `%0N` for the date pattern's whole numbers.
    static func pad(_ value: Int, _ width: Int) -> String {
        let digits = String(abs(value))
        return (value < 0 ? "-" : "") + String(repeating: "0", count: max(0, width - digits.count)) + digits
    }

    static func str(_ value: Double) -> String {
        let text = general(value)
        return value >= 0 ? " " + text : text
    }

    static func shortDate(_ date: Date) -> String {
        let c = components(date)
        return "\(c.month ?? 0)/\(c.day ?? 0)/\(pad(c.year ?? 0, 4))"
    }

    static func durationText(_ minutes: Double, minutesPerDay: Int) -> String {
        let perDay = Double(max(1, minutesPerDay))
        if minutes == 0 { return "0 days" }
        if abs(minutes) < 60 {
            let n = general(minutes)
            return n + (abs(minutes) == 1 ? " min" : " mins")
        }
        if abs(minutes.truncatingRemainder(dividingBy: perDay)) < 1e-9 {
            let days = minutes / perDay
            return general(days) + (abs(days) == 1 ? " day" : " days")
        }
        let hours = minutes / 60
        return general(hours) + (abs(hours) == 1 ? " hr" : " hrs")
    }

    // MARK: Math

    /// `pow` without Foundation: a whole exponent by squaring, a fractional
    /// one through `exp` and `log`.
    static func power(_ base: Double, _ exponent: Double) -> Double {
        if exponent == 0 { return 1 }
        if base == 0 { return exponent > 0 ? 0 : .infinity }
        if exponent.rounded(.towardZero) == exponent, abs(exponent) <= 1024 {
            var n = Int(exponent)
            var result = 1.0
            var factor = base
            if n < 0 { n = -n; factor = 1 / factor }
            while n > 0 {
                if n % 2 == 1 { result *= factor }
                factor *= factor
                n /= 2
            }
            return result
        }
        guard base > 0 else { return .nan }
        return exp(exponent * log(base))
    }

    /// `e` to the `x`: `x` is split into a whole number of `ln 2` and a
    /// remainder in [-ln2/2, ln2/2] for a short Taylor series.
    static func exp(_ x: Double) -> Double {
        if x.isNaN { return x }
        if x == .infinity { return .infinity }
        if x == -.infinity { return 0 }
        let ln2 = 0.6931471805599453
        let k = (x / ln2).rounded(.toNearestOrEven)
        if k > 1024 { return .infinity }
        if k < -1075 { return 0 }
        let r = x - k * ln2
        var term = 1.0, sum = 1.0, n = 1.0
        while true {
            term *= r / n
            let next = sum + term
            if next == sum { break }
            sum = next
            n += 1
        }
        return sum * Double(sign: .plus, exponent: Int(k), significand: 1)
    }

    /// The natural log, from `log(m) = 2 atanh((m-1)/(m+1))` on the
    /// significand and the binary exponent.
    static func log(_ x: Double) -> Double {
        if x.isNaN || x < 0 { return .nan }
        if x == 0 { return -.infinity }
        if x == .infinity { return .infinity }
        let ln2 = 0.6931471805599453
        // `significand` is in [1, 2) for subnormals too, so the binary
        // exponent alone separates the magnitude from the series.
        let exponent = x.exponent
        let m = x.significand
        let z = (m - 1) / (m + 1)
        let z2 = z * z
        var term = z, sum = z, n = 3.0
        while true {
            term *= z2
            let next = sum + term / n
            if next == sum { break }
            sum = next
            n += 2
        }
        return Double(exponent) * ln2 + 2 * sum
    }

    // MARK: Strings

    /// Whether `text` contains `search` regardless of case, as Project's text
    /// tests do; an empty search is no match.
    static func containsIgnoringCase(_ text: String, _ search: String) -> Bool {
        guard !search.isEmpty else { return false }
        return text.lowercased().contains(search.lowercased())
    }

    /// -1, 0 or 1 as `a` comes before, equal to or after `b`, ignoring case.
    static func compareIgnoringCase(_ a: String, _ b: String) -> Int {
        let x = a.lowercased(), y = b.lowercased()
        if x == y { return 0 }
        return x < y ? -1 : 1
    }

    // MARK: Dates

    static func components(_ date: Date) -> DateComponents {
        utc.dateComponents([.year, .month, .day, .hour, .minute, .second, .weekday, .weekOfYear], from: date)
    }

    /// The day of the year, 1 to 366 (Calendar's own needs macOS 15).
    static func dayOfYear(_ date: Date) -> Int {
        let year = utc.component(.year, from: date)
        guard let first = utc.date(from: DateComponents(year: year, month: 1, day: 1)) else { return 0 }
        return (utc.dateComponents([.day], from: first, to: utc.startOfDay(for: date)).day ?? 0) + 1
    }

    /// OLE automation's day number: days since 1899-12-30.
    static func serial(_ date: Date) -> Double {
        date.timeIntervalSince(MPPTime.date(1899, 12, 30)) / 86_400
    }

    static func date(fromSerial serial: Double) -> Date {
        MPPTime.date(1899, 12, 30).addingTimeInterval(serial * 86_400)
    }

    /// Parse the date between `#` signs and in `DateValue`. Project writes
    /// dates in the machine's short date form; month/day/year is read first,
    /// then day/month/year when the first number cannot be a month, then
    /// year-month-day and month names.
    static func parseDate(_ raw: String) -> Date? {
        var text = raw.trimmedWhitespace
        guard !text.isEmpty else { return nil }

        // A time after the date: "1/4/2027 08:00".
        var minuteOfDay = 0
        if let space = text.lastIndex(of: " "), text[text.index(after: space)...].contains(":") {
            let clock = text[text.index(after: space)...].split(separator: ":")
            if clock.count >= 2, let hour = Int(clock[0]), let minute = Int(clock[1]),
               (0...23).contains(hour), (0...59).contains(minute) {
                minuteOfDay = hour * 60 + minute
                text = String(text[..<space])
            }
        }
        guard let day = parseDatePart(text) else { return nil }
        return day.addingTimeInterval(Double(minuteOfDay) * 60)
    }

    private static func parseDatePart(_ raw: String) -> Date? {
        let text = raw.trimmedWhitespace
        guard !text.isEmpty else { return nil }

        // 2027-01-04 and 4-1-2027: a four-digit first part is the year.
        let parts = text.split { $0 == "/" || $0 == "-" || $0 == "." }.map(String.init)
        if parts.count == 3, parts.allSatisfy({ Int($0) != nil }) {
            let numbers = parts.compactMap(Int.init)
            var year = numbers[2], month = numbers[0], day = numbers[1]
            if parts[0].count == 4 { year = numbers[0]; month = numbers[1]; day = numbers[2] }
            else if numbers[0] > 12 { day = numbers[0]; month = numbers[1] }
            if year < 100 { year += year >= 30 ? 1900 : 2000 }
            return makeDate(year: year, month: month, day: day)
        }

        // "January 4, 2027" and "4 January 2027".
        let words = text.replacing(",", with: " ")
            .split(whereSeparator: { $0.isWhitespace }).map(String.init)
        if words.count == 3 {
            if let month = monthNumber(words[0]), let day = Int(words[1]), let year = Int(words[2]) {
                return makeDate(year: year, month: month, day: day)
            }
            if let day = Int(words[0]), let month = monthNumber(words[1]), let year = Int(words[2]) {
                return makeDate(year: year, month: month, day: day)
            }
        }
        return nil
    }

    private static func monthNumber(_ name: String) -> Int? {
        let lower = name.lowercased()
        return monthNames.firstIndex { $0.lowercased().hasPrefix(lower) }.map { $0 + 1 }
    }

    static func makeDate(year: Int, month: Int, day: Int) -> Date? {
        guard (1...12).contains(month), (1...31).contains(day) else { return nil }
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        return utc.date(from: components)
    }

    static func weekday(_ date: Date, firstDay: Int) -> Int {
        let day = components(date).weekday ?? 1
        let first = (1...7).contains(firstDay) ? firstDay : 1
        return (day - first + 7) % 7 + 1
    }

    /// The interval token Project's date functions accept (`d`, `h`, `n`,
    /// `m`, `yyyy`, and so on), lowercased and without plural letters.
    static func interval(_ value: FormulaValue) -> String? {
        var text = string(value).lowercased().trimmedWhitespace
        if text.hasPrefix("interval") { return nil }
        if text.hasSuffix("s") && !["ms"].contains(text) { text.removeLast() }
        let valid: Set<String> = ["yyyy", "yy", "y", "q", "m", "mm", "d", "dd", "w", "ww",
                                  "h", "hh", "n", "nn", "s", "ss"]
        return valid.contains(text) ? text : nil
    }

    static func dateAdd(_ interval: String, _ amount: Double, _ date: Date) -> Date? {
        let n = Int.clamped(amount)
        switch interval {
        case "yyyy", "yy":
            return utc.date(byAdding: .year, value: n, to: date)
        case "q":
            return utc.date(byAdding: .month, value: n * 3, to: date)
        case "m", "mm":
            return utc.date(byAdding: .month, value: n, to: date)
        case "d", "dd", "y":
            return date.addingTimeInterval(Double(n) * 86_400)
        case "w", "ww":
            return date.addingTimeInterval(Double(n * 7) * 86_400)
        case "h", "hh":
            return date.addingTimeInterval(Double(n) * 3_600)
        case "n", "nn":
            return date.addingTimeInterval(Double(n) * 60)
        case "s", "ss":
            return date.addingTimeInterval(Double(n))
        default:
            return nil
        }
    }

    static func dateDiff(_ interval: String, _ from: Date, _ to: Date) -> Double? {
        switch interval {
        case "yyyy", "yy":
            let a = components(from), b = components(to)
            var years = (b.year ?? 0) - (a.year ?? 0)
            if (b.month ?? 0, b.day ?? 0) < (a.month ?? 0, a.day ?? 0) { years -= 1 }
            return Double(years)
        case "q":
            let a = components(from), b = components(to)
            let aq = (a.year ?? 0) * 4 + ((a.month ?? 1) - 1) / 3
            let bq = (b.year ?? 0) * 4 + ((b.month ?? 1) - 1) / 3
            return Double(bq - aq)
        case "m", "mm":
            let a = components(from), b = components(to)
            var months = ((b.year ?? 0) - (a.year ?? 0)) * 12 + (b.month ?? 0) - (a.month ?? 0)
            if (b.day ?? 0) < (a.day ?? 0) { months -= 1 }
            return Double(months)
        case "d", "dd", "y":
            return Double(MPPTime.dayIndex(to) - MPPTime.dayIndex(from))
        case "w", "ww":
            return Double((MPPTime.dayIndex(to) - MPPTime.dayIndex(from)) / 7)
        case "h", "hh":
            return (to.timeIntervalSince(from) / 3_600).rounded(.towardZero)
        case "n", "nn":
            return (to.timeIntervalSince(from) / 60).rounded(.towardZero)
        case "s", "ss":
            return to.timeIntervalSince(from).rounded(.towardZero)
        default:
            return nil
        }
    }

    static func datePart(_ interval: String, _ date: Date) -> Double? {
        let c = components(date)
        switch interval {
        case "yyyy", "yy": return Double(c.year ?? 0)
        case "y": return Double(dayOfYear(date))
        case "q": return Double(((c.month ?? 1) - 1) / 3 + 1)
        case "m", "mm": return Double(c.month ?? 0)
        case "d", "dd": return Double(c.day ?? 0)
        case "w": return Double(c.weekday ?? 0)
        case "ww": return Double(c.weekOfYear ?? 0)
        case "h", "hh": return Double(c.hour ?? 0)
        case "n", "nn": return Double(c.minute ?? 0)
        case "s", "ss": return Double(c.second ?? 0)
        default: return nil
        }
    }

    static func dateSerial(year: Int, month: Int, day: Int) -> Date? {
        var components = DateComponents()
        components.year = year
        components.month = 1
        components.day = 1
        guard let start = utc.date(from: components),
              let shifted = utc.date(byAdding: .month, value: month - 1, to: start) else { return nil }
        return utc.date(byAdding: .day, value: day - 1, to: shifted)
    }

    // MARK: Durations

    static func durationUnit(_ raw: String) -> DurationUnit? {
        let text = raw.lowercased().trimmedWhitespace
        switch text {
        case "m", "min", "mins", "minute", "minutes": return .minute
        case "h", "hr", "hrs", "hour", "hours": return .hour
        case "d", "day", "days", "ed": return .day
        case "w", "wk", "week", "weeks", "ew": return .week
        case "mo", "month", "months", "emo": return .month
        case "y", "yr", "year", "years", "ey": return .year
        default: return nil
        }
    }

    /// A duration in minutes from a number or text such as "3d" or "4 hrs".
    static func duration(_ raw: String, minutesPerDay: Int, minutesPerWeek: Int,
                         daysPerMonth: Int) -> Double {
        let text = raw.trimmedWhitespace.lowercased()
        var numberPart = ""
        var unitPart = ""
        for character in text {
            if character.isNumber || character == "." || character == "-" || character == "+" {
                if unitPart.isEmpty { numberPart.append(character) }
            } else if !character.isWhitespace {
                unitPart.append(character)
            }
        }
        let value = leadingNumber(numberPart)
        guard let unit = durationUnit(unitPart) else { return value }
        switch unit {
        case .minute: return value
        case .hour: return value * 60
        case .day: return value * Double(minutesPerDay)
        case .week: return value * Double(minutesPerWeek)
        case .month: return value * Double(minutesPerDay * daysPerMonth)
        case .year: return value * Double(minutesPerDay * daysPerMonth * 12)
        }
    }

    static func durationValue(_ minutes: Double, in unit: DurationUnit, project: Project) -> Double {
        switch unit {
        case .minute: return minutes
        case .hour: return minutes / 60
        case .day: return minutes / Double(max(1, project.minutesPerDay))
        case .week: return minutes / Double(max(1, project.minutesPerWeek))
        case .month: return minutes / Double(max(1, project.minutesPerDay * project.daysPerMonth))
        case .year: return minutes / Double(max(1, project.minutesPerDay * project.daysPerMonth * 12))
        }
    }

    /// Parse a number from the start of `text`, as `Val` does; 0 when there is
    /// none.
    static func leadingNumber(_ text: String) -> Double {
        var seenDigit = false, seenDot = false, seenExponent = false
        var allowed = ""
        for character in text.drop(while: { $0 == " " || $0 == "\t" }) {
            if character.isNumber {
                allowed.append(character)
                seenDigit = true
            } else if character == "." && !seenDot && !seenExponent {
                allowed.append(character)
                seenDot = true
            } else if (character == "e" || character == "E") && seenDigit && !seenExponent {
                allowed.append(character)
                seenExponent = true
            } else if (character == "+" || character == "-") && !allowed.isEmpty
                        && (allowed.last == "e" || allowed.last == "E") {
                allowed.append(character)
            } else if (character == "+" || character == "-") && allowed.isEmpty {
                allowed.append(character)
            } else {
                break
            }
        }
        return Double(allowed) ?? 0
    }

    // MARK: Calendars

    /// The working time of a calendar named in a Proj* function; nil means the
    /// project calendar, and an unknown name is an error.
    static func workingTime(_ value: FormulaValue?, project: Project) -> WorkingTime? {
        guard let value, value != .null else { return WorkingTime(calendar: project.calendar) }
        let name = string(value).trimmedWhitespace
        if name.isEmpty { return WorkingTime(calendar: project.calendar) }
        if FormulaSupport.compareIgnoringCase(name, project.calendar?.name ?? "Standard") == 0 {
            return WorkingTime(calendar: project.calendar)
        }
        if let calendar = project.calendars.first(where: {
            FormulaSupport.compareIgnoringCase($0.name, name) == 0
        }) {
            return WorkingTime(calendar: calendar)
        }
        return nil
    }

    // MARK: Strings

    /// 1-based position of `needle` in `haystack`, or 0; `from` is 1-based.
    static func stringIndex(_ needle: FormulaValue, in haystack: FormulaValue, from: Int) -> Int {
        let text = string(haystack), search = string(needle)
        guard from >= 1, from <= text.count + 1, !search.isEmpty else { return 0 }
        var index = text.index(text.startIndex, offsetBy: from - 1)
        while index < text.endIndex {
            if text[index...].hasPrefix(search) {
                return text.distance(from: text.startIndex, to: index) + 1
            }
            index = text.index(after: index)
        }
        return 0
    }

    // MARK: Format

    static func format(_ value: FormulaValue, _ pattern: String, project: Project) -> String {
        if value == .null { return "" }
        if case .date(let date) = value { return formatDate(date, pattern) }
        if case .string = value, isDatePattern(pattern) == false {
            return string(value)
        }
        if case .string(let text) = value { return text }
        guard let number = self.number(value) else { return string(value) }
        return formatNumber(number, pattern, currency: project.currencySymbol ?? "$")
    }

    private static func isDatePattern(_ pattern: String) -> Bool {
        let lower = pattern.lowercased()
        if ["general number", "fixed", "standard", "currency", "percent", "scientific"].contains(lower) {
            return false
        }
        return lower.contains(where: { "ymdhnswq".contains($0) })
    }

    static func formatDate(_ date: Date, _ pattern: String) -> String {
        guard !pattern.isEmpty else { return shortDate(date) }
        let c = components(date)
        let hasAmPm = pattern.lowercased().contains("am/pm") || pattern.lowercased().contains("a/p")
        var out = ""
        var i = pattern.startIndex
        while i < pattern.endIndex {
            let rest = pattern[i...]
            let lower = rest.lowercased()
            if rest.first == "\"" {
                // A quoted literal.
                i = pattern.index(after: i)
                while i < pattern.endIndex, pattern[i] != "\"" {
                    out.append(pattern[i])
                    i = pattern.index(after: i)
                }
                if i < pattern.endIndex { i = pattern.index(after: i) }
                continue
            }
            if rest.first == "\\" {
                i = pattern.index(after: i)
                if i < pattern.endIndex { out.append(pattern[i]); i = pattern.index(after: i) }
                continue
            }
            func take(_ count: Int, _ value: String) -> Bool {
                guard lower.hasPrefix(value) else { return false }
                i = pattern.index(i, offsetBy: count)
                return true
            }
            if lower.hasPrefix("am/pm") {
                out += (c.hour ?? 0) < 12 ? "AM" : "PM"
                i = pattern.index(i, offsetBy: 5); continue
            }
            if lower.hasPrefix("a/p") {
                out += (c.hour ?? 0) < 12 ? "A" : "P"
                i = pattern.index(i, offsetBy: 3); continue
            }
            if take(4, "yyyy") { out += pad(c.year ?? 0, 4); continue }
            if take(2, "yy") { out += pad((c.year ?? 0) % 100, 2); continue }
            if lower.hasPrefix("mmmm") {
                out += monthNames[max(0, min(11, (c.month ?? 1) - 1))]
                i = pattern.index(i, offsetBy: 4); continue
            }
            if lower.hasPrefix("mmm") {
                out += String(monthNames[max(0, min(11, (c.month ?? 1) - 1))].prefix(3))
                i = pattern.index(i, offsetBy: 3); continue
            }
            if take(2, "mm") { out += pad(c.month ?? 0, 2); continue }
            if take(1, "m") { out += String(c.month ?? 0); continue }
            if lower.hasPrefix("dddd") {
                out += dayNames[max(0, min(6, (c.weekday ?? 1) - 1))]
                i = pattern.index(i, offsetBy: 4); continue
            }
            if lower.hasPrefix("ddd") {
                out += String(dayNames[max(0, min(6, (c.weekday ?? 1) - 1))].prefix(3))
                i = pattern.index(i, offsetBy: 3); continue
            }
            if take(2, "dd") { out += pad(c.day ?? 0, 2); continue }
            if take(1, "d") { out += String(c.day ?? 0); continue }
            if take(2, "hh") {
                out += pad(hasAmPm ? ((c.hour ?? 0) % 12 == 0 ? 12 : (c.hour ?? 0) % 12) : (c.hour ?? 0), 2)
                continue
            }
            if take(1, "h") {
                out += String(hasAmPm ? ((c.hour ?? 0) % 12 == 0 ? 12 : (c.hour ?? 0) % 12) : (c.hour ?? 0))
                continue
            }
            if take(2, "nn") { out += pad(c.minute ?? 0, 2); continue }
            if take(1, "n") { out += String(c.minute ?? 0); continue }
            if take(2, "ss") { out += pad(c.second ?? 0, 2); continue }
            if take(1, "s") { out += String(c.second ?? 0); continue }
            if take(1, "q") { out += String(((c.month ?? 1) - 1) / 3 + 1); continue }
            if take(2, "ww") { out += pad(c.weekOfYear ?? 0, 2); continue }
            if take(1, "w") { out += String(c.weekday ?? 0); continue }
            out.append(pattern[i])
            i = pattern.index(after: i)
        }
        return out
    }

    static func formatNumber(_ value: Double, _ pattern: String, currency: String) -> String {
        let trimmed = pattern.trimmedWhitespace
        let lower = trimmed.lowercased()
        switch lower {
        case "", "general", "general number":
            return general(value)
        case "fixed":
            return fixed(value, decimals: 2)
        case "standard":
            return grouped(value, decimals: 2)
        case "currency":
            return currency + grouped(value, decimals: 2)
        case "percent":
            return fixed(value * 100, decimals: 2) + "%"
        case "scientific":
            return scientific(value)
        default:
            break
        }
        if lower.contains("%") {
            let decimals = fractionDigits(trimmed)
            return fixed(value * 100, decimals: decimals) + "%"
        }
        if lower.contains("c") && !lower.contains("0") && !lower.contains("#") {
            return currency + grouped(value, decimals: 2)
        }
        let decimals = fractionDigits(trimmed)
        var text = fixed(value, decimals: decimals)
        let parts = text.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        var whole = String(parts.first ?? "0")
        let fraction = parts.count > 1 ? String(parts[1]) : ""
        let grouping = trimmed.contains(",")
        let negative = whole.hasPrefix("-")
        if negative { whole.removeFirst() }
        let minimumInteger = max(1, trimmed.prefix { $0 == "0" || $0 == "#" }.count)
        while whole.count < minimumInteger { whole = "0" + whole }
        if grouping { whole = groupedDigits(whole) }
        text = (negative ? "-" : "") + whole
        if decimals > 0 { text += "." + fraction }
        if trimmed.contains("$") {
            text = text.removing("$")
            text = currency + text
        }
        if trimmed.contains("(") && trimmed.contains(")") && negative {
            text = "(" + String(text.dropFirst()) + ")"
        }
        return text
    }

    private static func fractionDigits(_ pattern: String) -> Int {
        guard let dot = pattern.firstIndex(of: ".") else { return 0 }
        return pattern[pattern.index(after: dot)...].prefix { $0 == "0" || $0 == "#" }.count
    }

    private static func grouped(_ value: Double, decimals: Int) -> String {
        let text = fixed(value, decimals: decimals)
        let parts = text.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        var whole = String(parts.first ?? "0")
        let fraction = parts.count > 1 ? String(parts[1]) : ""
        let negative = whole.hasPrefix("-")
        if negative { whole.removeFirst() }
        whole = groupedDigits(whole)
        return (negative ? "-" : "") + whole + (decimals > 0 ? "." + fraction : "")
    }

    private static func groupedDigits(_ digits: String) -> String {
        var out = ""
        for (i, character) in digits.enumerated() {
            if i > 0 && (digits.count - i) % 3 == 0 { out.append(",") }
            out.append(character)
        }
        return out
    }

    // MARK: Roll-up

    static func rollUp(_ values: [FormulaValue], as summary: FormulaSummary) -> FormulaValue {
        if values.contains(where: { $0 == .error }) { return .error }
        let present = values.filter { $0 != .null }
        guard !present.isEmpty else { return summary == .sum ? .number(0) : .null }

        // Project's Max and Min keep a date a date; the other aggregates are
        // numbers.
        if summary == .max || summary == .min, present.allSatisfy({ if case .date = $0 { true } else { false } }) {
            let dates = present.compactMap { date($0) }
            guard dates.count == present.count else { return .error }
            let pick = summary == .max ? dates.max() : dates.min()
            return pick.map { .date($0) } ?? .null
        }

        let numbers = present.compactMap { number($0) }
        guard numbers.count == present.count else { return .error }
        switch summary {
        case .sum: return .number(numbers.reduce(0, +))
        case .average: return .number(numbers.reduce(0, +) / Double(numbers.count))
        case .max: return numbers.max().map { .number($0) } ?? .null
        case .min: return numbers.min().map { .number($0) } ?? .null
        default: return .null
        }
    }

    // MARK: Tokenizer

    static func tokenize(_ source: String) -> [FormulaToken]? {
        var tokens: [FormulaToken] = []
        let characters = Array(source)
        var i = 0
        while i < characters.count {
            let character = characters[i]
            if character.isWhitespace { i += 1; continue }
            if character == "[" {
                var name = ""
                i += 1
                while i < characters.count, characters[i] != "]" {
                    name.append(characters[i]); i += 1
                }
                guard i < characters.count else { return nil }
                i += 1
                let trimmed = name.trimmedWhitespace
                guard !trimmed.isEmpty else { return nil }
                tokens.append(.field(trimmed))
                continue
            }
            if character == "\"" {
                var text = ""
                i += 1
                var closed = false
                while i < characters.count {
                    if characters[i] == "\"" {
                        if i + 1 < characters.count, characters[i + 1] == "\"" {
                            text.append("\""); i += 2; continue
                        }
                        i += 1; closed = true; break
                    }
                    text.append(characters[i]); i += 1
                }
                guard closed else { return nil }
                tokens.append(.string(text))
                continue
            }
            if character == "#" {
                var text = ""
                i += 1
                while i < characters.count, characters[i] != "#" {
                    text.append(characters[i]); i += 1
                }
                guard i < characters.count, let date = parseDate(text) else { return nil }
                i += 1
                tokens.append(.date(date))
                continue
            }
            if character.isNumber || (character == "." && i + 1 < characters.count && characters[i + 1].isNumber) {
                var text = ""
                while i < characters.count, characters[i].isNumber || characters[i] == "." {
                    text.append(characters[i]); i += 1
                }
                if i < characters.count, characters[i] == "e" || characters[i] == "E" {
                    text.append(characters[i]); i += 1
                    if i < characters.count, characters[i] == "+" || characters[i] == "-" {
                        text.append(characters[i]); i += 1
                    }
                    while i < characters.count, characters[i].isNumber {
                        text.append(characters[i]); i += 1
                    }
                }
                guard let value = Double(text) else { return nil }
                tokens.append(.number(value))
                continue
            }
            if character.isLetter || character == "_" {
                var text = ""
                while i < characters.count, characters[i].isLetter || characters[i].isNumber || characters[i] == "_" {
                    text.append(characters[i]); i += 1
                }
                tokens.append(.identifier(text))
                continue
            }
            if character == "(" { tokens.append(.symbol("(")); i += 1; continue }
            if character == ")" { tokens.append(.symbol(")")); i += 1; continue }
            if character == "," { tokens.append(.symbol(",")); i += 1; continue }
            let next = i + 1 < characters.count ? String(characters[i + 1]) : ""
            let symbol = String(character) + next
            if ["<=", ">=", "<>"].contains(symbol) {
                tokens.append(.symbol(symbol)); i += 2; continue
            }
            if ["+", "-", "*", "/", "\\", "^", "&", "=", "<", ">"].contains(String(character)) {
                tokens.append(.symbol(String(character))); i += 1; continue
            }
            return nil
        }
        return tokens
    }
}

// MARK: - Text without Foundation

private extension String {
    /// Without leading and trailing whitespace, as Foundation's whitespace
    /// trimming did (all whitespace but newlines); that needs Foundation.
    var trimmedWhitespace: String {
        let isSpace: (Character) -> Bool = { $0.isWhitespace && !$0.isNewline }
        guard let first = firstIndex(where: { !isSpace($0) }),
              let last = lastIndex(where: { !isSpace($0) }) else { return "" }
        return String(self[first...last])
    }

    /// Without every `character`, as removing each occurrence did.
    func removing(_ character: Character) -> String {
        filter { $0 != character }
    }

    /// With every `character` replaced by `replacement`.
    func replacing(_ character: Character, with replacement: Character) -> String {
        String(map { $0 == character ? replacement : $0 })
    }
}
