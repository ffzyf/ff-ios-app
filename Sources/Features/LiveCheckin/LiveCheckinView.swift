import SwiftUI

/// 快手开播打卡（「更多 → 快手开播打卡」全屏页）。
///
/// 与 Web 端同一套信息顺序（不可重排）：
/// **月份切换 → 月历 → 当日录入（sheet）→ 汇总卡 → 三赛道卡 → 操作（写入收益 / 导出 / 配置）**。
///
/// 四条数据纪律：
/// 1. **端侧零计算**：有效天数 / 总时长 / 预计收益 / 三条赛道的达标判定，
///    全部来自服务端 `summary`；页面只做"取哪个数、怎么排版"（有效只看时长，
///    端侧不按 ACU / 观看人数做任何判定）；
/// 2. 金额一律 `EarningsMoney.formatCents(_:)`（全工程唯一入口），`nil` 显示「—」；
/// 3. 断网时 `store.isOffline` 会亮「离线数据，可能非最新」角标，**不清空**已上屏的内容；
/// 4. 写操作走 sheet：保存成功即关闭，页面靠 `store.view` 的更新重绘（本地不拼数据）。
struct LiveCheckinView: View {

    @ObservedObject private var store = LiveCheckinStore.shared
    @ObservedObject private var auth = EarningsAuth.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.layoutMetrics) private var metrics

    /// 点开的日期（sheet 的 item：先写日期再置值，保证弹页读到的永远是刚点的那一格）
    @State private var daySelection: DaySelection?
    /// 配置面板（sheet）
    @State private var showsCfg: Bool = false
    /// 导出的 CSV 临时文件（分享用）
    @State private var exportFile: ExportFile?
    /// 今天（北京时区）。进页面时算一次：打卡是分钟级操作，跨零点的极端情况留给下次进入
    @State private var todayKey: String = LiveCheckinClock.todayKey()

    /// 一个月历槽位：`pad` 是 1 号之前的占位空格，`day` 是真实日期。
    ///
    /// 为什么合成一个枚举而不是两个 `ForEach`：同一个 `LazyVGrid` 里出现重复 ID
    /// （占位 `0..<offset` 与日期 `1...dayCount` 在 `offset >= 2` 时重叠）是未定义行为，
    /// 会把 1、2、3 号三格吞掉。两个 case 各自带序号，ID 空间不相交。
    private enum GridSlot: Hashable {
        case pad(Int)
        case day(Int)
    }

    /// 7 列等宽（周一 → 周日）。`spacing` 4 是 393 宽下 7 格还能放下两位数的上限
    private let calendarColumns: [GridItem] = Array(
        repeating: GridItem(.flexible(), spacing: 4),
        count: 7
    )
    /// 汇总卡 / 统计块的两列
    private let twoColumns: [GridItem] = [
        GridItem(.flexible(), spacing: Spacing.cardGap),
        GridItem(.flexible(), spacing: Spacing.cardGap)
    ]

    /// 显式空 init：`@State` / `@ObservedObject` 都是 private 存储属性，
    /// 会把自动生成的 memberwise init 降级成 private，跨文件 `LiveCheckinView()` 就调不到。
    init() {}

    var body: some View {
        ZStack(alignment: .top) {
            PageBackground(glow: false)

            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.sectionGap) {
                    header

                    if let errorText = store.errorText {
                        errorRow(errorText)
                    }

                    if let view = store.view {
                        content(view)
                    } else if store.isLoading {
                        loadingCard
                    } else {
                        emptyCard
                    }

                    footerNote
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Spacing.page)
                .padding(.top, 8)
                .padding(.bottom, Spacing.pageBottomInset)
                // 列宽：rail 档 = 画布 1080 + 页边距，否则 720（= 今天）。
                // iPhone 393 的 proposal 是 353 < 720 → `maxWidth` 不生效，逐像素与其它页一致。
                .pageColumn(metrics.railPageWidth)
            }
            .scrollIndicators(.hidden)
            .refreshable {
                await store.load(force: true)
            }
        }
        .overlay(alignment: .bottom) {
            PageToast(message: store.toastMessage)
        }
        .task(id: store.toastMessage) {
            guard store.toastMessage != nil else { return }
            try? await Task.sleep(for: .seconds(1.8))
            withAnimation(Motion.glassOut) {
                store.clearToast()
            }
        }
        .task {
            // 进页面拉一次（5 秒新鲜窗：切回来不会重复打接口）
            await store.load()
        }
        .refreshShortcut {
            Task { await store.load(force: true) }
        }
        // 导出：CSV 在临时目录里，交给系统分享面板（存文件 / 发给自己 / 用别的 App 打开）
        .sheet(item: $exportFile) { item in
            ShareSheet(items: [item.url])
        }
    }

    // MARK: - 正文

    @ViewBuilder
    private func content(_ view: LiveCheckinMonthView) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sectionGap) {
            monthSection
            if let notice = view.notice, notice.isEmpty == false {
                noticeRow(notice)
            }
            calendarSection(view)
            summarySection(view)
            tracksSection(view)
            actionsSection(view)
        }
    }

    // MARK: - 头部

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            IconGlassButton(icon: "chevron.left", size: 36, shortcut: "[") {
                dismiss()
            }
            .accessibilityLabel("返回")

            VStack(alignment: .leading, spacing: 2) {
                Text("快手开播打卡")
                    .font(Typography.titleL)
                    .tracking(Typography.trackingLarge)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                HStack(spacing: 6) {
                    Text(Formatters.monthTitle(store.month))
                        .font(Typography.captionXS)
                        .foregroundStyle(Theme.textTertiary)
                        .monospacedDigit()
                    if store.isOffline {
                        // 与 Web 同文案：这份数是本地缓存，可能不是最新
                        Text("· 离线数据，可能非最新")
                            .font(Typography.captionXS)
                            .foregroundStyle(Theme.statusWarn)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                }
            }

            Spacer(minLength: 8)

            Button {
                Haptics.light()
                Task { await store.load(force: true) }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.textSecondary)
                    .frame(width: 32, height: 32)
                    .background { Circle().fill(Theme.glassFill) }
                    // tapTarget 必须挂在 Button label 内部：overlay 成为 Button 子视图，
                    // 点击沿响应链冒泡到 action（挂外层会被 clear overlay 截获 hit-test）。
                    .tapTarget()
            }
            .buttonStyle(.plain)
            .accessibilityLabel("刷新打卡数据")
        }
    }

    // MARK: - 月份切换

    private var monthSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(title: "月份")
            GlassCard {
                HStack(spacing: 10) {
                    IconGlassButton(icon: "chevron.left", size: 32) {
                        shiftMonth(-1)
                    }
                    .accessibilityLabel("上个月")

                    Spacer(minLength: 0)

                    Text(Formatters.monthTitle(store.month))
                        .font(Typography.titleM)
                        .foregroundStyle(Theme.textPrimary)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)

                    Spacer(minLength: 0)

                    IconGlassButton(icon: "chevron.right", size: 32) {
                        shiftMonth(1)
                    }
                    .accessibilityLabel("下个月")
                }
                .padding(.horizontal, Spacing.smallCardPadding)
                .padding(.vertical, 10)
                // 右侧「本月」快捷回到当月：只有不在当月时才出现（在当月时它是噪音）
                .overlay(alignment: .bottomTrailing) {
                    if store.month != LiveCheckinClock.currentMonth() {
                        Button {
                            Haptics.light()
                            Task { await store.selectMonth(LiveCheckinClock.currentMonth()) }
                        } label: {
                            Text("回到本月")
                                .font(Typography.captionXS)
                                .foregroundStyle(Theme.limeInk)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .tapTarget()
                        }
                        .buttonStyle(.plain)
                        .padding(.trailing, 6)
                        .padding(.bottom, 2)
                    }
                }
            }
        }
    }

    /// 切月：先上屏本地缓存（有的话），再联网刷新（逻辑全在 Store 里）
    private func shiftMonth(_ offset: Int) {
        Haptics.light()
        let next = LiveCheckinClock.month(adding: offset, to: store.month)
        Task { await store.selectMonth(next) }
    }

    // MARK: - 公告 / 错误 / 空态

    private func noticeRow(_ notice: String) -> some View {
        GlassCard {
            HStack(spacing: 8) {
                Image(systemName: "info.circle")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.statusWarn)
                Text(notice)
                    .font(Typography.footnote)
                    .foregroundStyle(Theme.textSecondary)
                Spacer(minLength: 0)
            }
            .padding(Spacing.smallCardPadding)
        }
    }

    private func errorRow(_ message: String) -> some View {
        GlassCard {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.statusError)
                Text(message)
                    .font(Typography.footnote)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(3)
                Spacer(minLength: 0)
            }
            .padding(Spacing.smallCardPadding)
        }
    }

    private var loadingCard: some View {
        GlassCard {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small).tint(Theme.lime)
                Text("正在读取打卡数据…")
                    .font(Typography.footnote)
                    .foregroundStyle(Theme.textSecondary)
                Spacer(minLength: 0)
            }
            .padding(Spacing.cardPadding)
        }
    }

    private var emptyCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                Text(auth.isLoggedIn ? "还没读到这个月的打卡数据" : "需要先登录收益工作台")
                    .font(Typography.titleS)
                    .foregroundStyle(Theme.textPrimary)
                Text(auth.isLoggedIn
                     ? "下拉刷新一次，或者待会儿再来。"
                     : "打卡与收益共用同一套登录（ce_auth 会话）。先在「收益」页用访问密码登录一次，回来就能用。")
                    .font(Typography.caption)
                    .foregroundStyle(Theme.textTertiary)
                    .lineSpacing(Typography.lineSpacing(fontSize: 12, multiple: 1.5))
                if auth.isLoggedIn {
                    Button {
                        Haptics.light()
                        Task { await store.load(force: true) }
                    } label: {
                        Text("重新读取")
                    }
                    .buttonStyle(PrimaryCTAStyle())
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Spacing.cardPadding)
        }
    }

    // MARK: - 月历

    private func calendarSection(_ view: LiveCheckinMonthView) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(title: "月历")
            GlassCard {
                VStack(alignment: .leading, spacing: 6) {
                    weekdayHeader
                    LazyVGrid(columns: calendarColumns, spacing: 4) {
                        // **只允许一个 ForEach**：ID 唯一性由 `GridSlot` 的 case 保证（见枚举注释）
                        ForEach(calendarSlots(month: view.month), id: \.self) { slot in
                            switch slot {
                            case .pad:
                                Color.clear.frame(height: 44)
                            case .day(let day):
                                calendarCell(day: day, month: view.month)
                            }
                        }
                    }
                }
                .padding(Spacing.smallCardPadding)
            }
            // 弹页挂在月历自己身上，不挂在页面根视图：同一个视图上挂多个 `.sheet`
            // 在 SwiftUI 里会互相遮蔽，只有后挂的那个能弹出来。挂在子视图上各归各的宿主。
            .sheet(item: $daySelection) { selection in
                LiveCheckinDaySheet(date: selection.id)
            }
        }
    }

    /// 当月网格槽位：1 号之前补 `mondayOffset` 个占位（周一为首列），再跟 1…dayCount。
    /// 偏移收进 `0...6`；`dayCount` 异常时给空数组，避免 `1...0` 这种非法区间。
    private func calendarSlots(month: String) -> [GridSlot] {
        let offset = min(max(0, LiveCheckinClock.mondayOffset(ofMonth: month)), 6)
        let count = LiveCheckinClock.dayCount(in: month)
        let pads = (0..<offset).map { GridSlot.pad($0) }
        guard count > 0 else { return pads }
        return pads + (1...count).map { GridSlot.day($0) }
    }

    private var weekdayHeader: some View {
        HStack(spacing: 4) {
            ForEach(["一", "二", "三", "四", "五", "六", "日"], id: \.self) { label in
                Text(label)
                    .font(Typography.captionXS)
                    .foregroundStyle(Theme.textTertiary)
                    .frame(maxWidth: .infinity)
            }
        }
    }

    /// 月历一格：日期数字 + 状态字（有效 / 无效 / 预填）。
    ///
    /// 状态字是服务端 `days[date].valid` 的**原样呈现** —— 端侧不按 cfg 重算有效日
    /// （cfg 一改，历史日期的 valid 会跟着变，只有服务端知道最新口径）。
    private func calendarCell(day: Int, month: String) -> some View {
        let key = LiveCheckinClock.dayKey(month: month, day: day)
        let record = store.view?.days[key]
        let isToday = key == todayKey
        let isFuture = LiveCheckinClock.isFuture(key, today: todayKey)
        let tint = cellTint(record: record, isFuture: isFuture)

        return Button {
            Haptics.light()
            daySelection = DaySelection(id: key)
        } label: {
            VStack(spacing: 1) {
                Text(String(day))
                    .font(Typography.captionXS)
                    .foregroundStyle(tint)
                    .monospacedDigit()
                    .lineLimit(1)
                Text(cellTag(record: record, isFuture: isFuture))
                    .font(Typography.captionXS)
                    .foregroundStyle(tint.opacity(0.85))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .background {
                RoundedRectangle(cornerRadius: Radius.insideCard, style: .continuous)
                    .fill(cellFill(record: record))
            }
            .overlay {
                if isToday {
                    RoundedRectangle(cornerRadius: Radius.insideCard, style: .continuous)
                        .strokeBorder(Theme.lime, lineWidth: 1.5)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: Radius.insideCard, style: .continuous))
        }
        .buttonStyle(PressableStyle(scale: 0.94))
        .accessibilityLabel(accessibilityText(day: day, record: record, isToday: isToday, isFuture: isFuture))
    }

    private func cellTint(record: LiveCheckinDay?, isFuture: Bool) -> Color {
        if isFuture { return Theme.textTertiary }
        guard let record = record else { return Theme.textTertiary }
        return record.valid ? Theme.limeInk : Theme.statusWarn
    }

    private func cellFill(record: LiveCheckinDay?) -> Color {
        guard let record = record else { return Color.clear }
        return record.valid ? Theme.lime.opacity(0.16) : Theme.statusWarn.opacity(0.16)
    }

    private func cellTag(record: LiveCheckinDay?, isFuture: Bool) -> String {
        if isFuture { return "预填" }
        guard let record = record else { return "" }
        return record.valid ? "有效" : "无效"
    }

    private func accessibilityText(day: Int, record: LiveCheckinDay?, isToday: Bool, isFuture: Bool) -> String {
        var parts: [String] = ["\(day) 日"]
        if isToday { parts.append("今天") }
        if isFuture { parts.append("未来日期，可预填") }
        if let record = record {
            parts.append(record.valid ? "有效" : "无效")
            parts.append("\(record.min) 分钟")
        }
        return parts.joined(separator: "，")
    }

    // MARK: - 汇总卡

    private func summarySection(_ view: LiveCheckinMonthView) -> some View {
        let summary = view.summary
        return VStack(alignment: .leading, spacing: 0) {
            SectionHeader(title: "汇总")
            GlassCard {
                LazyVGrid(columns: twoColumns, spacing: Spacing.cardGap) {
                    statBlock(title: "有效天数", value: "\(summary.validDays) 天")
                    statBlock(title: "总时长", value: minutesText(summary.totalMinutes))
                    statBlock(
                        title: "预计总收益",
                        value: EarningsMoney.formatCents(summary.totalEstimateCent),
                        accent: true
                    )
                }
                .padding(Spacing.cardPadding)
            }
        }
    }

    private func statBlock(title: String, value: String, accent: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Eyebrow(text: title)
            Text(value)
                .font(Typography.titleM)
                .foregroundStyle(accent ? Theme.limeInk : Theme.textPrimary)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.55)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// 分钟数 → 「12 小时 30 分」/「45 分钟」。只是单位换写，不改任何数。
    private func minutesText(_ minutes: Int) -> String {
        if minutes < 60 { return "\(minutes) 分钟" }
        let hours = minutes / 60
        let rest = minutes % 60
        return rest == 0 ? "\(hours) 小时" : "\(hours) 小时 \(rest) 分"
    }

    // MARK: - 三赛道卡

    private func tracksSection(_ view: LiveCheckinMonthView) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(title: "三条赛道")
            VStack(spacing: Spacing.cardGap) {
                trackCard(weeklyTrack(view))
                trackCard(poolTrack(view))
                trackCard(diligenceTrack(view))
            }
        }
    }

    /// 一条赛道的展示模型（只有文案与"够不够"的判断，没有任何金额计算）
    private struct TrackDisplay {
        let title: String
        let amountText: String
        let stateText: String
        let reached: Bool
        let detail: String?
    }

    private func trackCard(_ item: TrackDisplay) -> some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .center, spacing: 8) {
                    Text(item.title)
                        .font(Typography.titleS)
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    Text(item.stateText)
                        .font(Typography.captionXS)
                        .foregroundStyle(item.reached ? Theme.limeInk : Theme.statusWarn)
                        .lineLimit(1)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background {
                            Capsule().fill(
                                item.reached ? Theme.lime.opacity(0.16) : Theme.statusWarn.opacity(0.16)
                            )
                        }
                }
                Text(item.amountText)
                    .font(Typography.metricM)
                    .foregroundStyle(Theme.textPrimary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                if let detail = item.detail, detail.isEmpty == false {
                    Text(detail)
                        .font(Typography.captionXS)
                        .foregroundStyle(Theme.textTertiary)
                        .lineLimit(2)
                }
            }
            .padding(Spacing.smallCardPadding)
        }
    }

    /// 周打卡：`weekly` 合计金额 + 看「本周」（当月看含今天的那一周，其它月看最后一周）。
    /// `cashCent > 0` 即已达标，否则用服务端给的 `nextTierGap`。
    private func weeklyTrack(_ view: LiveCheckinMonthView) -> TrackDisplay {
        let weekly = view.summary.weekly
        let total = weekly.reduce(0) { $0 + $1.cashCent }
        let week = focusWeek(weekly)
        let reached = (week?.cashCent ?? 0) > 0

        let state: String
        if reached {
            state = "已达标"
        } else if let week = week {
            state = "还差 \(week.nextTierGap) 天"
        } else {
            state = "—"
        }

        var detailParts: [String] = []
        if let week = week {
            detailParts.append("本周 \(week.validDays) 天")
            detailParts.append("\(Formatters.dayTitle(week.weekStart))–\(Formatters.dayTitle(week.weekEnd))")
        }
        detailParts.append("我的粉丝档 \(view.cfg.myFansTier)")

        return TrackDisplay(
            title: "周打卡",
            amountText: EarningsMoney.formatCents(total),
            stateText: state,
            reached: reached,
            detail: detailParts.joined(separator: " · ")
        )
    }

    /// 当月取"含今天"的那一周，其它月取 `weekly.last`（与 Web 一致）
    private func focusWeek(_ weekly: [LiveCheckinWeekly]) -> LiveCheckinWeekly? {
        guard weekly.isEmpty == false else { return nil }
        if store.month == LiveCheckinClock.currentMonth(),
           let hit = weekly.first(where: { todayKey >= $0.weekStart && todayKey <= $0.weekEnd }) {
            return hit
        }
        return weekly.last
    }

    /// 月度瓜分：`pool.estimateCent != nil` → 已达标 + 金额；
    /// 否则在 `cfg.poolTiers` 里找比 `validDays` 大的最小 `needDays`，算还差几天。
    private func poolTrack(_ view: LiveCheckinMonthView) -> TrackDisplay {
        let pool = view.summary.pool
        let validDays = view.summary.validDays

        // `reachedTier` 为 null 时即使 `estimateCent` 是 0 也不算达标
        // （活动停用时服务端就是 `{reachedTier: null, estimateCent: 0}`）
        let reached = (pool.estimateCent != nil) && (pool.reachedTier != nil)
        let amountText = pool.estimateCent.map { EarningsMoney.formatCents($0) } ?? "—"

        let state: String
        if reached {
            state = "已达标"
        } else if view.notice != nil {
            state = "—"
        } else if let need = nextPoolNeedDays(view.cfg.poolTiers, validDays: validDays) {
            state = "还差 \(max(0, need - validDays)) 天"
        } else {
            state = "—"
        }

        var detailParts: [String] = []
        if let joiners = pool.joiners {
            detailParts.append("预计 \(joiners) 人参与")
            if pool.capped { detailParts.append("已触单人上限") }
        } else {
            detailParts.append("还没填预计参与人数")
        }
        if let tier = pool.reachedTier {
            detailParts.append("已到 \(tier) 天档")
        }

        return TrackDisplay(
            title: "月度瓜分",
            amountText: amountText,
            stateText: state,
            reached: reached,
            detail: detailParts.joined(separator: " · ")
        )
    }

    /// 比 `validDays` 大的最小 `needDays`（"下一档还差几天"只用来算差值，不参与任何金额）
    private func nextPoolNeedDays(_ tiers: [LiveCheckinPoolTier], validDays: Int) -> Int? {
        return tiers.map { $0.needDays }.filter { $0 > validDays }.min()
    }

    /// 勤奋榜：`eligible` → 已达标（`pending` 显示「待定」）；否则还差 `minDays - validDays` 天。
    private func diligenceTrack(_ view: LiveCheckinMonthView) -> TrackDisplay {
        let diligence = view.summary.diligence
        let validDays = view.summary.validDays

        let reached = diligence.eligible
        let state: String
        let amountText: String

        if diligence.eligible {
            state = diligence.isPending ? "待定" : "已达标"
            // 待定 = 排名还没填，金额还没定，显示「—」而不是 ¥0.00
            amountText = diligence.isPending ? "—" : EarningsMoney.formatCents(diligence.cashCent)
        } else {
            state = "还差 \(max(0, view.cfg.minDays - validDays)) 天"
            amountText = "—"
        }

        var detailParts: [String] = []
        if let rank = diligence.rank {
            detailParts.append("我的排名 第 \(rank) 名")
        } else {
            detailParts.append("排名还没填")
        }
        detailParts.append("门槛 \(view.cfg.minDays) 天")
        if diligence.status == LiveCheckinContract.DiligenceStatus.unmatched.rawValue {
            detailParts.append("排名未落在奖励档位内")
        }

        return TrackDisplay(
            title: "勤奋榜",
            amountText: amountText,
            stateText: state,
            reached: reached,
            detail: detailParts.joined(separator: " · ")
        )
    }

    // MARK: - 操作

    private func actionsSection(_ view: LiveCheckinMonthView) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(title: "操作")
            GlassCard {
                VStack(alignment: .leading, spacing: Spacing.cardGap) {
                    if view.summary.committed {
                        HStack(spacing: 6) {
                            Image(systemName: "checkmark.seal.fill")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Theme.limeInk)
                            Text("本月收益已写入收益账本")
                                .font(Typography.footnote)
                                .foregroundStyle(Theme.textSecondary)
                                .lineLimit(2)
                            Spacer(minLength: 0)
                        }
                    } else {
                        Button {
                            Haptics.light()
                            Task { await store.commit() }
                        } label: {
                            if store.isWriting {
                                ProgressView().controlSize(.small).tint(Theme.onLime)
                            } else {
                                Text("写入收益")
                            }
                        }
                        .buttonStyle(PrimaryCTAStyle())
                        .disabled(store.isWriting)
                        .opacity(store.isWriting ? 0.7 : 1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    HStack(spacing: 10) {
                        Button {
                            exportCSV()
                        } label: {
                            Text("导出 CSV")
                        }
                        .buttonStyle(SecondaryCTAStyle())
                        .disabled(store.isWriting)

                        Button {
                            Haptics.light()
                            showsCfg = true
                        } label: {
                            Text("配置")
                        }
                        .buttonStyle(SecondaryCTAStyle())

                        Spacer(minLength: 0)
                    }

                    if store.pendingCount > 0 {
                        Text("有 \(store.pendingCount) 条离线修改，联网后自动同步")
                            .font(Typography.captionXS)
                            .foregroundStyle(Theme.statusWarn)
                            .lineLimit(2)
                    }
                }
                .padding(Spacing.cardPadding)
            }
            // 配置弹页挂在操作卡自己身上（理由同月历那一处 `.sheet`）
            .sheet(isPresented: $showsCfg) {
                LiveCheckinCfgSheet()
            }
        }
    }

    /// 导出 CSV：**带 Cookie 下载**成临时文件再分享。
    ///
    /// 为什么不是把 URL 丢给 Safari：`GET /{month}/export.csv` 需要 `ce_auth`，
    /// 浏览器里没有这个会话 Cookie，会拿到 401 的 JSON。
    private func exportCSV() {
        Haptics.light()
        Task {
            if let url = await store.downloadExport() {
                Haptics.success()
                exportFile = ExportFile(url: url)
            }
        }
    }

    // MARK: - 页脚

    private var footerNote: some View {
        Text("App 里能记每天的数据、改整份活动配置、把预计收益写进收益账本。算法与金额都在服务端，App 只显示服务端算好的结果；断网时显示上次的缓存。")
            .font(Typography.captionXS)
            .foregroundStyle(Theme.textTertiary)
            .lineSpacing(Typography.lineSpacing(fontSize: 11, multiple: 1.5))
            .padding(.horizontal, 4)
    }
}

// MARK: - sheet 的 item 包装

/// 点开的日期（`Identifiable` 只为 `.sheet(item:)` 用）
private struct DaySelection: Identifiable {
    let id: String
}

/// 导出的 CSV 临时文件（`Identifiable` 只为 `.sheet(item:)` 用；每次下载都是新的一行）
private struct ExportFile: Identifiable {
    let id = UUID()
    let url: URL
}
