import SwiftUI
import Foundation

/// 活动月历网格（**纯展示组件**：不读 Store、不发请求、不做任何时间判定）。
///
/// 三条硬要求（PRD AC-03 / AC-04 / 系统设计 §8）：
/// 1. **7 列、周一为首列**（偏移由 `ActivityClock.mondayOffset` 按北京时区算）；
/// 2. 每格自上而下 = 日期（今天青柠描边）/ 图标行（最多 2 个 12pt 图标 + `+N`）/
///    标题行（**仅 `startDate == 当日`** 的活动取 `typePriority` 最高者，`lineLimit(1)`）；
/// 3. **跨天活动每天都显示图标，但只有首日显示标题** —— 7 天活动 = 7 格有图标、1 格有文字，
///    否则整月会被文字铺满（D-05）。
///
/// 与 `RedstoneMonthGrid` 的关系：两套网格**互不复用、互不影响**（红石那套一行不动）。
/// 这里刻意不引用任何红石类型，`todayKey` 由调用方传，避免组件内部读 `Date()` 造成预览不稳定。
struct ActivityMonthGrid: View {

    /// `"2027-01"`
    let monthKey: String
    /// 该月的活动（顺序不重要，内部按 `typePriority` 排序）
    let events: [ActivityEvent]
    /// 今天的 `dayKey`（北京时区，由调用方传）
    let todayKey: String
    /// 一格的高度：**窄档 60 / 宽档 68**（宽档格子变宽，高度跟着长才不会变成扁片）
    let cellHeight: CGFloat
    /// 点某天（**空的日子也响应** —— 详情浮层会给出「这天没有活动」的空态）
    let onSelect: (String) -> Void

    /// 一个网格槽位：`pad` 是 1 号之前的占位空格，`day` 是真实日期。
    ///
    /// 为什么必须合成一个枚举而不是两个 `ForEach`：同一个 `LazyVGrid` 里出现**重复 ID**
    /// （占位 `0..<offset` 的 id 与日期 `1...dayCount` 的 id 在 `offset >= 2` 时重叠）是
    /// SwiftUI 的未定义行为 —— 1 月（偏移 4）时 pad 的 id 0,1,2,3 撞上 day 的 1,2,3，
    /// 1、2、3 号三格被吞掉，表现为「第一行空白、下一行从 4 号开始」。
    /// 枚举两个 case 各自带自己的序号，ID 空间天然不相交。
    private enum GridSlot: Hashable {
        case pad(Int)
        case day(Int)
    }

    private let columns: [GridItem] = Array(repeating: GridItem(.flexible(), spacing: 5), count: 7)
    private let weekdayLabels = ["一", "二", "三", "四", "五", "六", "日"]
    /// 一格最多画几个图标（契约 `limits.maxIconsPerCell` = 2）
    private let maxIcons: Int = ActivityCalendarContract.Limits.maxIconsPerCell

    /// 显式 init：`columns` / `weekdayLabels` / `maxIcons` 是 private 存储属性，
    /// 自动合成的 memberwise init 会变成 private，跨文件就构造不了（同 `RedstoneMonthGrid`）。
    init(
        monthKey: String,
        events: [ActivityEvent],
        todayKey: String,
        cellHeight: CGFloat = 60,
        onSelect: @escaping (String) -> Void
    ) {
        self.monthKey = monthKey
        self.events = events
        self.todayKey = todayKey
        self.cellHeight = cellHeight
        self.onSelect = onSelect
    }

    var body: some View {
        VStack(spacing: 8) {
            header
            LazyVGrid(columns: columns, spacing: 5) {
                // **只允许一个 ForEach**：ID 唯一性由 `GridSlot` 的 case 保证（见枚举注释）
                ForEach(slots, id: \.self) { slot in
                    switch slot {
                    case .pad:
                        Color.clear.frame(height: cellHeight)
                    case .day(let dayNumber):
                        cell(dayNumber: dayNumber)
                    }
                }
            }
        }
    }

    // MARK: - 子视图

    private var header: some View {
        HStack(spacing: 5) {
            ForEach(weekdayLabels, id: \.self) { label in
                Text(label)
                    .font(Typography.captionXS)
                    .foregroundStyle(Theme.textTertiary)
                    .frame(maxWidth: .infinity)
            }
        }
        .accessibilityHidden(true)
    }

    private func cell(dayNumber: Int) -> some View {
        let key = ActivityClock.dayKey(month: monthKey, day: dayNumber)
        let items = dayEvents(key)
        return Button {
            Haptics.light()
            onSelect(key)
        } label: {
            cellContent(dayNumber: dayNumber, key: key, items: items)
        }
        .buttonStyle(PressableStyle(scale: 0.94))
        .accessibilityLabel(accessibilityText(key: key, items: items))
    }

    /// 一格的内容：日期数字 + 图标行 + 标题行（没有活动时后两行留空，格子一样高）
    private func cellContent(dayNumber: Int, key: String, items: [ActivityEvent]) -> some View {
        let isToday = (key == todayKey)
        return VStack(spacing: 2) {
            Text(String(dayNumber))
                .font(.system(size: 13, weight: isToday ? .semibold : .regular))
                .foregroundStyle(items.isEmpty ? Theme.textTertiary : Theme.textPrimary)
                .monospacedDigit()

            iconRow(items: items)

            Text(titleText(items: items, key: key))
                .font(Typography.captionXS)
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                // 固定一行高度：有标题 / 没标题的格子必须一样高，否则整月会参差不齐
                .frame(height: 14, alignment: .top)
        }
        .frame(maxWidth: .infinity)
        .frame(height: cellHeight)
        .background {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(items.isEmpty ? Color.clear : Theme.surfaceTint1)
        }
        .overlay {
            // 今天用青柠描边而不是填色：填色会和"有活动"的底色语义打架（与红石网格同一手法）
            if isToday {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Theme.limeInk.opacity(0.55), lineWidth: 1)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    /// 图标行：按 `typePriority` 取前 2 个（同一活动跨天时每天都会出现在这里），多出来的给 `+N`
    private func iconRow(items: [ActivityEvent]) -> some View {
        let sorted = ActivityMonthGrid.sorted(items)
        let shown = min(sorted.count, maxIcons)
        return HStack(spacing: 2) {
            ForEach(0..<shown, id: \.self) { index in
                ActivityIconView(type: sorted[index].activityType, size: 12, title: sorted[index].title)
            }
            if sorted.count > maxIcons {
                Text("+" + String(sorted.count - maxIcons))
                    .font(Typography.captionXS)
                    .foregroundStyle(Theme.textTertiary)
                    .monospacedDigit()
            }
        }
        .frame(height: 12)
    }

    /// 标题行：**只有 `startDate == 当日`** 的活动参与，取 `typePriority` 最高者（AC-04 / D-05）
    private func titleText(items: [ActivityEvent], key: String) -> String {
        let starters = items.filter { $0.startDate == key }
        guard let first = ActivityMonthGrid.sorted(starters).first else { return "" }
        return first.title
    }

    // MARK: - 数据

    /// 该月要画的日子（1…28–31）
    private var dayNumbers: [Int] {
        let count = ActivityClock.dayCount(in: monthKey)
        guard count > 0 else { return [] }
        return Array(1...count)
    }

    /// 网格槽位序列：1 号之前补 `mondayOffset` 个占位（周一为首列），再跟 1…dayCount。
    /// 偏移收进 `0...6`，脏 monthKey 也不会造出负偏移（`0..<0` 或崩溃）。
    private var slots: [GridSlot] {
        let offset = min(max(0, ActivityClock.mondayOffset(ofMonth: monthKey)), 6)
        let pads = (0..<offset).map { GridSlot.pad($0) }
        return pads + dayNumbers.map { GridSlot.day($0) }
    }

    /// 这一天命中的活动（闭区间：跨天活动中间每一天都算）
    ///
    /// 方法名刻意不叫 `events(on:)`：本类型已有一个名为 `events` 的存储属性，
    /// 同名属性 + 方法在 Swift 里是「重复声明」的雷区，换个名字零成本。
    private func dayEvents(_ dayKey: String) -> [ActivityEvent] {
        return events.filter { $0.covers(dayKey: dayKey) }
    }

    /// 排序：`typePriority` → 开始日 → id（与服务端 `sortEvents` 同一口径，只是优先级在前）
    private static func sorted(_ items: [ActivityEvent]) -> [ActivityEvent] {
        return items.sorted { lhs, rhs in
            let lp = lhs.activityType.priorityIndex
            let rp = rhs.activityType.priorityIndex
            if lp != rp { return lp < rp }
            if lhs.startDate != rhs.startDate { return lhs.startDate < rhs.startDate }
            return lhs.id < rhs.id
        }
    }

    // MARK: - 无障碍

    /// 一格读出来的话：日期 + 星期 + 有几个活动 + 类型名（不读图标本身，图标是装饰）
    private func accessibilityText(key: String, items: [ActivityEvent]) -> String {
        let dayText = Formatters.dayTitleWithWeekday(key)
        guard !items.isEmpty else { return dayText + "，无活动" }
        let names = ActivityMonthGrid.sorted(items)
            .prefix(3)
            .map { $0.activityType.displayName }
            .joined(separator: "、")
        let suffix = items.count > 3 ? " 等" : ""
        return dayText + "，" + String(items.count) + " 个活动：" + names + suffix
    }
}
