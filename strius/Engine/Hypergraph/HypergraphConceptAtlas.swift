import Foundation

/// 実行可能なハイパーグラフ問題生成・推論アーキタイプ (`SkillArchetype`) と、
/// 中学〜高校 (`UnitCatalog` 全域) ＋ 大学教養STEM概念を単一の前提DAGで結ぶオンデバイス概念アトラス。
/// 単元システム (`WorkbookUnit` / `WorkbookSubunit` / `materialRead` / `materialAttach`) で作られた任意の単元を、
/// 文字列当て推量ではなく実行可能な `SkillSpec` グラフへ即座にコンパイルする。
nonisolated enum HypergraphArchetype: String, Sendable, CaseIterable {
    case signedArithmetic       // 正負の数・四則計算
    case linearAlgebraic        // 文字式の計算・展開・1次方程式・連立方程式
    case polyFactorExpand       // 乗法公式・因数分解・整式
    case quadraticEquation      // 2次方程式（因数分解・解の公式・判別式）
    case quadraticFunction      // 2次関数（平方完成・頂点・区間最大最小・グラフ）
    case geometryAngleTriangle  // 平面図形・平行線と角・合同・相似・三平方・三角比・円（TimelineFigure幾何図つき）
    case linearFunctionGraph    // 比例・1次関数・直線と円の方程式（TimelineFigure座標グラフつき）
    case trigonometry           // 三角関数（弧度法・グラフ・加法定理・合成）
    case expLogFunction         // 指数・対数関数
    case sequenceSeries         // 数列（等差・等比・Σ・漸化式・極限）
    case vectorSpace2D          // ベクトル（成分・内積・大きさ）
    case differentialCalculus   // 微分法（導関数・接線・増減極値・合成関数の微分）
    case integralCalculus       // 積分法（不定積分・定積分・曲線間の面積 TimelineFigure fills つき）
    case matrixEigenLinearAlg   // 大学線形代数（行列演算・階数・固有値・対角化・ジョルダン標準形）
    case fourierDiffEq          // 大学解析（微分方程式・フーリエ係数・ラプラス/複素積分）
    case physicsMechanics       // 物理（等加速度運動・力のつり合い・運動方程式・仕事とエネルギー・オームの法則）
    case chemistryStoichiometry // 化学（物質量mol・化学反応式の量的関係・濃度/pH）
    case probabilityStats       // 場合の数・確率・期待値・分散
}

nonisolated struct HypergraphSkillSpec: Sendable, Hashable {
    var id: String
    var name: String
    var kind: String                        // "procedure", "concept", "combination", "memorized"
    var archetype: HypergraphArchetype
    var prerequisiteIDs: [String]           // 学年横断の直前前提スキルID
    var misconceptions: [String]            // 典型的な誤概念
    var formulaHintLaTeX: String            // 詰まった時 (`stuck_today`) に見せる公式
}

nonisolated enum HypergraphConceptAtlas {
    /// 学年横断のコア概念ノード群（大学の単元から高校・中学の前提まで1つの無閉路DAGで接続）
    static let coreSpecs: [HypergraphSkillSpec] = [
        // 中学基礎
        HypergraphSkillSpec(
            id: "arith.signed_ops", name: "正負の数の四則計算", kind: "procedure",
            archetype: .signedArithmetic, prerequisiteIDs: [],
            misconceptions: ["負の数を引くときに符号を反転し忘れる", "負の数の2乗 (-a)^2 と -a^2 を混同する"],
            formulaHintLaTeX: "a - (-b) = a + b,\\quad (-a)\\times(-b) = ab"
        ),
        HypergraphSkillSpec(
            id: "alg.linear_expr", name: "文字式の整理と1次方程式", kind: "procedure",
            archetype: .linearAlgebraic, prerequisiteIDs: ["arith.signed_ops"],
            misconceptions: ["移項するときに符号を変え忘れる", "括弧の前のマイナスを後ろの項に分配し忘れる"],
            formulaHintLaTeX: "a(b - c) = ab - ac"
        ),
        HypergraphSkillSpec(
            id: "func.linear_graph", name: "1次関数の傾きと切片・グラフ", kind: "concept",
            archetype: .linearFunctionGraph, prerequisiteIDs: ["alg.linear_expr"],
            misconceptions: ["変化の割合で x の増加量と y の増加量の分母・分子を逆にする"],
            formulaHintLaTeX: "y = ax + b \\quad \\left(a = \\frac{\\Delta y}{\\Delta x}\\right)"
        ),
        HypergraphSkillSpec(
            id: "poly.expand_factor", name: "展開と因数分解", kind: "procedure",
            archetype: .polyFactorExpand, prerequisiteIDs: ["alg.linear_expr"],
            misconceptions: ["(a+b)^2 を a^2+b^2 にして中央の 2ab を落とす", "和と積の組み合わせの符号を逆にする"],
            formulaHintLaTeX: "(x + a)(x + b) = x^2 + (a+b)x + ab"
        ),
        HypergraphSkillSpec(
            id: "quad.solve_eq", name: "2次方程式の解法と解の公式", kind: "procedure",
            archetype: .quadraticEquation, prerequisiteIDs: ["poly.expand_factor"],
            misconceptions: ["因数分解 (x-a)(x-b)=0 から解の符号 x=-a,-b と逆に出す", "解の公式の分母 2a を 2 にしてしまう"],
            formulaHintLaTeX: "x = \\frac{-b \\pm \\sqrt{b^2 - 4ac}}{2a}"
        ),
        HypergraphSkillSpec(
            id: "geom.triangle_angle", name: "三角形の角・三平方と図形の計量", kind: "concept",
            archetype: .geometryAngleTriangle, prerequisiteIDs: ["alg.linear_expr"],
            misconceptions: ["外角の定理で隣り合う内角を足してしまう", "斜辺以外の辺を c として三平方の定理を立てる"],
            formulaHintLaTeX: "a^2 + b^2 = c^2"
        ),
        // 高校数学ⅠA・ⅡBC・Ⅲ
        HypergraphSkillSpec(
            id: "quad.vertex_form", name: "平方完成と頂点・軸", kind: "procedure",
            archetype: .quadraticFunction, prerequisiteIDs: ["poly.expand_factor"],
            misconceptions: ["a(x-p)^2 を作るとき定数項で a を掛け忘れたまま引く", "軸 x = p の符号を逆にする"],
            formulaHintLaTeX: "ax^2 + bx + c = a\\left(x + \\frac{b}{2a}\\right)^2 - \\frac{b^2 - 4ac}{4a}"
        ),
        HypergraphSkillSpec(
            id: "quad.range_extrema", name: "定義域つき2次関数の最大・最小", kind: "combination",
            archetype: .quadraticFunction, prerequisiteIDs: ["quad.vertex_form"],
            misconceptions: ["範囲の両端の値だけを比べて、範囲内にある頂点を見落とす"],
            formulaHintLaTeX: "y = a(x - p)^2 + q \\quad (x = p \\text{ が定義域に入るか確認})"
        ),
        HypergraphSkillSpec(
            id: "prob.combinatorics", name: "場合の数と確率・期待値", kind: "concept",
            archetype: .probabilityStats, prerequisiteIDs: ["arith.signed_ops"],
            misconceptions: ["順列 P と組合せ C を取り違えて重複を割らない"],
            formulaHintLaTeX: "{}_n\\mathrm{C}_r = \\frac{n!}{r!(n-r)!}"
        ),
        HypergraphSkillSpec(
            id: "trig.identities", name: "三角関数の値・グラフ・加法定理", kind: "procedure",
            archetype: .trigonometry, prerequisiteIDs: ["geom.triangle_angle"],
            misconceptions: ["cos の加法定理で中央の符号を逆にする", "弧度法の π/6 と π/3 の値を入れ替える"],
            formulaHintLaTeX: "\\sin(\\alpha+\\beta)=\\sin\\alpha\\cos\\beta+\\cos\\alpha\\sin\\beta"
        ),
        HypergraphSkillSpec(
            id: "exp.log_laws", name: "指数法則と対数の性質", kind: "procedure",
            archetype: .expLogFunction, prerequisiteIDs: ["poly.expand_factor"],
            misconceptions: ["\\log_a(xy) を (\\log_a x)(\\log_a y) と積にしてしまう"],
            formulaHintLaTeX: "\\log_a(MN) = \\log_a M + \\log_a N,\\quad \\log_a M^k = k\\log_a M"
        ),
        HypergraphSkillSpec(
            id: "seq.sum_formula", name: "等差・等比数列とΣの和", kind: "procedure",
            archetype: .sequenceSeries, prerequisiteIDs: ["poly.expand_factor"],
            misconceptions: ["等差数列の第n項で公差を n 倍してしまう（正しくは n-1 倍）"],
            formulaHintLaTeX: "a_n = a_1 + (n-1)d,\\quad S_n = \\frac{n(a_1 + a_n)}{2}"
        ),
        HypergraphSkillSpec(
            id: "vec.inner_product", name: "ベクトルの成分と内積", kind: "procedure",
            archetype: .vectorSpace2D, prerequisiteIDs: ["geom.triangle_angle"],
            misconceptions: ["内積の結果をスカラーではなくベクトル成分のまま書く"],
            formulaHintLaTeX: "\\vec{a}\\cdot\\vec{b} = a_x b_x + a_y b_y = |\\vec{a}||\\vec{b}|\\cos\\theta"
        ),
        HypergraphSkillSpec(
            id: "calc.poly_deriv", name: "導関数の計算と接線・極値", kind: "procedure",
            archetype: .differentialCalculus, prerequisiteIDs: ["quad.vertex_form"],
            misconceptions: ["定数項を微分して 0 にせずそのまま残す", "x^n の微分で次数を 1 下げ忘れる"],
            formulaHintLaTeX: "(x^n)' = n x^{n-1},\\quad y - f(a) = f'(a)(x - a)"
        ),
        HypergraphSkillSpec(
            id: "calc.chain_rule", name: "合成関数・三角・指数対数の微分", kind: "procedure",
            archetype: .differentialCalculus, prerequisiteIDs: ["calc.poly_deriv", "trig.identities", "exp.log_laws"],
            misconceptions: ["合成関数 f(g(x)) の微分で中身の微分 g'(x) を掛け忘れる", "(cos x)' のマイナス符号を落とす"],
            formulaHintLaTeX: "\\{f(g(x))\\}' = f'(g(x))\\cdot g'(x)"
        ),
        HypergraphSkillSpec(
            id: "calc.definite_integral", name: "不定積分・定積分と面積", kind: "combination",
            archetype: .integralCalculus, prerequisiteIDs: ["calc.poly_deriv"],
            misconceptions: ["上端と下端の代入の引き算で下端側の括弧の符号分配を誤る", "∫f(ax+b)dx で 1/a を掛け忘れる"],
            formulaHintLaTeX: "\\int_a^b f(x)\\,dx = \\Big[F(x)\\Big]_a^b = F(b) - F(a)"
        ),
        // 大学STEM・理科
        HypergraphSkillSpec(
            id: "linalg.eigen_diag", name: "行列の階数・固有値と対角化", kind: "combination",
            archetype: .matrixEigenLinearAlg, prerequisiteIDs: ["quad.solve_eq", "vec.inner_product"],
            misconceptions: ["特性方程式 det(A - λI) = 0 の対角成分以外からも λ を引いてしまう", "ad - bc の符号を取り違える"],
            formulaHintLaTeX: "\\det(A - \\lambda I) = \\lambda^2 - (\\mathrm{tr}\\,A)\\lambda + \\det A = 0"
        ),
        HypergraphSkillSpec(
            id: "analysis.fourier_ode", name: "微分方程式とフーリエ級数解析", kind: "combination",
            archetype: .fourierDiffEq, prerequisiteIDs: ["calc.chain_rule", "calc.definite_integral"],
            misconceptions: ["積分の直交性で係数 π や 1/a の正規化因子を落とす"],
            formulaHintLaTeX: "a_n = \\frac{1}{\\pi}\\int_{-\\pi}^{\\pi} f(x)\\cos(nx)\\,dx"
        ),
        HypergraphSkillSpec(
            id: "phys.mechanics_laws", name: "等加速度運動と運動方程式・エネルギー", kind: "combination",
            archetype: .physicsMechanics, prerequisiteIDs: ["alg.linear_expr", "quad.solve_eq"],
            misconceptions: ["重力加速度や減速の向きと正の軸の符号を逆にする", "運動エネルギーの 1/2 や v^2 の2乗を落とす"],
            formulaHintLaTeX: "ma = F,\\quad x = v_0 t + \\frac{1}{2}at^2,\\quad K = \\frac{1}{2}mv^2"
        ),
        HypergraphSkillSpec(
            id: "chem.mol_reaction", name: "物質量と化学反応式の量的関係", kind: "procedure",
            archetype: .chemistryStoichiometry, prerequisiteIDs: ["alg.linear_expr"],
            misconceptions: ["質量 g をモル質量 g/mol で割らずに掛けてしまう", "反応式の係数比を逆に掛ける"],
            formulaHintLaTeX: "n\\,[\\mathrm{mol}] = \\frac{m\\,[\\mathrm{g}]}{M\\,[\\mathrm{g/mol}]}"
        ),
    ]

    static let specByID: [String: HypergraphSkillSpec] = Dictionary(uniqueKeysWithValues: coreSpecs.map { ($0.id, $0) })

    // MARK: - 任意の単元名・小単元タイトル・スキル名から実行可能なアーキタイプとSkillSpecへの解決

    static func classifyArchetype(text: String) -> HypergraphArchetype {
        let s = UnitCatalog.normalize(text)
        if s.contains("行列") || s.contains("固有値") || s.contains("対角化") || s.contains("ジョルダン") || s.contains("線形写像") || s.contains("階数") || s.contains("核と像") || s.contains("linalg") {
            return .matrixEigenLinearAlg
        }
        if s.contains("フーリエ") || s.contains("微分方程式") || s.contains("ラプラス") || s.contains("留数") || s.contains("fourier") {
            return .fourierDiffEq
        }
        if s.contains("積分") || s.contains("面積") || s.contains("体積") || s.contains("integral") {
            return .integralCalculus
        }
        if s.contains("微分") || s.contains("導関数") || s.contains("接線") || s.contains("極値") || s.contains("増減") || s.contains("deriv") || s.contains("chain") {
            return .differentialCalculus
        }
        if s.contains("三角関数") || s.contains("加法定理") || s.contains("弧度法") || s.contains("2倍角") || s.contains("trig") {
            return .trigonometry
        }
        if s.contains("指数") || s.contains("対数") || s.contains("log") {
            return .expLogFunction
        }
        if s.contains("ベクトル") || s.contains("内積") || s.contains("vec") {
            return .vectorSpace2D
        }
        if s.contains("数列") || s.contains("等差") || s.contains("等比") || s.contains("漸化式") || s.contains("シグマ") || s.contains("極限") || s.contains("級数") || s.contains("seq") {
            return .sequenceSeries
        }
        if s.contains("確率") || s.contains("場合の数") || s.contains("順列") || s.contains("組合せ") || s.contains("期待値") || s.contains("分散") || s.contains("統計") || s.contains("箱ひげ") || s.contains("度数") {
            return .probabilityStats
        }
        if s.contains("物理") || s.contains("運動") || s.contains("加速度") || s.contains("エネルギー") || s.contains("力") || s.contains("電流") || s.contains("オーム") || s.contains("光") {
            return .physicsMechanics
        }
        if s.contains("化学") || s.contains("物質量") || s.contains("モル") || s.contains("イオン") || s.contains("酸化") || s.contains("酸と塩基") || s.contains("水溶液") {
            return .chemistryStoichiometry
        }
        if s.contains("平方完成") || s.contains("2次関数") || s.contains("放物線") || s.contains("頂点") || s.contains("最大") || s.contains("最小") || s.contains("y=ax2") || s.contains("quad.") {
            return .quadraticFunction
        }
        if s.contains("2次方程式") || s.contains("解の公式") || s.contains("判別式") || s.contains("高次方程式") || s.contains("複素数") {
            return .quadraticEquation
        }
        if s.contains("図形") || s.contains("角") || s.contains("合同") || s.contains("相似") || s.contains("三平方") || s.contains("ピタゴラス") || s.contains("三角比") || s.contains("正弦") || s.contains("余弦") || s.contains("円") {
            return .geometryAngleTriangle
        }
        if s.contains("1次関数") || s.contains("比例") || s.contains("直線") || s.contains("座標") || s.contains("軌跡") || s.contains("領域") {
            return .linearFunctionGraph
        }
        if s.contains("展開") || s.contains("因数分解") || s.contains("乗法公式") || s.contains("多項式") || s.contains("整式") || s.contains("二項定理") || s.contains("平方根") || s.contains("根号") {
            return .polyFactorExpand
        }
        if s.contains("正の数") || s.contains("負の数") || s.contains("正負") || s.contains("素因数") || s.contains("整数") || s.contains("互除法") {
            return .signedArithmetic
        }
        if s.contains("方程式") || s.contains("連立") || s.contains("文字") || s.contains("不等式") {
            return .linearAlgebraic
        }
        return .quadraticFunction
    }

    static func resolveSpec(skillID: String, skillName: String = "", unitTitle: String = "") -> HypergraphSkillSpec {
        if let exact = specByID[skillID] { return exact }
        let combined = [skillID, skillName, unitTitle].joined(separator: " ")
        let arch = classifyArchetype(text: combined)
        let template = coreSpecs.first { $0.archetype == arch } ?? coreSpecs[6]
        return HypergraphSkillSpec(
            id: skillID,
            name: skillName.isEmpty ? template.name : skillName,
            kind: template.kind,
            archetype: arch,
            prerequisiteIDs: template.prerequisiteIDs.filter { $0 != skillID },
            misconceptions: template.misconceptions,
            formulaHintLaTeX: template.formulaHintLaTeX
        )
    }

    // MARK: - 単元システム (`workbookUnit` / `onboardingPlan`) の自動小単元構成

    static func synthesizeUnitPlan(requestText: String) -> (unitTitle: String, subunits: [(title: String, outcome: String, n: Int, archetype: HypergraphArchetype)]) {
        let normalized = UnitCatalog.normalize(requestText)
        // 1. 同梱 UnitCatalog に一致する単元があればその正式な小単元構成を採用
        if let hit = UnitCatalog.units.first(where: { u in
            ([u.name] + u.aliases).contains { !($0.isEmpty) && normalized.contains(UnitCatalog.normalize($0)) }
        }) {
            let subs = hit.subunits.map { subTitle -> (String, String, Int, HypergraphArchetype) in
                let arch = classifyArchetype(text: hit.name + " " + subTitle)
                return (subTitle, "\(subTitle)の基本問題を自力で解ける", 5, arch)
            }
            return (hit.name, subs)
        }

        // 2. 大学数学・カスタム単元の動的分解
        let arch = classifyArchetype(text: requestText)
        let cleanTitle = requestText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "2次関数" : String(requestText.prefix(24))
        switch arch {
        case .matrixEigenLinearAlg:
            return (cleanTitle, [
                ("行列の演算と階数", "行列の基本変形を用いて階数を求められる", 5, .matrixEigenLinearAlg),
                ("固有値と固有ベクトル", "特性方程式を立てて固有値と固有ベクトルを求められる", 6, .matrixEigenLinearAlg),
                ("行列の対角化と標準形", "正則行列を用いて行列を対角化・標準化できる", 5, .matrixEigenLinearAlg),
            ])
        case .fourierDiffEq:
            return (cleanTitle, [
                ("基本の三角積分と直交性", "周期区間での三角関数の定積分を計算できる", 5, .integralCalculus),
                ("フーリエ係数の導出", "与えられた周期関数のフーリエ係数を求められる", 6, .fourierDiffEq),
                ("微分方程式の初期値問題", "初期条件を満たす微分方程式の解を求められる", 5, .fourierDiffEq),
            ])
        case .integralCalculus:
            return (cleanTitle, [
                ("基本関数の不定積分", "多項式・基本関数の不定積分を求められる", 6, .integralCalculus),
                ("定積分の計算", "上端・下端を正しく代入して定積分の値を求められる", 6, .integralCalculus),
                ("定積分と図形の面積", "グラフの上下関係を把握して囲まれた面積を求められる", 5, .integralCalculus),
            ])
        case .differentialCalculus:
            return (cleanTitle, [
                ("微分係数と導関数", "定義と公式から導関数を正確に計算できる", 6, .differentialCalculus),
                ("接線の方程式", "曲線上の点における接線の方程式を求められる", 5, .differentialCalculus),
                ("関数の増減と極値", "導関数の符号から極大値・極小値を求められる", 5, .differentialCalculus),
            ])
        default:
            return (cleanTitle, [
                ("\(cleanTitle)の基本計算", "\(cleanTitle)の基礎的な式変形と計算ができる", 5, arch),
                ("\(cleanTitle)の標準演習", "条件を整理して\(cleanTitle)の標準問題を解ける", 6, arch),
                ("\(cleanTitle)の応用", "グラフや複数の条件を組み合わせて問題を解ける", 5, arch),
            ])
        }
    }

    // MARK: - タイムライン知識グラフ (`timelineDecompose` / `misconceptions` / `descend`) コンパイラ

    static func decomposeNodes(
        nodes: [[String: Any]],
        mode: String,
        unitContext: [[String: Any]],
        existingNodes: [[String: Any]]
    ) -> [String: Any] {
        let descend = (mode == "descend")
        let unitTitles = unitContext.compactMap { $0["title"] as? String }.joined(separator: " ")
        var existingByID: [String: (name: String, kind: String)] = [:]
        for row in existingNodes {
            if let id = row["id"] as? String, let name = row["name"] as? String {
                existingByID[id] = (name, row["kind"] as? String ?? "procedure")
            }
        }
        // このバッチ内で生成した点も共有して重複IDを防ぐ
        var allocated = existingByID

        var items: [[String: Any]] = []
        for node in nodes {
            guard let nodeID = node["id"] as? String else { continue }
            let nodeName = (node["name"] as? String) ?? ""
            let goalText = (node["goal"] as? String) ?? ""
            let spec = resolveSpec(skillID: nodeID, skillName: nodeName + " " + goalText, unitTitle: unitTitles)

            var uses: [[String: Any]] = []
            if descend {
                // 1段下の直前前提スキルをアトラスから引く（なければ基礎演算ノードを生成）
                let prereqs = spec.prerequisiteIDs.filter { $0 != nodeID }
                if prereqs.isEmpty {
                    let baseID = "arith.basis_\(TimelineGraph.normalizedID(nodeID).suffix(12))"
                    let chosenID = allocated[ "arith.signed_ops" ] != nil ? "arith.signed_ops" : (prereqs.first ?? baseID)
                    if chosenID != nodeID {
                        let pSpec = resolveSpec(skillID: chosenID, skillName: "符号と四則の基本計算")
                        allocated[pSpec.id] = (pSpec.name, pSpec.kind)
                        uses.append(["id": pSpec.id, "name": pSpec.name, "kind": pSpec.kind, "in_unit": false])
                    }
                } else {
                    for pid in prereqs.prefix(2) where pid != nodeID {
                        if let ex = allocated[pid] {
                            uses.append(["id": pid, "name": ex.name, "kind": ex.kind, "in_unit": false])
                        } else {
                            let pSpec = resolveSpec(skillID: pid)
                            allocated[pSpec.id] = (pSpec.name, pSpec.kind)
                            uses.append(["id": pSpec.id, "name": pSpec.name, "kind": pSpec.kind, "in_unit": false])
                        }
                    }
                }
            } else if nodeID.hasPrefix("goal.") {
                // 小単元ゴール -> 単元内の構成スキル (in_unit: true) + 土台前提スキル (in_unit: false) へ分解
                let subSkills = synthesizeUnitSubSkills(for: spec, goalID: nodeID)
                for s in subSkills where s.id != nodeID {
                    if let ex = allocated[s.id] {
                        uses.append(["id": s.id, "name": ex.name, "kind": ex.kind, "in_unit": s.inUnit])
                    } else {
                        allocated[s.id] = (s.name, s.kind)
                        uses.append(["id": s.id, "name": s.name, "kind": s.kind, "in_unit": s.inUnit])
                    }
                }
            } else {
                // 単元内スキル -> 前学年の前提スキル (in_unit: false) を接続して閉路を作らず終端させる
                for pid in spec.prerequisiteIDs.prefix(2) where pid != nodeID {
                    if let ex = allocated[pid] {
                        uses.append(["id": pid, "name": ex.name, "kind": ex.kind, "in_unit": false])
                    } else {
                        let pSpec = resolveSpec(skillID: pid)
                        allocated[pSpec.id] = (pSpec.name, pSpec.kind)
                        uses.append(["id": pSpec.id, "name": pSpec.name, "kind": pSpec.kind, "in_unit": false])
                    }
                }
                if uses.isEmpty && nodeID != "arith.signed_ops" {
                    let fallback = coreSpecs[0]
                    let ex = allocated[fallback.id] ?? (fallback.name, fallback.kind)
                    allocated[fallback.id] = ex
                    uses.append(["id": fallback.id, "name": ex.0, "kind": ex.1, "in_unit": false])
                }
            }

            let sample = sampleProblemSummary(for: spec.archetype)
            let steps: [[String: Any]] = uses.isEmpty
                ? [["text": sample.step, "uses": [[String: Any]]()]]
                : uses.enumerated().map { idx, u in
                    ["text": idx == 0 ? sample.step : "結果を整理して検算する", "uses": [u]]
                }

            items.append([
                "node_id": nodeID,
                "problem": sample.problem,
                "steps": steps,
            ])
        }
        return ["items": items, "notes": "オンデバイスSTEM概念アトラスによる構造分解"]
    }

    private static func synthesizeUnitSubSkills(for spec: HypergraphSkillSpec, goalID: String) -> [(id: String, name: String, kind: String, inUnit: Bool)] {
        switch spec.archetype {
        case .quadraticFunction:
            return [
                ("quad.vertex_form", "平方完成と頂点・軸", "procedure", true),
                ("quad.range_extrema", "定義域つき2次関数の最大・最小", "combination", true),
            ]
        case .quadraticEquation:
            return [
                ("poly.expand_factor", "展開と因数分解", "procedure", false),
                ("quad.solve_eq", "2次方程式の解法と解の公式", "procedure", true),
            ]
        case .differentialCalculus:
            return [
                ("calc.poly_deriv", "導関数の計算と接線・極値", "procedure", true),
                ("calc.chain_rule", "合成関数・三角・指数対数の微分", "procedure", true),
            ]
        case .integralCalculus:
            return [
                ("calc.poly_deriv", "導関数の計算と接線・極値", "procedure", false),
                ("calc.definite_integral", "不定積分・定積分と面積", "combination", true),
            ]
        case .trigonometry:
            return [
                ("geom.triangle_angle", "三角形の角・三平方と図形の計量", "concept", false),
                ("trig.identities", "三角関数の値・グラフ・加法定理", "procedure", true),
            ]
        case .geometryAngleTriangle:
            return [
                ("alg.linear_expr", "文字式の整理と1次方程式", "procedure", false),
                ("geom.triangle_angle", "三角形の角・三平方と図形の計量", "concept", true),
            ]
        case .matrixEigenLinearAlg:
            return [
                ("quad.solve_eq", "2次方程式の解法と解の公式", "procedure", false),
                ("linalg.eigen_diag", "行列の階数・固有値と対角化", "combination", true),
            ]
        case .fourierDiffEq:
            return [
                ("calc.definite_integral", "不定積分・定積分と面積", "combination", false),
                ("analysis.fourier_ode", "微分方程式とフーリエ級数解析", "combination", true),
            ]
        default:
            let primary = coreSpecs.first { $0.archetype == spec.archetype } ?? spec
            return [(primary.id, primary.name, primary.kind, true)]
        }
    }

    private static func sampleProblemSummary(for archetype: HypergraphArchetype) -> (problem: String, step: String) {
        switch archetype {
        case .quadraticFunction: return ("y = 2x^2 - 8x + 5 (0 ≤ x ≤ 3) の最小値", "平方完成して頂点と軸の位置を求める")
        case .quadraticEquation: return ("x^2 - 5x + 6 = 0 を解く", "左辺を因数分解または解の公式に当てはめる")
        case .differentialCalculus: return ("f(x) = x^3 - 3x^2 + 2 の極値を求める", "導関数 f'(x) を求めて増減を調べる")
        case .integralCalculus: return ("∫_0^2 (3x^2 - 2x + 1) dx を計算する", "原始関数を求めて上端と下端を代入する")
        case .geometryAngleTriangle: return ("直角三角形の辺の長さと角の大きさを求める", "図形の性質と三平方の定理から式を立てる")
        case .matrixEigenLinearAlg: return ("2次正方行列 A の固有値を求める", "特性方程式 det(A - λI) = 0 を解く")
        case .fourierDiffEq: return ("dy/dx = 2xy, y(0) = 1 を解く", "変数分離して両辺を積分する")
        default: return ("条件から式を立てて値を求める", "基本法則を使って同値変形する")
        }
    }
}
