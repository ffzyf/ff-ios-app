import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// 活动配置面板（整份 cfg 表单，一次 `PUT /{month}/cfg`）。
///
/// 字段与契约 `cfgKeys` 一一对应：`enabled` / `minMinute` / `minAcu` / `weeklyTiers` /
/// `myFansTier` / `poolTiers` / `expectedJoiners` / `diligenceTiers` / `minDays` / `myRank` / `note`。
///
/// **金额输入以「元」展示，提交时 `×100` 四舍五入转分**（唯一一处这样的换算，
/// 走 `LiveCheckinMoney`；页面展示的金额仍然只走 `EarningsMoney.formatCents(_:)`）。
///
/// 为什么整份提交而不是逐字段 PATCH：服务端 `PUT /cfg` 就是整份替换语义
/// （`normalizeCfg` 会把缺的键补默认值），逐字段发只会把没改的字段覆盖成默认值。
struct LiveCheckinCfgSheet: View {

    @ObservedObject private var store = LiveCheckinStore.shared
    @Environment(\.dismiss) private var dismiss

    @State private var draft: CfgDraft = CfgDraft(cfg: LiveCheckinCfg.empty)
    @State private var localError: String?
    @State private var isSaving: Bool = false
    @State private var isCopying: Bool = false
    /// 只回填一次（`onAppear` 重新出现时不再覆盖用户正在改的内容）
    @State private var didPrefill: Bool = false

    /// 显式空 init（不碰 Store，理由同 `LiveCheckinDaySheet`）
    init() {}

    private var isBusy: Bool { isSaving || isCopying }

    var body: some View {
        ZStack(alignment: .top) {
            PageBackground(glow: false)

            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.sectionGap) {
                    header

                    if let message = localError ?? store.errorText {
                        Text(message)
                            .font(Typography.captionXS)
                            .foregroundStyle(Theme.statusError)
                            .lineSpacing(Typography.lineSpacing(fontSize: 11, multiple: 1.5))
                            .padding(.horizontal, 4)
                    }

                    basicSection
                    weeklySection
                    poolSection
                    diligenceSection
                    noteSection
                    buttons
                    footerNote
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Spacing.page)
                .padding(.top, 12)
                .padding(.bottom, Spacing.page)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
        }
        .onAppear(perform: prefill)
    }

    /// 把服务端那份 cfg 填进表单（`store.view` 没到位时用空配置兜底）
    private func prefill() {
        guard didPrefill == false else { return }
        didPrefill = true
        draft = CfgDraft(cfg: store.view?.cfg ?? LiveCheckinCfg.empty)
    }

    // MARK: - 头部

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("活动配置")
                    .font(Typography.titleL)
                    .tracking(Typography.trackingLarge)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                Text("改的是 \(Formatters.monthTitle(store.month)) 这一个月")
                    .font(Typography.captionXS)
                    .foregroundStyle(Theme.textTertiary)
                    .monospacedDigit()
            }
            Spacer(minLength: 8)
            IconGlassButton(icon: "xmark", size: 36) {
                dismiss()
            }
            .accessibilityLabel("关闭")
        }
    }

    // MARK: - 基本

    private var basicSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(title: "基本")
            GlassCard {
                VStack(alignment: .leading, spacing: Spacing.cardGap) {
                    Toggle(isOn: $draft.enabled) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("启用本月活动")
                                .font(Typography.footnote)
                                .foregroundStyle(Theme.textPrimary)
                            Text("关掉后有效日照算，但所有金额为 0")
                                .font(Typography.captionXS)
                                .foregroundStyle(Theme.textTertiary)
                        }
                    }
                    .tint(Theme.lime)

                    HStack(spacing: 10) {
                        labelledField("最低时长（分钟）", text: $draft.minMinuteText, keyboard: .numberPad)
                        labelledField("最低 ACU", text: $draft.minAcuText, keyboard: .decimalPad)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("我的粉丝档")
                            .font(Typography.captionXS)
                            .foregroundStyle(Theme.textTertiary)
                        Menu {
                            ForEach(LiveCheckinContract.fansTiers, id: \.self) { tier in
                                Button(tier) {
                                    Haptics.selection()
                                    draft.myFansTier = tier
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text(draft.myFansTier)
                                    .font(Typography.footnote)
                                    .foregroundStyle(Theme.textPrimary)
                                    .lineLimit(1)
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 10, weight: .semibold)) // hig-lint:allow-small-font
                                    .foregroundStyle(Theme.textTertiary)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 9)
                            .frame(minHeight: 40)
                            .background {
                                RoundedRectangle(cornerRadius: Radius.insideCard, style: .continuous)
                                    .fill(Theme.glassFill)
                            }
                        }
                    }
                }
                .padding(Spacing.cardPadding)
            }
        }
    }

    // MARK: - 周打卡档位

    private var weeklySection: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(title: "周打卡档位")
            GlassCard {
                VStack(alignment: .leading, spacing: Spacing.cardGap) {
                    if draft.weeklyRows.isEmpty {
                        Text("还没有档位。点下面的「添加一档」。")
                            .font(Typography.captionXS)
                            .foregroundStyle(Theme.textTertiary)
                    }
                    // `ForEach($array)` 而不是按下标循环：删掉一行时下标会失效（越界崩溃），
                    // 用元素自己的 id 做身份就没这个问题。
                    ForEach($draft.weeklyRows) { $row in
                        VStack(spacing: 8) {
                            HStack(spacing: 8) {
                                Menu {
                                    ForEach(LiveCheckinContract.fansTiers, id: \.self) { tier in
                                        Button(tier) {
                                            Haptics.selection()
                                            $row.tier.wrappedValue = tier
                                        }
                                    }
                                } label: {
                                    HStack(spacing: 4) {
                                        Text(row.tier)
                                            .font(Typography.footnote)
                                            .foregroundStyle(Theme.textPrimary)
                                            .lineLimit(1)
                                        Image(systemName: "chevron.down")
                                            .font(.system(size: 10, weight: .semibold)) // hig-lint:allow-small-font // hig-lint:allow-small-font
                                            .foregroundStyle(Theme.textTertiary)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 9)
                                    .frame(minHeight: 40)
                                    .background {
                                        RoundedRectangle(cornerRadius: Radius.insideCard, style: .continuous)
                                            .fill(Theme.glassFill)
                                    }
                                }
                                Spacer(minLength: 0)
                                removeButton { removeWeekly(id: row.id) }
                            }
                            HStack(spacing: 10) {
                                labelledField("天数", text: $row.daysText, keyboard: .numberPad)
                                labelledField("金额（元）", text: $row.cashText, keyboard: .decimalPad)
                            }
                        }
                    }
                    addButton("添加一档") { addWeekly() }
                }
                .padding(Spacing.cardPadding)
            }
        }
    }

    // MARK: - 月度瓜分

    private var poolSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(title: "月度瓜分")
            GlassCard {
                VStack(alignment: .leading, spacing: Spacing.cardGap) {
                    if draft.poolRows.isEmpty {
                        Text("还没有奖池档位。点下面的「添加一档」。")
                            .font(Typography.captionXS)
                            .foregroundStyle(Theme.textTertiary)
                    }
                    ForEach($draft.poolRows) { $row in
                        VStack(spacing: 8) {
                            HStack(spacing: 10) {
                                labelledField("达标天数", text: $row.needDaysText, keyboard: .numberPad)
                                labelledField("奖池（元）", text: $row.poolText, keyboard: .decimalPad)
                            }
                            HStack(spacing: 10) {
                                labelledField("单人上限（元）", text: $row.capText, keyboard: .decimalPad)
                                Spacer(minLength: 0)
                                removeButton { removePool(id: row.id) }
                            }
                        }
                    }
                    addButton("添加一档") { addPool() }

                    labelledField("预计参与人数（可留空）", text: $draft.joinersText, keyboard: .numberPad)
                }
                .padding(Spacing.cardPadding)
            }
        }
    }

    // MARK: - 勤奋榜

    private var diligenceSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(title: "勤奋榜")
            GlassCard {
                VStack(alignment: .leading, spacing: Spacing.cardGap) {
                    HStack(spacing: 10) {
                        labelledField("门槛天数", text: $draft.minDaysText, keyboard: .numberPad)
                        labelledField("我的排名（可留空）", text: $draft.myRankText, keyboard: .numberPad)
                    }

                    if draft.diligenceRows.isEmpty {
                        Text("还没有奖励档位。点下面的「添加一档」。")
                            .font(Typography.captionXS)
                            .foregroundStyle(Theme.textTertiary)
                    }
                    ForEach($draft.diligenceRows) { $row in
                        VStack(spacing: 8) {
                            HStack(spacing: 10) {
                                labelledField("起始名次", text: $row.rankMinText, keyboard: .numberPad)
                                labelledField("结束名次", text: $row.rankMaxText, keyboard: .numberPad)
                            }
                            HStack(spacing: 10) {
                                labelledField("奖励（元）", text: $row.cashText, keyboard: .decimalPad)
                                Spacer(minLength: 0)
                                removeButton { removeDiligence(id: row.id) }
                            }
                        }
                    }
                    addButton("添加一档") { addDiligence() }
                }
                .padding(Spacing.cardPadding)
            }
        }
    }

    // MARK: - 备注

    private var noteSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(title: "备注")
            GlassCard {
                TextField("这个月的规则备注（最多 500 字）", text: $draft.note, axis: .vertical)
                    .font(Typography.footnote)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(3...6)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 9)
                    .background {
                        RoundedRectangle(cornerRadius: Radius.insideCard, style: .continuous)
                            .fill(Theme.glassFill)
                    }
                    .padding(Spacing.cardPadding)
            }
        }
    }

    // MARK: - 动作

    private var buttons: some View {
        VStack(alignment: .leading, spacing: Spacing.cardGap) {
            Button {
                save()
            } label: {
                if isSaving {
                    ProgressView().controlSize(.small).tint(Theme.onLime)
                } else {
                    Text("保存配置")
                }
            }
            .buttonStyle(PrimaryCTAStyle())
            .disabled(isBusy)

            Button {
                copyLastMonth()
            } label: {
                if isCopying {
                    ProgressView().controlSize(.small).tint(Theme.textPrimary)
                } else {
                    Text("复制上月配置")
                }
            }
            .buttonStyle(SecondaryCTAStyle())
            .disabled(isBusy)
        }
    }

    private var footerNote: some View {
        Text("金额按「元」填，提交时换成整数分（四舍五入）。保存后服务端会按新规则重算有效日与三条赛道，App 只显示它算好的结果。")
            .font(Typography.captionXS)
            .foregroundStyle(Theme.textTertiary)
            .lineSpacing(Typography.lineSpacing(fontSize: 11, multiple: 1.5))
            .padding(.horizontal, 4)
    }

    // MARK: - 小件

    private func labelledField(
        _ label: String,
        text: Binding<String>,
        keyboard: UIKeyboardType = .decimalPad
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(Typography.captionXS)
                .foregroundStyle(Theme.textTertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            TextField("", text: text)
                .keyboardType(keyboard)
                .font(Typography.footnote)
                .foregroundStyle(Theme.textPrimary)
                .padding(.horizontal, 10)
                .padding(.vertical, 9)
                .frame(minHeight: 40)
                .background {
                    RoundedRectangle(cornerRadius: Radius.insideCard, style: .continuous)
                        .fill(Theme.glassFill)
                }
        }
    }

    private func removeButton(_ action: @escaping () -> Void) -> some View {
        Button {
            Haptics.light()
            action()
        } label: {
            Image(systemName: "trash")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.statusError)
                .frame(width: 32, height: 32)
                .background { Circle().fill(Theme.glassFill) }
                .tapTarget()
        }
        .buttonStyle(.plain)
        .accessibilityLabel("删除这一档")
    }

    private func addButton(_ title: String, action: @escaping () -> Void) -> some View {
        CapsuleGlassButton(title: title, icon: "plus") {
            action()
        }
    }

    // MARK: - 行增删

    private func addWeekly() {
        let tier = LiveCheckinContract.fansTiers.first ?? "<1w"
        draft.weeklyRows.append(CfgDraft.WeeklyRow(tier: tier, daysText: "0", cashText: "0"))
    }

    private func removeWeekly(id: String) {
        draft.weeklyRows.removeAll { $0.id == id }
    }

    private func addPool() {
        draft.poolRows.append(CfgDraft.PoolRow(needDaysText: "0", poolText: "0", capText: "0"))
    }

    private func removePool(id: String) {
        draft.poolRows.removeAll { $0.id == id }
    }

    private func addDiligence() {
        draft.diligenceRows.append(
            CfgDraft.DiligenceRow(rankMinText: "1", rankMaxText: "1", cashText: "0")
        )
    }

    private func removeDiligence(id: String) {
        draft.diligenceRows.removeAll { $0.id == id }
    }

    // MARK: - 提交

    private func save() {
        localError = nil
        let built = draft.build()
        guard let cfg = built.cfg else {
            localError = built.error ?? "表单里有填错的字段。"
            return
        }
        Haptics.light()
        isSaving = true
        Task {
            let ok = await store.saveCfg(cfg)
            isSaving = false
            if ok {
                Haptics.success()
                dismiss()
            }
        }
    }

    /// 复制上月配置：`GET 上月` → `PUT 本月`（逻辑在 Store 里，一次成型）
    private func copyLastMonth() {
        localError = nil
        Haptics.light()
        isCopying = true
        Task {
            let ok = await store.copyCfgFromLastMonth()
            isCopying = false
            if ok {
                Haptics.success()
                dismiss()
            }
        }
    }
}

// MARK: - 表单草稿（全是文本，提交时才校验并转成 cfg）

/// cfg 的「可编辑镜像」：所有数字都以文本持有，这样输入框里可以暂时是空串 / 半个数字，
/// 不必在每次按键时就把非法值强转成 0。`build()` 一次校验并转成 `LiveCheckinCfg`。
private struct CfgDraft {

    struct WeeklyRow: Identifiable {
        let id: String = UUID().uuidString
        var tier: String
        var daysText: String
        var cashText: String
    }

    struct PoolRow: Identifiable {
        let id: String = UUID().uuidString
        var needDaysText: String
        var poolText: String
        var capText: String
    }

    struct DiligenceRow: Identifiable {
        let id: String = UUID().uuidString
        var rankMinText: String
        var rankMaxText: String
        var cashText: String
    }

    var enabled: Bool
    var minMinuteText: String
    var minAcuText: String
    var myFansTier: String
    var weeklyRows: [WeeklyRow]
    var poolRows: [PoolRow]
    var joinersText: String
    var diligenceRows: [DiligenceRow]
    var minDaysText: String
    var myRankText: String
    var note: String

    init(cfg: LiveCheckinCfg) {
        self.enabled = cfg.enabled
        self.minMinuteText = String(cfg.minMinute)
        self.minAcuText = LiveCheckinNumber.inputText(cfg.minAcu)
        self.myFansTier = cfg.myFansTier
        self.weeklyRows = cfg.weeklyTiers.map { tier in
            WeeklyRow(
                tier: tier.tier,
                daysText: String(tier.days),
                cashText: LiveCheckinMoney.yuanText(fromCents: tier.cashCent)
            )
        }
        self.poolRows = cfg.poolTiers.map { tier in
            PoolRow(
                needDaysText: String(tier.needDays),
                poolText: LiveCheckinMoney.yuanText(fromCents: tier.poolCent),
                capText: LiveCheckinMoney.yuanText(fromCents: tier.capCent)
            )
        }
        self.joinersText = cfg.expectedJoiners.map { String($0) } ?? ""
        self.diligenceRows = cfg.diligenceTiers.map { tier in
            DiligenceRow(
                rankMinText: String(tier.rankMin),
                rankMaxText: String(tier.rankMax),
                cashText: LiveCheckinMoney.yuanText(fromCents: tier.cashCent)
            )
        }
        self.minDaysText = String(cfg.minDays)
        self.myRankText = cfg.myRank.map { String($0) } ?? ""
        self.note = cfg.note
    }

    /// 校验并转成 `LiveCheckinCfg`。任一字段非法就返回人话错误（不提交半截配置）。
    func build() -> (cfg: LiveCheckinCfg?, error: String?) {
        guard let minMinute = LiveCheckinMoney.int(fromText: minMinuteText) else {
            return (nil, "最低时长要填非负整数（分钟）")
        }
        guard let minAcu = LiveCheckinMoney.double(fromText: minAcuText) else {
            return (nil, "最低 ACU 要填不小于 0 的数字")
        }

        var weeklyTiers: [LiveCheckinWeeklyTier] = []
        for (index, row) in weeklyRows.enumerated() {
            guard let days = LiveCheckinMoney.int(fromText: row.daysText) else {
                return (nil, "周打卡第 \(index + 1) 档的天数要填非负整数")
            }
            guard let cashCent = LiveCheckinMoney.cents(fromYuanText: row.cashText) else {
                return (nil, "周打卡第 \(index + 1) 档的金额要填不小于 0 的数字（元）")
            }
            weeklyTiers.append(
                LiveCheckinWeeklyTier(tier: row.tier, days: days, cashCent: cashCent)
            )
        }

        var poolTiers: [LiveCheckinPoolTier] = []
        for (index, row) in poolRows.enumerated() {
            guard let needDays = LiveCheckinMoney.int(fromText: row.needDaysText) else {
                return (nil, "月度瓜分第 \(index + 1) 档的达标天数要填非负整数")
            }
            guard let poolCent = LiveCheckinMoney.cents(fromYuanText: row.poolText) else {
                return (nil, "月度瓜分第 \(index + 1) 档的奖池要填不小于 0 的数字（元）")
            }
            guard let capCent = LiveCheckinMoney.cents(fromYuanText: row.capText) else {
                return (nil, "月度瓜分第 \(index + 1) 档的单人上限要填不小于 0 的数字（元）")
            }
            poolTiers.append(
                LiveCheckinPoolTier(needDays: needDays, poolCent: poolCent, capCent: capCent)
            )
        }

        var diligenceTiers: [LiveCheckinDiligenceTier] = []
        for (index, row) in diligenceRows.enumerated() {
            guard let rankMin = LiveCheckinMoney.int(fromText: row.rankMinText) else {
                return (nil, "勤奋榜第 \(index + 1) 档的起始名次要填非负整数")
            }
            guard let rankMax = LiveCheckinMoney.int(fromText: row.rankMaxText) else {
                return (nil, "勤奋榜第 \(index + 1) 档的结束名次要填非负整数")
            }
            guard let cashCent = LiveCheckinMoney.cents(fromYuanText: row.cashText) else {
                return (nil, "勤奋榜第 \(index + 1) 档的奖励要填不小于 0 的数字（元）")
            }
            diligenceTiers.append(
                LiveCheckinDiligenceTier(rankMin: rankMin, rankMax: rankMax, cashCent: cashCent)
            )
        }

        guard let minDays = LiveCheckinMoney.int(fromText: minDaysText) else {
            return (nil, "勤奋榜门槛天数要填非负整数")
        }

        // 两个可空字段：留空 = null（服务端就是这样理解 null 的）
        var expectedJoiners: Int?
        let joinersRaw = joinersText.trimmingCharacters(in: .whitespacesAndNewlines)
        if joinersRaw.isEmpty == false {
            guard let value = LiveCheckinMoney.int(fromText: joinersRaw) else {
                return (nil, "预计参与人数要填非负整数，或者留空")
            }
            expectedJoiners = value
        }

        var myRank: Int?
        let rankRaw = myRankText.trimmingCharacters(in: .whitespacesAndNewlines)
        if rankRaw.isEmpty == false {
            guard let value = LiveCheckinMoney.int(fromText: rankRaw) else {
                return (nil, "我的排名要填非负整数，或者留空")
            }
            myRank = value
        }

        // 服务端 note 上限 500 字（`normalizeCfg` 里 slice(0,500)），这里先截一刀，避免"存进去少了半句"
        let trimmedNote = String(note.trimmingCharacters(in: .whitespacesAndNewlines).prefix(500))

        let cfg = LiveCheckinCfg(
            enabled: enabled,
            minMinute: minMinute,
            minAcu: minAcu,
            weeklyTiers: weeklyTiers,
            myFansTier: myFansTier,
            poolTiers: poolTiers,
            expectedJoiners: expectedJoiners,
            diligenceTiers: diligenceTiers,
            minDays: minDays,
            myRank: myRank,
            note: trimmedNote
        )
        return (cfg, nil)
    }
}
