import SwiftUI
import Foundation

/// 「活动」段页面（AC-01 / AC-02 / AC-06 / AC-07）。
///
/// 位置：嵌在 `RockCalendarView` 的滚动内容里（红石页内「红石 | 活动」分段的活动那一半），
/// **因此这里绝不能再套一层 `ScrollView`** —— 嵌套滚动会让下拉刷新与滚动位置互相打架。
/// 下拉刷新 / ⌘R 由外层 `RockCalendarView` 按分段分流到 `ActivityStore.shared.refresh()`。
///
/// 结构：状态行 + 「导入公告」主操作 → 月份标题 + 翻月器（◀ 今天 ▶）→ 离线条 / 提示条 →
/// 月历网格（空月空态 / 加载 / 错误态）→ 两个 sheet（当日详情、导入面板）统一派发。
struct ActivityCalendarView: View {

    @ObservedObject private var store = ActivityStore.shared
    @Environment(\.layoutMetrics) private var metrics
    /// 当前弹层：一个 `.sheet` 派发两种内容（同屏挂两个 `.sheet` 会互相遮蔽）。
    ///
    /// 一律用**系统托管的 `.sheet(item:)`**，绝不自写 presented / dismissing 状态机
    /// （5.7.17 试过 `isSheetPresented` + `isSheetDismissing` + `pendingSheet` 排队，
    /// 快速连点 / 关闭时绑定写回与 `onDismiss` 回调顺序会错位，`isSheetDismissing` 永久停在 true，
    /// 弹层再也弹不出来 —— 已撤）。iOS 18 丢 detent 的问题改由两层兜底：
    /// ① `ActivitySheetContent` 把 `.presentationDetents` / `.presentationDragIndicator`
    ///    按当前内容算好挂在 sheet 内容根上；`.id(sheet.id)` 保证换内容时重建；
    /// ② `ActivityDaySheet` 里的 `SheetDetentGuard` 在系统真的退化成只有 `.large` 时用 UIKit 补回高度。
    @State private var activeSheet: ActivitySheet?

    /// 显式空 init：存储属性全是私有 `@State` / `@ObservedObject` / `@Environment`，
    /// 自动合成的 memberwise init 会降级成 private，跨文件 `ActivityCalendarView()` 就编不过。
    init() {}

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            statusRow
            monthGroup
        }
        // 首次进入活动段拉当前月（切回红石段时 `.task` 会取消；红石自己的加载完全不受影响）
        .task {
            await store.load()
        }
        // 一次性成功提示（已保存 / 已删除）2.5 秒后自动收起（与 `ToastStore` 同一节奏）
        .task(id: store.toastMessage) {
            guard let message = store.toastMessage else { return }
            try? await Task.sleep(for: .seconds(2.5))
            guard !Task.isCancelled else { return }
            if store.toastMessage == message {
                store.clearToast()
            }
        }
        .sheet(item: $activeSheet) { sheet in
            ActivitySheetContent(sheet: sheet, store: store)
                .id(sheet.id)
        }
    }

    // MARK: - 状态行 + 主操作

    private var statusRow: some View {
        HStack(alignment: .center, spacing: 10) {
            Text(subtitle)
                .font(Typography.footnote)
                .foregroundStyle(Theme.textTertiary)
                .lineLimit(2)
            Spacer(minLength: 8)
            Button {
                Haptics.light()
                activeSheet = .importFlow
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "square.and.arrow.down")
                        .font(.system(size: 12, weight: .semibold))
                    Text("导入公告")
                }
            }
            .buttonStyle(PrimaryCTAStyle())
            .accessibilityLabel("导入公告并识别活动")
        }
        .padding(.bottom, Spacing.cardGap)
    }

    private var subtitle: String {
        guard let response = store.visibleResponse else {
            if store.isLoading { return "正在读取活动…" }
            if store.lastError != nil { return "这个月还没读到" }
            return "还没有活动"
        }
        let total = response.items.count
        if total == 0 { return "本月暂无活动" }
        let pending = response.items.filter { $0.needsReview }.count
        if pending > 0 { return "共 " + String(total) + " 个活动 · " + String(pending) + " 条待确认" }
        return "共 " + String(total) + " 个活动"
    }

    // MARK: - 月份组（标题 + 翻月器 + 网格）

    private var monthGroup: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(title: Formatters.monthTitle(store.visibleMonth)) {
                monthSwitcher
            }

            banners

            gridCard
        }
    }

    private var monthSwitcher: some View {
        HStack(spacing: 8) {
            monthArrow(icon: "chevron.left", offset: -1, label: "上个月")
            Button {
                Haptics.selection()
                withAnimation(Motion.tab) {
                    store.returnToCurrentMonth()
                }
            } label: {
                Text("今天")
                    .font(Typography.captionXS)
                    .foregroundStyle(isCurrentMonth ? Theme.textTertiary : Theme.limeInk)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background { Capsule().fill(Theme.surfaceTint2) }
            }
            .buttonStyle(PressableStyle())
            .disabled(isCurrentMonth)
            .accessibilityLabel("回到本月")
            monthArrow(icon: "chevron.right", offset: 1, label: "下个月")
        }
    }

    private var isCurrentMonth: Bool {
        return store.visibleMonth == store.currentMonthKey
    }

    private func monthArrow(icon: String, offset: Int, label: String) -> some View {
        Button {
            Haptics.selection()
            withAnimation(Motion.tab) {
                store.shiftMonth(by: offset)
            }
        } label: {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 32, height: 32)
                .background { Circle().fill(Theme.surfaceTint2) }
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel(label)
    }

    // MARK: - 提示条

    @ViewBuilder
    private var banners: some View {
        if hasAnyBanner {
            VStack(alignment: .leading, spacing: 8) {
                if store.isOffline {
                    OfflineBanner(kind: .offline, text: "现在没网。先把上次看到的活动给你。")
                }
                if let warning = store.warningText {
                    OfflineBanner(kind: .staleData, text: warning)
                }
                if let conflict = store.conflictNotice {
                    dismissibleBanner(conflict)
                }
            }
            .padding(.bottom, Spacing.cardGap)
        }
    }

    private var hasAnyBanner: Bool {
        return store.isOffline || store.warningText != nil || store.conflictNotice != nil
    }

    /// 409 冲突提示（可关掉）：`conflictNotice` 是 store 的 @Published，关它要回调 store
    private func dismissibleBanner(_ text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "arrow.triangle.2.circlepath")
                .font(.system(size: 11, weight: .semibold))
            Text(text)
                .font(Typography.captionXS)
                .lineLimit(2)
            Spacer(minLength: 0)
            Button {
                Haptics.light()
                store.clearConflictNotice()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.textSecondary)
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(PressableStyle())
            .accessibilityLabel("关闭提示")
        }
        .foregroundStyle(Theme.statusWarn)
        .padding(.leading, 12)
        .padding(.vertical, 6)
        .padding(.trailing, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface(.chrome, in: Capsule())
    }

    // MARK: - 网格

    private var gridCard: some View {
        GlassCard(level: .card) {
            gridBody
                .padding(Spacing.cardPadding)
        }
    }

    @ViewBuilder
    private var gridBody: some View {
        if let response = store.visibleResponse {
            if response.items.isEmpty {
                EmptyStateView(
                    icon: "calendar.badge.plus",
                    title: "本月暂无活动。",
                    message: "在公告里看到活动，点「导入公告」识别一下；确认之后它就会出现在这儿。"
                )
            } else {
                ActivityMonthGrid(
                    monthKey: store.visibleMonth,
                    events: response.items,
                    todayKey: store.todayKey,
                    // 窄档 60 / 宽档 68：宽档格子变宽，高度跟着长才不会变成扁片
                    cellHeight: metrics.usesRail ? 68 : 60
                ) { dayKey in
                    activeSheet = .day(dayKey)
                }
            }
        } else if let error = store.lastError, !store.isLoading {
            ErrorStateView(
                icon: error.icon,
                title: error.title,
                message: error.hint,
                onRetry: {
                    Task { await store.load(month: store.visibleMonth, force: true) }
                }
            )
        } else {
            loadingRow
        }
    }

    private var loadingRow: some View {
        HStack(spacing: 10) {
            ProgressView()
                .controlSize(.small)
                .tint(Theme.lime)
            Text("正在读取活动…")
                .font(Typography.footnote)
                .foregroundStyle(Theme.textSecondary)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 24)
    }
}

// MARK: - 弹层派发

/// 活动页 sheet 的**内容根**：把「哪一种弹层」的 presentation 修饰符收在一处。
///
/// 为什么修饰符必须挂在这里（`Group` 外层）而不是各子视图内部：
/// 之前 `.presentationDetents` 只写在 `ActivityDaySheet` 里，`.importFlow` 的
/// `ActivityImportView` 以前把 `.large` 挂在自己身上。同一个 `.sheet` 在两种内容之间切换时，
/// 系统会沿用上一次 presentation 的配置 —— 于是「先开导入（全屏）→ 再点某天」偶尔就整屏空白一大片。
/// 现在 detent / 拖拽条**按当前 sheet 现算**并挂在根上，任一分支都不会继承上一次的 `.large`。
///
/// iOS 18 上还有「快速重弹 / 换内容丢 detent」的系统 bug（FB17115890）。现在**不做排队**
/// （自写 presented / dismissing 状态机会卡死，见 `activeSheet` 的注释），只靠两层兜底：
/// `.id(sheet.id)` 让内容随 sheet 重建、`ActivityDaySheet` 内部的 `SheetDetentGuard`
/// 在系统真的退化成只有 `.large` 时用 UIKit 把高度补回去（它会在 0.1s / 0.6s 多次复查）。
private struct ActivitySheetContent: View {
    let sheet: ActivitySheet
    /// 当日详情的高度公式要读 store 的最新状态（活动条数 / 提示条），传单例进来
    let store: ActivityStore

    /// 当日详情按内容算高度（220–560）；导入面板是长表单，固定 `.large`。
    private var detents: Set<PresentationDetent> {
        switch sheet {
        case .day(let dayKey):
            return [.height(ActivityDaySheet.detentHeight(for: dayKey, in: store))]
        case .importFlow:
            return [.large]
        }
    }

    /// 当日详情给拖拽条（可下拉关掉）；导入面板原来自己挂 `.visible`，搬到根上后保持一致。
    private var dragIndicator: Visibility {
        switch sheet {
        case .day:
            return .visible
        case .importFlow:
            return .visible
        }
    }

    var body: some View {
        Group {
            switch sheet {
            case .day(let dayKey):
                ActivityDaySheet(dayKey: dayKey)
            case .importFlow:
                ActivityImportView()
            }
        }
        .presentationDetents(detents)
        .presentationDragIndicator(dragIndicator)
    }
}

/// 活动页的两种弹层。`Identifiable` 的 id 用稳定字符串：
/// 用日期 / 常量拼最直观（同 `RockSheet`）；`.sheet(item:)` 换内容时再由外层 `.id(sheet.id)` 重建。
enum ActivitySheet: Identifiable {
    /// 某一天的活动详情
    case day(String)
    /// 导入公告（粘贴 → 识别 → 预览确认 / 手动兜底）
    case importFlow

    var id: String {
        switch self {
        case .day(let dayKey): return "day-" + dayKey
        case .importFlow: return "import"
        }
    }
}
