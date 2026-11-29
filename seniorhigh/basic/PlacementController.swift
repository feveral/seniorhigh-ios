//
//  PlacementController.swift
//  seniorhigh
//
//  落點分析：
//  - 學測：依最近一年第一階段篩選門檻，照超額篩選規則（高於過、低於不過、同分比下一項）推估。
//  - 分科：學測級分 ×4 換算 60 級分制、分科測驗 60 級分，乘上各校系採計權重加總，與最近一年最低錄取分數比較。
//

import UIKit
import SQLite

// MARK: - Subjects

enum ExamSubject: String, CaseIterable {
    // 學測（0–15 級分）
    case chinese = "國", english = "英", mathA = "數A", mathB = "數B", social = "社", nature = "自"
    // 分科測驗（0–60 級分）
    case mathAdvance = "數甲", mathBasic = "數乙", physics = "物", chemistry = "化", biology = "生"
    case history = "歷", geography = "地", civics = "公"

    static let basicSubjects: [ExamSubject] = [.chinese, .english, .mathA, .mathB, .social, .nature]
    static let designatedSubjects: [ExamSubject] = [.mathAdvance, .mathBasic, .physics, .chemistry, .biology,
                                                    .history, .geography, .civics]

    var isBasic: Bool { return ExamSubject.basicSubjects.contains(self) }
    var maxScore: Int { return isBasic ? 15 : 60 }
    /// Value the "+" button jumps to from an empty field, to save taps.
    var startScore: Int { return isBasic ? 10 : 40 }

    var displayName: String {
        switch self {
        case .chinese: return "國文"
        case .english: return "英文"
        case .mathA: return "數學A"
        case .mathB: return "數學B"
        case .social: return "社會"
        case .nature: return "自然"
        case .mathAdvance: return "數學甲"
        case .mathBasic: return "數學乙"
        case .physics: return "物理"
        case .chemistry: return "化學"
        case .biology: return "生物"
        case .history: return "歷史"
        case .geography: return "地理"
        case .civics: return "公民與社會"
        }
    }
}

// MARK: - Fuzzy search (same rule as the search pages: "資工" matches 資訊工程)

enum FuzzySearch {
    static func matches(_ keyword: String, school: String, department: String) -> Bool {
        let chars = keyword.filter { !$0.isWhitespace }
        if chars.isEmpty { return true }
        return isSubsequence(chars, of: school) || isSubsequence(chars, of: department)
            || isSubsequence(chars, of: school + department)
    }

    private static func isSubsequence(_ needle: String, of haystack: String) -> Bool {
        var index = needle.startIndex
        for character in haystack where index < needle.endIndex {
            if character == needle[index] { index = needle.index(after: index) }
        }
        return index == needle.endIndex
    }
}

// MARK: - 學測 model

struct BasicStep {
    let label: String
    let subjects: [ExamSubject]
    let cutoff: Int
}

struct BasicCandidate {
    let school: String
    let department: String
    let steps: [BasicStep]
    let competitiveness: Double

    /// Parses a `SELECT * FROM Basic` row (year, school, department, people, then six order/grade pairs).
    /// nil when the department screens on skills tests / APCS, or a screening step has no cutoff,
    /// since we cannot evaluate those reliably.
    static func make(row: [Binding?]) -> BasicCandidate? {
        guard row.count >= 16, let school = row[1] as? String, let department = row[2] as? String else { return nil }
        var steps: [BasicStep] = []
        for index in stride(from: 4, to: 16, by: 2) {
            let label = (row[index] as? String ?? "").trimmingCharacters(in: .whitespaces)
            if label.isEmpty { continue }
            let cutoff: Double
            if let value = row[index + 1] as? Double {
                cutoff = value
            } else if let value = row[index + 1] as? Int64 {
                cutoff = Double(value)
            } else {
                return nil
            }
            var subjects: [ExamSubject] = []
            for token in label.split(separator: "+") {
                guard let subject = ExamSubject(rawValue: token.trimmingCharacters(in: .whitespaces)),
                      subject.isBasic else { return nil }
                subjects.append(subject)
            }
            steps.append(BasicStep(label: label, subjects: subjects, cutoff: Int(cutoff.rounded())))
        }
        let first = steps.first.map { Double($0.cutoff) / Double($0.subjects.count) } ?? 0
        return BasicCandidate(school: school, department: department, steps: steps, competitiveness: first)
    }

    enum Status { case noScreening, pass(Int), tie, short(Int), missing }

    /// 超額篩選：依序比較，高於門檻即通過，低於即未通過，同分則比下一項。
    func evaluate(_ scores: [ExamSubject: Int]) -> Status {
        if steps.isEmpty { return .noScreening }
        for step in steps {
            var total = 0
            for subject in step.subjects {
                guard let score = scores[subject] else { return .missing }
                total += score
            }
            if total > step.cutoff { return .pass(total - step.cutoff) }
            if total < step.cutoff { return .short(step.cutoff - total) }
        }
        return .tie
    }

    var detail: String {
        if steps.isEmpty { return "篩選：去年未進行篩選" }
        return "篩選：" + steps.map { "\($0.label) \($0.cutoff)" }.joined(separator: " → ")
    }
}

// MARK: - 分科 model

struct DesignatedCandidate {
    let grade: DesignatedGrade
    let weights: [(ExamSubject, Double)]

    /// 去年未額滿（最低錄取分數為「-----」）：採計科目都有考就算可錄取。
    var notFull: Bool { return grade.grade <= 0 }

    /// nil for departments with 術科 weights (cannot be evaluated).
    static func make(from grade: DesignatedGrade) -> DesignatedCandidate? {
        let raw = grade.subjectWeight.subjectWeights
        if raw["術"] != nil || raw.isEmpty { return nil }
        var weights: [(ExamSubject, Double)] = []
        for subject in ExamSubject.allCases {
            if let weight = raw[subject.rawValue] { weights.append((subject, weight)) }
        }
        if weights.count != raw.count { return nil }
        return DesignatedCandidate(grade: grade, weights: weights)
    }

    /// Cutoff as a fraction of the maximum weighted score, for sorting.
    var competitiveness: Double {
        let total = weights.reduce(0) { $0 + $1.1 }
        return total > 0 ? grade.grade / (total * 60) : 0
    }

    /// Weighted total on the 60-level scale. 學測 subjects use the 60-level score when given,
    /// otherwise 15-level ×4 as an estimate (`estimated` = true). nil when a weighted subject has no score.
    func total(scores: [ExamSubject: Int], basic60: [ExamSubject: Int]) -> (value: Double, estimated: Bool)? {
        var sum = 0.0
        var estimated = false
        for (subject, weight) in weights {
            let score: Int
            if !subject.isBasic {
                guard let value = scores[subject] else { return nil }
                score = value
            } else if let value = basic60[subject] {
                score = value
            } else if let value = scores[subject] {
                score = value * 4
                estimated = true
            } else {
                return nil
            }
            sum += weight * Double(score)
        }
        return (sum, estimated)
    }

    func detail(mine: Double, estimated: Bool) -> String {
        let parts = weights.map { "\($0.0.rawValue)×\(formatNumber($0.1))" }.joined(separator: " ")
        let last = notFull ? "去年未額滿" : "去年最低 \(formatNumber(grade.grade))"
        return "採計：\(parts)\n\(last)・你 \(estimated ? "≈" : "")\(formatNumber(mine))"
    }
}

private func formatNumber(_ value: Double) -> String {
    var text = String(format: "%.2f", value)
    while text.contains(".") && (text.hasSuffix("0") || text.hasSuffix(".")) { text.removeLast() }
    return text
}

// MARK: - Result row

private struct PlacementRow {
    enum Badge { case good(String), tie(String), near(String) }
    let school: String
    let department: String
    let detail: String
    let badge: Badge
    let isBasic: Bool
}

// MARK: - Controller

/// One input field: a subject on the 15-level (學測) or 60-level (分科, or 學測 converted for 分發) scale.
private struct ScoreKey: Hashable {
    let subject: ExamSubject
    let isBasic60: Bool

    var maxScore: Int { return isBasic60 ? 60 : subject.maxScore }
    var startScore: Int { return isBasic60 ? 40 : subject.startScore }
}

final class PlacementController: UIViewController, UITableViewDataSource, UITableViewDelegate,
                                 UISearchBarDelegate, UITextFieldDelegate, UIViewControllerTransitioningDelegate {

    private enum Mode: Int { case basic = 0, designated = 1 }

    private static let scoresKey = "placementScores"
    private static let legacyScoresKey = "basicPlacementScores"
    private static let modeKey = "placementMode"
    private static let basic60Key = "placementBasic60"
    private let basicYear = Config.Application.basicFirstYear
    private let designatedYear = Config.Application.designatedFirstYear

    private var mode: Mode = .basic
    private var scores: [ExamSubject: Int] = [:]
    /// 學測 subjects on the 60-level scale used by 分發 (printed on the 分科 score report).
    private var basic60: [ExamSubject: Int] = [:]
    private var basicCandidates: [BasicCandidate] = []
    private var basicSkipped = 0
    private var designatedCandidates: [DesignatedCandidate] = []
    private var designatedSkipped = 0
    private var passRows: [PlacementRow] = []
    private var nearRows: [PlacementRow] = []
    private var keyword = ""

    private let tableView = UITableView(frame: .zero, style: .plain)
    private let modeControl = UISegmentedControl(items: ["學測", "分科"])
    private let resultControl = UISegmentedControl(items: ["可通過", "差一點"])
    private let searchBar = UISearchBar()
    private let summaryLabel = UILabel()
    private var basicCard = UIView()
    private var basic60Card = UIView()
    private var designatedCard = UIView()
    private var fields: [ScoreKey: UITextField] = [:]
    private let baseBottomInset: CGFloat = 90
    private var keyboardVisible = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        Theme.addGradientBackground(to: view)
        loadState()
        loadCandidates()
        setupTable()
        applyMode()
        AdManager.addBottomBanner(to: view, viewController: self, placement: "placement")
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardWillChange(_:)),
                                               name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardWillChange(_:)),
                                               name: UIResponder.keyboardWillHideNotification, object: nil)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        resizeHeader()
    }

    private func resizeHeader() {
        guard let header = tableView.tableHeaderView else { return }
        let size = header.systemLayoutSizeFitting(
            CGSize(width: tableView.bounds.width, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel)
        if header.frame.height != size.height {
            header.frame.size.height = size.height
            tableView.tableHeaderView = header
            keepResponderVisible(animated: false)
        }
    }

    // MARK: Data

    private func loadCandidates() {
        guard let db = GradeDatabase.getDatabaseConnection() else { return }
        do {
            for row in try db.prepare("SELECT * FROM Basic WHERE year = ?", basicYear) {
                if let candidate = BasicCandidate.make(row: row) {
                    basicCandidates.append(candidate)
                } else {
                    basicSkipped += 1
                }
            }
            for row in try db.prepare("SELECT * FROM Designated WHERE year = ?", designatedYear) {
                if let candidate = DesignatedCandidate.make(from: DesignatedGrade.dbRowToDesignatedGrade(row: row)) {
                    designatedCandidates.append(candidate)
                } else {
                    designatedSkipped += 1
                }
            }
        } catch {
            print(error)
        }
    }

    private func loadState() {
        let defaults = UserDefaults.standard
        let saved = (defaults.dictionary(forKey: Self.scoresKey) ?? defaults.dictionary(forKey: Self.legacyScoresKey))
            as? [String: Int] ?? [:]
        for (key, value) in saved {
            if let subject = ExamSubject(rawValue: key) { scores[subject] = value }
        }
        for (key, value) in defaults.dictionary(forKey: Self.basic60Key) as? [String: Int] ?? [:] {
            if let subject = ExamSubject(rawValue: key) { basic60[subject] = value }
        }
        mode = Mode(rawValue: defaults.integer(forKey: Self.modeKey)) ?? .basic
    }

    private func saveScores() {
        var dict: [String: Int] = [:]
        for (subject, value) in scores { dict[subject.rawValue] = value }
        UserDefaults.standard.set(dict, forKey: Self.scoresKey)
        var dict60: [String: Int] = [:]
        for (subject, value) in basic60 { dict60[subject.rawValue] = value }
        UserDefaults.standard.set(dict60, forKey: Self.basic60Key)
    }

    private func value(_ key: ScoreKey) -> Int? {
        return key.isBasic60 ? basic60[key.subject] : scores[key.subject]
    }

    private func setValue(_ value: Int?, _ key: ScoreKey) {
        if key.isBasic60 { basic60[key.subject] = value } else { scores[key.subject] = value }
    }

    private func recompute() {
        passRows = []
        nearRows = []
        switch mode {
        case .basic: computeBasic()
        case .designated: computeDesignated()
        }
        reloadKeepingFocus()
    }

    /// Typing reloads the results and can resize the header, which resets the scroll position;
    /// put the field being edited back above the keyboard every time.
    private func reloadKeepingFocus() {
        tableView.reloadData()
        resizeHeader()
        tableView.layoutIfNeeded()
        keepResponderVisible(animated: false)
    }

    private func computeBasic() {
        let hasScore = ExamSubject.basicSubjects.contains { scores[$0] != nil }
        var pass: [(BasicCandidate, Int)] = []
        var near: [(BasicCandidate, Int)] = []
        if hasScore {
            for candidate in basicCandidates {
                switch candidate.evaluate(scores) {
                case .pass(let margin): pass.append((candidate, margin))
                case .tie: pass.append((candidate, 0))
                case .noScreening: pass.append((candidate, 99))
                case .short(let deficit) where deficit <= 2: near.append((candidate, -deficit))
                default: break
                }
            }
        }
        pass.sort { $0.0.competitiveness != $1.0.competitiveness ? $0.0.competitiveness > $1.0.competitiveness : $0.1 < $1.1 }
        near.sort { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.competitiveness > $1.0.competitiveness }
        passRows = pass.map { candidate, margin in
            let badge: PlacementRow.Badge = margin == 99 ? .good("未篩選") : margin == 0 ? .tie("同分可過") : .good("+\(margin) 級分")
            return PlacementRow(school: candidate.school, department: candidate.department,
                                detail: candidate.detail, badge: badge, isBasic: true)
        }
        nearRows = near.map { candidate, margin in
            PlacementRow(school: candidate.school, department: candidate.department,
                         detail: candidate.detail, badge: .near("差 \(-margin)"), isBasic: true)
        }
        resultControl.setTitle("可通過 \(passRows.count)", forSegmentAt: 0)
        resultControl.setTitle("差一點 \(nearRows.count)", forSegmentAt: 1)
        summaryLabel.text = hasScore
            ? "依 \(basicYear) 學年度第一階段篩選結果推估，僅供參考。需術科 / APCS 或資料不完整的 \(basicSkipped) 個校系未列入。"
            : "輸入你的學測級分（沒考的科目留空），看看去年哪些校系的第一階段篩選你過得了。"
    }

    private func computeDesignated() {
        let hasScore = !scores.isEmpty || !basic60.isEmpty
        var pass: [(DesignatedCandidate, Double, Bool)] = []
        var near: [(DesignatedCandidate, Double, Bool)] = []
        var missing = 0
        var usedEstimate = false
        if hasScore {
            for candidate in designatedCandidates {
                guard let (mine, estimated) = candidate.total(scores: scores, basic60: basic60) else {
                    missing += 1
                    continue
                }
                let margin = mine - candidate.grade.grade
                if candidate.notFull || margin >= -0.005 {
                    pass.append((candidate, mine, estimated))
                    usedEstimate = usedEstimate || estimated
                } else if margin >= -10 {
                    near.append((candidate, mine, estimated))
                    usedEstimate = usedEstimate || estimated
                }
            }
        }
        pass.sort { $0.0.competitiveness > $1.0.competitiveness }
        near.sort { ($0.1 - $0.0.grade.grade) > ($1.1 - $1.0.grade.grade) }
        passRows = pass.map { candidate, mine, estimated in
            let margin = mine - candidate.grade.grade
            let prefix = estimated ? "≈" : ""
            let badge: PlacementRow.Badge
            if candidate.notFull {
                badge = .good("未額滿")
            } else if abs(margin) < 0.005 {
                badge = .tie("\(prefix)同分")
            } else {
                badge = .good("\(prefix)+\(formatNumber(margin))")
            }
            return PlacementRow(school: candidate.grade.school, department: candidate.grade.department,
                                detail: candidate.detail(mine: mine, estimated: estimated), badge: badge, isBasic: false)
        }
        nearRows = near.map { candidate, mine, estimated in
            PlacementRow(school: candidate.grade.school, department: candidate.grade.department,
                         detail: candidate.detail(mine: mine, estimated: estimated),
                         badge: .near("\(estimated ? "≈" : "")差 \(formatNumber(candidate.grade.grade - mine))"),
                         isBasic: false)
        }
        resultControl.setTitle("可錄取 \(passRows.count)", forSegmentAt: 0)
        resultControl.setTitle("差一點 \(nearRows.count)", forSegmentAt: 1)
        var text = "依 \(designatedYear) 學年度分發最低錄取分數推估，未計檢定與同分參酌，僅供參考。"
        if usedEstimate { text += "標「≈」的結果含以學測 15 級分 ×4 估算的科目，請填成績單上的 60 級分會更準。" }
        text += "採計科目你沒填的 \(missing) 個、需術科的 \(designatedSkipped) 個校系未列入。"
        summaryLabel.text = hasScore
            ? text
            : "填入分科測驗成績單上的學測 60 級分與分科級分（沒考的科目留空），看看去年分發哪些校系你的加權總分過最低錄取分數。"
    }

    private var visibleRows: [PlacementRow] {
        let rows = resultControl.selectedSegmentIndex == 0 ? passRows : nearRows
        if keyword.isEmpty { return rows }
        return rows.filter { FuzzySearch.matches(keyword, school: $0.school, department: $0.department) }
    }

    // MARK: UI

    private func setupTable() {
        tableView.translatesAutoresizingMaskIntoConstraints = false
        Theme.styleTableView(tableView)
        tableView.contentInset.bottom = baseBottomInset
        tableView.dataSource = self
        tableView.delegate = self
        tableView.keyboardDismissMode = .onDrag
        tableView.register(PlacementCell.self, forCellReuseIdentifier: PlacementCell.reuseId)
        view.addSubview(tableView)
        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        tableView.tableHeaderView = buildHeader()
    }

    private func buildHeader() -> UIView {
        let title = UILabel()
        title.text = "落點分析"
        title.font = .systemFont(ofSize: 28, weight: .bold)
        title.textColor = .white

        Theme.styleSegmentedControl(modeControl)
        modeControl.selectedSegmentIndex = mode.rawValue
        modeControl.addTarget(self, action: #selector(modeChanged), for: .valueChanged)

        basicCard = buildCard(title: "學測級分（0–15）", note: nil,
                              keys: ExamSubject.basicSubjects.map { ScoreKey(subject: $0, isBasic60: false) })
        basic60Card = buildCard(title: "學測 60 級分（分發採計用）",
                                note: "分科測驗成績單上有學測換算後的 60 級分。沒填的科目以學測頁的 15 級分 ×4 估算（灰字）。",
                                keys: ExamSubject.basicSubjects.map { ScoreKey(subject: $0, isBasic60: true) })
        designatedCard = buildCard(title: "分科測驗級分（0–60）", note: nil,
                                   keys: ExamSubject.designatedSubjects.map { ScoreKey(subject: $0, isBasic60: false) })

        Theme.styleSegmentedControl(resultControl)
        resultControl.selectedSegmentIndex = 0
        resultControl.addTarget(self, action: #selector(resultChanged), for: .valueChanged)

        searchBar.placeholder = "篩選學校或科系，例如「資工」"
        searchBar.searchBarStyle = .minimal
        searchBar.delegate = self
        searchBar.searchTextField.textColor = .white
        searchBar.searchTextField.backgroundColor = UIColor.white.withAlphaComponent(0.06)

        summaryLabel.font = .systemFont(ofSize: 13)
        summaryLabel.textColor = Theme.mutedText
        summaryLabel.numberOfLines = 0

        let stack = UIStackView(arrangedSubviews: [title, modeControl, basicCard, basic60Card, designatedCard,
                                                   summaryLabel, resultControl, searchBar])
        stack.axis = .vertical
        stack.spacing = 12
        stack.setCustomSpacing(4, after: resultControl)
        stack.translatesAutoresizingMaskIntoConstraints = false

        let header = UIView()
        header.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: header.topAnchor, constant: 8),
            stack.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -20),
            stack.bottomAnchor.constraint(equalTo: header.bottomAnchor, constant: -4),
            modeControl.heightAnchor.constraint(equalToConstant: 36),
            resultControl.heightAnchor.constraint(equalToConstant: 36),
        ])
        return header
    }

    private func buildCard(title: String, note: String?, keys: [ScoreKey]) -> UIView {
        let card = UIStackView()
        card.axis = .vertical
        card.spacing = 6
        card.isLayoutMarginsRelativeArrangement = true
        card.layoutMargins = UIEdgeInsets(top: 12, left: 16, bottom: 12, right: 12)
        card.backgroundColor = Theme.cardBackground
        card.layer.cornerRadius = 20

        let heading = UILabel()
        heading.text = title
        heading.font = .systemFont(ofSize: 13, weight: .semibold)
        heading.textColor = Theme.mutedText
        card.addArrangedSubview(heading)
        if let note = note {
            let noteLabel = UILabel()
            noteLabel.text = note
            noteLabel.font = .systemFont(ofSize: 12)
            noteLabel.textColor = Theme.mutedText
            noteLabel.numberOfLines = 0
            card.addArrangedSubview(noteLabel)
        }
        for key in keys {
            card.addArrangedSubview(buildScoreRow(key))
        }
        return card
    }

    private func buildScoreRow(_ key: ScoreKey) -> UIView {
        let name = UILabel()
        name.text = key.subject.displayName
        name.font = .systemFont(ofSize: 17, weight: .semibold)
        name.textColor = .white

        let field = UITextField()
        field.font = .monospacedDigitSystemFont(ofSize: 22, weight: .bold)
        field.textColor = Theme.accent
        field.textAlignment = .center
        field.keyboardType = .numberPad
        field.backgroundColor = UIColor.white.withAlphaComponent(0.04)
        field.layer.cornerRadius = 10
        field.delegate = self
        field.inputAccessoryView = doneToolbar()
        field.accessibilityLabel = "\(key.subject.displayName)\(key.isBasic60 ? "60 級分" : "級分")"
        field.widthAnchor.constraint(equalToConstant: 56).isActive = true
        field.heightAnchor.constraint(equalToConstant: 36).isActive = true
        field.addAction(UIAction { [weak self] _ in self?.fieldEdited(key) }, for: .editingChanged)
        fields[key] = field
        updateField(key)

        let minus = stepButton("−", key: key, delta: -1)
        let plus = stepButton("+", key: key, delta: 1)

        let row = UIStackView(arrangedSubviews: [name, UIView(), minus, field, plus])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 8
        row.heightAnchor.constraint(equalToConstant: 40).isActive = true
        return row
    }

    private func stepButton(_ title: String, key: ScoreKey, delta: Int) -> UIButton {
        let button = UIButton(type: .system)
        button.setTitle(title, for: .normal)
        button.titleLabel?.font = .systemFont(ofSize: 22, weight: .semibold)
        button.setTitleColor(.white, for: .normal)
        button.backgroundColor = UIColor.white.withAlphaComponent(0.08)
        button.layer.cornerRadius = 17
        button.accessibilityLabel = "\(key.subject.displayName)\(delta > 0 ? "加一" : "減一")"
        button.widthAnchor.constraint(equalToConstant: 34).isActive = true
        button.heightAnchor.constraint(equalToConstant: 34).isActive = true
        button.addAction(UIAction { [weak self] _ in self?.step(key, by: delta) }, for: .touchUpInside)
        return button
    }

    private func doneToolbar() -> UIToolbar {
        let toolbar = UIToolbar(frame: CGRect(x: 0, y: 0, width: 320, height: 44))
        toolbar.items = [
            UIBarButtonItem(barButtonSystemItem: .flexibleSpace, target: nil, action: nil),
            UIBarButtonItem(title: "完成", style: .done, target: self, action: #selector(dismissKeyboard)),
        ]
        toolbar.sizeToFit()
        return toolbar
    }

    private func step(_ key: ScoreKey, by delta: Int) {
        if let current = value(key) {
            let next = current + delta
            setValue(next < 0 ? nil : min(next, key.maxScore), key)
        } else if delta > 0 {
            // From empty, "+" starts at the ×4 estimate for 60-level 學測, otherwise a typical score.
            let estimate = key.isBasic60 ? scores[key.subject].map { $0 * 4 } : nil
            setValue(estimate ?? key.startScore, key)
        }
        updateField(key)
        scoresChanged()
    }

    private func fieldEdited(_ key: ScoreKey) {
        guard let field = fields[key] else { return }
        let digits = (field.text ?? "").filter { $0.isNumber }
        if let number = Int(digits) {
            let clamped = min(number, key.maxScore)
            setValue(clamped, key)
            if String(clamped) != field.text { field.text = String(clamped) }
        } else {
            setValue(nil, key)
            field.text = ""
        }
        scoresChanged()
    }

    private func scoresChanged() {
        // 15-level 學測 changes update the ×4 estimates shown in the 60-level fields.
        for subject in ExamSubject.basicSubjects { updatePlaceholder(ScoreKey(subject: subject, isBasic60: true)) }
        saveScores()
        recompute()
    }

    private func updateField(_ key: ScoreKey) {
        fields[key]?.text = value(key).map(String.init) ?? ""
        updatePlaceholder(key)
    }

    private func updatePlaceholder(_ key: ScoreKey) {
        let estimate = key.isBasic60 ? scores[key.subject].map { String($0 * 4) } : nil
        fields[key]?.attributedPlaceholder = NSAttributedString(
            string: estimate ?? "—", attributes: [.foregroundColor: Theme.mutedText])
    }

    private func applyMode() {
        basicCard.isHidden = mode != .basic
        basic60Card.isHidden = mode != .designated
        designatedCard.isHidden = mode != .designated
        UserDefaults.standard.set(mode.rawValue, forKey: Self.modeKey)
        recompute()
        view.setNeedsLayout()
    }

    @objc private func modeChanged() {
        mode = Mode(rawValue: modeControl.selectedSegmentIndex) ?? .basic
        resultControl.selectedSegmentIndex = 0
        applyMode()
    }

    @objc private func resultChanged() {
        reloadKeepingFocus()
    }

    @objc private func dismissKeyboard() {
        view.endEditing(true)
    }

    // MARK: Keyboard

    @objc private func keyboardWillChange(_ notification: Notification) {
        guard let info = notification.userInfo,
              let endFrame = (info[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue else { return }
        let hiding = notification.name == UIResponder.keyboardWillHideNotification
        let keyboardInView = view.convert(endFrame, from: nil)
        let overlap = hiding ? 0 : max(0, view.bounds.maxY - keyboardInView.minY - view.safeAreaInsets.bottom)
        let bottom = hiding ? baseBottomInset : overlap + 16
        tableView.contentInset.bottom = bottom
        tableView.verticalScrollIndicatorInsets.bottom = bottom
        keyboardVisible = !hiding
        if !hiding {
            DispatchQueue.main.async { self.keepResponderVisible(animated: true) }
        }
    }

    private func keepResponderVisible(animated: Bool) {
        guard keyboardVisible, let responder = currentResponder() else { return }
        let frame = responder.convert(responder.bounds, to: tableView)
        if responder === searchBar {
            // Pin the search bar to the top so the results get the space above the keyboard.
            let target = CGPoint(x: 0, y: max(frame.minY - 8 - tableView.adjustedContentInset.top,
                                              -tableView.adjustedContentInset.top))
            if abs(tableView.contentOffset.y - target.y) > 1 {
                tableView.setContentOffset(target, animated: animated)
            }
        } else {
            tableView.scrollRectToVisible(frame.insetBy(dx: 0, dy: -24), animated: animated)
        }
    }

    private func currentResponder() -> UIView? {
        if searchBar.searchTextField.isFirstResponder { return searchBar }
        return fields.values.first { $0.isFirstResponder }
    }

    // MARK: Search

    func searchBar(_ searchBar: UISearchBar, textDidChange searchText: String) {
        keyword = searchText
        reloadKeepingFocus()
    }

    func searchBarSearchButtonClicked(_ searchBar: UISearchBar) {
        searchBar.resignFirstResponder()
    }

    // MARK: Table

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return visibleRows.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: PlacementCell.reuseId, for: indexPath) as! PlacementCell
        cell.configure(visibleRows[indexPath.row])
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        view.endEditing(true)
        let row = visibleRows[indexPath.row]
        let dialog: UIViewController
        if row.isBasic {
            dialog = BasicDialog.buildDialog(school: row.school, department: row.department)
        } else {
            dialog = DesignatedDialog.buildDialog(school: row.school, department: row.department)
        }
        dialog.transitioningDelegate = self
        present(dialog, animated: true)
    }

    func presentationController(forPresented presented: UIViewController, presenting: UIViewController?,
                                source: UIViewController) -> UIPresentationController? {
        return DialogPresentationController(presentedViewController: presented, presenting: presentingViewController)
    }
}

// MARK: - Cell

private final class PlacementCell: UITableViewCell {
    static let reuseId = "PlacementCell"

    private let card = UIView()
    private let schoolLabel = UILabel()
    private let departmentLabel = UILabel()
    private let detailLabel = UILabel()
    private let badge = UILabel()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        selectionStyle = .none

        card.backgroundColor = Theme.cardBackground
        card.layer.cornerRadius = 18
        card.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(card)

        schoolLabel.font = .systemFont(ofSize: 13, weight: .medium)
        schoolLabel.textColor = Theme.mutedText
        departmentLabel.font = .systemFont(ofSize: 17, weight: .semibold)
        departmentLabel.textColor = .white
        departmentLabel.numberOfLines = 2
        detailLabel.font = .systemFont(ofSize: 12)
        detailLabel.textColor = Theme.mutedText
        detailLabel.numberOfLines = 0

        badge.font = .systemFont(ofSize: 13, weight: .bold)
        badge.textAlignment = .center
        badge.layer.cornerRadius = 12
        badge.layer.masksToBounds = true
        badge.setContentHuggingPriority(.required, for: .horizontal)
        badge.setContentCompressionResistancePriority(.required, for: .horizontal)

        let texts = UIStackView(arrangedSubviews: [schoolLabel, departmentLabel, detailLabel])
        texts.axis = .vertical
        texts.spacing = 3
        let row = UIStackView(arrangedSubviews: [texts, badge])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 12
        row.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(row)

        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 6),
            card.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -6),
            card.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            card.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),
            row.topAnchor.constraint(equalTo: card.topAnchor, constant: 12),
            row.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -12),
            row.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 16),
            row.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -14),
            badge.heightAnchor.constraint(equalToConstant: 26),
            badge.widthAnchor.constraint(greaterThanOrEqualToConstant: 56),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(_ row: PlacementRow) {
        schoolLabel.text = row.school
        departmentLabel.text = row.department
        detailLabel.text = row.detail
        let green = UIColor(red: 0.30, green: 0.80, blue: 0.50, alpha: 1)
        switch row.badge {
        case .good(let text): setBadge(text, color: green)
        case .tie(let text): setBadge(text, color: Theme.accent)
        case .near(let text): setBadge(text, color: Theme.accent)
        }
    }

    private func setBadge(_ text: String, color: UIColor) {
        badge.text = "  \(text)  "
        badge.textColor = color
        badge.backgroundColor = color.withAlphaComponent(0.15)
    }
}
