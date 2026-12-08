import Foundation

struct Candidate: Identifiable, Equatable {
    struct CharacterStep: Equatable {
        let reading: String
        let remaining: String
    }

    let text: String
    let score: Double
    let personal: Bool
    var characterStep: CharacterStep? = nil

    var id: String {
        guard let step = characterStep else { return text }
        return text + "\t" + step.reading + "\t" + step.remaining
    }
}

struct SpellingSuggestion: Equatable {
    let spelling: String
    let text: String
}

private final class Lexeme {
    let text: String
    let spelling: String
    let code: String
    let initials: String
    let syllableCount: Int
    let value: Double
    let firstHan: Unicode.Scalar?
    let lastHan: Unicode.Scalar?
    var internalPairScore = 0.0

    init?(_ line: Substring) {
        let fields = line.split(separator: "\t")
        guard fields.count == 3, let weight = Double(fields[2]), weight >= 0 else { return nil }
        let syllables = fields[1].split(separator: " ")
        guard !syllables.isEmpty,
              syllables.allSatisfy({ $0.utf8.allSatisfy { (97...122).contains($0) } }) else { return nil }
        let text = String(fields[0])
        self.text = text
        spelling = syllables.joined(separator: "'")
        code = syllables.joined()
        initials = String(syllables.compactMap(\.first))
        syllableCount = syllables.count
        value = 0.86 * log(1 + weight)
        let isHan = TailEdit.isHan(text)
        firstHan = isHan ? text.unicodeScalars.first : nil
        lastHan = isHan ? text.unicodeScalars.last : nil
    }

    func matches(_ raw: String) -> Bool {
        guard raw.contains("'") else { return true }
        var offset = 0
        var boundaries = Set<Int>()
        for syllable in spelling.split(separator: "'").dropLast() {
            offset += syllable.utf8.count
            boundaries.insert(offset)
        }
        offset = 0
        for byte in raw.utf8 {
            if byte == 39 {
                guard boundaries.contains(offset) else { return false }
            } else {
                offset += 1
            }
        }
        return true
    }
}

private struct PinyinInput {
    let letters: [UInt8]
    let boundaries: Set<Int>

    init(_ raw: String) {
        var letters: [UInt8] = []
        var boundaries = Set<Int>()
        for byte in raw.utf8 {
            if byte == 39 {
                boundaries.insert(letters.count)
            } else {
                letters.append(byte)
            }
        }
        self.letters = letters
        self.boundaries = boundaries
    }
}

final class PinyinEngine {
    private let exact: [String: [Lexeme]]
    private let short: [String: [Lexeme]]
    private let prefix: [String: [Lexeme]]
    private let byBeginning: [String: [String: Double]]
    private let dictionaryWords: Set<String>
    private let syllablesByCharacter: [Character: [[UInt8]]]
    private let charactersBySyllable: [String: [Lexeme]]
    private let charactersByInitial: [String: [Lexeme]]
    private let characterPairScores: [CharacterPair: Double]
    private let longestSyllable: Int
    let entryCount: Int

    private static let association: [String: [String]] = [
        "安排": ["会议", "时间", "工作", "一下"], "项目": ["进度", "负责人", "计划", "更新"],
        "发货": ["时间", "地址", "通知", "日期"], "收到": ["消息", "文件", "以后"],
        "今天": ["下午", "晚上", "上午", "有空"], "明天": ["上午", "见", "晚上", "下午"],
        "开会": ["时间", "讨论", "之前"], "季度": ["汇报", "计划", "总结"],
        "我们": ["一起", "可以", "先", "明天"],
        "检测": ["仪器", "结果", "报告"], "实验室": ["仪器", "设备", "检测"],
        "检查": ["结果", "身体", "一下"], "确认": ["订单", "地址", "一下"],
        "设计": ["方案", "图纸", "调整"], "产品": ["价格", "介绍", "图片"],
        "销售": ["报告", "数据", "业绩", "计划"], "订单": ["状态", "详情", "处理"],
        "客户": ["反馈", "需求", "服务"], "库存": ["预警", "管理", "数量"],
        "工作": ["安排", "计划", "进度", "报告", "周报", "总结"],
        "输入": ["法", "拼音", "文字"], "人工智能": ["模型", "应用", "技术"],
        "靠": ["自己", "努力", "经验", "实力", "运气"],
        "靠自己": ["完成", "完成任务", "解决问题"], "完成": ["任务", "工作", "目标"],
        "带到": ["教室", "办公室", "现场"],
        "你好": ["请问", "我是"], "谢谢": ["你", "大家", "帮忙"], "麻烦": ["你", "确认", "一下"]
    ]

    init(contents url: URL, supplement: URL? = nil, industry: URL? = nil) throws {
        let data = try String(contentsOf: url, encoding: .utf8)
        var best: [String: [Lexeme]] = [:]
        var abbreviations: [String: [Lexeme]] = [:]
        var completions: [String: [Lexeme]] = [:]
        var endings: [String: [String: Double]] = [:]
        var dictionaryWords = Set<String>()
        var characterReadings: [Character: Set<String>] = [:]
        var singleCharacters: [String: [Lexeme]] = [:]
        var initialCharacters: [String: [Lexeme]] = [:]
        var entries = data.split(whereSeparator: \.isNewline).compactMap(Lexeme.init)
        for dictionary in [supplement, industry].compactMap({ $0 }) {
            let additional = try String(contentsOf: dictionary, encoding: .utf8)
            entries += additional.split(whereSeparator: \.isNewline).compactMap(Lexeme.init)
        }
        characterPairScores = Self.prepareCharacterPairScores(from: entries)
        for entry in entries.sorted(by: { lhs, rhs in
            lhs.value == rhs.value ? lhs.text < rhs.text : lhs.value > rhs.value
        }) {
            let textLength = entry.text.count
            let codeLength = entry.code.utf8.count
            best[entry.code, default: []].append(entry)
            dictionaryWords.insert(entry.text)
            if textLength == 1, let character = entry.text.first, entry.code == entry.spelling {
                characterReadings[character, default: []].insert(entry.code)
                singleCharacters[entry.code, default: []].append(entry)
                initialCharacters[String(entry.code.prefix(1)), default: []].append(entry)
            }
            if entry.initials.count > 1, entry.initials != entry.code {
                abbreviations[entry.initials, default: []].append(entry)
            }
            if (3...7).contains(textLength), entry.value >= 5.2 {
                for length in max(2, textLength - 3)..<textLength {
                    let beginning = String(entry.text.prefix(length))
                    let suffix = String(entry.text.dropFirst(length))
                    let score = min(3.3, entry.value * 0.38) - 0.25 * Double(suffix.count - 1)
                    endings[beginning, default: [:]][suffix] = max(score, endings[beginning]?[suffix] ?? 0)
                }
            }
            for length in max(1, codeLength - 7)..<codeLength {
                let fragment = String(entry.code.prefix(length))
                if completions[fragment, default: []].count < 30 { completions[fragment, default: []].append(entry) }
            }
        }
        exact = best
        short = abbreviations
        prefix = completions
        byBeginning = endings
        self.dictionaryWords = dictionaryWords
        syllablesByCharacter = characterReadings.mapValues { options in options.map { Array($0.utf8) } }
        charactersBySyllable = singleCharacters
        charactersByInitial = initialCharacters
        longestSyllable = singleCharacters.keys.map(\.utf8.count).max() ?? 0
        entryCount = entries.count
    }

    static func bundled() throws -> PinyinEngine {
        guard let url = Bundle.main.url(forResource: "pinyin_simp.dict", withExtension: "yaml") else {
            throw CocoaError(.fileNoSuchFile)
        }
        let supplement = Bundle.main.url(forResource: "extended_phrases", withExtension: "tsv")
        let industry = Bundle.main.url(forResource: "ecommerce_phrases", withExtension: "tsv")
        return try PinyinEngine(contents: url, supplement: supplement, industry: industry)
    }

    func spellingSuggestion(for raw: String) -> SpellingSuggestion? {
        let letters = Array(raw.utf8)
        let vowels: Set<UInt8> = [97, 101, 105, 111, 117, 118]
        guard (5...24).contains(letters.count), letters.allSatisfy({ (97...122).contains($0) }),
              letters.filter(vowels.contains).count >= 2, exact[raw] == nil, short[raw] == nil,
              prefix[raw] == nil else { return nil }

        // An n/ng mix-up can affect two syllables in the same word.
        let nasalEnds = letters.indices.dropFirst().filter { letters[$0] == 110 && vowels.contains(letters[$0 - 1]) }
        func toggleNasalEnd(in code: inout [UInt8], at index: Int) {
            let following = index + 1
            if following < code.count, code[following] == 103 {
                code.remove(at: following)
            } else {
                code.insert(103, at: following)
            }
        }

        var nasalVariants: [String: Double] = [:]
        for index in nasalEnds {
            var variant = letters
            toggleNasalEnd(in: &variant, at: index)
            nasalVariants[String(decoding: variant, as: UTF8.self)] = 0
        }
        for (position, first) in nasalEnds.enumerated() {
            for second in nasalEnds.dropFirst(position + 1) {
                var variant = letters
                toggleNasalEnd(in: &variant, at: second)
                toggleNasalEnd(in: &variant, at: first)
                let spelling = String(decoding: variant, as: UTF8.self)
                if nasalVariants[spelling] == nil { nasalVariants[spelling] = 0.5 }
            }
        }
        if let hint = bestSpelling(among: nasalVariants) { return hint }

        // A duplicated vowel can be read as another syllable, as in xie xie e.
        if spellsSyllables(letters) {
            var repeatedVowelVariants: [String: Double] = [:]
            for index in letters.indices.dropFirst()
                where letters[index] == letters[index - 1] && vowels.contains(letters[index]) {
                var variant = letters
                variant.remove(at: index)
                repeatedVowelVariants[String(decoding: variant, as: UTF8.self)] = 0
            }
            return bestSpelling(among: repeatedVowelVariants)
        }

        var keyboardVariants: [String: Double] = [:]
        for index in letters.indices {
            var variant = letters
            variant.remove(at: index)
            keyboardVariants[String(decoding: variant, as: UTF8.self)] = 0
            if index + 1 < letters.count, letters[index] != letters[index + 1] {
                variant = letters
                variant.swapAt(index, index + 1)
                keyboardVariants[String(decoding: variant, as: UTF8.self)] = 0
            }
            variant = letters
            for replacement in UInt8(97)...UInt8(122) where replacement != letters[index] {
                variant[index] = replacement
                keyboardVariants[String(decoding: variant, as: UTF8.self)] = 0
            }
        }
        for index in 0...letters.count {
            var variant = letters
            variant.insert(97, at: index)
            for insertion in UInt8(97)...UInt8(122) {
                variant[index] = insertion
                keyboardVariants[String(decoding: variant, as: UTF8.self)] = 0
            }
        }
        return bestSpelling(among: keyboardVariants)
    }

    private func bestSpelling(among variants: [String: Double]) -> SpellingSuggestion? {
        let matches = variants.compactMap { spelling, penalty -> (Lexeme, Double)? in
            guard let entry = exact[spelling]?.first(where: {
                $0.value >= 6 && $0.initials.count >= 2 && TailEdit.isHan($0.text)
            }) else { return nil }
            return (entry, entry.value - penalty)
        }.sorted { $0.1 > $1.1 }
        guard let (entry, score) = matches.first,
              matches.count == 1 || score - matches[1].1 >= 0.45 else { return nil }
        return SpellingSuggestion(spelling: entry.code, text: entry.text)
    }

    private func spellsSyllables(_ letters: [UInt8]) -> Bool {
        var reachable = Array(repeating: false, count: letters.count + 1)
        reachable[0] = true
        for start in letters.indices where reachable[start] {
            let endLimit = min(start + longestSyllable, letters.count)
            for end in (start + 1)..<(endLimit + 1) {
                let syllable = String(decoding: letters[start..<end], as: UTF8.self)
                if charactersBySyllable[syllable] != nil { reachable[end] = true }
            }
        }
        return reachable[letters.count]
    }

    func suggestions(for raw: String, previous: String?, store: WordStore, profile: String, personal: Bool, at time: Double) -> [Candidate] {
        let input = PinyinInput(raw)
        guard !input.letters.isEmpty else { return [] }
        let code = String(decoding: input.letters, as: UTF8.self)
        let explicit = !input.boundaries.isEmpty
        let entries = exact[code, default: []].filter({ $0.matches(raw) })
        let completions = prefix[code, default: []].filter { $0.matches(raw) }
        let nearCompletion = completions.contains { $0.code.count - code.count <= 2 }
        var scores = [String: Candidate]()
        let learned = store.words(matching: raw, profile: profile).filter { personal || $0.custom }
        var learnedScores = Dictionary(uniqueKeysWithValues: learned.map { ($0.text, $0.boost(at: time)) })
        var configuredPriority = Dictionary(uniqueKeysWithValues: learned.filter(\.custom).map { ($0.text, 2) })
        if !input.boundaries.contains(input.letters.count) {
            let exactTexts = Set(entries.map(\.text))
            for word in store.configuredWords(profile: profile, maximumLength: input.letters.count) {
                let matches = dictionaryWords.contains(word.text) ? exactTexts.contains(word.text)
                    : matchesCharacterReadings(word.text, input: input)
                guard matches else { continue }
                configuredPriority[word.text] = max(1, configuredPriority[word.text, default: 0])
                learnedScores[word.text] = max(word.boost(at: time), learnedScores[word.text, default: 0])
            }
        }
        if personal && explicit {
            for word in store.words(matching: code, profile: profile)
                where word.joins >= 2 && fullySpells(word.text, as: raw) {
                learnedScores[word.text] = max(word.boost(at: time), learnedScores[word.text, default: 0])
            }
        }
        let contextual = continuationScores(after: previous, store: store, profile: profile, personal: personal, at: time)

        func offer(_ text: String, _ base: Double, contextualText: String? = nil) {
            let memory = learnedScores[text] ?? 0
            let context = contextual[contextualText ?? text] ?? 0
            let score = base + memory + context
            if scores[text].map({ $0.score >= score }) != true {
                scores[text] = Candidate(text: text, score: score, personal: memory > 0)
            }
        }

        if !raw.hasSuffix("'") {
            for entry in entries { offer(entry.text, entry.value + 4.0) }
            let initialMatches = input.boundaries.contains(0) ? [] : short[code, default: []]
            for entry in initialMatches.prefix(45) {
                offer(entry.text, entry.value + (entries.isEmpty ? 2.0 : -1.0))
            }
            if code.count > 2 {
                let fullPinyin = composed(input, allowingInitials: false)
                let usesInitials = fullPinyin.isEmpty && entries.isEmpty
                let hasCloseMatch = nearCompletion || (usesInitials && !initialMatches.isEmpty)
                let sentenceBase = entries.isEmpty && !hasCloseMatch ? 2.8 : 0
                let phrases = usesInitials ? composed(input, allowingInitials: true) : fullPinyin
                for phrase in phrases {
                    offer(phrase.text, phrase.score + sentenceBase, contextualText: phrase.first)
                }
            }
        }
        for entry in completions {
            let distance = Double(entry.code.count - code.count)
            let adjustment = entries.isEmpty && distance <= 2 ? 1.6 : -0.7
            offer(entry.text, entry.value + adjustment - min(3, distance * 0.5))
        }
        for text in learnedScores.keys where scores[text] == nil {
            offer(text, 7)
        }
        return Array(scores.values.sorted { lhs, rhs in
            let left = configuredPriority[lhs.text, default: 0]
            let right = configuredPriority[rhs.text, default: 0]
            return left == right ? Self.ranksFirst(lhs, rhs) : left > right
        }.prefix(35))
    }

    func fullySpells(_ text: String, as raw: String) -> Bool {
        let input = PinyinInput(raw)
        guard !input.letters.isEmpty, !input.boundaries.contains(input.letters.count) else { return false }
        if dictionaryWords.contains(text) {
            let code = String(decoding: input.letters, as: UTF8.self)
            return exact[code, default: []].contains { $0.text == text && $0.matches(raw) }
        }
        return matchesCharacterReadings(text, input: input)
    }

    private func matchesCharacterReadings(_ text: String, input: PinyinInput) -> Bool {
        var ends = Set([0])
        for character in text {
            guard let readings = syllablesByCharacter[character] else { return false }
            var next = Set<Int>()
            for start in ends {
                let limit = input.boundaries.filter { $0 > start }.min() ?? input.letters.count
                for reading in readings {
                    let end = start + reading.count
                    if end <= limit, input.letters[start..<end].elementsEqual(reading) {
                        next.insert(end)
                    }
                }
            }
            guard !next.isEmpty else { return false }
            ends = next
        }
        return ends.contains(input.letters.count)
    }

    private static func ranksFirst(_ lhs: Candidate, _ rhs: Candidate) -> Bool {
        lhs.score == rhs.score ? lhs.text < rhs.text : lhs.score > rhs.score
    }

    private func continuationScores(after previous: String?, store: WordStore, profile: String, personal: Bool, at time: Double) -> [String: Double] {
        guard let previous else { return [:] }
        var scores = byBeginning[previous] ?? [:]
        let known = Self.association[previous] ?? Self.association[String(previous.suffix(2))] ?? []
        for (index, text) in known.enumerated() {
            scores[text] = 5.3 - 0.6 * Double(index)
        }
        if personal {
            for word in store.following(previous, profile: profile) {
                scores[word.text] = (scores[word.text] ?? 0) + word.boost(at: time) + 1.6
            }
        }
        return scores
    }

    func nextWords(after previous: String?, store: WordStore, profile: String, personal: Bool, at time: Double) -> [Candidate] {
        guard let previous else { return [] }
        let learned = personal ? Set(store.following(previous, profile: profile).map(\.text)) : []
        return continuationScores(after: previous, store: store, profile: profile, personal: personal, at: time)
            .map { Candidate(text: $0.key, score: $0.value, personal: learned.contains($0.key)) }
            .sorted(by: Self.ranksFirst)
    }

    private struct CharacterPath {
        let reading: String
        let end: Int
        let penalty: Int
        let words: [Lexeme]
    }

    private func characterPaths(_ input: PinyinInput, allowingInitials: Bool) -> [CharacterPath] {
        guard !input.letters.isEmpty, longestSyllable > 0,
              !input.boundaries.contains(0), !input.boundaries.contains(input.letters.count) else { return [] }
        let count = input.letters.count
        var scores = Array(repeating: Int.max, count: count + 1)
        scores[count] = 0
        var first: [CharacterPath] = []
        for start in (0..<count).reversed() {
            let boundary = input.boundaries.filter { $0 > start }.min() ?? count
            for end in (start + 1)...min(boundary, start + longestSyllable) where scores[end] != Int.max {
                let reading = String(decoding: input.letters[start..<end], as: UTF8.self)
                if let words = charactersBySyllable[reading] {
                    let penalty = scores[end] + 1
                    scores[start] = min(scores[start], penalty)
                    if start == 0 { first.append(CharacterPath(reading: reading, end: end, penalty: penalty, words: words)) }
                }
                if allowingInitials && end == start + 1, let words = charactersByInitial[reading] {
                    let penalty = scores[end] + 5
                    scores[start] = min(scores[start], penalty)
                    if start == 0 { first.append(CharacterPath(reading: reading, end: end, penalty: penalty, words: words)) }
                }
            }
        }
        return first
    }

    func supportsCharacterSelection(_ raw: String) -> Bool {
        let input = PinyinInput(raw)
        return !characterPaths(input, allowingInitials: false).isEmpty ||
            !characterPaths(input, allowingInitials: true).isEmpty
    }

    func characterCandidates(for raw: String, previous: String?, store: WordStore, profile: String, personal: Bool, at time: Double) -> [Candidate] {
        let input = PinyinInput(raw)
        let full = characterPaths(input, allowingInitials: false)
        let paths = full.isEmpty ? characterPaths(input, allowingInitials: true) : full
        guard let bestPenalty = paths.map(\.penalty).min() else { return [] }
        let context = continuationScores(after: previous, store: store, profile: profile, personal: personal, at: time)
        var best: [String: Candidate] = [:]

        for path in paths {
            let words = store.words(matching: path.reading, profile: profile).filter { personal || $0.custom }
            let memory = Dictionary(uniqueKeysWithValues: words.map { ($0.text, $0.boost(at: time)) })
            let suffix = input.letters.indices.dropFirst(path.end).flatMap { offset in
                input.boundaries.contains(offset) && offset != path.end
                    ? [UInt8(39), input.letters[offset]] : [input.letters[offset]]
            }
            let step = Candidate.CharacterStep(reading: path.reading, remaining: String(decoding: suffix, as: UTF8.self))
            for word in path.words {
                let preference = memory[word.text] ?? 0
                let score = word.value + preference + (context[word.text] ?? 0) - 2 * Double(path.penalty - bestPenalty)
                let option = Candidate(text: word.text, score: score, personal: preference > 0, characterStep: step)
                if best[option.id].map({ $0.score >= score }) != true {
                    best[option.id] = option
                }
            }
        }
        return best.values.sorted {
            if $0.score != $1.score { return $0.score > $1.score }
            return $0.id < $1.id
        }
    }

    private struct CharacterPair: Hashable {
        let first: Unicode.Scalar
        let second: Unicode.Scalar
    }

    private static let pairScoreCenter = 1.2

    private static func prepareCharacterPairScores(from entries: [Lexeme]) -> [CharacterPair: Double] {
        var counts: [CharacterPair: Double] = [:]
        let hanWords = entries.filter { $0.firstHan != nil && $0.text.unicodeScalars.count > 1 }
        for word in hanWords {
            let scalars = word.text.unicodeScalars
            // Cap the source weights so one very common entry does not dominate its pair.
            let weight = exp(min(word.value, 8.2) / 1.72)
            for (first, second) in zip(scalars, scalars.dropFirst()) {
                counts[CharacterPair(first: first, second: second), default: 0] += weight
            }
        }
        let scores = counts.mapValues { min(2.8, 1.85 * log1p($0 / 72)) }
        for word in hanWords {
            let scalars = word.text.unicodeScalars
            word.internalPairScore = zip(scalars, scalars.dropFirst()).reduce(into: 0.0) { total, pair in
                let key = CharacterPair(first: pair.0, second: pair.1)
                total += scores[key, default: 0] - pairScoreCenter
            }
        }
        return scores
    }

    private struct Sentence {
        let text: String
        let first: String
        let last: String
        let lastHan: Unicode.Scalar?
        let sum: Double
        let parts: Int
        let weight: Double
        let joinPenalty: Double
        var score: Double { sum / max(1, weight) - joinPenalty * Double(max(0, parts - 1)) }
    }

    private func composed(_ input: PinyinInput, allowingInitials: Bool) -> [Sentence] {
        let letters = input.letters
        let boundaries = input.boundaries
        let joinPenalty = allowingInitials ? 1.2 : 1.42
        var paths = Array(repeating: [Sentence](), count: letters.count + 1)
        paths[0] = [Sentence(text: "", first: "", last: "", lastHan: nil, sum: 0, parts: 0,
                             weight: 0, joinPenalty: joinPenalty)]
        for start in 0..<letters.count where !paths[start].isEmpty {
            let heads = paths[start].sorted { $0.score > $1.score }.prefix(7)
            for end in (start + 1)...min(letters.count, start + 24) {
                if start == 0, end == letters.count { continue }
                let key = String(decoding: letters[start..<end], as: UTF8.self)
                let exactWords = exact[key, default: []]
                let initialWords = allowingInitials ? short[key, default: []] : []
                guard !exactWords.isEmpty || !initialWords.isEmpty else { continue }
                let segment = boundaries.isEmpty ? key : String(decoding: (start..<end).flatMap { offset in
                    boundaries.contains(offset) && offset != start ? [UInt8(39), letters[offset]] : [letters[offset]]
                }, as: UTF8.self)
                let matchingFullWords = exactWords.filter { $0.matches(segment) }
                var next = paths[end]
                for head in heads {
                    let linked = Self.association[head.last] ?? []
                    for (words, limit, penalty) in [(matchingFullWords, 4, 0.0), (initialWords, 10, 1.5)] {
                        let options = linked.isEmpty ? Array(words.prefix(limit)) : words.enumerated().compactMap {
                            index, word in index < limit || linked.contains(word.text) ? word : nil
                        }
                        for word in options {
                            // Give recognizable multi-syllable words more weight in full-pinyin sentences.
                            let wordWeight = allowingInitials ? 1 : 1 + 0.52 * Double(word.syllableCount - 1)
                            let continuation = allowingInitials ? 0 : (byBeginning[head.last]?[word.text] ?? 0)
                            var bonus = linked.contains(word.text) ? 3.0 : continuation
                            if !allowingInitials {
                                bonus += word.internalPairScore
                                if let first = head.lastHan, let second = word.firstHan {
                                    let pair = CharacterPair(first: first, second: second)
                                    bonus += characterPairScores[pair, default: 0] - Self.pairScoreCenter
                                }
                            }
                            next.append(Sentence(text: head.text + word.text,
                                                 first: head.first.isEmpty ? word.text : head.first,
                                                 last: word.text, lastHan: word.lastHan,
                                                 sum: head.sum + wordWeight * (word.value - penalty) + bonus,
                                                 parts: head.parts + 1, weight: head.weight + wordWeight,
                                                 joinPenalty: joinPenalty))
                        }
                    }
                }
                next.sort { lhs, rhs in lhs.score == rhs.score ? lhs.text < rhs.text : lhs.score > rhs.score }
                var seen = Set<String>()
                var unique: [Sentence] = []
                for phrase in next where seen.insert(phrase.text).inserted {
                    unique.append(phrase)
                    if unique.count == 12 { break }
                }
                paths[end] = unique
            }
        }
        return paths[letters.count]
    }
}

private struct TailEdit {
    let input: String
    let text: String
    let previous: String?
    let profile: String
    let started: TimeInterval
    let phraseParts: [PhraseEntry]
    var endPosition: Int?
    var removed = 0

    var expectedPosition: Int? {
        endPosition.map { $0 - text.suffix(removed).utf16.count }
    }

    var isRecent: Bool { ProcessInfo.processInfo.systemUptime - started <= 15 }

    static func isHan(_ text: String) -> Bool {
        !text.isEmpty && text.unicodeScalars.allSatisfy {
            (0x3400...0x4DBF).contains($0.value) || (0x4E00...0x9FFF).contains($0.value) ||
            (0x20000...0x323AF).contains($0.value)
        }
    }

    func correctedText(spelling: String, replacement: String) -> String? {
        let originalCode = input.filter { $0 != "'" }
        let replacementCode = spelling.filter { $0 != "'" }
        guard isRecent, removed > 0, !replacementCode.isEmpty, replacementCode.count < originalCode.count,
              originalCode.hasSuffix(replacementCode), Self.isHan(replacement), replacement.count == removed else { return nil }
        let combined = String(text.dropLast(removed)) + replacement
        return combined == text ? nil : combined
    }
}

private struct CharacterSelection {
    struct Confirmed {
        let text: String
        let previousRemaining: String
    }
    var remaining: String
    var confirmed: [Confirmed] = []

    var prefix: String { confirmed.map(\.text).joined() }
}

final class Composition {
    private let engine: PinyinEngine
    private let store: WordStore
    private let pageSize = 5
    private let usesDiagnostics: Bool
    private var sample: DiagnosticSample?
    private var characterSelection: CharacterSelection?
    private var dismissedSpellings = Set<String>()
    private var tailEdit: TailEdit?
    private var entryStarted: TimeInterval = 0
    private var lastCommit: (text: String, time: Double, profile: String)?
    private(set) var raw = ""
    private(set) var candidates: [Candidate] = []
    private(set) var spellingSuggestion: SpellingSuggestion?
    private(set) var selected = 0
    private var profile = ""

    init(engine: PinyinEngine, store: WordStore, usesDiagnostics: Bool = false) {
        self.engine = engine
        self.store = store
        self.usesDiagnostics = usesDiagnostics
    }

    var isActive: Bool { !raw.isEmpty }
    var choosingCharacters: Bool { characterSelection != nil }
    var canEnterCharacterSelection: Bool { isActive && !choosingCharacters && engine.supportsCharacterSelection(raw) }
    var markedText: String { characterSelection.map { $0.prefix + $0.remaining } ?? raw }
    var markedPrefixLength: Int { characterSelection?.prefix.utf16.count ?? 0 }
    var selectionLabel: String {
        guard let selection = characterSelection else { return raw }
        return selection.prefix.isEmpty ? selection.remaining : selection.prefix + " · " + selection.remaining
    }
    var selectionInPage: Int { selected % pageSize }
    var page: Int { selected / pageSize }
    var pageCount: Int { max(1, (candidates.count + pageSize - 1) / pageSize) }
    var visible: [Candidate] { Array(candidates.dropFirst(page * pageSize).prefix(pageSize)) }
    var waitsForTailPosition: Bool { tailEdit != nil && tailEdit?.endPosition == nil }
    var shouldCheckPreviousCaret: Bool { !isActive && tailEdit != nil }

    func setTailPosition(_ selection: NSRange) {
        guard waitsForTailPosition else { return }
        guard selection.location != NSNotFound, selection.length == 0 else { tailEdit = nil; return }
        tailEdit?.endPosition = selection.location
    }

    func checkTailPosition(_ selection: NSRange) {
        guard let edit = tailEdit else { return }
        if selection.location != edit.expectedPosition || selection.length != 0 { tailEdit = nil }
    }

    func resetTailEdit() { tailEdit = nil }

    func noteTailBackspace() {
        guard let edit = tailEdit, edit.isRecent, edit.removed + 1 < edit.text.count else {
            cancel(resetContext: true)
            return
        }
        tailEdit?.removed += 1
        lastCommit = nil
        candidates = []
        selected = 0
    }

    func append(_ letter: String) {
        guard raw.count < 64, !(letter == "'" && (raw.isEmpty || raw.hasSuffix("'"))) else { return }
        characterSelection = nil
        if raw.isEmpty {
            profile = store.profile
            entryStarted = ProcessInfo.processInfo.systemUptime
            if tailEdit?.profile != profile || tailEdit?.isRecent != true { tailEdit = nil }
            if usesDiagnostics, let token = store.diagnosticToken() {
                sample = DiagnosticSample(token: token, lastKeyTime: ProcessInfo.processInfo.systemUptime)
            }
        }
        sample?.lastKeyTime = ProcessInfo.processInfo.systemUptime
        raw += letter
        refresh()
    }

    func deleteLast() {
        guard !raw.isEmpty else { return }
        sample?.edited = true
        sample?.lastKeyTime = ProcessInfo.processInfo.systemUptime
        if var selection = characterSelection {
            if let last = selection.confirmed.popLast() {
                selection.remaining = last.previousRemaining
                characterSelection = selection
                refresh()
                return
            }
            characterSelection = nil
        }
        if raw.count == 1 {
            completeDiagnostic(.cancelled)
            tailEdit = nil
        }
        raw.removeLast()
        if raw.isEmpty {
            candidates = []
            selected = 0
            spellingSuggestion = nil
            dismissedSpellings.removeAll()
        } else {
            refresh()
        }
    }

    func cancel(resetContext: Bool = false, outcome: DiagnosticOutcome? = .interrupted) {
        if let outcome { completeDiagnostic(outcome) }
        sample = nil
        characterSelection = nil
        tailEdit = nil
        if resetContext { lastCommit = nil }
        raw = ""
        candidates = []
        selected = 0
        spellingSuggestion = nil
        dismissedSpellings.removeAll()
    }

    func refresh() {
        selected = 0
        spellingSuggestion = nil
        let time = Date().timeIntervalSince1970
        let previous = recent(at: time)
        let personal = store.learning(profile)
        if let selection = characterSelection {
            candidates = characterChoices(for: selection)
        } else if isActive {
            candidates = engine.suggestions(for: raw, previous: previous, store: store, profile: profile, personal: personal, at: time)
            if !dismissedSpellings.contains(raw), !candidates.contains(where: \.personal) {
                spellingSuggestion = engine.spellingSuggestion(for: raw)
            }
        } else {
            dismissedSpellings.removeAll()
            candidates = engine.nextWords(after: previous, store: store, profile: profile, personal: personal, at: time)
        }
    }

    func respondToSpelling(_ hint: SpellingSuggestion, accept: Bool) -> KeyResult {
        guard spellingSuggestion == hint else { return .redraw }
        if accept {
            raw = hint.spelling
            sample?.edited = true
            refresh()
        } else {
            dismissedSpellings.insert(raw)
            spellingSuggestion = nil
        }
        return .redraw
    }

    func move(_ offset: Int) {
        let previous = page
        selected = max(0, min(candidates.count - 1, selected + offset))
        if page != previous { sample?.paged = true }
    }

    func movePage(_ offset: Int) {
        let previous = page
        if offset > 0, page == pageCount - 1, !choosingCharacters, enterCharacterSelection() {
            sample?.paged = true
            return
        }
        selected = min(max(0, page + offset), pageCount - 1) * pageSize
        if page != previous { sample?.paged = true }
    }

    private func characterChoices(for selection: CharacterSelection) -> [Candidate] {
        let time = Date().timeIntervalSince1970
        let previous = selection.confirmed.last?.text ?? recent(at: time)
        return engine.characterCandidates(for: selection.remaining, previous: previous,
                                           store: store, profile: profile, personal: store.learning(profile), at: time)
    }

    @discardableResult
    func enterCharacterSelection() -> Bool {
        guard isActive, !choosingCharacters else { return false }
        let state = CharacterSelection(remaining: raw)
        let choices = characterChoices(for: state)
        guard !choices.isEmpty else { return false }
        characterSelection = state
        candidates = choices
        selected = 0
        spellingSuggestion = nil
        return true
    }

    func selectCharacter(_ candidate: Candidate) -> KeyResult {
        guard var selection = characterSelection, let step = candidate.characterStep,
              candidates.contains(where: { $0.id == candidate.id }) else { return .redraw }
        selection.confirmed.append(.init(text: candidate.text, previousRemaining: selection.remaining))
        selection.remaining = step.remaining
        if selection.remaining.isEmpty {
            let combined = Candidate(text: selection.prefix, score: candidate.score, personal: candidate.personal)
            let index = candidates.firstIndex(where: { $0.id == candidate.id })
            let result = pick(combined, selectedByCharacter: true, diagnosticIndex: index)
            return KeyResult(handled: true, text: result.text, saved: result.saved)
        }
        characterSelection = selection
        refresh()
        return .redraw
    }

    private func completeDiagnostic(_ outcome: DiagnosticOutcome, timed: Bool = false) {
        guard let sample else { return }
        self.sample = nil
        let delay = timed ? ProcessInfo.processInfo.systemUptime - sample.lastKeyTime : nil
        try? store.addDiagnostic(token: sample.token, outcome: outcome, edited: sample.edited, paged: sample.paged, delay: delay)
    }

    func candidate(index: Int? = nil) -> Candidate? {
        let position = index.map { page * pageSize + $0 } ?? selected
        return candidates.indices.contains(position) ? candidates[position] : nil
    }

    private func recent(at time: Double) -> String? {
        guard let lastCommit, lastCommit.profile == profile,
              time - lastCommit.time <= 75 else { return nil }
        return lastCommit.text
    }

    func seedContext(_ text: String) {
        lastCommit = (text, Date().timeIntervalSince1970, profile)
    }

    private func consecutiveParts(with text: String, after edit: TailEdit?) -> [PhraseEntry] {
        guard isActive, text.count <= 6, TailEdit.isHan(text), engine.fullySpells(text, as: raw),
              let part = try? PhraseEntry(input: raw.filter({ $0 != "'" }), text: text) else { return [] }
        guard let edit, edit.endPosition != nil, edit.removed == 0, entryStarted - edit.started <= 8 else { return [part] }
        return Array(edit.phraseParts.suffix(2)) + [part]
    }

    private func joinedPhrases(from parts: [PhraseEntry]) -> [PhraseEntry] {
        guard parts.count >= 2 else { return [] }
        return (2...parts.count).compactMap { length in
            let suffix = parts.suffix(length)
            let text = suffix.map(\.text).joined()
            guard text.count <= 6 else { return nil }
            return try? PhraseEntry(input: suffix.map(\.input).joined(), text: text)
        }
    }

    func pick(_ candidate: Candidate, withPunctuation: Bool = false, selectedByCharacter: Bool = false,
              diagnosticIndex: Int? = nil) -> (text: String, saved: Bool) {
        let time = Date().timeIntervalSince1970
        var saved = true
        var committed = candidate.text
        let previous = recent(at: time)
        let existingEdit = tailEdit
        tailEdit = nil
        if withPunctuation {
            completeDiagnostic(.punctuation)
        } else {
            if isActive, let index = diagnosticIndex ?? candidates.firstIndex(where: { $0.id == candidate.id }) {
                switch index {
                case 0: completeDiagnostic(.first, timed: true)
                case 1..<pageSize: completeDiagnostic(.samePage, timed: true)
                default: completeDiagnostic(.laterPage, timed: true)
                }
            } else if !isActive, usesDiagnostics, let token = store.diagnosticToken(at: time) {
                try? store.addDiagnostic(token: token, outcome: .continuation, at: time)
            }
            do {
                let canLearn = store.learning(profile)
                let parts = canLearn ? consecutiveParts(with: candidate.text, after: existingEdit) : []
                try store.record(input: raw, text: candidate.text, previous: previous, profile: profile,
                                 joins: joinedPhrases(from: parts), selectedByCharacter: selectedByCharacter, at: time)
                if let edit = existingEdit, let corrected = edit.correctedText(spelling: raw, replacement: candidate.text) {
                    try store.recordCorrection(input: edit.input, wrong: edit.text, corrected: corrected,
                                               previous: edit.previous, profile: profile, at: time)
                    committed = corrected
                } else if canLearn, isActive, TailEdit.isHan(candidate.text), candidate.text.count > 1 || !parts.isEmpty {
                    tailEdit = TailEdit(input: raw, text: candidate.text, previous: previous, profile: profile,
                                        started: ProcessInfo.processInfo.systemUptime, phraseParts: parts)
                }
            } catch {
                saved = false
            }
        }
        lastCommit = (committed, time, profile)
        characterSelection = nil
        raw = ""
        selected = 0
        candidates = []
        spellingSuggestion = nil
        dismissedSpellings.removeAll()
        if !withPunctuation { refresh() }
        return (candidate.text, saved)
    }
}
