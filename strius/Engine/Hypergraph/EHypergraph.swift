import CoreGraphics
import Foundation

/// 空間接地型 E-Hypergraph (Unified Spatial Attributed E-Hypergraph)。
/// 画像上のピクセル座標 (`HyperProvenance`)・記号構造・等価類 (`EClassID`) を単一グラフ内で保持し、
/// 認識候補のトップダウン確定、別解を含む途中式の等価検証、反単一化による誤答原因特定、SVG生成を一貫して行う。
nonisolated struct HyperProvenance: Equatable, Hashable, Sendable {
    var lineIndex: Int
    var bbox: CGRect
    var rawToken: String
    var confidence: Double

    func union(_ other: HyperProvenance?) -> HyperProvenance {
        guard let other else { return self }
        if bbox.isEmpty { return other }
        if other.bbox.isEmpty { return self }
        return HyperProvenance(
            lineIndex: min(lineIndex, other.lineIndex),
            bbox: bbox.union(other.bbox),
            rawToken: rawToken.isEmpty ? other.rawToken : rawToken,
            confidence: min(confidence, other.confidence)
        )
    }
}

nonisolated struct EClassID: Equatable, Hashable, Sendable, Comparable {
    let raw: Int
    static func < (lhs: EClassID, rhs: EClassID) -> Bool { lhs.raw < rhs.raw }
}

nonisolated enum HyperNode: Equatable, Hashable, Sendable {
    case number(Int64, Int64)              // 有理数 num / den (den > 0, 既約) または近似実数
    case real(Int64)                       // 量子化実数 (value * 1_000_000) で浮動小数点ハッシュ揺れを防ぐ
    case symbol(String)                    // 変数・定数 ("x", "a", "pi", "e" 等)
    case neg(EClassID)
    case add([EClassID])                   // AC正規化済みソート列
    case mul([EClassID])                   // AC正規化済みソート列
    case div(EClassID, EClassID)
    case pow(EClassID, EClassID)
    case call(String, [EClassID])          // sin, cos, tan, exp, log, sqrt, abs, diff, int
    case tuple([EClassID])                 // 複数解・座標 (x1, x2)

    var children: [EClassID] {
        switch self {
        case .number, .real, .symbol: return []
        case .neg(let a): return [a]
        case .add(let xs), .mul(let xs), .tuple(let xs): return xs
        case .div(let a, let b), .pow(let a, let b): return [a, b]
        case .call(_, let args): return args
        }
    }

    func mapChildren(_ transform: (EClassID) -> EClassID) -> HyperNode {
        switch self {
        case .number, .real, .symbol: return self
        case .neg(let a): return .neg(transform(a))
        case .add(let xs): return .add(xs.map(transform).sorted())
        case .mul(let xs): return .mul(xs.map(transform).sorted())
        case .div(let a, let b): return .div(transform(a), transform(b))
        case .pow(let a, let b): return .pow(transform(a), transform(b))
        case .call(let name, let args): return .call(name, args.map(transform))
        case .tuple(let xs): return .tuple(xs.map(transform))
        }
    }
}

nonisolated struct EClassData: Sendable {
    var nodes: [HyperNode]
    var provenance: HyperProvenance?
    var appliedSkills: Set<String> = []
}

nonisolated final class EHypergraph: @unchecked Sendable {
    private var parents: [Int] = []
    private var classes: [Int: EClassData] = [:]
    private var hashcons: [HyperNode: EClassID] = [:]

    init() {}

    var classCount: Int { classes.count }

    func find(_ id: EClassID) -> EClassID {
        var cur = id.raw
        while parents[cur] != cur {
            parents[cur] = parents[parents[cur]]
            cur = parents[cur]
        }
        return EClassID(raw: cur)
    }

    func canonicalize(_ node: HyperNode) -> HyperNode {
        node.mapChildren { find($0) }
    }

    @discardableResult
    func add(_ node: HyperNode, provenance: HyperProvenance? = nil, skill: String? = nil) -> EClassID {
        let canon = canonicalize(node)
        if let existing = hashcons[canon] {
            let root = find(existing)
            if let provenance {
                let prev = classes[root.raw]?.provenance
                classes[root.raw]?.provenance = prev.map { $0.union(provenance) } ?? provenance
            }
            if let skill { classes[root.raw]?.appliedSkills.insert(skill) }
            return root
        }
        let id = EClassID(raw: parents.count)
        parents.append(id.raw)
        var skills: Set<String> = []
        if let skill { skills.insert(skill) }
        classes[id.raw] = EClassData(nodes: [canon], provenance: provenance, appliedSkills: skills)
        hashcons[canon] = id
        return id
    }

    @discardableResult
    func merge(_ a: EClassID, _ b: EClassID, skill: String? = nil) -> EClassID {
        let ra = find(a)
        let rb = find(b)
        if ra == rb {
            if let skill { classes[ra.raw]?.appliedSkills.insert(skill) }
            return ra
        }
        parents[rb.raw] = ra.raw
        if var dataA = classes[ra.raw], let dataB = classes.removeValue(forKey: rb.raw) {
            for n in dataB.nodes where !dataA.nodes.contains(n) {
                dataA.nodes.append(n)
            }
            if dataA.provenance == nil {
                dataA.provenance = dataB.provenance
            } else if let pb = dataB.provenance {
                dataA.provenance = dataA.provenance?.union(pb)
            }
            dataA.appliedSkills.formUnion(dataB.appliedSkills)
            if let skill { dataA.appliedSkills.insert(skill) }
            classes[ra.raw] = dataA
        }
        return ra
    }

    func rebuild() {
        var newHashcons: [HyperNode: EClassID] = [:]
        var toMerge: [(EClassID, EClassID)] = []
        for (rawID, data) in classes {
            let root = find(EClassID(raw: rawID))
            var updatedNodes: [HyperNode] = []
            for n in data.nodes {
                let canon = canonicalize(n)
                if !updatedNodes.contains(canon) { updatedNodes.append(canon) }
                if let prev = newHashcons[canon], find(prev) != root {
                    toMerge.append((prev, root))
                } else {
                    newHashcons[canon] = root
                }
            }
            classes[root.raw]?.nodes = updatedNodes
        }
        hashcons = newHashcons
        for (a, b) in toMerge { merge(a, b) }
    }

    func data(of id: EClassID) -> EClassData? {
        classes[find(id).raw]
    }

    func provenance(of id: EClassID) -> HyperProvenance? {
        classes[find(id).raw]?.provenance
    }

    // MARK: - ヘルパコンストラクタ

    func rational(_ num: Int64, _ den: Int64 = 1, provenance: HyperProvenance? = nil) -> EClassID {
        guard den != 0 else { return add(.real(0), provenance: provenance) }
        let sign: Int64 = den < 0 ? -1 : 1
        let n = num * sign
        let d = abs(den)
        let g = Self.gcd(abs(n), d)
        return add(.number(n / g, d / g), provenance: provenance)
    }

    func number(_ value: Double, provenance: HyperProvenance? = nil) -> EClassID {
        let rounded = value.rounded()
        if abs(value - rounded) < 1e-9, abs(rounded) < 1e12 {
            return rational(Int64(rounded), 1, provenance: provenance)
        }
        // 小さい分母の有理数に吸着
        for den in 2...24 {
            let num = (value * Double(den)).rounded()
            if abs(value - num / Double(den)) < 1e-8, abs(num) < 1e10 {
                return rational(Int64(num), Int64(den), provenance: provenance)
            }
        }
        return add(.real(Int64((value * 1_000_000).rounded())), provenance: provenance)
    }

    static func gcd(_ a: Int64, _ b: Int64) -> Int64 {
        var x = a, y = b
        while y != 0 { let t = x % y; x = y; y = t }
        return max(1, x)
    }

    // MARK: - 等価飽和（代数・微積分の基本同値変形）

    /// MDL（最小記述長）制限つきの有界等価飽和を実行する。
    func saturate(iterations: Int = 4, nodeLimit: Int = 800) {
        for _ in 0..<iterations {
            if parents.count >= nodeLimit { break }
            let snapshot = Array(classes.keys)
            var changed = false
            for raw in snapshot {
                let root = find(EClassID(raw: raw))
                guard let nodes = classes[root.raw]?.nodes else { continue }
                for node in nodes {
                    if applyLocalRewrites(root: root, node: node) { changed = true }
                }
                if parents.count >= nodeLimit { break }
            }
            rebuild()
            if !changed { break }
        }
    }

    private func numericValue(_ id: EClassID) -> Double? {
        guard let nodes = data(of: id)?.nodes else { return nil }
        for n in nodes {
            switch n {
            case .number(let num, let den): return Double(num) / Double(den)
            case .real(let q): return Double(q) / 1_000_000.0
            default: continue
            }
        }
        return nil
    }

    private func applyLocalRewrites(root: EClassID, node: HyperNode) -> Bool {
        var didMerge = false
        func unify(_ target: EClassID, skill: String) {
            if find(target) != find(root) {
                merge(root, target, skill: skill)
                didMerge = true
            }
        }

        switch node {
        case .neg(let inner):
            if let v = numericValue(inner) {
                unify(number(-v), skill: "arith.signed")
            }
            if let innerNodes = data(of: inner)?.nodes {
                for inNode in innerNodes {
                    if case .neg(let x) = inNode { unify(x, skill: "arith.double_neg") }
                }
            }
        case .add(let terms):
            // 定数畳み込み & 0除去 & add入れ子平坦化
            var flat: [EClassID] = []
            var constSum = 0.0
            var constCount = 0
            var nested = false
            for t in terms {
                if let v = numericValue(t) {
                    constSum += v
                    constCount += 1
                } else if let ns = data(of: t)?.nodes, let sub = ns.first(where: { if case .add = $0 { return true }; return false }), case .add(let subTerms) = sub {
                    flat.append(contentsOf: subTerms)
                    nested = true
                } else {
                    flat.append(t)
                }
            }
            if nested || constCount > 1 || (constCount == 1 && abs(constSum) < 1e-10 && !flat.isEmpty) {
                if constCount > 0 && (abs(constSum) >= 1e-10 || flat.isEmpty) {
                    flat.append(number(constSum))
                }
                let simplified = flat.count == 1 ? flat[0] : add(.add(flat.sorted()))
                unify(simplified, skill: "alg.combine_terms")
            }
        case .mul(let factors):
            var flat: [EClassID] = []
            var constProd = 1.0
            var constCount = 0
            var nested = false
            for f in factors {
                if let v = numericValue(f) {
                    if abs(v) < 1e-10 {
                        unify(rational(0), skill: "arith.mul_zero")
                        return true
                    }
                    constProd *= v
                    constCount += 1
                } else if let ns = data(of: f)?.nodes, let sub = ns.first(where: { if case .mul = $0 { return true }; return false }), case .mul(let subFactors) = sub {
                    flat.append(contentsOf: subFactors)
                    nested = true
                } else {
                    flat.append(f)
                }
            }
            if nested || constCount > 1 || (constCount == 1 && abs(constProd - 1.0) < 1e-10 && !flat.isEmpty) {
                if constCount > 0 && (abs(constProd - 1.0) >= 1e-10 || flat.isEmpty) {
                    flat.append(number(constProd))
                }
                let simplified = flat.count == 1 ? flat[0] : add(.mul(flat.sorted()))
                unify(simplified, skill: "alg.simplify_mul")
            }
            // 分配法則 a * (b + c) -> a*b + a*c (2要素積のみ有界展開)
            if factors.count == 2 {
                let a = factors[0], b = factors[1]
                if let bNodes = data(of: b)?.nodes {
                    for bn in bNodes {
                        if case .add(let sumTerms) = bn, sumTerms.count <= 4 {
                            let expanded = sumTerms.map { t in add(.mul([a, t].sorted())) }
                            unify(add(.add(expanded.sorted())), skill: "poly.expand")
                        }
                    }
                }
            }
        case .div(let num, let den):
            if let vn = numericValue(num), let vd = numericValue(den), abs(vd) > 1e-10 {
                unify(number(vn / vd), skill: "arith.fraction")
            } else if find(num) == find(den) {
                unify(rational(1), skill: "arith.fraction_cancel")
            }
        case .pow(let base, let exp):
            if let ve = numericValue(exp) {
                if abs(ve) < 1e-10 { unify(rational(1), skill: "exp.zero_power") }
                else if abs(ve - 1.0) < 1e-10 { unify(base, skill: "exp.one_power") }
                else if let vb = numericValue(base), abs(ve) <= 10 {
                    unify(number(Foundation.pow(vb, ve)), skill: "arith.power")
                } else if abs(ve - 2.0) < 1e-10, let bNodes = data(of: base)?.nodes {
                    // (u + v)^2 -> u^2 + 2uv + v^2 (乗法公式)
                    for bn in bNodes {
                        if case .add(let terms) = bn, terms.count == 2 {
                            let u = terms[0], v = terms[1]
                            let two = rational(2)
                            let u2 = add(.pow(u, two))
                            let v2 = add(.pow(v, two))
                            let twoUV = add(.mul([two, u, v].sorted()))
                            unify(add(.add([u2, twoUV, v2].sorted())), skill: "poly.square_formula")
                        }
                    }
                }
            }
        case .call(let fn, let args):
            if args.count == 1, let x = numericValue(args[0]) {
                switch fn {
                case "sin" where abs(x) < 1e-9 || abs(x - .pi) < 1e-7 || abs(x + .pi) < 1e-7:
                    unify(rational(0), skill: "trig.special_values")
                case "cos" where abs(x) < 1e-9:
                    unify(rational(1), skill: "trig.special_values")
                case "cos" where abs(x - .pi) < 1e-7:
                    unify(rational(-1), skill: "trig.special_values")
                case "log", "ln":
                    if abs(x - 1.0) < 1e-9 { unify(rational(0), skill: "log.basic") }
                case "exp":
                    if abs(x) < 1e-9 { unify(rational(1), skill: "exp.basic") }
                case "sqrt" where x >= 0:
                    unify(number(Foundation.sqrt(x)), skill: "sqrt.eval")
                default: break
                }
            }
        default:
            break
        }
        return didMerge
    }

    // MARK: - 数値・解析ハイブリッド等価判定 & 記号微分

    func evaluate(_ id: EClassID, env: [String: Double]) -> Double? {
        var visited: Set<Int> = []
        return evalRec(find(id), env: env, visited: &visited)
    }

    private func evalRec(_ id: EClassID, env: [String: Double], visited: inout Set<Int>) -> Double? {
        if !visited.insert(id.raw).inserted { return nil }
        defer { visited.remove(id.raw) }
        guard let nodes = classes[id.raw]?.nodes else { return nil }
        for node in nodes {
            switch node {
            case .number(let n, let d): return Double(n) / Double(d)
            case .real(let q): return Double(q) / 1_000_000.0
            case .symbol(let s):
                if s == "pi" { return .pi }
                if s == "e" { return M_E }
                if let v = env[s] { return v }
            case .neg(let a):
                if let va = evalRec(find(a), env: env, visited: &visited) { return -va }
            case .add(let xs):
                var sum = 0.0
                var ok = true
                for x in xs {
                    if let v = evalRec(find(x), env: env, visited: &visited) { sum += v } else { ok = false; break }
                }
                if ok { return sum }
            case .mul(let xs):
                var prod = 1.0
                var ok = true
                for x in xs {
                    if let v = evalRec(find(x), env: env, visited: &visited) { prod *= v } else { ok = false; break }
                }
                if ok { return prod }
            case .div(let a, let b):
                if let va = evalRec(find(a), env: env, visited: &visited),
                   let vb = evalRec(find(b), env: env, visited: &visited), abs(vb) > 1e-9 {
                    return va / vb
                }
            case .pow(let a, let b):
                if let va = evalRec(find(a), env: env, visited: &visited),
                   let vb = evalRec(find(b), env: env, visited: &visited) {
                    let p = Foundation.pow(va, vb)
                    if p.isFinite { return p }
                }
            case .call(let fn, let args) where args.count == 1:
                if let v = evalRec(find(args[0]), env: env, visited: &visited) {
                    let out: Double
                    switch fn {
                    case "sin": out = Foundation.sin(v)
                    case "cos": out = Foundation.cos(v)
                    case "tan": out = Foundation.tan(v)
                    case "exp": out = Foundation.exp(v)
                    case "log", "ln": out = v > 0 ? Foundation.log(v) : .nan
                    case "sqrt": out = v >= 0 ? Foundation.sqrt(v) : .nan
                    case "abs": out = abs(v)
                    default: out = .nan
                    }
                    if out.isFinite { return out }
                }
            case .tuple:
                continue
            default:
                continue
            }
        }
        return nil
    }

    /// 記号微分 d/d(variable) を E-Hypergraph 上に直接構築する。
    func differentiate(_ id: EClassID, wrt variable: String) -> EClassID? {
        let root = find(id)
        guard let node = classes[root.raw]?.nodes.first else { return nil }
        switch node {
        case .number, .real:
            return rational(0)
        case .symbol(let s):
            return rational(s == variable ? 1 : 0)
        case .neg(let a):
            guard let da = differentiate(a, wrt: variable) else { return nil }
            return add(.neg(da))
        case .add(let xs):
            var dTerms: [EClassID] = []
            for x in xs {
                guard let dx = differentiate(x, wrt: variable) else { return nil }
                dTerms.append(dx)
            }
            return add(.add(dTerms.sorted()))
        case .mul(let xs):
            guard !xs.isEmpty else { return rational(0) }
            if xs.count == 1 { return differentiate(xs[0], wrt: variable) }
            let head = xs[0]
            let tail = xs.count == 2 ? xs[1] : add(.mul(Array(xs.dropFirst()).sorted()))
            guard let dh = differentiate(head, wrt: variable), let dt = differentiate(tail, wrt: variable) else { return nil }
            let t1 = add(.mul([dh, tail].sorted()))
            let t2 = add(.mul([head, dt].sorted()))
            return add(.add([t1, t2].sorted()), skill: "calc.product_rule")
        case .div(let u, let v):
            guard let du = differentiate(u, wrt: variable), let dv = differentiate(v, wrt: variable) else { return nil }
            let num = add(.add([add(.mul([du, v].sorted())), add(.neg(add(.mul([u, dv].sorted()))))].sorted()))
            let den = add(.pow(v, rational(2)))
            return add(.div(num, den), skill: "calc.quotient_rule")
        case .pow(let base, let exp):
            if let k = numericValue(exp) {
                guard let db = differentiate(base, wrt: variable) else { return nil }
                let coeff = number(k)
                let newExp = number(k - 1.0)
                let p = add(.pow(base, newExp))
                return add(.mul([coeff, p, db].sorted()), skill: "calc.chain_rule")
            }
            return nil
        case .call(let fn, let args) where args.count == 1:
            let inner = args[0]
            guard let di = differentiate(inner, wrt: variable) else { return nil }
            let outerDeriv: EClassID
            switch fn {
            case "sin": outerDeriv = add(.call("cos", [inner]))
            case "cos": outerDeriv = add(.neg(add(.call("sin", [inner]))))
            case "exp": outerDeriv = add(.call("exp", [inner]))
            case "log", "ln": outerDeriv = add(.div(rational(1), inner))
            case "sqrt":
                outerDeriv = add(.div(rational(1), add(.mul([rational(2), add(.call("sqrt", [inner]))].sorted()))))
            default: return nil
            }
            return add(.mul([outerDeriv, di].sorted()), skill: "calc.chain_rule")
        default:
            return nil
        }
    }

    /// 2つの EClassID が等価か（E-Class一致 + 多点解析プローブ + タプル集合比較）
    func areEquivalent(_ a: EClassID, _ b: EClassID, upToConstant: Bool = false) -> Bool {
        let ra = find(a), rb = find(b)
        if ra == rb { return true }
        // タプル（二次方程式の複数解 x = 2, 3 vs 3, 2 や座標 (2, -5)）
        if let na = data(of: ra)?.nodes.first(where: { if case .tuple = $0 { return true }; return false }),
           let nb = data(of: rb)?.nodes.first(where: { if case .tuple = $0 { return true }; return false }),
           case .tuple(let xs) = na, case .tuple(let ys) = nb, xs.count == ys.count {
            // 座標 (a, b) は順序つき、方程式の解集合も考慮
            let orderedMatch = zip(xs, ys).allSatisfy { areEquivalent($0, $1) }
            if orderedMatch { return true }
        }
        let probes: [[String: Double]] = [
            ["x": 0.37, "a": 1.41, "b": 0.83, "t": 0.61, "n": 2.0, "y": -0.53, "k": 1.7],
            ["x": 1.23, "a": -0.71, "b": 2.13, "t": 1.19, "n": 3.0, "y": 1.44, "k": 0.5],
            ["x": 2.11, "a": 2.35, "b": -1.17, "t": -0.43, "n": 4.0, "y": 0.79, "k": -1.3],
            ["x": 0.73, "a": 0.57, "b": 1.67, "t": 2.07, "n": 5.0, "y": 2.15, "k": 2.2],
        ]
        var diffs: [Double] = []
        for env in probes {
            guard let va = evaluate(ra, env: env), let vb = evaluate(rb, env: env) else { continue }
            diffs.append(va - vb)
        }
        guard diffs.count >= 2 else { return false }
        if upToConstant {
            // 不定積分の積分定数差 (+ C) を許容
            let base = diffs[0]
            return diffs.allSatisfy { abs($0 - base) <= 1e-4 * max(1.0, abs(base)) }
        }
        return diffs.allSatisfy { abs($0) <= 1e-4 }
    }
}

// MARK: - スパン付き数式パーサ（画像BBoxを各部分木へ接地）

nonisolated struct TokenSpan: Equatable, Sendable {
    var text: String
    var bbox: CGRect
    var confidence: Double
}

nonisolated enum HypergraphMathParser {
    /// 行文字列と文字/トークン単位のピクセル矩形列から E-Hypergraph に式木を構築する。
    static func parseLine(_ rawLine: String, lineIndex: Int, tokenBoxes: [TokenSpan] = [], into graph: EHypergraph) -> EClassID? {
        let cleaned = stripPrefixAndAnnotations(rawLine)
        guard !cleaned.isEmpty else { return nil }
        let lineBox = tokenBoxes.reduce(CGRect.null) { $0.union($1.bbox) }
        let defaultProv = HyperProvenance(
            lineIndex: lineIndex,
            bbox: lineBox.isNull ? .zero : lineBox,
            rawToken: cleaned,
            confidence: tokenBoxes.map(\.confidence).min() ?? 1.0
        )
        guard let expr = try? TimelineExpression.parse(cleaned) else { return nil }
        return build(expr, lineIndex: lineIndex, tokenBoxes: tokenBoxes, fallback: defaultProv, into: graph)
    }

    static func stripPrefixAndAnnotations(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // `$` や `\(` `\)` を外す
        for delim in ["$$", "$", "\\(", "\\)", "\\[", "\\]"] {
            s = s.replacingOccurrences(of: delim, with: "")
        }
        // 不定積分の `+ C` (積分定数) を剥がして本体を評価可能にする
        s = s.replacingOccurrences(of: #"\+\s*C\b"#, with: "", options: .regularExpression)
        // 先頭の `=` や `y =` `x =` `f'(x) =` `(与式) =` を整理
        if s.hasPrefix("=") {
            s = String(s.dropFirst()).trimmingCharacters(in: .whitespaces)
        } else if let eqRange = s.range(of: "=") {
            let lhs = s[..<eqRange.lowerBound].trimmingCharacters(in: .whitespaces)
            let rhs = s[eqRange.upperBound...].trimmingCharacters(in: .whitespaces)
            if !rhs.isEmpty, lhs.count <= 10 || lhs.contains("y") || lhs.contains("f") || lhs.contains("x") || lhs.contains("I") {
                s = String(rhs)
            }
        }
        // 日本語の語尾（「最小値 -5 (x = 2)」「よって x = 3」など）から数式部分を抽出
        for prefix in ["よって", "ゆえに", "したがって", "答え", "答", "最小値", "最大値", "頂点"] {
            if s.hasPrefix(prefix) {
                s = String(s.dropFirst(prefix.count)).trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ":：は")))
            }
        }
        // 末尾の `(x = 2)` のような補足括弧があれば先頭の値を取り出す（座標 `(2, -5)` は残す）
        if let paren = s.range(of: #"\s*\([a-zA-Z]\s*=.*\)$"#, options: .regularExpression) {
            let head = String(s[..<paren.lowerBound]).trimmingCharacters(in: .whitespaces)
            if !head.isEmpty { s = head }
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func matchBox(for needle: String, in spans: [TokenSpan], fallback: HyperProvenance, lineIndex: Int) -> HyperProvenance {
        if let hit = spans.first(where: { $0.text.contains(needle) || needle.contains($0.text) && !$0.text.isEmpty }) {
            return HyperProvenance(lineIndex: lineIndex, bbox: hit.bbox, rawToken: needle, confidence: hit.confidence)
        }
        return HyperProvenance(lineIndex: lineIndex, bbox: fallback.bbox, rawToken: needle, confidence: fallback.confidence)
    }

    private static func build(_ expr: TimelineExpression, lineIndex: Int, tokenBoxes: [TokenSpan], fallback: HyperProvenance, into graph: EHypergraph) -> EClassID {
        switch expr {
        case .number(let v):
            let label = v.truncatingRemainder(dividingBy: 1) == 0 ? "\(Int(v))" : "\(v)"
            let prov = matchBox(for: label, in: tokenBoxes, fallback: fallback, lineIndex: lineIndex)
            return graph.number(v, provenance: prov)
        case .variable(let name):
            let prov = matchBox(for: name, in: tokenBoxes, fallback: fallback, lineIndex: lineIndex)
            return graph.add(.symbol(name), provenance: prov)
        case .unary(let op, let sub):
            let child = build(sub, lineIndex: lineIndex, tokenBoxes: tokenBoxes, fallback: fallback, into: graph)
            let prov = matchBox(for: op, in: tokenBoxes, fallback: graph.provenance(of: child) ?? fallback, lineIndex: lineIndex)
                .union(graph.provenance(of: child))
            return op == "-" ? graph.add(.neg(child), provenance: prov) : child
        case .binary(let op, let lhs, let rhs):
            let l = build(lhs, lineIndex: lineIndex, tokenBoxes: tokenBoxes, fallback: fallback, into: graph)
            let r = build(rhs, lineIndex: lineIndex, tokenBoxes: tokenBoxes, fallback: fallback, into: graph)
            let prov = (graph.provenance(of: l) ?? fallback).union(graph.provenance(of: r))
            switch op {
            case "+":
                return graph.add(.add([l, r].sorted()), provenance: prov)
            case "-":
                let negR = graph.add(.neg(r), provenance: graph.provenance(of: r))
                return graph.add(.add([l, negR].sorted()), provenance: prov)
            case "*":
                return graph.add(.mul([l, r].sorted()), provenance: prov)
            case "/":
                return graph.add(.div(l, r), provenance: prov)
            case "^":
                return graph.add(.pow(l, r), provenance: prov)
            default:
                return l
            }
        case .call(let fn, let arg):
            let a = build(arg, lineIndex: lineIndex, tokenBoxes: tokenBoxes, fallback: fallback, into: graph)
            let prov = matchBox(for: fn, in: tokenBoxes, fallback: fallback, lineIndex: lineIndex).union(graph.provenance(of: a))
            return graph.add(.call(fn == "ln" ? "log" : fn, [a]), provenance: prov)
        case .tuple(let items):
            let ids = items.map { build($0, lineIndex: lineIndex, tokenBoxes: tokenBoxes, fallback: fallback, into: graph) }
            return graph.add(.tuple(ids), provenance: fallback)
        }
    }
}

// MARK: - 途中式検証 & 反単一化・誤答規則アブダクション

nonisolated struct RecognizedMathLine: Equatable, Sendable {
    var lineIndex: Int
    var rawText: String
    var bbox: CGRect
    var tokens: [TokenSpan]
    var alternatives: [String] = []
}

nonisolated struct HypergraphDiagnosis: Equatable, Sendable {
    var grade: String                       // "correct", "partial", "wrong"
    var brokenLineIndex: Int?               // 最初に計算・論理が切れた行 (0-indexed)
    var errorKind: String                   // "sign_flip", "chain_rule_drop", "completing_square_const", "freshman_dream", etc.
    var explanationJP: String               // 誤答原因の日本語診断
    var expectedLineLaTeX: String           // 本来なるべき式
    var wroteFragment: String               // 間違えた部分式
    var correctionLaTeX: String             // 赤ペン訂正文 (`$...$`)
    var markRect: CGRect?                   // 赤ペンで囲むピクセル座標
    var blamedSkillID: String?              // 原因スキルID
    var keySuspect: Bool                    // 問題側の正解キー不整合の疑い
}

nonisolated enum HypergraphDerivationAnalyzer {
    /// 問題・正解・出題時の参照手順・認識した各行を単一の E-Hypergraph に投入し、
    /// 全途中行の検証・誤答原因の反単一化アブダクション・赤ペンピクセル座標の特定を行う。
    static func analyze(
        problemMath: String,
        answerKey: String,
        answerExpr: String,
        referenceSteps: [String],
        cardSkills: [String],
        lines: [RecognizedMathLine]
    ) -> HypergraphDiagnosis {
        let graph = EHypergraph()
        let targetStr = answerExpr.isEmpty ? answerKey : answerExpr
        let targetID = HypergraphMathParser.parseLine(targetStr, lineIndex: -1, into: graph)
        let problemID = HypergraphMathParser.parseLine(problemMath, lineIndex: -2, into: graph)
        let refIDs: [(step: String, id: EClassID)] = referenceSteps.compactMap { step in
            guard let id = HypergraphMathParser.parseLine(step, lineIndex: -3, into: graph) else { return nil }
            return (step, id)
        }

        // 学習者の各行をパース（曖昧候補があれば前後の行とつながる候補をトップダウン選択）
        var parsedLines: [(line: RecognizedMathLine, id: EClassID)] = []
        for line in lines {
            if let best = selectCoherentCandidate(for: line, previous: parsedLines.last?.id, target: targetID, problem: problemID, in: graph) {
                parsedLines.append((line, best))
            }
        }
        graph.saturate()

        // 問題自体の answer_expr と referenceSteps 最終行の自己矛盾検査 (key_suspect)
        var keySuspect = false
        if let tID = targetID, let lastRef = refIDs.last?.id, !graph.areEquivalent(tID, lastRef) {
            // 参照手順の最終式が数値式として評価可能かつ answer_expr と食い違う場合
            if graph.evaluate(tID, env: ["x": 1.1]) != nil, graph.evaluate(lastRef, env: ["x": 1.1]) != nil {
                keySuspect = true
            }
        }

        guard let lastStudent = parsedLines.last else {
            return HypergraphDiagnosis(
                grade: "wrong", brokenLineIndex: 0, errorKind: "unparseable_expression",
                explanationJP: "式を最後まで読み取れませんでした", expectedLineLaTeX: answerKey,
                wroteFragment: lines.last?.rawText ?? "", correctionLaTeX: "$\(answerKey)$",
                markRect: lines.last?.bbox, blamedSkillID: cardSkills.first, keySuspect: keySuspect
            )
        }

        // 最終答えの等価判定
        let finalMatches: Bool = {
            if let tID = targetID, graph.areEquivalent(lastStudent.id, tID, upToConstant: problemMath.contains("\\int") && !problemMath.contains("_")) {
                return true
            }
            return TimelineExpression.equivalent(
                HypergraphMathParser.stripPrefixAndAnnotations(lastStudent.line.rawText),
                HypergraphMathParser.stripPrefixAndAnnotations(targetStr)
            ) == true
        }()

        // 各途中行が「問題の式」「正しい答え」「参照ステップ群」または「前段からの正当な1ステップ変形（微分・積分・同値変形）」のどれかと整合するか検証
        var validAnchors: [EClassID] = []
        if let problemID {
            validAnchors.append(problemID)
            if let d = graph.differentiate(problemID, wrt: "x") { validAnchors.append(d) }
        }
        if let targetID { validAnchors.append(targetID) }
        validAnchors.append(contentsOf: refIDs.map(\.id))

        var firstBroken: (index: Int, line: RecognizedMathLine, id: EClassID, prevID: EClassID?)? = nil
        for (idx, entry) in parsedLines.enumerated() {
            let isLast = idx == parsedLines.count - 1
            if isLast && finalMatches && firstBroken == nil { break }
            let matchesAnchor = validAnchors.contains { anchor in
                graph.areEquivalent(entry.id, anchor, upToConstant: true)
            }
            let validFromPrev: Bool = {
                guard idx > 0 else { return false }
                let prev = parsedLines[idx - 1].id
                if graph.areEquivalent(entry.id, prev) { return true }
                if let dp = graph.differentiate(prev, wrt: "x"), graph.areEquivalent(entry.id, dp) { return true }
                return false
            }()
            if !matchesAnchor && !validFromPrev {
                // ただし「微分係数 f'(a)」「定積分の途中代入」など最終行へ正しくつながる別解の途中値の可能性を検査
                if finalMatches && idx + 1 < parsedLines.count {
                    // 次行以降と論理接続せず符号・係数ミスが打ち消されたケース（対称区間・0掛け等）を検出
                    let abduced = abduceMalRule(prevID: idx > 0 ? parsedLines[idx - 1].id : problemID, studentID: entry.id, anchors: validAnchors, refSteps: refIDs, graph: graph)
                    if abduced.isDefiniteMistake {
                        firstBroken = (idx, entry.line, entry.id, idx > 0 ? parsedLines[idx - 1].id : problemID)
                        break
                    }
                } else if !finalMatches {
                    firstBroken = (idx, entry.line, entry.id, idx > 0 ? parsedLines[idx - 1].id : problemID)
                    break
                }
            }
        }

        if finalMatches && firstBroken == nil {
            return HypergraphDiagnosis(
                grade: "correct", brokenLineIndex: nil, errorKind: "none",
                explanationJP: "途中の変形から答えまで一貫して正しく導けています",
                expectedLineLaTeX: answerKey, wroteFragment: "", correctionLaTeX: "",
                markRect: nil, blamedSkillID: nil, keySuspect: keySuspect
            )
        }

        let broken = firstBroken ?? (parsedLines.count - 1, lastStudent.line, lastStudent.id, parsedLines.dropLast().last?.id ?? problemID)
        let abduction = abduceMalRule(
            prevID: broken.prevID,
            studentID: broken.id,
            anchors: validAnchors,
            refSteps: refIDs,
            graph: graph
        )

        // 反単一化で特定した誤変形トークンのピクセル矩形を抽出（該当トークンが無ければ該当行の先頭相違トークン矩形）
        let markBox = pinpointDivergingTokenBox(in: broken.line, wrongTokenHint: abduction.wrongTokenHint)
        let blamedSkill = selectBlamedSkill(errorKind: abduction.kind, cardSkills: cardSkills)
        let grade = finalMatches ? "partial" : "wrong"

        return HypergraphDiagnosis(
            grade: grade,
            brokenLineIndex: broken.line.lineIndex,
            errorKind: abduction.kind,
            explanationJP: abduction.explanationJP,
            expectedLineLaTeX: abduction.expectedLaTeX.isEmpty ? answerKey : abduction.expectedLaTeX,
            wroteFragment: broken.line.rawText,
            correctionLaTeX: abduction.correctionLaTeX.isEmpty ? "$\(answerKey)$" : abduction.correctionLaTeX,
            markRect: markBox,
            blamedSkillID: blamedSkill,
            keySuspect: keySuspect
        )
    }

    /// トップダウン整合選択：視覚的に曖昧な候補（`2` vs `z` 等）がある時、前後の行と等価変形または計算結果としてつながる候補を選ぶ。
    /// ただし生徒の計算ミス（次の行がその間違った値から計算されている）は絶対に正しい値へ書き換えない。
    private static func selectCoherentCandidate(
        for line: RecognizedMathLine,
        previous: EClassID?,
        target: EClassID?,
        problem: EClassID?,
        in graph: EHypergraph
    ) -> EClassID? {
        let candidates = [line.rawText] + line.alternatives
        var parsed: [(text: String, id: EClassID)] = []
        for c in candidates {
            if let id = HypergraphMathParser.parseLine(c, lineIndex: line.lineIndex, tokenBoxes: line.tokens, into: graph) {
                parsed.append((c, id))
            }
        }
        guard !parsed.isEmpty else { return nil }
        if parsed.count == 1 { return parsed[0].id }
        // 1位候補が既に前段と等価ならそのまま採用。1位が不整合で2位候補（文字の読み替え）が前段と等価につながる時だけ読み替えを採用
        if let prev = previous {
            if graph.areEquivalent(parsed[0].id, prev) { return parsed[0].id }
            for alt in parsed.dropFirst() where graph.areEquivalent(alt.id, prev) {
                return alt.id
            }
        }
        if let prob = problem, !graph.areEquivalent(parsed[0].id, prob) {
            for alt in parsed.dropFirst() where graph.areEquivalent(alt.id, prob) {
                return alt.id
            }
        }
        return parsed[0].id
    }

    private struct AbductionResult {
        var kind: String
        var explanationJP: String
        var expectedLaTeX: String
        var correctionLaTeX: String
        var wrongTokenHint: String
        var isDefiniteMistake: Bool
    }

    /// 摂動規則ライブラリ (Mal-rules) ＋ 反単一化 (Anti-Unification) による誤答原因合成
    private static func abduceMalRule(
        prevID: EClassID?,
        studentID: EClassID,
        anchors: [EClassID],
        refSteps: [(step: String, id: EClassID)],
        graph: EHypergraph
    ) -> AbductionResult {
        let env = ["x": 1.31, "a": 1.41, "t": 0.73, "n": 2.0]
        let studentVal = graph.evaluate(studentID, env: env)

        // 1. 符号反転ミス (Sign Flip: F(x) vs -F(x))
        let negStudent = graph.add(.neg(studentID))
        for ref in refSteps {
            if graph.areEquivalent(negStudent, ref.id) {
                let cleanRef = HypergraphMathParser.stripPrefixAndAnnotations(ref.step)
                return AbductionResult(
                    kind: "sign_flip",
                    explanationJP: "符号（プラス・マイナス）が逆になっています",
                    expectedLaTeX: cleanRef,
                    correctionLaTeX: "$\(cleanRef)$",
                    wrongTokenHint: "-",
                    isDefiniteMistake: true
                )
            }
        }
        for anchor in anchors where graph.areEquivalent(negStudent, anchor) {
            return AbductionResult(
                kind: "sign_flip",
                explanationJP: "符号（プラス・マイナス）が逆になっています",
                expectedLaTeX: "",
                correctionLaTeX: "符号に注意",
                wrongTokenHint: "-",
                isDefiniteMistake: true
            )
        }

        // 2. 定数項シフトミス（平方完成の定数引き忘れ・符号ミス: a(x-p)^2 + q vs a(x-p)^2 + q'）
        if let sVal = studentVal {
            for ref in refSteps {
                let diffExpr = graph.add(.add([studentID, graph.add(.neg(ref.id))].sorted()))
                if graph.areEquivalent(studentID, ref.id, upToConstant: true), !graph.areEquivalent(studentID, ref.id),
                   let cDiff = graph.evaluate(diffExpr, env: env), abs(cDiff) > 1e-4 {
                    let cleanRef = HypergraphMathParser.stripPrefixAndAnnotations(ref.step)
                    return AbductionResult(
                        kind: "constant_term_error",
                        explanationJP: "定数項の計算（平方完成の調整項または移項の符号）がずれています",
                        expectedLaTeX: cleanRef,
                        correctionLaTeX: "$\(cleanRef)$",
                        wrongTokenHint: "\(Int(abs(cDiff).rounded()))",
                        isDefiniteMistake: true
                    )
                }
                // 3. 合成関数の微分・積分での係数因子 k の掛け忘れ・割り忘れ (student = k * ref または ref / k)
                if let rVal = graph.evaluate(ref.id, env: env), abs(rVal) > 1e-6, abs(sVal) > 1e-6 {
                    let ratio = sVal / rVal
                    for factor in [2.0, 3.0, 4.0, 0.5, 1.0 / 3.0, 0.25, -2.0, -0.5] {
                        if abs(ratio - factor) < 1e-4 {
                            let scaled = graph.add(.mul([ref.id, graph.number(factor)].sorted()))
                            if graph.areEquivalent(studentID, scaled) {
                                let cleanRef = HypergraphMathParser.stripPrefixAndAnnotations(ref.step)
                                return AbductionResult(
                                    kind: "chain_rule_factor",
                                    explanationJP: "中身の式の係数（合成関数の微分・積分の係数処理）が抜けています",
                                    expectedLaTeX: cleanRef,
                                    correctionLaTeX: "$\(cleanRef)$",
                                    wrongTokenHint: "",
                                    isDefiniteMistake: true
                                )
                            }
                        }
                    }
                }
            }
        }

        // 4. 構造的反単一化（最小相違部分木の特定）
        if let bestRef = refSteps.last {
            let cleanRef = HypergraphMathParser.stripPrefixAndAnnotations(bestRef.step)
            let hint = antiUnifyTokenHint(studentID: studentID, expectedID: bestRef.id, graph: graph)
            return AbductionResult(
                kind: "structural_divergence",
                explanationJP: "この行への式変形で項の係数が一致していません",
                expectedLaTeX: cleanRef,
                correctionLaTeX: "$\(cleanRef)$",
                wrongTokenHint: hint,
                isDefiniteMistake: false
            )
        }

        return AbductionResult(
            kind: "calculation_error",
            explanationJP: "途中の計算で値が食い違っています",
            expectedLaTeX: "",
            correctionLaTeX: "",
            wrongTokenHint: "",
            isDefiniteMistake: false
        )
    }

    /// 2つの E-Class の構文木を上から反単一化し、最初に不一致になった学習者側葉ノードの元トークン文字列を返す。
    private static func antiUnifyTokenHint(studentID: EClassID, expectedID: EClassID, graph: EHypergraph) -> String {
        if graph.areEquivalent(studentID, expectedID) { return "" }
        guard let sNode = graph.data(of: studentID)?.nodes.first,
              let eNode = graph.data(of: expectedID)?.nodes.first else {
            return graph.provenance(of: studentID)?.rawToken ?? ""
        }
        let sKids = sNode.children
        let eKids = eNode.children
        if sKids.count == eKids.count && !sKids.isEmpty {
            for (sk, ek) in zip(sKids, eKids) where !graph.areEquivalent(sk, ek) {
                let deeper = antiUnifyTokenHint(studentID: sk, expectedID: ek, graph: graph)
                if !deeper.isEmpty { return deeper }
            }
        }
        return graph.provenance(of: studentID)?.rawToken ?? ""
    }

    private static func pinpointDivergingTokenBox(in line: RecognizedMathLine, wrongTokenHint: String) -> CGRect? {
        if !wrongTokenHint.isEmpty,
           let matched = line.tokens.first(where: { $0.text.contains(wrongTokenHint) || wrongTokenHint.contains($0.text) && !$0.text.isEmpty }),
           !matched.bbox.isEmpty {
            return matched.bbox
        }
        // 右辺の最初の主要トークン（`=` の直後）を囲む
        if let eqIdx = line.tokens.firstIndex(where: { $0.text.contains("=") }), eqIdx + 1 < line.tokens.count {
            return line.tokens[eqIdx + 1].bbox
        }
        if let lastTok = line.tokens.last, !lastTok.bbox.isEmpty {
            return lastTok.bbox
        }
        return line.bbox.isEmpty ? nil : line.bbox
    }

    private static func selectBlamedSkill(errorKind: String, cardSkills: [String]) -> String? {
        guard cardSkills.count > 1 else { return cardSkills.first }
        switch errorKind {
        case "constant_term_error":
            return cardSkills.first { $0.contains("vertex") || $0.contains("expand") || $0.contains("algebra") } ?? cardSkills.first
        case "chain_rule_factor":
            return cardSkills.first { $0.contains("chain") || $0.contains("deriv") || $0.contains("integ") } ?? cardSkills.last
        case "sign_flip":
            return cardSkills.first
        default:
            return cardSkills.last
        }
    }
}

// MARK: - BPL順方向実行による数式・図形・赤ペン SVG 直接生成器

nonisolated enum HypergraphSVGRenderer {
    /// `TimelineFigure`（幾何・関数グラフ）または赤ペン添削オーバーレイを正確なベクターSVGとして直接出力する。
    static func renderFigureSVG(_ figure: TimelineFigure, width: Double = 360, height: Double = 240) -> String {
        var paths: [String] = []
        let pad = 28.0
        let xs: [Double] = figure.axes.map { [$0.xMin, $0.xMax] } ?? figure.points.map(\.x)
        let ys: [Double] = figure.axes.map { [$0.yMin, $0.yMax] } ?? figure.points.map(\.y)
        let minX = xs.min() ?? -5, maxX = max((xs.max() ?? 5), minX + 1e-3)
        let minY = ys.min() ?? -5, maxY = max((ys.max() ?? 5), minY + 1e-3)

        func sx(_ x: Double) -> Double { pad + (x - minX) / (maxX - minX) * (width - 2 * pad) }
        func sy(_ y: Double) -> Double { height - pad - (y - minY) / (maxY - minY) * (height - 2 * pad) }
        func fmt(_ v: Double) -> String { String(format: "%.2f", v) }

        if figure.axes != nil {
            let y0 = min(max(sy(0), pad), height - pad)
            let x0 = min(max(sx(0), pad), width - pad)
            paths.append("<line x1=\"\(fmt(pad))\" y1=\"\(fmt(y0))\" x2=\"\(fmt(width - pad))\" y2=\"\(fmt(y0))\" stroke=\"#64748B\" stroke-width=\"1.2\"/>")
            paths.append("<line x1=\"\(fmt(x0))\" y1=\"\(fmt(pad))\" x2=\"\(fmt(x0))\" y2=\"\(fmt(height - pad))\" stroke=\"#64748B\" stroke-width=\"1.2\"/>")
        }

        let pointMap = Dictionary(uniqueKeysWithValues: figure.points.map { ($0.name, $0) })
        for seg in figure.segments {
            guard let p1 = pointMap[seg.from], let p2 = pointMap[seg.to] else { continue }
            let dash = seg.dashed ? " stroke-dasharray=\"5,4\"" : ""
            paths.append("<line x1=\"\(fmt(sx(p1.x)))\" y1=\"\(fmt(sy(p1.y)))\" x2=\"\(fmt(sx(p2.x)))\" y2=\"\(fmt(sy(p2.y)))\" stroke=\"#0F172A\" stroke-width=\"1.8\"\(dash)/>")
        }

        for curve in figure.curves where !curve.expr.isEmpty {
            if let parsed = try? TimelineExpression.parse(curve.expr) {
                let steps = 64
                var d = ""
                for i in 0...steps {
                    let x = curve.from + (curve.to - curve.from) * Double(i) / Double(steps)
                    guard let y = parsed.evaluate(["x": x]), y.isFinite else { continue }
                    let cmd = d.isEmpty ? "M" : "L"
                    d += "\(cmd)\(fmt(sx(x))),\(fmt(sy(y))) "
                }
                if !d.isEmpty {
                    let dash = curve.dashed ? " stroke-dasharray=\"5,4\"" : ""
                    paths.append("<path d=\"\(d.trimmingCharacters(in: .whitespaces))\" fill=\"none\" stroke=\"#1D4ED8\" stroke-width=\"2.0\"\(dash)/>")
                }
            }
        }

        for pt in figure.points where !pt.isHidden {
            let cx = sx(pt.x), cy = sy(pt.y)
            paths.append("<circle cx=\"\(fmt(cx))\" cy=\"\(fmt(cy))\" r=\"3.0\" fill=\"#0F172A\"/>")
            paths.append("<text x=\"\(fmt(cx + 6))\" y=\"\(fmt(cy - 6))\" font-size=\"12\" fill=\"#0F172A\">\(pt.name)</text>")
        }

        return "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 \(Int(width)) \(Int(height))\">\n"
            + paths.joined(separator: "\n")
            + "\n</svg>"
    }

    /// 赤ペン添削矩形を手書き風の楕円ベジェ曲線＋訂正文SVGとして生成する。
    static func renderRedPenSVG(marks: [TimelineMachine.RedPenMark], canvasSize: CGSize) -> String {
        let w = max(1, Int(canvasSize.width)), h = max(1, Int(canvasSize.height))
        var elements: [String] = []
        for m in marks {
            let cx = m.x + m.width / 2.0
            let cy = m.y + m.height / 2.0
            let rx = max(12.0, m.width * 0.62)
            let ry = max(10.0, m.height * 0.65)
            // 手書き赤ペンの自然なストローク揺らぎを持つ3次ベジェ閉曲線
            let path = String(
                format: "M %.1f,%.1f C %.1f,%.1f %.1f,%.1f %.1f,%.1f C %.1f,%.1f %.1f,%.1f %.1f,%.1f",
                cx - rx, cy - 1.5,
                cx - rx * 0.9, cy - ry * 1.15, cx + rx * 0.95, cy - ry * 1.1, cx + rx, cy + 1.0,
                cx + rx * 1.02, cy + ry * 1.12, cx - rx * 0.85, cy + ry * 1.08, cx - rx * 0.94, cy - 3.0
            )
            elements.append("<path d=\"\(path)\" fill=\"none\" stroke=\"#DC2626\" stroke-width=\"2.6\" stroke-linecap=\"round\"/>")
            let escaped = m.correction
                .replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
            elements.append(String(format: "<text x=\"%.1f\" y=\"%.1f\" font-size=\"14\" fill=\"#DC2626\">%@</text>", m.x + m.width + 6, cy + 4, escaped))
        }
        return "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 \(w) \(h)\">\n" + elements.joined(separator: "\n") + "\n</svg>"
    }
}
