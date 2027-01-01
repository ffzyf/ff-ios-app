import SwiftUI
import Foundation

/// 红石日历（Tab 2 主页面，P04）。
///
/// 结构：标题 + 攻略入口 → 「下一场」条 → 翻月器 → 月历网格 → 「本月分布」折叠图 → 规律入口。
/// 数据全部来自 `RockStore`（页面不发请求，§7.3 唯一入口）。`gridBody` 的状态优先级是
/// **有响应 > 空月 > 加载/失败**：弱网下翻月不会把已经在看的月份闪成骨架屏（PRD §7）。
struct RockCalendarView: View {
    @EnvironmentObject private var rock: RockStore
    @EnvironmentObject private var guide: RockGuideStore
    /// 活动日历的状态源（**单例 + `@ObservedObject`**：它也会在 sheet 模态里被读写，
    /// 模态呈现不保证继承环境对象，与 `EarningsAuth` 同一理由）。
    ///
    /// 只用于两件事：活动段的 `pageGroups` 分支、以及活动段的一次性 toast。
    /// 红石段的任何数据流都不经过它（`RockStore` 一行没动）。
    @ObservedObject private var activity = ActivityStore.shared
    /// 尺寸模型（设计文档 §3.3）：红石是三个会做两列的页面之一 ——
    /// 月历是 7 列网格，拉宽只让格子变胖；右侧 368 恰好放"下一场／分布／规律"。
    @Environment(\.layoutMetrics) private var metrics

    /// 当前弹层。用**一个** sheet 装两种内容（某天场次 / 规律说明）：
    /// 同一个视图上挂两个 `.sheet` 在 iOS 上容易互相顶掉，改成一个 sheet 派发最稳。
    ///
    /// 驱动方式从 `.sheet(item:)` 改成 `.sheet(isPresented:)` + 手动排队，
    /// 因为 iOS 18 上 `.sheet(item:)` 直接换 item（或关掉后立刻重开）会丢 `.presentationDetents`
    /// 弹成全屏（FB17115890 / SO 77033853）。这里的三个状态配合 `presentSheet(_:)` 做排队：
    /// `isSheetPresented` 是实际呈现开关、`isSheetDismissing` 是「正在收起」、
    /// `pendingSheet` 是收起期间被点中的下一个弹层（等 `onDismiss` 后再弹）。
    @State private var activeSheet: RockSheet?
    @State private var isSheetPresented: Bool = false
    @State private var isSheetDismissing: Bool = false
    @State private var pendingSheet: RockSheet?
    @State private var showsGuide: Bool = false
    /// 「红石 | 活动」分段（AC-01：不新增底栏 Tab，只在红石页内切段）
    @State private var segment: RockSegment = .redstone
    /// 主列实测高度。副列要撑到同一高度，里面的 `Spacer(minLength: 32)` 才吸得到差额
    /// （理由见 `View.measureHeight(into:)` 的注释）。首帧为 0 = 按内容自然高。
    @State private var mainColumnHeight: CGFloat = 0

    /// 显式空 init：`@State` / `@EnvironmentObject` 是 private 存储属性，会把自动生成的
    /// memberwise init 降级成 private，跨文件 `RockCalendarView(scrollPosition:)` 就编译不过（同 `RootView`）。
    let scrollPosition: Binding<ScrollPosition>

    init(scrollPosition: Binding<ScrollPosition>) {
        self.scrollPosition = scrollPosition
    }

    var body: some View {
        ScrollView {
            // 组间 32 / 组内 12：改版前 6 个块全部 `cardGap 12` 等距平铺，
            // 月历（336pt）与 32pt 高的翻月器被同样对待，重块被轻块夹住（设计报告 §3.2）
            VStack(alignment: .leading, spacing: Spacing.sectionGapLoose) {
                VStack(alignment: .leading, spacing: 14) {
                    header
                    segmentPicker
                }
                pageGroups
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Spacing.page)
            .padding(.top, 8)
            .padding(.bottom, Spacing.pageBottomInset)
            // 列宽：rail 档 = 画布 1080 + 页边距 40（主列 680 / 栏距 32 / 副列 368），
            // 否则 = 720（= 今天，834 竖屏 / 1024 竖屏 / 所有 compact 尺寸都走这条）。
            // `railPageWidth` 已经含页边距，页面里不再加 `+ Spacing.page * 2`（加了主列会宽 40、
            // 月历 7 格每格多 5pt，副列被挤出画布）。
            .pageColumn(metrics.railPageWidth)
        }
        .scrollPosition(scrollPosition)
        .pageScrollLight()
        .scrollIndicators(.hidden)
        // 顶部细条占自己的高度，不压标题、不遮内容（与概览页同一手法）
        .safeAreaInset(edge: .top, spacing: 0) {
            bannerArea
        }
        // 活动段的一次性提示（已保存 / 已删除）：红石段该值为 nil → 传空串 → `PageToast`
        // 整块不渲染，观感零变化（`PageToast` 把空文案当「没有 toast」）。
        .overlay(alignment: .bottom) {
            if segment == .activity {
                PageToast(message: activity.toastMessage ?? "")
            }
        }
        // 下拉刷新按段分流：红石段仍走原来的 `rock.refresh()`（含规律），活动段只刷活动月
        .refreshable {
            if segment == .activity {
                await activity.refresh()
            } else {
                await rock.refresh()
            }
        }
        // ⌘R：与下拉刷新同一套分流，不另开请求路径
        .refreshShortcut {
            if segment == .activity {
                Task { await activity.refresh() }
            } else {
                Task { await rock.refresh() }
            }
        }
        .sheet(isPresented: $isSheetPresented, onDismiss: {
            isSheetDismissing = false
            guard let next = pendingSheet else { return }
            pendingSheet = nil
            // 再等一拍：旧 presentation 完全释放后再弹新的，避开 iOS 18 快速重弹丢 detent 的 bug
            DispatchQueue.main.async {
                activeSheet = next
                isSheetPresented = true
            }
        }) {
            if let sheet = activeSheet {
                RockSheetContent(sheet: sheet, rules: rock.rules, usesFallback: rock.rulesFallback)
                    .id(sheet.id)
            }
        }
        .onChange(of: isSheetPresented) { _, presented in
            if !presented { isSheetDismissing = true }
        }
        .fullScreenCover(isPresented: $showsGuide) {
            // 显式再注入一次环境对象：不依赖模态呈现是否继承（与文章详情同一约定）
            RockGuideView()
                .environmentObject(guide)
        }
        .task {
            await rock.loadSchedule()
            await rock.loadRules()
        }
        // 首次切到活动段才拉活动月（`segment` 初始为红石 → 这一发不会拖慢红石首屏）
        .task(id: segment) {
            guard segment == .activity else { return }
            await activity.load()
        }
    }

    // MARK: - 弹层呈现

    /// 弹出红石页的某一种弹层（当日详情 / 规律说明）。
    ///
    /// iOS 18 SwiftUI bug（FB17115890）：弹层还没完全收起就弹下一个（或同一个 sheet 直接换 item），
    /// 系统偶尔会忽略 `presentationDetents`，把自适应高度的弹层弹成整屏。
    /// 这里把「正在展示 / 正在收起」期间的点击排队，等 `onDismiss` 之后再弹。
    private func presentSheet(_ sheet: RockSheet) {
        if isSheetPresented || isSheetDismissing {
            pendingSheet = sheet
            return
        }
        activeSheet = sheet
        isSheetPresented = true
    }

    // MARK: - 分段

    /// 「红石 | 活动」分段（AC-01）。
    ///
    /// 放在 `header` 之下、`pageGroups` 之上：切段只换下面的内容块，标题与攻略入口两段共用。
    /// 用系统 `.pickerStyle(.segmented)`（先例 `ZGShareView`）而不是自绘按钮 ——
    /// 系统控件自带无障碍语义（VoiceOver 读「红石，按钮，已选中 1/2」）与 iPad 键盘方向键支持。
    private var segmentPicker: some View {
        Picker("分段", selection: $segment) {
            ForEach(RockSegment.allCases, id: \.self) { item in
                Text(item.title).tag(item)
            }
        }
        .pickerStyle(.segmented)
        .frame(minHeight: 44)
        .accessibilityLabel("红石 / 活动")
    }

    // MARK: - 分组排布（单列 / rail）

    /// rail 档的写法：**同一个 body 里分支**，不复制两份布局。
    ///
    /// 四个分组各自只是一个属性，定义只有一份；这里分叉的只有"谁在谁上面"这件事 ——
    /// 而这正是宽屏真正要改的东西（宽屏把「下一场／今日场次／分布／规律」从月历**下面**
    /// 搬到**右边**，并补一组今天还没有过场次的场内清单）。
    ///
    /// 窄屏分支的视图顺序、间距与 3.7.0 完全一致：下一场 → 月历 → 分布 → 规律。
    /// 顺序写反（比如把 `nextEventBar` 放到 `monthGroup` 之后）是这一页最隐蔽的回归 ——
    /// 因为它依然"看起来正常"，只是信息层级被悄悄换了。
    @ViewBuilder
    private var pageGroups: some View {
        if segment == .activity {
            activityColumn
        } else {
            redstoneGroups
        }
    }

    /// 活动段：**只有一列**（月历 + 翻月器 + 导入入口），宽档下也按主列宽度排。
    ///
    /// 为什么不参与 `mainColumnHeight` / `sideColumnHeight` 的联动：那两个值是为了把
    /// 红石副列的「规律」压到与月历同底（副列里有 `Spacer` 要吃差额）。活动段没有副列，
    /// 一旦它也去写 `mainColumnHeight`，切回红石段时副列会拿到一个属于活动的错误高度。
    private var activityColumn: some View {
        ActivityCalendarView()
            .frame(maxWidth: metrics.usesRail ? metrics.railMainWidth : .infinity, alignment: .leading)
    }

    /// 红石段：**与本次改动前逐字相同**（四个分组、rail 双栏、量高联动全部原样）。
    @ViewBuilder
    private var redstoneGroups: some View {
        if metrics.usesRail {
            HStack(alignment: .top, spacing: Layout.columnGap) {
                monthGroup
                    // 主列宽 = 画布 − 栏距 − 副列 = 680（从画布算，不写死：
                    // Stage Manager 拖到 1100 时主列自动变窄，副列才不会被挤出画布）。
                    // 用 `maxWidth` 而不是 `width`：不足时也不会横向溢出被裁。
                    .frame(maxWidth: metrics.railMainWidth)
                    .measureHeight(into: $mainColumnHeight)
                sideColumn
                    .frame(width: Layout.sideColumnWidth)
                    // 高度跟主列走，`Spacer` 才吸得到差额（见 `sideColumnHeight` 的注释）。
                    // 用 `minHeight` 而不是 `height`：副列内容比主列高时（红石今天 4 场，
                    // 副列 500 > 主列 481）固定高度会把最后一组顶出卡片；`minHeight` 让它在
                    // 内容更高时自然长高、更矮时仍然撑到主列高度（`Spacer` 吃差额、底边齐平）。
                    .frame(minHeight: sideColumnHeight, alignment: .top)
            }
        } else {
            nextEventBar
            monthGroup
            distributionGroup
            rulesGroup
        }
    }

    /// 副列高度：量到主列才给值，首帧（0）给 `nil` = 按内容自然高。
    ///
    /// 为什么不写死 481（设计文档给的"主列 481"）：月历行数随月份变（10 月是 5 行、11 月是 6 行），
    /// 写死会让 5 行的月份右下角空出 64pt、6 行的月份把「规律」压出画布。
    private var sideColumnHeight: CGFloat? {
        return mainColumnHeight > 0 ? mainColumnHeight : nil
    }

    /// 宽档副列：`NextEventBar` → 「今日场次」→ 分布 → `Spacer` → 规律（设计文档 §4.2）。
    ///
    /// `Spacer(minLength: 32)` 放在"会变长的内容"之后、最后一组之前：副列比主列短时它吃掉差额、
    /// 把「规律」压到与月历同底；副列更长时它只吸不放（不生效），此时主列底部留白。
    /// 这就是"右下角漏一块"被修掉的地方 —— 不塞东西，只把最后一组压到底边。
    private var sideColumn: some View {
        VStack(alignment: .leading, spacing: Spacing.sectionGapLoose) {
            nextEventBar
            RockTodayColumn(day: todayRow)
            distributionGroup
            Spacer(minLength: Layout.columnGap)
            rulesGroup
        }
    }

    /// 侧栏「今日场次」的数据：**今天那一条**（`visibleDays` 里通常只有今天一天是"当天"）。
    /// 取不到（那个月还没加载 / 今天没排期）→ 组件整块不渲染，副列由 `Spacer` 把规律压到底。
    private var todayRow: RedstoneDay? {
        let todayKey = RedstoneClock.dayKey(Date())
        return rock.visibleDays.first { $0.date == todayKey }
    }

    /// 单独提出来是为了让"窄屏 / 宽屏两条路径引用同一个定义"，
    /// 而不是在 `pageGroups` 里各写一遍 `NextEventBar(days: rock.allLoadedDays)`。
    private var nextEventBar: some View {
        NextEventBar(days: rock.allLoadedDays)
    }

    // MARK: - 标题

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text("红石")
                    .font(Typography.display)
                    .tracking(Typography.trackingLarge)
                    .foregroundStyle(Theme.textPrimary)
                Text(subtitle)
                    .font(Typography.footnote)
                    .foregroundStyle(Theme.textTertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Button {
                Haptics.light()
                showsGuide = true
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "photo.on.rectangle")
                        .font(.system(size: 12, weight: .semibold))
                    Text("攻略")
                        .font(Typography.footnoteMedium)
                }
                .foregroundStyle(Theme.limeInk)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .glassSurface(.floating, in: Capsule())
            }
            .buttonStyle(PressableStyle())
            .accessibilityLabel("打开攻略")
        }
    }

    private var subtitle: String {
        // 活动段换一句副标题：标题仍是「红石」（两段共用同一个页头，这是 AC-01 的形态），
        // 但副标题必须说清当前在看什么，否则「月历 · 场次 · 规律」会与下面的内容对不上。
        if segment == .activity { return "月历 · 活动 · 公告导入" }
        if let ranges = rock.visibleResponse?.coveredRanges {
            let trimmed = ranges.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return "已生成 " + trimmed }
        }
        return "月历 · 场次 · 规律"
    }

    // MARK: - 分组

    /// 「本月」组：分区标题 + 翻月器（塞进标题右侧插槽）+ 月历。
    ///
    /// 翻月器原来独立占一行 40pt、前后各 12pt，白白吃掉一屏的 64pt；
    /// 塞进插槽之后，它和"本月"这个标题说的是同一件事，也就该在同一行（报告 §4.2）。
    private var monthGroup: some View {
        VStack(alignment: .leading, spacing: 0) {
            // `SectionHeader` 自带 12pt 下距，所以只用 spacing 0 的 VStack 就是"标题 + 12 + 内容"
            SectionHeader(title: "本月") {
                monthSwitcher
            }

            if showsMonthEmptyNote {
                Text("本月排期尚未生成")
                    .font(Typography.footnote)
                    .foregroundStyle(Theme.textTertiary)
                    .padding(.bottom, Spacing.gridUnit)
            }

            gridCard
        }
    }

    /// 「本月分布」组：折叠图从"和月历同级的一张卡"降级成月历之后的第二层信息。
    ///
    /// 分区标题写「场次分布」而不是「本月分布」：卡内那一行本身就是展开开关（写的是「本月分布」），
    /// 分区标题若与它同名，同一句话上下相距 30pt 出现两次会被读成 bug。
    /// 「场次」这个词来自本页副标题（月历 · 场次 · 规律），不是新造的区块名。
    private var distributionGroup: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(title: "场次分布")
            MonthDistributionCard(days: rock.visibleDays)
        }
    }

    /// 「规律」组：原来是一行没有归属的 `GlassListRow`，现在给它一个 22pt 的分区标题。
    /// 同样不同名重复：行内写的是「为什么是这天？」，分区说清"这是一组规律说明"就够。
    private var rulesGroup: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(title: "规律")
            rulesRow
        }
    }

    // MARK: - 翻月

    /// 翻月器（现在住在「本月」的右侧插槽里，所以去掉了两端 `Spacer` 与整行高度）
    private var monthSwitcher: some View {
        HStack(spacing: 8) {
            monthArrow(icon: "chevron.left", enabled: rock.canShiftBackward, offset: -1, label: "上个月")
            Text(Formatters.monthTitle(rock.visibleMonth))
                // 17pt：它紧挨着 22pt 的分区标题，再大就变成"两个标题"
                .font(Typography.titleS)
                .foregroundStyle(Theme.textPrimary)
                .monospacedDigit()
                .lineLimit(1)
            monthArrow(icon: "chevron.right", enabled: rock.canShiftForward, offset: 1, label: "下个月")
        }
    }

    /// 只有"明确拿到了这个月但一条都没有"时才提示；加载中不提示（否则会闪一下）
    private var showsMonthEmptyNote: Bool {
        guard let response = rock.visibleResponse else { return false }
        return response.items.isEmpty
    }

    private func monthArrow(icon: String, enabled: Bool, offset: Int, label: String) -> some View {
        Button {
            Haptics.selection()
            withAnimation(Motion.tab) {
                rock.shiftMonth(by: offset)
            }
        } label: {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                // 不可用时只靠颜色区分：`.opacity()` 只允许作用在 `Theme.*` token 上
                // （PRD §3.4：透明度只能出现在 Theme 的 dyn/dyna 里），所以这里不再叠一层透明度
                .foregroundStyle(enabled ? Theme.textSecondary : Theme.textTertiary)
                .frame(width: 32, height: 32)
                .background { Circle().fill(Theme.surfaceTint2) }
        }
        .buttonStyle(PressableStyle())
        .disabled(!enabled)
        // ⌘← / ⌘→ 翻月（设计文档 §7.1）。挂在既有 Button 上、不新增视图 ——
        // 翻月本来就是"左右"这件事，方向键是最不需要记的映射。
        // 用 `offset` 决定方向而不是再传一个参数：两处（左/右）各调一次，
        // 多一个参数就多一处可以让"图标向左、快捷键向右"的错配活下来的地方。
        // `.disabled(!enabled)` 对快捷键同样生效：到头了按 ⌘→ 不会有任何反应。
        .keyboardShortcut(offset < 0 ? .leftArrow : .rightArrow, modifiers: .command)
        .accessibilityLabel(label)
    }

    // MARK: - 月历

    private var gridCard: some View {
        GlassCard(level: .card) {
            gridBody
                .padding(Spacing.cardPadding)
        }
    }

    @ViewBuilder
    private var gridBody: some View {
        if let response = rock.visibleResponse {
            if response.items.isEmpty {
                RockMonthStateView(
                    mode: .empty,
                    onShowRules: { presentSheet(.rules) },
                    onReturnCurrent: returnCurrentAction
                )
            } else {
                RedstoneMonthGrid(
                    monthKey: rock.visibleMonth,
                    days: response.items,
                    todayKey: RedstoneClock.dayKey(Date()),
                    // 宽档格子 64 高（7 格各 88.3×64，1.38:1）：560→680 带来的是格宽 +17，
                    // 只加宽不加高会让格子从 1.27:1 变成 1.38:1 的"扁片"，
                    // 高度跟着 +8 才是"同一块格子变大了"（设计文档 §4.2）。
                    cellHeight: metrics.usesRail ? 64 : 56
                ) { day in
                    presentSheet(.day(day))
                }
            }
        } else if let error = rock.lastError, !rock.isLoading {
            RockMonthStateView(
                mode: .failed(error),
                onRetry: { Task { await rock.loadSchedule(month: rock.visibleMonth, force: true) } }
            )
        } else {
            RockMonthStateView(mode: .loading)
        }
    }

    /// 「回到本月」的动作；当前就在本月时返回 nil（按钮不渲染）。
    /// 不用三元表达式内联一个闭包：`cond ? nil : { … }` 在上下文里推断 `(() -> Void)?` 容易失败。
    private var returnCurrentAction: (() -> Void)? {
        guard rock.visibleMonth != rock.currentMonthKey else { return nil }
        return { rock.returnToCurrentMonth() }
    }

    // MARK: - 规律入口

    private var rulesRow: some View {
        GlassListRow(
            icon: "questionmark.circle",
            title: "为什么是这天？",
            detail: rulesDetail
        ) {
            presentSheet(.rules)
        }
    }

    private var rulesDetail: String? {
        guard let version = rock.rules?.version else { return nil }
        let trimmed = version.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : "v" + trimmed
    }

    // MARK: - 顶部细条

    /// 顶部细条要与主体同列宽：主体在 `pageColumn` 里限到画布（rail 档 1120 / 单列 720），
    /// 而细条是 `.frame(maxWidth: .infinity)` 的胶囊、挂在 `safeAreaInset` 上拿的是满宽 ——
    /// 不吃列宽的话 iPad 上它会比内容列宽一大截、左右各探出一块。
    /// 直接引用 `metrics.railPageWidth`（它就是 body 里那个实参），不再手写一遍表达式：
    /// 手写的那一份在这次改版里已经和 body 漂过一次（960 vs 1080）。
    /// 窄屏两个值都 > 393，`maxWidth` 不生效 → 零影响。
    private var bannerColumnWidth: CGFloat {
        metrics.railPageWidth
    }

    @ViewBuilder
    private var bannerArea: some View {
        if rock.isOffline {
            OfflineBanner(kind: .offline)
                .padding(.horizontal, Spacing.page)
                .padding(.bottom, 6)
                .pageColumn(bannerColumnWidth)
        } else if rock.isDataOld {
            OfflineBanner(kind: .staleData, text: "排期已有些天数没更新，先按现在的看。")
                .padding(.horizontal, Spacing.page)
                .padding(.bottom, 6)
                .pageColumn(bannerColumnWidth)
        } else if let warning = rock.warningText {
            OfflineBanner(kind: .staleData, text: warning)
                .padding(.horizontal, Spacing.page)
                .padding(.bottom, 6)
                .pageColumn(bannerColumnWidth)
        }
    }
}

/// 红石页的两种弹层。`Identifiable` 的 id 必须是稳定的字符串：
/// 用日期/常量拼最直观，`.sheet(isPresented:)` 里再靠 `.id(sheet.id)` 让内容随 sheet 重建。
enum RockSheet: Identifiable {
    case day(RedstoneDay)
    case rules

    var id: String {
        switch self {
        case .day(let day): return "day-" + day.date
        case .rules: return "rules"
        }
    }
}

/// 红石页 sheet 的**内容根**：把「哪一种弹层」的 presentation 修饰符收在一处。
///
/// 为什么修饰符必须挂在这里（`Group` 外层）而不是各子视图内部：
/// 之前 `.presentationDetents` 只写在 `RedstoneDaySheet` 里，`.rules` 的 `RockRulesView`
/// 一个都没挂（默认 `.large`）。同一个 `.sheet` 在两种内容之间切换时，系统会沿用上一次
/// presentation 的配置 —— 于是「先看规律（全屏）→ 再点某天」偶尔就整屏空白一大片。
/// 现在 detent / 拖拽条**按当前 sheet 现算**并挂在根上，任一分支都不会继承上一次的 `.large`。
///
/// iOS 18 上还有「快速重弹 / 换内容丢 detent」的系统 bug（FB17115890），
/// 触发条件由 `RockCalendarView.presentSheet(_:)` 排队消除，另有两层兜底：
/// `.id(sheet.id)` 让内容重建、`RedstoneDaySheet` 内部的 `SheetDetentGuard` 在系统真的
/// 退化成只有 `.large` 时用 UIKit 把高度补回去。
private struct RockSheetContent: View {
    let sheet: RockSheet
    let rules: RedstoneRules?
    let usesFallback: Bool

    /// 当日详情按内容算高度（220–520）；规律说明是长文，固定 `.large`。
    private var detents: Set<PresentationDetent> {
        switch sheet {
        case .day(let day):
            return [.height(RedstoneDaySheet.detentHeight(for: day))]
        case .rules:
            return [.large]
        }
    }

    /// 当日详情给拖拽条（可下拉关掉）；规律说明是长文，沿用系统默认（`.automatic`）。
    private var dragIndicator: Visibility {
        switch sheet {
        case .day:
            return .visible
        case .rules:
            return .automatic
        }
    }

    var body: some View {
        Group {
            switch sheet {
            case .day(let day):
                RedstoneDaySheet(day: day)
            case .rules:
                RockRulesView(rules: rules, usesFallback: usesFallback)
            }
        }
        .presentationDetents(detents)
        .presentationDragIndicator(dragIndicator)
    }
}

/// 红石页的分段（AC-01：不新增底栏 Tab，只在页内切）。
///
/// 红石永远是默认段 —— 两段共用同一个页头（大标题「红石」+ 攻略入口），
/// 切段只换 `pageGroups` 里的内容块，红石那一块的视图树、数据流、红点语义一个字都没变。
enum RockSegment: String, CaseIterable, Hashable {
    /// 红石月历（原样）
    case redstone
    /// 活动日历
    case activity

    var title: String {
        switch self {
        case .redstone: return "红石"
        case .activity: return "活动"
        }
    }
}
