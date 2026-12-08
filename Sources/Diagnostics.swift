import Foundation

enum DiagnosticOutcome {
    case first, samePage, laterPage, continuation, punctuation, raw, noCandidate, cancelled, interrupted
}

struct DiagnosticCounts: Codable, Equatable {
    var first = 0
    var samePage = 0
    var laterPage = 0
    var continuation = 0
    var punctuation = 0
    var raw = 0
    var noCandidate = 0
    var cancelled = 0
    var interrupted = 0
    var edited = 0
    var paged = 0
    var quick = 0
    var moderate = 0
    var slow = 0

    var selections: Int { first + samePage + laterPage }
    var total: Int { selections + punctuation + raw + noCandidate + cancelled + interrupted }

    mutating func add(_ outcome: DiagnosticOutcome, edited: Bool, paged: Bool, delay: TimeInterval?) {
        switch outcome {
        case .first: first += 1
        case .samePage: samePage += 1
        case .laterPage: laterPage += 1
        case .continuation:
            continuation += 1
            return
        case .punctuation: punctuation += 1
        case .raw: raw += 1
        case .noCandidate: noCandidate += 1
        case .cancelled: cancelled += 1
        case .interrupted: interrupted += 1
        }
        if edited { self.edited += 1 }
        if paged { self.paged += 1 }
        if let delay {
            switch delay {
            case ..<0.5: quick += 1
            case ..<1.5: moderate += 1
            default: slow += 1
            }
        }
    }

    var firstRate: Int? {
        selections == 0 ? nil : Int((100.0 * Double(first) / Double(selections)).rounded())
    }

    var observations: [String] {
        guard total >= 20 else { return ["当前样本较少，汇总数字可作为线索。"] }
        var result: [String] = []
        if selections >= 20, let firstRate, firstRate < 65 {
            result.append("首选率低于 65%，可以优先检查常用词排序和同音词联想。")
        }
        if let firstRate, firstRate >= 65, laterPage >= 4, laterPage * 5 >= selections {
            result.append("较多选词来自第二页以后，可以检查长尾词、专有名词和候选分页。")
        }
        if noCandidate >= 3, noCandidate * 10 >= total {
            result.append("多次在无候选时按了空格，可以检查拼音覆盖和简拼联想。输入英文也会计入这一项。")
        }
        if edited * 4 >= total {
            result.append("较多输入过程有过退格，可检视容错和音节切分。退格也可能是正常编辑。")
        }
        return result.isEmpty ? ["这些指标暂时没有显示出集中的问题。"] : result
    }

    var report: String {
        let rate = firstRate.map { "\($0)%" } ?? "无样本"
        return """
        顺手拼音输入诊断汇总

        拼音输入轮次 \(total)
        主动选词 \(selections) 次，首选率 \(rate)
        第 1 位 \(first) 次，第 2–5 位 \(samePage) 次，第 6 位以后 \(laterPage) 次
        用过翻页 \(paged) 轮，用过退格 \(edited) 轮
        无候选时按空格 \(noCandidate) 次，取消 \(cancelled) 次，离开输入 \(interrupted) 次
        回车保留拼音 \(raw) 次，随标点上屏 \(punctuation) 次，接着输入联想词 \(continuation) 次
        末次按键到主动选词  少于 0.5 秒 \(quick) 次，0.5–1.5 秒 \(moderate) 次，超过 1.5 秒 \(slow) 次

        \(observations.joined(separator: "\n"))
        """
    }
}

struct DiagnosticRun {
    let expiresAt: TimeInterval
    let counts: DiagnosticCounts

    func isActive(at time: TimeInterval = Date().timeIntervalSince1970) -> Bool {
        expiresAt > time
    }
}

struct DiagnosticSample {
    let token: String
    var lastKeyTime: TimeInterval
    var edited = false
    var paged = false
}
