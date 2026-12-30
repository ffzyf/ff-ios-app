import SwiftUI
import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// 红石 / 黑石的标记色。
///
/// PRD §3.2 的颜色表**没有**为「红石 / 黑石」单列 token，这里复用状态色里已有的两个值：
/// 红石用 `statusError` 的红档（深色 `#FF8F7A` / 浅色 `#C43B22`），黑石用 `statusOk` 的中性灰。
/// 包成 enum 而不是在每个视图里各写一遍，好处是将来 PRD 若补了专门的色，只改这一处；
/// 也顺手守住 lint 规则 1（View 层不出现 hex）。
enum RockMarkStyle {
    case redstone
    case blackstone

    var color: Color {
        switch self {
        case .redstone: return Theme.statusError
        case .blackstone: return Theme.statusOk
        }
    }

    var label: String {
        switch self {
        case .redstone: return "红石"
        case .blackstone: return "黑石"
        }
    }

    /// 服务端归一口径：含「黑」即黑石，其余一律红石
    static func of(_ day: RedstoneDay) -> RockMarkStyle {
        return day.isRedstone ? .redstone : .blackstone
    }
}

/// 月历网格（纯展示组件）：给定年月 + 该月条目，画 7 列格子。
///
/// 三条硬要求：
/// 1. **周一为首列**（PRD P04）。`Calendar.firstWeekday` 保持系统默认，偏移自己算，
///    这样同一个 `Calendar` 在工程里不会因为视图不同而语义不同；
/// 2. 每格只放"日期 + 标记 + 地图短名"，超过 2 场显示「+N」（PRD P04）——
///    一格宽约 46pt，塞满三个时刻必然截断，不如把"N 场"这件事说清楚；
/// 3. 纯组件：不读 Store、不发请求、不做时间判定。所有数据从外面传，方便以后给 Widget 复用。
struct RedstoneMonthGrid: View {
    /// `"2026-10"`
    let monthKey: String
    /// 该月的条目（顺序不重要，内部按 date 建索引）
    let days: [RedstoneDay]
    /// 今天的 `dayKey`（用于高亮，由调用方传，避免组件内部读 `Date()` 造成预览不稳定）
    let todayKey: String
    /// 一格的高度。**默认 56 = 3.7.0 的值**：三个调用点里只有宽档那个显式传 64，
    /// 其余（含预览）一个参数都不加就是今天的样子 —— 加参数必须带默认值，否则三处同时红。
    let cellHeight: CGFloat
    /// 点某天（当天空场次的日子不响应）
    let onSelect: (RedstoneDay) -> Void

    /// 一个网格槽位：`pad` 是 1 号之前的占位空格，`day` 是真实日期。
    ///
    /// 为什么合成一个枚举而不是两个 `ForEach`：同一个 `LazyVGrid` 里出现重复 ID
    /// （占位 `0..<offset` 与日期 `1...dayCount` 在 `offset >= 2` 时重叠）是未定义行为 ——
    /// 1 月（偏移 4）时 pad 的 1,2,3 会吞掉 1、2、3 号三格。两个 case 各自带序号，ID 不相交。
    private enum GridSlot: Hashable {
        case pad(Int)
        case day(Int)
    }

    private let columns: [GridItem] = Array(repeating: GridItem(.flexible(), spacing: 5), count: 7)
    private let weekdayLabels = ["一", "二", "三", "四", "五", "六", "日"]

    /// 显式 init：`columns` / `weekdayLabels` 是 private 存储属性，
    /// 自动合成的 memberwise init 会变成 private，跨文件就构造不了。
    ///
    /// `cellHeight` 排在 `onSelect` **之前**：现有三个调用点里宽档那个是显式传参、
    /// 窄档两个用尾随闭包，放在前面才不会把尾随闭包错配到 `CGFloat` 参数上。
    init(
        monthKey: String,
        days: [RedstoneDay],
        todayKey: String,
        cellHeight: CGFloat = 56,
        onSelect: @escaping (RedstoneDay) -> Void
    ) {
        self.monthKey = monthKey
        self.days = days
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
        let key = dayKey(dayNumber: dayNumber)
        let day = daysByDate[key]
        return Group {
            if let day = day {
                Button(action: {
                    Haptics.light()
                    onSelect(day)
                }) {
                    cellContent(dayNumber: dayNumber, day: day)
                }
                .buttonStyle(PressableStyle(scale: 0.94))
                // 日期格的长按菜单（§7.3）：两个动作都不新增视图，也不改变这一格的任何几何。
                // 「看这天的场次」复用既有的 `onSelect`（与点按同一入口，不另开一条路径）；
                // 「复制日期」复制 `yyyy-MM-dd` 而不是「10月30日 周五」—— 复制出去的用途
                // 多半是贴进文档/聊天里排期，机器可读的那一版更有用。
                .contextMenu {
                    Button {
                        Haptics.light()
                        onSelect(day)
                    } label: {
                        Label("看这天的场次", systemImage: "calendar")
                    }
                    Button {
                        Haptics.light()
                        #if canImport(UIKit)
                        UIPasteboard.general.string = day.date
                        Haptics.success()
                        #endif
                    } label: {
                        Label("复制日期", systemImage: "doc.on.doc")
                    }
                }
                .accessibilityLabel(accessibilityText(dayNumber: dayNumber, day: day))
            } else {
                cellContent(dayNumber: dayNumber, day: nil)
            }
        }
    }

    /// 一格的内容：日期数字 + 标记（红/灰点，超 2 场给 +N）+ 地图短名
    private func cellContent(dayNumber: Int, day: RedstoneDay?) -> some View {
        let isToday = dayKey(dayNumber: dayNumber) == todayKey
        return VStack(spacing: 3) {
            Text(String(dayNumber))
                .font(.system(size: 13, weight: isToday ? .semibold : .regular))
                .foregroundStyle(day == nil ? Theme.textTertiary : Theme.textPrimary)
                .monospacedDigit()

            if let day = day {
                dots(day: day)
                Text(shortMap(day.map))
                    .font(Typography.captionXS)
                    .foregroundStyle(Theme.textTertiary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            } else {
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: cellHeight)
        .background {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(day == nil ? Color.clear : Theme.surfaceTint1)
        }
        .overlay {
            // 今天用青柠描边而不是填色：填色会和"有场次"的底色语义打架
            if isToday {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Theme.limeInk.opacity(0.55), lineWidth: 1)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    /// 场次标记：最多两个点 + 「+N」。
    /// `times` 为空（服务端 warning 里那种"缺时刻"的日子）只画一个灰点，表示"这天有排期但没时刻"。
    private func dots(day: RedstoneDay) -> some View {
        HStack(spacing: 3) {
            if day.times.isEmpty {
                Circle()
                    .fill(Theme.statusOk)
                    .frame(width: 5, height: 5)
            } else {
                ForEach(0..<min(day.times.count, 2), id: \.self) { _ in
                    Circle()
                        .fill(RockMarkStyle.of(day).color)
                        .frame(width: 5, height: 5)
                }
                if day.times.count > 2 {
                    Text("+\(day.times.count - 2)")
                        .font(Typography.captionXS)
                        .foregroundStyle(Theme.textTertiary)
                }
            }
        }
        .frame(height: 8)
    }

    // MARK: - 数据

    /// 该月要画的日子（1…28–31）
    private var dayNumbers: [Int] {
        let count = RedstoneClock.dayCount(in: monthKey)
        guard count > 0 else { return [] }
        return Array(1...count)
    }

    /// 网格槽位序列：1 号之前补 `mondayOffset` 个占位（周一为首列），再跟 1…dayCount。
    /// 偏移收进 `0...6`，脏 monthKey 也不会造出负偏移。
    private var slots: [GridSlot] {
        let offset = min(max(0, RedstoneClock.mondayOffset(ofMonth: monthKey)), 6)
        let pads = (0..<offset).map { GridSlot.pad($0) }
        return pads + dayNumbers.map { GridSlot.day($0) }
    }

    private var daysByDate: [String: RedstoneDay] {
        var map: [String: RedstoneDay] = [:]
        for day in days {
            map[day.date] = day
        }
        return map
    }

    private func dayKey(dayNumber: Int) -> String {
        return monthKey + String(format: "-%02d", dayNumber)
    }

    /// `"霞谷·圆梦村"` → `"圆梦村"`（一格放不下全名，取「·」后面的点位名）
    private func shortMap(_ map: String) -> String {
        if let dotIndex = map.firstIndex(of: "·") {
            let tail = String(map[map.index(after: dotIndex)...])
            return tail.isEmpty ? map : tail
        }
        return String(map.prefix(3))
    }

    private func accessibilityText(dayNumber: Int, day: RedstoneDay) -> String {
        let title = Formatters.dayTitleWithWeekday(dayKey(dayNumber: dayNumber))
        let count = day.times.isEmpty ? "无场次时刻" : "\(day.times.count) 场"
        return title + "，" + RockMarkStyle.of(day).label + "，" + day.map + "，" + count
    }
}
