import SwiftUI

/// 当日活动浮层（AC-05）：点月历某天弹出。
///
/// 一行一活动：图标 + 标题 + 类型徽标（含倍率 `×2`）+ `MM/DD–MM/DD` 起止 +
/// 来源公告（标题 · 发布日，有则显示）+ 「待确认」角标与原因。
///
/// 为什么用固定高度的 `presentationDetents([.height(...)])` 而不是 `.medium` / `.large`：
/// 内容高度是可算的（行数 × 行高 + 头部），给一个刚好包住内容的高度，用户一眼看完、
/// 不用再把浮层往上拖；极端数据（来源 + 原因都很长）超出部分在浮层里滚动（夹在 220–560）。
///
/// 注意：**本视图自己不挂 `.presentationDetents`**，detent 由 `ActivityCalendarView` 的
/// `ActivitySheetContent` 在 sheet 内容根上统一挂（按当前 sheet 计算；只挂在条件分支的子视图内部
/// 会在分支切换时丢掉配置）。高度由这里的 `detentHeight(for:in:)` 提供，父级直接调它。
/// iOS 18 有「快速关闭再打开 / 同 sheet 换内容时丢 detent、弹成全屏」的系统 bug（FB17115890），
/// 所以这里另挂一层 `SheetDetentGuard` 兜底（只在系统真的退化成 `.large` 时把高度补回去）。
///
/// 为什么自己读 `ActivityStore.shared` 而不是由调用方传数据：删除一条之后这个浮层必须**立刻**
/// 少一行（`store.visibleEvents` 一更新就重绘），而模态呈现不保证继承环境对象 ——
/// 单例 + `@ObservedObject` 是这一页唯一稳的写法（与 `EarningsAuth` 同一理由）。
struct ActivityDaySheet: View {

    /// 哪一天（`"2027-01-05"`）
    let dayKey: String

    @ObservedObject private var store = ActivityStore.shared
    @ObservedObject private var auth = EarningsAuth.shared
    /// 待确认删除的那一条（非 nil → 弹确认框）
    @State private var pendingDelete: ActivityEvent?

    init(dayKey: String) {
        self.dayKey = dayKey
    }

    private var events: [ActivityEvent] {
        return store.events(on: dayKey)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header

                if let message = store.lastImportMessage {
                    noticeRow(message, isError: true)
                }
                if let notice = store.conflictNotice {
                    noticeRow(notice, isError: false)
                }

                if events.isEmpty {
                    emptyBlock
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(events) { event in
                            row(event)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Spacing.page)
            .padding(.top, 22)
            .padding(.bottom, 28)
        }
        .scrollIndicators(.hidden)
        // detent 由父级 `ActivitySheetContent` 统一挂；这一层只是 iOS 18 丢 detent 的兜底
        .background { SheetDetentGuard(height: detentHeight) }
        .confirmationDialog(
            "删除这条活动？",
            isPresented: deleteDialogShown,
            presenting: pendingDelete
        ) { event in
            Button("删除", role: .destructive) {
                Task { await delete(event) }
            }
            Button("取消", role: .cancel) {
                pendingDelete = nil
            }
        } message: { event in
            Text("「" + event.title + "」会从活动日历里真删掉，删了不能恢复。")
        }
    }

    // MARK: - 头部

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(Formatters.dayTitleWithWeekday(dayKey))
                .font(Typography.titleM)
                .foregroundStyle(Theme.textPrimary)
            Spacer(minLength: 8)
            Text(events.isEmpty ? "无活动" : String(events.count) + " 个活动")
                .font(Typography.captionXS)
                .foregroundStyle(Theme.textTertiary)
                .monospacedDigit()
        }
    }

    // MARK: - 空态

    private var emptyBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("这天没有活动。")
                .font(Typography.titleS)
                .foregroundStyle(Theme.textPrimary)
            Text("公告里提到这天的活动，导入识别并确认之后就会出现在这儿。")
                .font(Typography.footnote)
                .foregroundStyle(Theme.textTertiary)
                .lineSpacing(Typography.lineSpacing(fontSize: 13, multiple: 1.5))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Spacing.cardPadding)
        .background {
            RoundedRectangle(cornerRadius: Radius.smallCard, style: .continuous)
                .fill(Theme.surfaceTint1)
        }
        .overlay {
            RoundedRectangle(cornerRadius: Radius.smallCard, style: .continuous)
                .strokeBorder(Theme.divider, lineWidth: 1)
        }
    }

    // MARK: - 一行一活动

    private func row(_ event: ActivityEvent) -> some View {
        HStack(alignment: .top, spacing: 10) {
            ActivityIconView(type: event.activityType, size: 16, title: event.title)
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(event.title)
                        .font(Typography.bodySmall)
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(2)
                    Spacer(minLength: 4)
                    if event.needsReview {
                        NeedsCheckBadge()
                    }
                }

                HStack(spacing: 6) {
                    ActivityTypeBadge(type: event.activityType, multiplier: event.multiplier, title: event.title)
                    Text(event.rangeText)
                        .font(Typography.captionXS)
                        .foregroundStyle(Theme.textSecondary)
                        .monospacedDigit()
                        .lineLimit(1)
                }

                if event.needsReview && !event.reviewReason.isEmpty {
                    Text("待确认原因：" + event.reviewReason)
                        .font(Typography.captionXS)
                        .foregroundStyle(Theme.statusWarn)
                        .lineLimit(2)
                }

                if let sourceText = sourceLine(event) {
                    HStack(alignment: .top, spacing: 4) {
                        Image(systemName: "doc.text")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Theme.textTertiary)
                        Text(sourceText)
                            .font(Typography.captionXS)
                            .foregroundStyle(Theme.textTertiary)
                            .lineLimit(2)
                    }
                }
            }

            if auth.isLoggedIn {
                Button {
                    Haptics.light()
                    pendingDelete = event
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.textTertiary)
                        .frame(width: 32, height: 32)
                        .background { Circle().fill(Theme.surfaceTint2) }
                }
                .buttonStyle(PressableStyle())
                .accessibilityLabel("删除「" + event.title + "」")
            }
        }
        .padding(Spacing.smallCardPadding)
        .background {
            RoundedRectangle(cornerRadius: Radius.smallCard, style: .continuous)
                .fill(Theme.surfaceTint1)
        }
        .overlay {
            RoundedRectangle(cornerRadius: Radius.smallCard, style: .continuous)
                .strokeBorder(Theme.divider, lineWidth: 1)
        }
    }

    /// 来源公告行：`标题 · 2027-01-02`（缺标题只给发布日，两个都没有整行不渲染）
    private func sourceLine(_ event: ActivityEvent) -> String? {
        let title = event.source.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let publish = event.source.publishDate.trimmingCharacters(in: .whitespacesAndNewlines)
        if title.isEmpty && publish.isEmpty { return nil }
        if title.isEmpty { return "来源：公告 " + publish }
        if publish.isEmpty { return "来源：" + title }
        return "来源：" + title + " · " + publish
    }

    private func noticeRow(_ text: String, isError: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: isError ? "exclamationmark.triangle" : "clock.badge.exclamationmark")
                .font(.system(size: 11, weight: .semibold))
            Text(text)
                .font(Typography.captionXS)
                .lineLimit(2)
            Spacer(minLength: 0)
        }
        .foregroundStyle(isError ? Theme.statusError : Theme.statusWarn)
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: Radius.smallCard, style: .continuous)
                .fill(Theme.surfaceTint2)
        }
        .accessibilityAddTraits(.isStaticText)
    }

    // MARK: - 删除

    /// `confirmationDialog` 的 `isPresented` 需要一个 Bool 绑定，而业务状态是「哪一条」
    private var deleteDialogShown: Binding<Bool> {
        return Binding(
            get: { pendingDelete != nil },
            set: { newValue in
                if !newValue { pendingDelete = nil }
            }
        )
    }

    private func delete(_ event: ActivityEvent) async {
        // `updatedAt` 现在是必填的乐观锁值（服务端缺失 → 400）：一律传 `calendarUpdatedAt`。
        // 若它还是 0（这份月数据没读到过），`deleteEvent` 会在发请求前就拦下来并给一句
        // 「先下拉刷新一次再删」的提示 —— 绝不拿 0 去撞 409。
        _ = await store.deleteEvent(id: event.id, updatedAt: store.calendarUpdatedAt)
        pendingDelete = nil
    }

    // MARK: - 高度

    /// 头部（34）+ 每条活动约 92（标题 + 徽标 + 来源/原因）+ 上下留白 50，夹在 220–560。
    ///
    /// 暴露成 `static`：父级 `ActivitySheetContent` 在 sheet 内容根上挂 `.presentationDetents`
    /// 时也要用同一个公式（`events` 走 `store.events(on:)`，两处不能各算一份）。
    static func detentHeight(for dayKey: String, in store: ActivityStore) -> CGFloat {
        var height: CGFloat = 96
        height += CGFloat(store.events(on: dayKey).count) * 92
        if store.lastImportMessage != nil { height += 32 }
        if store.conflictNotice != nil { height += 32 }
        return min(560, max(220, height))
    }

    /// 本视图自己的高度（兜底 guard 用），公式与父级同一份
    private var detentHeight: CGFloat {
        return Self.detentHeight(for: dayKey, in: store)
    }
}
