import AppKit
import Foundation

@main
struct Acceptance {
    static func main() throws {
        let arguments = CommandLine.arguments
        let lexicon = URL(fileURLWithPath: arguments[1])
        let path = arguments[2]
        let start = Date()
        let supplement = URL(fileURLWithPath: arguments[3])
        let industry = URL(fileURLWithPath: arguments[4])
        let engine = try PinyinEngine(contents: lexicon, supplement: supplement, industry: industry)
        let loadTime = Date().timeIntervalSince(start)
        let store = try WordStore(path: path)
        let profile = store.profile
        let time = Date().timeIntervalSince1970

        func rank(_ input: String, after previous: String? = nil, profile: String = profile,
                  personal: Bool = true, using database: WordStore = store) -> [String] {
            engine.suggestions(for: input, previous: previous, store: database, profile: profile, personal: personal, at: time).map(\.text)
        }
        func equal<T: Equatable>(_ observed: T, _ expected: T, _ label: String) {
            guard observed == expected else {
                fputs("FAIL \(label) — observed \(observed), expected \(expected)\n", stderr)
                exit(1)
            }
            print("PASS \(label)")
        }

        func release(_ tag: String, draft: Bool = false, state: String = "uploaded",
                     host: String = "github.com", withPackage: Bool = true) -> [String: Any] {
            let name = "Shunshou-Pinyin-\(tag.dropFirst())-macOS.pkg"
            let assets: [[String: Any]] = withPackage ? [[
                "name": name, "state": state, "size": 123,
                "browser_download_url": "https://\(host)/MichaelHong/shunshou-pinyin/releases/download/\(tag)/\(name)"
            ]] : []
            return ["tag_name": tag, "draft": draft, "published_at": "2026-12-08T09:02:49Z",
                    "prerelease": true, "assets": assets]
        }
        let releaseFeed = try JSONSerialization.data(withJSONObject: [
            release("v0.2.18"), release("v0.2.100"), release("v0.2.19"), release("v0.3.0", draft: true),
            release("v0.3.1", state: "new"), release("v0.3.2", withPackage: false),
            release("v0.3.3", host: "example.com"), release("v0.3.4-invalid")
        ])
        let newer = try ReleaseUpdate.newest(in: releaseFeed, after: ReleaseVersion("0.2.18")!)
        equal(newer?.version.description, "0.2.100", "updates pick the newest published macOS package by numeric version")
        equal(newer?.page.absoluteString, "https://github.com/MichaelHong/shunshou-pinyin/releases/tag/v0.2.100",
              "release notes link opens the official release page")
        equal(newer?.packageURL.absoluteString,
              "https://github.com/MichaelHong/shunshou-pinyin/releases/download/v0.2.100/Shunshou-Pinyin-0.2.100-macOS.pkg",
              "download action points directly at the verified package asset")
        equal(try ReleaseUpdate.newest(in: releaseFeed, after: ReleaseVersion("0.2.100")!), nil,
              "same and older builds do not produce an update")
        equal([ReleaseVersion("v0.02.18"), ReleaseVersion("v0.2.18-rc.1"), ReleaseVersion("0.2.18.1")].allSatisfy { $0 == nil },
              true, "malformed release tags do not match a published package")

        equal(engine.entryCount >= 252_000, true, "general and ecommerce lexicons load together")
        equal(store.words(matching: "seed", profile: profile).first?.text,
              "既有短语", "upgrading preserves old custom words")
        equal(store.words(matching: "seed", profile: profile).first?.corrections, 0, "upgrade initializes correction count")
        let baseline = rank("huibao")
        print("huibao before: \(baseline.prefix(5).joined(separator: " / "))")
        equal(baseline.first, "回报", "clean profile baseline")
        equal(rank("nihao").first, "你好", "whole-word pinyin")
        equal(rank("nh").prefix(5).contains("你好"), true, "initials")
        equal(rank("niha").prefix(5).contains("你好"), true, "prefix completion")
        equal(rank("xi'an").prefix(5).contains("西安"), true, "apostrophe segmentation")
        equal(rank("shuru").prefix(5).contains("输入"), true, "full pinyin")
        equal(rank("yiqi").first, "一起", "default homophone")
        equal(rank("yiqi", after: "检测").first, "仪器", "context reranks homophones")
        equal(rank("yiqi", after: "我们").first, "一起", "different context")
        equal(rank("daxuekaoshi").first, "大学考试", "full pinyin keeps the established word 考试 together")
        equal(rank("wocanjialedaxuekaoshi").first, "我参加了大学考试", "the same phrase works within a complete sentence")
        equal(rank("womenkaozijiwanchengrenwu").first, "我们靠自己完成任务", "靠 still ranks first in a natural phrase")
        equal(rank("qingbafapiaofageiwo").first, "请把发票发给我", "a plausible sentence beats homophones of 把")
        equal(rank("womenqugongyuansanbu").first, "我们去公园散步", "multiword pinyin keeps 去公园 and 散步")
        equal(rank("qingwanshanshouhuodizhi").first, "请完善收货地址", "shipping context reads 收货地址 correctly")
        equal(rank("wojintianyaokaigongzuohui").isEmpty, false, "multiword composition")
        equal(rank("xiaoshoubaogao").first, "销售报告", "sales report is first with full pinyin")
        for input in ["xsbg", "xsbaogao", "xiaoshoubg", "xs'bg"] {
            equal(rank(input).first, "销售报告", "sales report is first with \(input)")
        }
        equal(rank("kucunyujing").prefix(5).contains("库存预警"), true, "missing stock warning becomes a full-pinyin candidate")
        equal(rank("kcyj").prefix(5).contains("库存预警"), true, "missing stock warning becomes an initial candidate")
        equal(rank("khfk").prefix(5).contains("客户反馈"), true, "initial composition covers customer feedback")
        equal(rank("gzzb").prefix(5).contains("工作周报"), true, "initial composition covers weekly work reports")
        equal(rank("ndgzzj").prefix(5).contains("年度工作总结"), true, "six initial keys offer a complete phrase")
        equal(rank("shujukeshihua").first, "数据可视化", "new data terminology is available by full pinyin")
        equal(rank("dlfx").first, "定量分析", "a new dictionary phrase ranks above guessed initial compositions")
        equal(rank("gysbjd").first, "供应商报价单", "new business phrases work with five initials")
        equal(rank("dthclx").first, "地铁换乘路线", "new everyday phrases work with six initials")
        equal(rank("zhaq").prefix(5).contains("账号安全"), true, "a related new spelling is visible on the first page")
        let commerceExamples = [
            ("商品拒批", "shangpinjupi", "spjp"),
            ("订单未履行", "dingdanweilvxing", "ddwlx"),
            ("海外仓调拨", "haiwaicangdiaobo", "hwcdb"),
            ("广告创意复盘", "guanggaochuangyifupan", "ggcyfp"),
            ("支付渠道对账", "zhifuqudaoduizhang", "zfqddz"),
            ("出货质检报告", "chuhuozhijianbaogao", "chzjbg"),
            ("素材交付规范", "sucaijiaofuguifan", "scjfgf"),
            ("月度结账转化率", "yuedujiezhangzhuanhualv", "ydjzzhl"),
            ("蓝宝石表镜", "lanbaoshibiaojing", "lbsbj")
        ]
        for (text, spelling, initials) in commerceExamples {
            equal(rank(spelling).prefix(5).contains(text), true, "commerce full pinyin puts \(text) on the first page")
            equal(rank(initials).prefix(5).contains(text), true, "commerce initials put \(text) on the first page")
        }
        let priorityCommercePhrases = [
            ("请提供订单号", "qingtigongdingdanhao", "qtgddh"),
            ("清关资料补交", "qingguanziliaobujiao", "qgzlbj"),
            ("搜索词报告", "sousuocibaogao", "sscbg"),
            ("商品变体批量编辑", "shangpinbiantipiliangbianji", "spbtplbj"),
            ("多市场独立定价", "duoshichangdulidingjia", "dscdldj"),
            ("按订单分摊运费", "andingdanfentanyunfei", "addftyf"),
            ("退款冲减净销售额", "tuikuanchongjianjingxiaoshoue", "tkcjjxse"),
            ("月度经营复盘", "yuedujingyingfupan", "ydjyfp")
        ]
        for (text, spelling, initials) in priorityCommercePhrases {
            equal(rank(spelling).first, text, "new business phrase \(text) is first with full pinyin")
            equal(rank(initials).first, text, "new business phrase \(text) is first with initials")
        }
        for input in ["fahuoriqi", "fhrq", "fhriqi", "fahuo'riqi"] {
            equal(rank(input).first, "发货日期", "shipping date is first with \(input)")
        }
        let logisticsStore = try WordStore(path: ":memory:")
        try logisticsStore.record(input: "fahuoriqi", text: "发或日期", previous: nil, profile: logisticsStore.profile, at: time)
        equal(rank("fahuoriqi", profile: logisticsStore.profile, using: logisticsStore).first,
              "发货日期", "shipping date stays first after one selection of the previous guess")
        equal(rank("yujifahuoriqi").first, "预计发货日期", "expected shipping date is a whole-word candidate")
        equal(rank("yjsdrq").first, "预计送达日期", "delivery date is available by initials")
        equal(rank("ckrq").first, "出库日期", "warehouse release date is available by initials")
        let shippingContinuations = engine.nextWords(after: "发货", store: store, profile: profile, personal: false, at: time)
        equal(shippingContinuations.prefix(5).contains { $0.text == "日期" }, true, "日期 is a visible continuation of 发货")
        equal(rank("abart").first, "a.b.art", "a.b.art brand shortcut")
        equal(rank("tidwatches").first, "TID WATCHES", "TID WATCHES brand shortcut")
        equal(rank("freiburgerliuwu").first, "Freiburg 265", "verified public model shortcut")
        let baseOnly = try PinyinEngine(contents: lexicon)
        equal(baseOnly.suggestions(for: "xsbg", previous: nil, store: store, profile: profile, personal: false, at: time).first?.text,
              "销售报告", "initials build a phrase from its components without a direct entry")
        equal(rank("xsbg'", personal: false).contains("销售报告"), false, "a trailing separator still waits for another syllable")

        let session = Composition(engine: engine, store: store)
        for _ in 0..<3 {
            session.cancel(resetContext: true)
            for c in "huibao" { session.append(String(c)) }
            let choice = session.candidates.first { $0.text == "汇报" }!
            equal(session.pick(choice).saved, true, "store explicit selection")
        }
        let reopened = try WordStore(path: path)
        let learned = rank("huibao", using: reopened)
        print("huibao after: \(learned.prefix(5).joined(separator: " / "))")
        equal(learned.first, "汇报", "personal rank after reopening the database")
        equal(reopened.words(matching: "huibao", profile: profile).first?.count, 3, "real selection count")

        for _ in 0..<3 {
            try store.record(input: "xian", text: "西安", previous: "出差", profile: profile, at: time)
        }
        equal(engine.nextWords(after: "出差", store: reopened, profile: profile, personal: true, at: time).first?.text,
              "西安", "learned next word")
        equal(engine.nextWords(after: "出差", store: reopened, profile: profile, personal: false, at: time).contains { $0.text == "西安" },
              false, "personal association can be paused")
        try store.addProfile("工作")
        equal(reopened.profile, "工作", "profile preferences shared between processes")
        equal(rank("huibao", profile: "工作").first, "回报", "profiles are isolated")
        try store.setLearning(false, profile: "工作")
        try store.record(input: "huibao", text: "汇报", previous: "季度", profile: "工作", at: time)
        equal(reopened.words(matching: "huibao", profile: "工作").count, 0, "paused profile saves no new words")
        equal(reopened.following("季度", profile: "工作").count, 0, "paused profile saves no context")
        try store.addCustom(input: "cwm", text: "常用短语", profile: "工作")
        equal(rank("cwm", profile: "工作", personal: false).first, "常用短语", "explicit custom shortcuts still work")
        equal(reopened.words(matching: "cwm", profile: "工作").first?.count, 0, "custom phrase does not inflate usage")
        let added = reopened.words(matching: "cwm", profile: "工作")[0]
        try store.forget(added, profile: "工作")
        equal(rank("cwm", profile: "工作").contains("常用短语"), false, "forget custom phrase")
        try store.clear(profile: profile)
        equal(rank("huibao", using: reopened).first, "回报", "clearing resets learned rank")
        equal(reopened.following("出差", profile: profile).count, 0, "clearing erases learned transitions")

        func key(_ chars: String, _ keyCode: UInt16 = 0, _ modifiers: NSEvent.ModifierFlags = [],
                 language: InputLanguage = .chinese) -> KeyResult {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0,
                                         windowNumber: 0, context: nil, characters: chars,
                                         charactersIgnoringModifiers: chars, isARepeat: false, keyCode: keyCode)!
            return session.handleKey(event, fullWidth: true, language: language)
        }
        session.cancel(resetContext: true)
        for letter in "pingying" { _ = key(String(letter)) }
        equal(session.spellingSuggestion, SpellingSuggestion(spelling: "pinyin", text: "拼音"),
              "two nasal typos suggest the expected word and spelling")
        let originalCandidates = session.candidates
        equal(key("", 45, .option).handled, true, "Option-N dismisses the spelling hint even when macOS treats the key as a dead key")
        equal(session.raw, "pingying", "dismissing a spelling hint preserves the typed letters")
        equal(session.candidates, originalCandidates, "dismissing a spelling hint keeps the original candidates")
        session.deleteLast()
        _ = key("g")
        equal(session.spellingSuggestion, nil, "a dismissed spelling stays dismissed in the current composition")
        session.cancel(resetContext: true)
        for letter in "pingying" { _ = key(String(letter)) }
        equal(key("¥", 16, .option).text, nil, "accepting a spelling hint does not commit text")
        equal(session.raw, "pinyin", "accepting a spelling hint replaces pingying with pinyin")
        equal(session.candidate()?.text, "拼音", "accepting a spelling hint immediately refreshes the candidates")
        equal(session.spellingSuggestion, nil, "corrected spelling clears the hint")
        equal(key(" ", 49).text, "拼音", "Space commits the corrected candidate")
        equal(store.words(matching: "pingying", profile: store.profile).isEmpty, true, "the rejected spelling does not enter the personal dictionary")
        equal(key("y", 16, .option).handled, false, "Option-Y belongs to the host when there is no spelling hint")
        equal(engine.spellingSuggestion(for: "pinyni"), SpellingSuggestion(spelling: "pinyin", text: "拼音"), "swapped letters can be corrected")
        equal(engine.spellingSuggestion(for: "nihap"), SpellingSuggestion(spelling: "nihao", text: "你好"), "a wrong letter can be corrected")
        let thanks = SpellingSuggestion(spelling: "xiexie", text: "谢谢")
        equal(engine.spellingSuggestion(for: "xiexiee"), thanks, "duplicate final vowel suggests the common word even with valid syllables")
        equal(engine.spellingSuggestion(for: "xieexie"), thanks, "duplicate middle vowel suggests the common word even with valid syllables")
        equal(engine.spellingSuggestion(for: "nihaoo"), SpellingSuggestion(spelling: "nihao", text: "你好"),
              "duplicate vowel detection also works with a different word")
        session.cancel(resetContext: true)
        for letter in "xiexiee" { _ = key(String(letter)) }
        let thanksOriginal = session.candidates
        equal(thanksOriginal.contains { $0.text == "谢谢额" }, true, "original interpretation is available alongside the hint")
        equal(key("", 45, .option).handled, true, "dismissing the repeated-letter hint is handled")
        equal(session.raw, "xiexiee", "dismissing the repeated-letter hint leaves the original spelling")
        equal(session.candidates, thanksOriginal, "dismissing the repeated-letter hint leaves the original candidates")
        session.cancel(resetContext: true)
        for letter in "xiexiee" { _ = key(String(letter)) }
        _ = key("¥", 16, .option)
        equal(session.raw, "xiexie", "confirming the repeated-letter hint updates the composition")
        equal(session.candidate()?.text, "谢谢", "the corrected spelling selects 谢谢")
        equal(key(" ", 49).text, "谢谢", "Space commits 谢谢 after confirming the hint")
        for input in ["xiexie", "xiexieni", "xiexie'e", "xiexieo"] {
            equal(engine.spellingSuggestion(for: input), nil, "valid input \(input) does not get a duplicate-letter hint")
        }
        for input in ["pinyin", "pingyin", "niha", "dlfx", "xsbaogao", "changyongci", "qwrty"] {
            equal(engine.spellingSuggestion(for: input), nil, "keeps the existing typing behavior for \(input)")
        }
        session.cancel(resetContext: true)
        for letter in "nihao" { _ = key(String(letter)) }
        equal(session.raw, "nihao", "keyboard assembles pinyin")
        equal(key(" ", 49).text, "你好", "space commits highlighted word")
        equal(key("1", 18, .option).text, "请问", "option-number accepts continuation")
        for letter in "abc" { _ = key(String(letter)) }
        equal(key("\r", 36).text, "abc", "return commits literal input")
        for letter in "ni" { _ = key(String(letter)) }
        equal(key("", 51).handled, true, "backspace edits composition")
        equal(session.raw, "n", "backspace removes one key")
        equal(key("", 53).handled, true, "escape cancels composition")
        equal(session.raw, "", "escape clears raw input")

        var shiftTap = ShiftTap()
        equal(shiftTap.modifiersChanged(keyCode: 56, flags: .shift), false, "Shift press alone does not switch yet")
        equal(shiftTap.modifiersChanged(keyCode: 56, flags: []), true, "lone left Shift switches on release")
        _ = shiftTap.modifiersChanged(keyCode: 60, flags: [.shift, .capsLock])
        equal(shiftTap.modifiersChanged(keyCode: 60, flags: .capsLock), true, "right Shift also works with Caps Lock on")
        _ = shiftTap.modifiersChanged(keyCode: 56, flags: .shift)
        shiftTap.cancel()
        equal(shiftTap.modifiersChanged(keyCode: 56, flags: []), false, "Shift combined with a key or click does not switch")
        _ = shiftTap.modifiersChanged(keyCode: 56, flags: .shift)
        _ = shiftTap.modifiersChanged(keyCode: 55, flags: [.command, .shift])
        _ = shiftTap.modifiersChanged(keyCode: 55, flags: .shift)
        equal(shiftTap.modifiersChanged(keyCode: 56, flags: []), false, "Shift plus Command does not switch")
        _ = shiftTap.modifiersChanged(keyCode: 56, flags: .shift)
        _ = shiftTap.modifiersChanged(keyCode: 60, flags: .shift)
        _ = shiftTap.modifiersChanged(keyCode: 56, flags: .shift)
        equal(shiftTap.modifiersChanged(keyCode: 60, flags: []), false, "pressing both Shift keys does not switch")
        equal(shiftTap.modifiersChanged(keyCode: 56, flags: []), false, "a Shift release after a focus change does not switch")
        _ = shiftTap.modifiersChanged(keyCode: 56, flags: .shift)
        shiftTap.cancel(while: [])
        _ = shiftTap.modifiersChanged(keyCode: 56, flags: .shift)
        equal(shiftTap.modifiersChanged(keyCode: 56, flags: []), true,
              "a plain key after a missed release lets the next Shift tap switch")
        _ = shiftTap.modifiersChanged(keyCode: 56, flags: .shift, at: 10)
        equal(shiftTap.modifiersChanged(keyCode: 56, flags: [], at: 10.8), false, "holding Shift does not switch")
        _ = shiftTap.modifiersChanged(keyCode: 60, flags: .shift, at: 11)
        equal(shiftTap.modifiersChanged(keyCode: 60, flags: [], at: 11.2), true, "a right tap works after a left hold")
        _ = shiftTap.modifiersChanged(keyCode: 56, flags: .shift, at: 12)
        shiftTap.cancel(while: .shift)
        equal(shiftTap.modifiersChanged(keyCode: 56, flags: [], at: 12.2), false, "a shifted letter cancels the tap")

        for letter in "nihao" { _ = key(String(letter)) }
        let wordsBeforeEnglish = store.allWords(profile: store.profile)
        equal(session.finishForLanguageSwitch().text, "nihao", "switching preserves pending pinyin as typed")
        equal(session.isActive || !session.candidates.isEmpty, false, "switching clears the candidate panel")
        for (characters, keyCode, flags): (String, UInt16, NSEvent.ModifierFlags) in
            [("A", 0, .shift), ("b", 11, []), (" ", 49, []), (".", 47, []), ("!", 18, .shift),
             ("1", 18, []), ("\u{7f}", 51, []), ("z", 6, .command)] {
            let result = key(characters, keyCode, flags, language: .english)
            equal(result.handled || result.text != nil, false, "English delegates \(keyCode)/\(flags.rawValue) to the host")
        }
        equal(session.isActive || !session.candidates.isEmpty, false, "English never starts pinyin composition")
        equal(store.allWords(profile: store.profile).count, wordsBeforeEnglish.count, "English creates no learned entries")
        for letter in "nihao" { _ = key(String(letter)) }
        equal(key(" ", 49).text, "你好", "returning to Chinese restores pinyin candidates")
        equal(key(".", 47).text, "。", "Chinese punctuation still uses full width")
        let previousProfile = store.profile
        try store.addProfile("长词简拼验收")
        for letter in "xsbg" { _ = key(String(letter)) }
        equal(key(" ", 49).text, "销售报告", "typing xsbg then Space commits the whole phrase")
        equal(reopened.words(matching: "xsbg", profile: store.profile).first?.text, "销售报告",
              "selecting an assembled initial phrase is learned normally")
        session.cancel(resetContext: true)
        for letter in "fhrq" { _ = key(String(letter)) }
        equal(key(" ", 49).text, "发货日期", "typing fhrq then Space commits the shipping date")
        session.cancel(resetContext: true)
        for letter in "daxuekaoshi" { _ = key(String(letter)) }
        equal(key(" ", 49).text, "大学考试", "typing daxuekaoshi then Space commits the corrected phrase")
        session.cancel(resetContext: true)
        for (text, spelling, initials) in priorityCommercePhrases {
            for input in [spelling, initials] {
                for letter in input { _ = key(String(letter)) }
                equal(key(" ", 49).text, text, "typing \(input) then Space commits \(text)")
                session.cancel(resetContext: true)
            }
        }
        try store.setPreference("profile", previousProfile)

        let diagnostic = Composition(engine: engine, store: reopened, usesDiagnostics: true)
        func compose(_ code: String, with session: Composition) {
            for letter in code { session.append(String(letter)) }
        }

        equal(store.diagnostics() == nil, true, "diagnostics off by default")
        compose("nihao", with: diagnostic)
        _ = diagnostic.pick(diagnostic.candidates[0])
        equal(store.diagnostics() == nil, true, "disabled diagnostics stores nothing")
        try store.beginDiagnostics()
        compose("nihao", with: session)
        _ = session.pick(session.candidates[0])
        equal(store.diagnostics()?.counts.total, 0, "trial editor is excluded")
        let before = reopened.words(matching: "huibao", profile: "工作").count
        try store.setLearning(true, profile: "工作")
        compose("huibao", with: diagnostic)
        _ = diagnostic.pick(diagnostic.candidates[0], withPunctuation: true)
        equal(reopened.words(matching: "huibao", profile: "工作").count, before, "punctuation does not teach unconfirmed word preferences")
        compose("huibao", with: diagnostic)
        _ = diagnostic.pick(diagnostic.candidates.first(where: { $0.text == "汇报" })!)
        compose("nihao", with: diagnostic)
        diagnostic.deleteLast()
        diagnostic.append("o")
        _ = diagnostic.pick(diagnostic.candidates[0])
        compose("yiqi", with: diagnostic)
        diagnostic.movePage(1)
        _ = diagnostic.pick(diagnostic.candidate()!)
        compose("hui", with: diagnostic)
        diagnostic.cancel(resetContext: true, outcome: nil)
        guard let metrics = store.diagnostics()?.counts else { exit(1) }
        equal(metrics.selections, 3, "explicit selections are the denominator")
        equal(metrics.first, 1, "first candidate tracked over all pages")
        equal(metrics.samePage, 1, "nonfirst candidate tracked")
        equal(metrics.laterPage, 1, "second page candidate tracked")
        equal(metrics.punctuation, 1, "punctuation is separately counted")
        equal(metrics.edited, 1, "edits only contribute a counter")
        equal(metrics.paged, 1, "actual candidate page changes tracked")
        equal(metrics.quick + metrics.moderate + metrics.slow, 3, "timing is bucketed")
        equal(metrics.total, 4, "discarded secure composition does not contribute")
        equal(metrics.report.contains("汇报") || metrics.report.contains("huibao"), false, "report has no words or raw pinyin")

        compose("nihao", with: diagnostic)
        let previousToken = store.diagnosticToken()!
        try store.stopDiagnostics()
        equal(reopened.diagnosticToken() == nil, true, "stop applies across connections")
        _ = diagnostic.pick(diagnostic.candidates[0])
        equal(reopened.diagnostics()?.counts, metrics, "compositions ending after stop do not get recorded")
        try store.beginDiagnostics(at: time - 1210)
        equal(reopened.diagnosticToken() == nil, true, "diagnostics automatically expire")
        try store.beginDiagnostics()
        try reopened.addDiagnostic(token: previousToken, outcome: .first)
        equal(store.diagnostics()?.counts.total, 0, "stale composition cannot write into a new run")
        try store.clearDiagnostics()
        equal(reopened.diagnostics() == nil, true, "clear removes the aggregate")

        try store.addProfile("纠正验收")
        let correctionProfile = store.profile
        let correcting = Composition(engine: engine, store: store)
        let selectionAtEnd = NSRange(location: 3, length: 0)
        compose("changyongci", with: correcting)
        print("changyongci before: \(correcting.candidates.prefix(8).map(\.text).joined(separator: " / "))")
        guard let wrong = correcting.candidates.first(where: { $0.text == "常用次" }) else {
            fputs("FAIL 常用次 should be available as the test fixture\n", stderr)
            exit(1)
        }
        _ = correcting.pick(wrong)
        correcting.setTailPosition(selectionAtEnd)
        correcting.checkTailPosition(selectionAtEnd)
        let deleteKey = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                        windowNumber: 0, context: nil, characters: "\u{7f}",
                                        charactersIgnoringModifiers: "\u{7f}", isARepeat: false, keyCode: 51)!
        equal(correcting.handleKey(deleteKey, fullWidth: true).handled, false, "host application handles the tail deletion")
        correcting.checkTailPosition(NSRange(location: 2, length: 0))
        compose("ci", with: correcting)
        let fixed = correcting.candidates.first(where: { $0.text == "词" })!
        equal(correcting.pick(fixed).text, "词", "correction sends only the replacement character")
        equal(reopened.words(matching: "changyongci", profile: correctionProfile).first?.text, "常用词",
              "same-code tail correction saves the entire phrase")
        equal(reopened.words(matching: "changyongci", profile: correctionProfile).first?.corrections, 1,
              "correction learning persists across connections")
        equal(reopened.words(matching: "changyongci", profile: correctionProfile).contains { $0.text == "常用次" }, false,
              "the initial wrong selection does not gain weight")
        let aftermarket = rank("changyongci", profile: correctionProfile, using: reopened)
        print("changyongci after: \(aftermarket.prefix(8).joined(separator: " / "))")
        equal(aftermarket.first, "常用词", "the corrected phrase becomes the first candidate")

        try store.addProfile("编辑其他位置")
        let unrelated = store.profile
        compose("changyongci", with: correcting)
        _ = correcting.pick(wrong)
        correcting.setTailPosition(selectionAtEnd)
        correcting.checkTailPosition(NSRange(location: 1, length: 0))
        _ = correcting.handleKey(deleteKey, fullWidth: true)
        compose("ci", with: correcting)
        _ = correcting.pick(fixed)
        equal(reopened.words(matching: "changyongci", profile: unrelated).contains { $0.text == "常用词" }, false,
              "editing at another caret position does not train a phrase")

        try store.addCustom(input: " cháng yòng cí ", text: " 常用词 ", profile: unrelated)
        equal(rank("changyongci", profile: unrelated).first, "常用词", "spaced and accented pinyin can be added")
        equal(try PhraseEntry.keyboardCode(" LǛ SÈ "), "lvse", "ü stays distinct when tones and spaces are normalized")
        equal(try PhraseEntry.keyboardCode("xi’an"), "xi'an", "typographic apostrophes become keyboard apostrophes")
        equal((try? PhraseEntry.keyboardCode("常用词")) == nil, true, "Chinese text is rejected as a shortcut with validation")
        equal((try? PhraseEntry.keyboardCode("ab12")) == nil, true, "invalid shortcut characters are rejected")

        try store.addProfile("全拼联想验收")
        let aliases = store.profile
        try store.addCustom(input: "yc", text: "耀晨", profile: aliases)
        equal(rank("yc", profile: aliases, using: reopened).first, "耀晨", "explicit shortcut remains first")
        equal(rank("yaochen", profile: aliases, using: reopened).first, "耀晨", "an existing shortcut also works by full pronunciation")
        equal(rank("yao'chen", profile: aliases, using: reopened).first, "耀晨", "segmented full pronunciation works")
        equal(rank("ya'och'en", profile: aliases, using: reopened).first == "耀晨", false, "apostrophes must divide the actual syllables")
        equal(rank("yaochen", profile: aliases, personal: false, using: reopened).first, "耀晨", "configured pronunciation works with learning paused")
        equal(rank("yaochen", profile: profile, using: reopened).first == "耀晨", false, "pronunciation stays within the configured profile")
        try store.addCustom(input: "yh", text: "银行", profile: aliases)
        equal(rank("yinhang", profile: aliases, using: reopened).first, "银行", "known word uses its dictionary pronunciation")
        let alternate = engine.suggestions(for: "yinxing", previous: nil, store: reopened, profile: aliases, personal: true, at: time)
        equal(alternate.contains(where: { $0.text == "银行" && $0.personal }), false, "a known word is not inferred from the wrong reading of a character")
        try store.forget(store.words(matching: "yc", profile: aliases)[0], profile: aliases)
        equal(rank("yaochen", profile: aliases, using: reopened).first == "耀晨", false, "forgetting the configured phrase removes its full-spelling priority")

        try store.addProfile("自动学习验收")
        let automatic = store.profile
        let splitting = Composition(engine: engine, store: store)
        func selectPart(_ spelling: String, _ text: String) {
            compose(spelling, with: splitting)
            guard let choice = splitting.candidates.first(where: { $0.text == text }) else {
                fputs("FAIL missing test candidate \(text)\n", stderr)
                exit(1)
            }
            _ = splitting.pick(choice)
        }
        func typeSplitName(at caret: Int, afterFirst: Int) {
            splitting.cancel(resetContext: true)
            selectPart("yao", "耀")
            splitting.setTailPosition(NSRange(location: caret, length: 0))
            splitting.checkTailPosition(NSRange(location: afterFirst, length: 0))
            selectPart("chen", "晨")
        }
        equal(rank("yaochen", profile: automatic).first == "耀晨", false, "automatic learning clean baseline")
        typeSplitName(at: 1, afterFirst: 1)
        equal(reopened.words(matching: "yaochen", profile: automatic).contains(where: { $0.text == "耀晨" }),
              false, "a single split entry is not yet a saved word")
        typeSplitName(at: 3, afterFirst: 1)
        equal(reopened.words(matching: "yaochen", profile: automatic).contains(where: { $0.text == "耀晨" }),
              false, "moving the insertion point breaks a potential join")
        typeSplitName(at: 5, afterFirst: 5)
        equal(rank("yaochen", profile: automatic, using: reopened).first, "耀晨", "repeated split input promotes the whole name")
        let joinedName = reopened.words(matching: "yaochen", profile: automatic).first(where: { $0.text == "耀晨" })!
        equal(joinedName.joins, 2, "two adjacent confirmations are recorded")
        equal(joinedName.count, 0, "split input does not inflate the count of direct selections")
        equal(rank("yao'chen", profile: automatic, using: reopened).first, "耀晨", "learned phrase also works with a syllable boundary")
        equal(rank("yaochen", profile: automatic, personal: false).first == "耀晨", false, "pausing learning also pauses joined suggestions")
        equal(rank("yaochen", profile: profile).first == "耀晨", false, "automatic learning stays within a profile")
        try store.forget(reopened.words(matching: "yaochen", profile: automatic).first(where: { $0.text == "耀晨" })!, profile: automatic)
        equal(rank("yaochen", profile: automatic, using: reopened).first == "耀晨", false, "forgetting removes a learned join")
        try store.setLearning(false, profile: automatic)
        typeSplitName(at: 7, afterFirst: 7)
        typeSplitName(at: 9, afterFirst: 9)
        equal(reopened.words(matching: "yaochen", profile: automatic).contains(where: { $0.text == "耀晨" }),
              false, "pausing learning prevents recording joins")

        try store.addProfile("三段学习验收")
        let threePartProfile = store.profile
        for _ in 0..<2 {
            splitting.cancel(resetContext: true)
            selectPart("lan", "蓝")
            splitting.setTailPosition(NSRange(location: 1, length: 0))
            splitting.checkTailPosition(NSRange(location: 1, length: 0))
            selectPart("shi", "石")
            splitting.setTailPosition(NSRange(location: 2, length: 0))
            splitting.checkTailPosition(NSRange(location: 2, length: 0))
            selectPart("qiao", "桥")
        }
        equal(rank("lanshiqiao", profile: threePartProfile).first, "蓝石桥", "three consecutive parts can form a remembered phrase")
        try store.clear(profile: threePartProfile)
        equal(reopened.words(matching: "lanshiqiao", profile: threePartProfile).isEmpty, true, "clearing a profile removes joined phrases")

        try store.addProfile("逐字选验收")
        let byCharacter = store.profile
        let spelling = Composition(engine: engine, store: store)
        func stageKey(_ code: UInt16) -> KeyResult {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                         timestamp: 0, windowNumber: 0, context: nil,
                                         characters: "", charactersIgnoringModifiers: "",
                                         isARepeat: false, keyCode: code)!
            return spelling.handleKey(event, fullWidth: true)
        }
        func pickCharacter(_ text: String) -> KeyResult {
            guard let choice = spelling.candidates.first(where: { $0.text == text && $0.characterStep != nil }) else {
                fputs("FAIL missing character candidate \(text)\n", stderr)
                exit(1)
            }
            return spelling.commit(choice)
        }
        equal(reopened.words(matching: "changyongci", profile: byCharacter).isEmpty, true,
              "the profile starts without a learned form of 常用词")
        compose("changyongci", with: spelling)
        equal(stageKey(48).handled, true, "Tab enters character selection")
        equal(pickCharacter("常").text, nil, "first character remains provisional")
        equal(spelling.markedText, "常yongci", "first character consumes only its syllable")
        equal(reopened.words(matching: "changyongci", profile: byCharacter).count, 0, "partial choices do not write to the dictionary")
        equal(stageKey(51).handled, true, "backspace undoes a character choice inside the composition")
        equal(spelling.markedText, "changyongci", "undo restores the original unconsumed pinyin")
        _ = pickCharacter("常")
        equal(pickCharacter("用").text, nil, "second character remains provisional")
        equal(spelling.markedText, "常用ci", "remaining syllable is preserved")
        equal(pickCharacter("词").text, "常用词", "the finished phrase is committed as one unit")
        equal(spelling.isActive, false, "the composition clears after the final character")
        equal(reopened.words(matching: "changyongci", profile: byCharacter).first?.characterSelections, 1, "the guided result is saved once under the original pinyin")
        equal(rank("changyongci", profile: byCharacter, using: reopened).first, "常用词", "one completed selection promotes the whole phrase next time")

        try store.addProfile("逐字选翻页")
        let paging = store.profile
        compose("changyongci", with: spelling)
        while spelling.page < spelling.pageCount - 1 { spelling.movePage(1) }
        spelling.movePage(1)
        equal(spelling.choosingCharacters, true, "page-down from the last whole-phrase page enters character selection")
        _ = pickCharacter("常")
        _ = stageKey(53)
        equal(spelling.markedText, "", "Escape cancels a partly assembled phrase")
        equal(reopened.words(matching: "changyongci", profile: paging).count, 0, "cancellation saves no phrase")

        try store.setLearning(false, profile: paging)
        compose("xi'an", with: spelling)
        _ = stageKey(48)
        equal(pickCharacter("西").text, nil, "an explicit syllable boundary can be selected")
        equal(spelling.markedText, "西an", "explicit separator is consumed with the selected syllable")
        equal(pickCharacter("安").text, "西安", "selection works with automatic learning paused")
        equal(reopened.words(matching: "xi'an", profile: paging).count, 0, "paused learning saves no guided result")

        try store.setLearning(true, profile: paging)
        compose("yc", with: spelling)
        _ = stageKey(48)
        _ = pickCharacter("耀")
        equal(spelling.markedText, "耀c", "initial-only input consumes one initial at a time")
        equal(pickCharacter("晨").text, "耀晨", "split selection can complete an abbreviation")
        equal(rank("yc", profile: paging, using: reopened).first, "耀晨", "the original abbreviation is remembered")

        try store.addProfile("候选缺词逐字选")
        let missingProfile = store.profile
        equal(rank("yaochenguang", profile: missingProfile).contains("耀晨光"), false, "the desired phrase is absent from every whole-phrase page")
        compose("yaochenguang", with: spelling)
        _ = stageKey(48)
        _ = pickCharacter("耀")
        _ = pickCharacter("晨")
        equal(pickCharacter("光").text, "耀晨光", "an absent phrase can be built from the typed pinyin")
        equal(rank("yaochenguang", profile: missingProfile, using: reopened).first, "耀晨光", "the once-absent phrase becomes first")

        let timed = ["huibao", "shuru", "shurufa", "wojintianyaokaigongzuohui", "yiqi", "n", "xian",
                     "xsbg", "xsbaogao", "ndgzzj", "dthclx", "shujukeshihua"]
        var latencies: [Double] = []
        for _ in 0..<12 {
            for input in timed {
                let mark = Date()
                _ = rank(input, after: "检测")
                latencies.append(Date().timeIntervalSince(mark) * 1000)
            }
        }
        let sorted = latencies.sorted()
        print(String(format: "Lexicon load %.0f ms, ranked lookup p95 %.1f ms, max %.1f ms",
                     loadTime * 1000, sorted[Int(Double(sorted.count) * 0.95)], sorted.last ?? 0))
    }
}
