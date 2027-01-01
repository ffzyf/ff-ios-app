import SwiftUI

/// 当日场次浮层（P04 的「—」行：点日历某天弹出）。
///
/// 为什么用固定高度的 `presentationDetents([.height(...)])` 而不是 `.medium` / `.large`：
/// 一天最多 3 场，内容高度是可算的。给一个刚好包住内容的高度，用户一眼看完、不用再把浮层往上拖；
/// 而 `.medium` 会留一半空白，看起来像"内容没加载完"。
///
/// 高度按「基础 + 待确认徽标 + 备注」三段算，最后夹在 220–520 之间：
/// 夹上下限是为了极端数据（备注 200 字）不至于把浮层顶到全屏 —— 超出的部分在浮层里滚动。
///
/// 注意：**本视图自己不挂 `.presentationDetents`**，detent 由 `RockCalendarView` 的
/// `RockSheetContent` 在 sheet 内容根上统一挂（按当前 sheet 计算；只挂在条件分支的子视图内部
/// 会在分支切换时丢掉配置）。高度仍由这里的 `detentHeight(for:)` 提供，父级直接调它。
/// iOS 18 有「快速关闭再打开 / 同 sheet 换内容时丢 detent、弹成全屏」的系统 bug（FB17115890），
/// 所以这里另挂一层 `SheetDetentGuard` 兜底（只在系统真的退化成 `.large` 时把高度补回去）。
struct RedstoneDaySheet: View {
    let day: RedstoneDay

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                mapRow
                timeCapsules
                if !day.note.isEmpty {
                    noteBlock
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Spacing.page)
            .padding(.top, 22)
            .padding(.bottom, 28)
        }
        .scrollIndicators(.hidden)
        // detent 由父级 `RockSheetContent` 统一挂；这一层只是 iOS 18 丢 detent 的兜底
        .background { SheetDetentGuard(height: detentHeight) }
    }

    // MARK: - 头部

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(Formatters.dayTitleWithWeekday(day.date))
                .font(Typography.titleM)
                .foregroundStyle(Theme.textPrimary)
            Spacer(minLength: 8)
            if day.needsCheck {
                NeedsCheckBadge()
            }
            typeBadge
        }
    }

    /// 类型徽标：红石 / 黑石（颜色与日历格里的点一致，跨页面形成同一套语言）
    private var typeBadge: some View {
        let style = RockMarkStyle.of(day)
        return HStack(spacing: 4) {
            Circle()
                .fill(style.color)
                .frame(width: 6, height: 6)
            Text(style.label)
                .font(Typography.captionXS)
                .foregroundStyle(Theme.textSecondary)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background { Capsule().fill(Theme.surfaceTint2) }
        .overlay { Capsule().strokeBorder(Theme.divider, lineWidth: 1) }
    }

    // MARK: - 地图 / 倍率

    private var mapRow: some View {
        HStack(alignment: .center, spacing: 8) {
            Image(systemName: "map")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Theme.limeInk)
            Text(day.map)
                .font(Typography.bodySmall)
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(2)
            RateBadge(rate: day.rate)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Spacing.smallCardPadding)
        .padding(.vertical, 12)
        .background {
            RoundedRectangle(cornerRadius: Radius.smallCard, style: .continuous)
                .fill(Theme.surfaceTint1)
        }
        .overlay {
            RoundedRectangle(cornerRadius: Radius.smallCard, style: .continuous)
                .strokeBorder(Theme.divider, lineWidth: 1)
        }
    }

    // MARK: - 三个时刻胶囊

    private var timeCapsules: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("落地时刻（北京时间）")
                .font(Typography.captionXS)
                .foregroundStyle(Theme.textTertiary)
            if day.times.isEmpty {
                // 服务端 warning 里那种"有排期但缺时刻"的日子：明确说没有时刻，不画假胶囊
                Text("这天还没有场次时刻。")
                    .font(Typography.footnote)
                    .foregroundStyle(Theme.textSecondary)
            } else {
                HStack(spacing: 8) {
                    ForEach(day.times, id: \.self) { time in
                        timeCapsule(time)
                    }
                    Spacer(minLength: 0)
                }
                // 5.1.2 / R3：每场补 `daySheet()`「11:08 → 12:00（52 分钟）」。
                // 时长读 `endAt - startAt`（唯一真值，不是 startAt + 52*60），
                // 脏数据导致分钟数 ≤ 0 时 `daySheet` 自己整段不写时长。
                let occurrences = RedstoneTimeline.occurrences(on: day)
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(occurrences, id: \.startAt) { occurrence in
                        Text(RedstoneTimeText.daySheet(occurrence))
                            .font(Typography.captionXS)
                            .foregroundStyle(Theme.textSecondary)
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                }
            }
        }
    }

    private func timeCapsule(_ time: String) -> some View {
        Text(time)
            .font(Typography.versionValue)
            .foregroundStyle(Theme.textPrimary)
            .monospacedDigit()
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background { Capsule().fill(Theme.surfaceTint3) }
            .overlay { Capsule().strokeBorder(Theme.glassStrokeTop, lineWidth: 1) }
    }

    // MARK: - 备注

    private var noteBlock: some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "info.circle")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.textTertiary)
            Text(day.note)
                .font(Typography.footnote)
                .foregroundStyle(Theme.textSecondary)
                .lineSpacing(Typography.lineSpacing(fontSize: 13, multiple: 1.5))
        }
    }

    // MARK: - 高度

    /// 基础 196：头部 + 地图行 + 时刻标题 + 胶囊 + 上下留白。
    /// 待确认徽标不额外加高（它和标题同一行），备注按两行算 58pt。
    ///
    /// 暴露成 `static`：父级 `RockSheetContent` 在 sheet 内容根上挂 `.presentationDetents`
    /// 时也要用同一个公式，两处不能各算一份（会漂）。
    static func detentHeight(for day: RedstoneDay) -> CGFloat {
        var height: CGFloat = 196
        if day.times.isEmpty { height += 8 }
        // 5.1.2 / R3：每场多一行「11:08 → 12:00（52 分钟）」，约 16pt
        height += CGFloat(RedstoneTimeline.occurrences(on: day).count) * 16
        if !day.note.isEmpty { height += 58 }
        return min(520, max(220, height))
    }

    /// 本视图自己的高度（兜底 guard 用），公式与父级同一份
    private var detentHeight: CGFloat {
        return Self.detentHeight(for: day)
    }
}
