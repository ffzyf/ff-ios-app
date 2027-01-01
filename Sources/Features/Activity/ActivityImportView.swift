import SwiftUI
import Foundation

/// 「导入公告」面板（AC-08 ~ AC-16）：App 端识别入口的核心。
///
/// 三段式（PRD §5.4 UI 草案）：
///   ① 粘贴公告正文 + 公告发布日（默认北京时区今天）+ 公告标题（可选）→ 点「AI 识别」；
///   ② 识别中（按钮禁用 + 转圈，防重复提交）；
///   ③ 预览：逐条可改类型 / 标题 / 起止日期、可删行，顶部黄条显示 `warnings`，
///      每行标「待确认」与原因 → 「确认保存」才落正式日历（**确认前一条都不写**）。
///
/// 另有一条兜底通道（AC-16 / D-12）：AI 不可用（`AI_UNAVAILABLE` / `AI_FAILED`）时，
/// 同一张 sheet 里直接给「手动添加一条」表单（类型 / 标题 / 开始 / 结束）→ `POST /events`。
///
/// 未登录（`EarningsAuth.shared.isLoggedIn == false`）时先出登录引导 —— 与
/// `LiveCheckinView` 的既有做法一致：说明「需要收益站登录态」并指向收益页登录，
/// **不在这里另写一套密码登录**（凭证只有一个持有者 `EarningsAuth`）。
struct ActivityImportView: View {

    @ObservedObject private var store = ActivityStore.shared
    @ObservedObject private var auth = EarningsAuth.shared
    @Environment(\.dismiss) private var dismiss

    // MARK: - 表单状态

    /// 公告标题（可选）
    @State private var sourceTitle: String = ""
    /// 公告发布日期（`YYYY-MM-DD`，默认北京时区今天）
    @State private var publishDate: String = ActivityClock.todayKey()
    /// 公告正文
    @State private var rawText: String = ""
    /// 预览草稿（非 nil = 已经识别出结果）
    @State private var draft: DraftState?
    /// 手动兜底表单是否展开
    @State private var showsManual: Bool = false
    /// 本地校验 / 本地错误（与 store 的服务端错误分开放，免得互相覆盖）
    @State private var localError: String?

    // MARK: - 手动兜底表单

    @State private var manualType: ActivityType = .heart
    @State private var manualTitle: String = ""
    @State private var manualStart: String = ActivityClock.todayKey()
    @State private var manualEnd: String = ActivityClock.todayKey()

    /// 显式空 init：本 View 的存储属性全是私有 `@State` / `@ObservedObject`，
    /// 走 memberwise init 会被降级成 `private`（跨文件 `ActivityImportView()` 就编不过）。
    init() {}

    /// 预览期的草稿批次。
    ///
    /// `updatedAt` 是**import 那一刻服务端返回的 `calendarUpdatedAt`** —— 确认时当乐观锁用；
    /// 409 之后会换成服务端刚给的当前值，用户再点一次确认就能落地（PRD AC-13）。
    private struct DraftState {
        var batchId: String
        var updatedAt: Int
        var warnings: [String]
        var items: [ActivityDraftItem]
    }

    // MARK: - 派生

    /// 正文长度按 UTF-16 计（与服务端 JS 的 `rawText.length` 逐位一致，避免"客户端说没超、服务端说超了"）
    private var rawLength: Int {
        return rawText.utf16.count
    }

    private var rawLimit: Int {
        return ActivityCalendarContract.Limits.rawTextMax
    }

    private var isOverLimit: Bool {
        return rawLength > rawLimit
    }

    private var canImport: Bool {
        return !rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !isOverLimit
            && !store.isImporting
            && ActivityClock.isRealDayKey(publishDate)
    }

    /// 未登录 → 先引导（`EarningsAuth` 是唯一凭证持有者，401 也会把它置 false）
    private var needsLogin: Bool {
        return !auth.isLoggedIn
    }

    var body: some View {
        ZStack(alignment: .top) {
            PageBackground(glow: false)

            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.cardGap) {
                    header

                    if needsLogin {
                        loginGuide
                    } else if draft != nil {
                        previewSection
                    } else if showsManual {
                        manualSection
                    } else {
                        pasteSection
                    }

                    messageRows
                    footerNote
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Spacing.page)
                .padding(.top, 18)
                .padding(.bottom, Spacing.sectionGap)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
        }
        // detent / 拖拽条由父级 `ActivitySheetContent` 统一挂在 sheet 内容根上（同 5.7.16 的 DaySheet 口径），
        // 子视图再挂一份会与父级重复、互相覆盖。
        .onChange(of: auth.isLoggedIn) { _, loggedIn in
            // 用户去收益页登录完回来 → 把「需要登录」标记清掉，直接回到表单
            if loggedIn { store.clearRequiresLogin() }
        }
    }

    // MARK: - 头部

    private var header: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text("导入公告")
                    .font(Typography.titleL)
                    .tracking(Typography.trackingLarge)
                    .foregroundStyle(Theme.textPrimary)
                Text(stageSubtitle)
                    .font(Typography.footnote)
                    .foregroundStyle(Theme.textTertiary)
                    .lineLimit(2)
            }
            Spacer(minLength: 8)
            IconGlassButton(icon: "xmark") {
                dismiss()
            }
            .accessibilityLabel("关闭导入面板")
        }
    }

    private var stageSubtitle: String {
        if needsLogin { return "需要收益站登录态" }
        if draft != nil { return "预览确认：确认前不会写进日历" }
        if showsManual { return "手动添加一条（AI 不可用时的兜底）" }
        return "粘贴公告 → AI 识别 → 预览确认"
    }

    // MARK: - 登录引导

    private var loginGuide: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("导入公告需要收益站登录态")
                    .font(Typography.titleS)
                    .foregroundStyle(Theme.textPrimary)
                Text("识别、确认与手动录入都走同一套 ce_auth 会话。先在「更多 → 收益」页用访问密码登录一次，回来就能直接导入（不用重开这个面板）。")
                    .font(Typography.footnote)
                    .foregroundStyle(Theme.textSecondary)
                    .lineSpacing(Typography.lineSpacing(fontSize: 13, multiple: 1.5))
                HStack(spacing: 10) {
                    Button {
                        Haptics.light()
                        dismiss()
                    } label: {
                        Text("知道了，先去登录")
                    }
                    .buttonStyle(PrimaryCTAStyle())
                }
                Text("只读看日历不需要登录；导入 / 确认 / 删除才需要。")
                    .font(Typography.captionXS)
                    .foregroundStyle(Theme.textTertiary)
                    .lineSpacing(Typography.lineSpacing(fontSize: 11, multiple: 1.5))
            }
            .padding(Spacing.cardPadding)
        }
    }

    // MARK: - ① 粘贴表单

    private var pasteSection: some View {
        VStack(alignment: .leading, spacing: Spacing.cardGap) {
            GlassCard {
                VStack(alignment: .leading, spacing: 12) {
                    Text("公告内容")
                        .font(Typography.footnoteMedium)
                        .foregroundStyle(Theme.textSecondary)

                    TextField("公告标题（可选）", text: $sourceTitle)
                        .activityFieldChrome()
                        .submitLabel(.done)

                    HStack(alignment: .center, spacing: 8) {
                        Text("发布日期")
                            .font(Typography.footnoteMedium)
                            .foregroundStyle(Theme.textSecondary)
                        Spacer(minLength: 8)
                        DatePicker(
                            "发布日期",
                            selection: dayBinding($publishDate),
                            displayedComponents: [.date]
                        )
                        .labelsHidden()
                        .datePickerStyle(.compact)
                        // 时区钉成北京：跨时区用户选的"今天"与 `ActivityClock` 是同一个今天
                        .environment(\.calendar, ActivityClock.calendar)
                        .environment(\.timeZone, ActivityClock.beijing)
                    }

                    Text("相对日期（本周四 / 明天 / 维护后）都以这一天为基准推算，改它会改识别结果。")
                        .font(Typography.captionXS)
                        .foregroundStyle(Theme.textTertiary)
                        .lineSpacing(Typography.lineSpacing(fontSize: 11, multiple: 1.5))

                    rawTextEditor
                }
                .padding(Spacing.cardPadding)
            }

            actionRow
        }
    }

    private var rawTextEditor: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topLeading) {
                TextEditor(text: $rawText)
                    .font(Typography.captionXS)
                    .foregroundStyle(Theme.textPrimary)
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 190)
                    .padding(8)
                    .background {
                        RoundedRectangle(cornerRadius: Radius.smallCard, style: .continuous)
                            .fill(Theme.glassFill)
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: Radius.smallCard, style: .continuous)
                            .strokeBorder(isOverLimit ? Theme.statusError : Theme.divider, lineWidth: 1)
                    }
                if rawText.isEmpty {
                    Text("把光遇更新公告正文粘进来（含「双倍爱心 / 蜡烛 / 星火」等日期段落）。AI 只抽原文片段，日期由服务端按北京时间推算。")
                        .font(Typography.captionXS)
                        .foregroundStyle(Theme.textTertiary)
                        .lineSpacing(Typography.lineSpacing(fontSize: 11, multiple: 1.5))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 16)
                        .allowsHitTesting(false)
                }
            }

            HStack(spacing: 6) {
                Text(String(rawLength) + " / " + String(rawLimit) + " 字")
                    .font(Typography.captionXS)
                    .foregroundStyle(isOverLimit ? Theme.statusError : Theme.textTertiary)
                    .monospacedDigit()
                Spacer(minLength: 0)
                if isOverLimit {
                    Text("超出上限，拆成几段再导入")
                        .font(Typography.captionXS)
                        .foregroundStyle(Theme.statusError)
                }
            }
        }
    }

    private var actionRow: some View {
        HStack(spacing: 10) {
            Button {
                runImport()
            } label: {
                if store.isImporting {
                    HStack(spacing: 6) {
                        ProgressView()
                            .controlSize(.small)
                            .tint(Theme.onLime)
                        Text("识别中…")
                    }
                } else {
                    Text("AI 识别")
                }
            }
            .buttonStyle(PrimaryCTAStyle())
            .disabled(!canImport)

            Button {
                Haptics.light()
                localError = nil
                store.clearImportMessage()
                showsManual = true
            } label: {
                Text("手动添加一条")
            }
            .buttonStyle(SecondaryCTAStyle())
        }
    }

    // MARK: - ② 预览确认

    @ViewBuilder
    private var previewSection: some View {
        if let current = draft {
            VStack(alignment: .leading, spacing: Spacing.cardGap) {
                if !current.warnings.isEmpty {
                    warningBlock(current.warnings)
                }

                if current.items.isEmpty {
                    emptyPreviewBlock
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("识别到 " + String(current.items.count) + " 条")
                            .font(Typography.footnoteMedium)
                            .foregroundStyle(Theme.textSecondary)
                        Spacer(minLength: 8)
                        Text("确认前不写进日历")
                            .font(Typography.captionXS)
                            .foregroundStyle(Theme.textTertiary)
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(current.items.indices, id: \.self) { index in
                            draftRow(index: index)
                        }
                    }
                }

                previewActions(current)
            }
        }
    }

    private func warningBlock(_ warnings: [String]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 11, weight: .semibold))
                Text("这些内容被丢掉了（不进日历）")
                    .font(Typography.captionXS)
                    .foregroundStyle(Theme.statusWarn)
                Spacer(minLength: 0)
            }
            ForEach(warnings.indices, id: \.self) { index in
                Text("· " + warnings[index])
                    .font(Typography.captionXS)
                    .foregroundStyle(Theme.textSecondary)
                    .lineSpacing(Typography.lineSpacing(fontSize: 11, multiple: 1.4))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(Spacing.smallCardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: Radius.smallCard, style: .continuous)
                .fill(Theme.statusWarnFill.opacity(0.14))
        }
        .overlay {
            RoundedRectangle(cornerRadius: Radius.smallCard, style: .continuous)
                .strokeBorder(Theme.statusWarn.opacity(0.35), lineWidth: 1)
        }
    }

    private var emptyPreviewBlock: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                Text("没识别出活动条目")
                    .font(Typography.titleS)
                    .foregroundStyle(Theme.textPrimary)
                Text("公告里可能没有明确日期的活动。可以直接手动添加一条，或回去换一段公告再试。")
                    .font(Typography.footnote)
                    .foregroundStyle(Theme.textTertiary)
                    .lineSpacing(Typography.lineSpacing(fontSize: 13, multiple: 1.5))
                HStack(spacing: 10) {
                    Button {
                        Haptics.light()
                        backToPaste()
                    } label: {
                        Text("回去改公告")
                    }
                    .buttonStyle(SecondaryCTAStyle())

                    Button {
                        Haptics.light()
                        showsManual = true
                        draft = nil
                    } label: {
                        Text("改用手动录入")
                    }
                    .buttonStyle(PrimaryCTAStyle())
                }
            }
            .padding(Spacing.cardPadding)
        }
    }

    /// 一条可编辑草稿：类型 / 标题 / 开始 / 结束 / 删除 / 待确认
    private func draftRow(index: Int) -> some View {
        let binding = itemBinding(index)
        let item = binding.wrappedValue

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Picker("类型", selection: binding.type) {
                    ForEach(ActivityType.allCases, id: \.self) { type in
                        Text(type.displayName).tag(type)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .accessibilityLabel("活动类型")

                if ActivityTypeBadge.multiplierText(item.multiplier) != nil {
                    Text(item.multiplier)
                        .font(Typography.captionXS)
                        .foregroundStyle(Theme.limeInk)
                        .monospacedDigit()
                }

                Spacer(minLength: 4)

                if item.needsReview {
                    NeedsCheckBadge()
                }

                Button {
                    Haptics.light()
                    removeItem(index)
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.textTertiary)
                        .frame(width: 32, height: 32)
                        .background { Circle().fill(Theme.surfaceTint2) }
                }
                .buttonStyle(PressableStyle())
                .accessibilityLabel("删除这一条")
            }

            TextField("标题", text: binding.title)
                .activityFieldChrome()
                .submitLabel(.done)

            HStack(spacing: 8) {
                TextField("开始 YYYY-MM-DD", text: binding.startDate)
                    .activityFieldChrome()
                    .monospacedDigit()
                TextField("结束 YYYY-MM-DD", text: binding.endDate)
                    .activityFieldChrome()
                    .monospacedDigit()
            }

            if item.needsReview && !item.reviewReason.isEmpty {
                Text("待确认原因：" + item.reviewReason)
                    .font(Typography.captionXS)
                    .foregroundStyle(Theme.statusWarn)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let hint = item.validationHint {
                Text(hint)
                    .font(Typography.captionXS)
                    .foregroundStyle(Theme.statusError)
            }
        }
        .padding(Spacing.smallCardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: Radius.smallCard, style: .continuous)
                .fill(Theme.surfaceTint1)
        }
        .overlay {
            RoundedRectangle(cornerRadius: Radius.smallCard, style: .continuous)
                .strokeBorder(Theme.divider, lineWidth: 1)
        }
    }

    private func previewActions(_ current: DraftState) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let notice = store.conflictNotice {
                Text(notice + "（已刷新，重试一次就能保存）")
                    .font(Typography.captionXS)
                    .foregroundStyle(Theme.statusWarn)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 10) {
                Button {
                    confirm()
                } label: {
                    if store.isWriting {
                        HStack(spacing: 6) {
                            ProgressView()
                                .controlSize(.small)
                                .tint(Theme.onLime)
                            Text("保存中…")
                        }
                    } else {
                        Text("确认保存")
                    }
                }
                .buttonStyle(PrimaryCTAStyle())
                .disabled(store.isWriting || current.items.isEmpty)

                Button {
                    Haptics.light()
                    backToPaste()
                } label: {
                    Text("重新识别")
                }
                .buttonStyle(SecondaryCTAStyle())
                .disabled(store.isWriting)
            }

            Button {
                Haptics.light()
                discardDraft()
            } label: {
                Text("丢弃这份草稿")
                    .font(Typography.captionXS)
                    .foregroundStyle(Theme.textTertiary)
            }
            .buttonStyle(.plain)
            .disabled(store.isWriting)
            .accessibilityLabel("丢弃这份草稿")
        }
    }

    // MARK: - ③ 手动兜底

    private var manualSection: some View {
        VStack(alignment: .leading, spacing: Spacing.cardGap) {
            GlassCard {
                VStack(alignment: .leading, spacing: 12) {
                    Text("手动添加一条")
                        .font(Typography.titleS)
                        .foregroundStyle(Theme.textPrimary)
                    Text("AI 不可用或识别不准时的最简通道：只填类型、标题、起止日期，直接写进正式日历。")
                        .font(Typography.captionXS)
                        .foregroundStyle(Theme.textTertiary)
                        .lineSpacing(Typography.lineSpacing(fontSize: 11, multiple: 1.5))

                    Picker("类型", selection: $manualType) {
                        ForEach(ActivityType.allCases, id: \.self) { type in
                            Text(type.displayName).tag(type)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(minHeight: 44)
                    .accessibilityLabel("活动类型")

                    TextField("标题（如「双倍爱心」）", text: $manualTitle)
                        .activityFieldChrome()
                        .submitLabel(.done)

                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("开始日期")
                                .font(Typography.captionXS)
                                .foregroundStyle(Theme.textTertiary)
                            DatePicker(
                                "开始日期",
                                selection: dayBinding($manualStart),
                                displayedComponents: [.date]
                            )
                            .labelsHidden()
                            .datePickerStyle(.compact)
                            .environment(\.calendar, ActivityClock.calendar)
                            .environment(\.timeZone, ActivityClock.beijing)
                        }
                        Spacer(minLength: 8)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("结束日期")
                                .font(Typography.captionXS)
                                .foregroundStyle(Theme.textTertiary)
                            DatePicker(
                                "结束日期",
                                selection: dayBinding($manualEnd),
                                displayedComponents: [.date]
                            )
                            .labelsHidden()
                            .datePickerStyle(.compact)
                            .environment(\.calendar, ActivityClock.calendar)
                            .environment(\.timeZone, ActivityClock.beijing)
                        }
                    }
                }
                .padding(Spacing.cardPadding)
            }

            HStack(spacing: 10) {
                Button {
                    saveManual()
                } label: {
                    if store.isWriting {
                        HStack(spacing: 6) {
                            ProgressView()
                                .controlSize(.small)
                                .tint(Theme.onLime)
                            Text("保存中…")
                        }
                    } else {
                        Text("保存这一条")
                    }
                }
                .buttonStyle(PrimaryCTAStyle())
                .disabled(store.isWriting)

                Button {
                    Haptics.light()
                    localError = nil
                    showsManual = false
                } label: {
                    Text("回去粘贴公告")
                }
                .buttonStyle(SecondaryCTAStyle())
                .disabled(store.isWriting)
            }
        }
    }

    // MARK: - 提示行

    @ViewBuilder
    private var messageRows: some View {
        if let message = localError {
            noticeRow(message, isError: true)
        }
        if let message = store.lastImportMessage {
            noticeRow(message, isError: true)
        }
        if store.aiUnavailable && draft == nil && !showsManual {
            Button {
                Haptics.light()
                showsManual = true
            } label: {
                Text("改用手动录入")
            }
            .buttonStyle(SecondaryCTAStyle())
        }
    }

    private func noticeRow(_ text: String, isError: Bool) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: isError ? "exclamationmark.triangle" : "info.circle")
                .font(.system(size: 11, weight: .semibold))
            Text(text)
                .font(Typography.captionXS)
                .lineSpacing(Typography.lineSpacing(fontSize: 11, multiple: 1.5))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .foregroundStyle(isError ? Theme.statusError : Theme.textSecondary)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: Radius.smallCard, style: .continuous)
                .fill(Theme.surfaceTint2)
        }
        .accessibilityAddTraits(.isStaticText)
    }

    private var footerNote: some View {
        Text("识别只做抽取：日期由服务端按北京时间推算，算不出的会标「待确认」并写明原因；确认时以你改后的值为准。")
            .font(Typography.captionXS)
            .foregroundStyle(Theme.textTertiary)
            .lineSpacing(Typography.lineSpacing(fontSize: 11, multiple: 1.5))
            .padding(.horizontal, 4)
    }

    // MARK: - 绑定工具

    /// `YYYY-MM-DD` 字符串 ↔ `DatePicker` 的 `Date`（时区由 DatePicker 上的 environment 钉住）
    private func dayBinding(_ source: Binding<String>) -> Binding<Date> {
        return Binding(
            get: { ActivityClock.startOfDay(source.wrappedValue) ?? Date() },
            set: { newValue in
                source.wrappedValue = ActivityClock.dayKey(from: newValue)
            }
        )
    }

    /// 草稿列表里第 `index` 条的读写绑定
    private func itemBinding(_ index: Int) -> Binding<ActivityDraftItem> {
        return Binding(
            get: {
                guard let current = draft, current.items.indices.contains(index) else {
                    return ActivityDraftItem(event: ActivityEvent())
                }
                return current.items[index]
            },
            set: { newValue in
                guard var current = draft, current.items.indices.contains(index) else { return }
                current.items[index] = newValue
                draft = current
            }
        )
    }

    // MARK: - 动作：识别

    private func runImport() {
        guard canImport else { return }
        Haptics.light()
        localError = nil
        store.clearImportMessage()
        store.clearAIUnavailable()

        let text = rawText
        let date = publishDate
        let title = sourceTitle

        Task {
            let batch = await store.importText(rawText: text, publishDate: date, sourceTitle: title)
            guard let batch = batch else { return }
            Haptics.success()
            draft = DraftState(
                batchId: batch.batchId,
                // 乐观锁值 = import 那一刻服务端给的 calendarUpdatedAt
                updatedAt: batch.calendarUpdatedAt,
                warnings: batch.warnings,
                items: ActivityDraftItem.list(from: batch.items)
            )
            showsManual = false
        }
    }

    private func backToPaste() {
        localError = nil
        draft = nil
        store.clearConflictNotice()
        store.clearImportMessage()
    }

    private func removeItem(_ index: Int) {
        guard var current = draft, current.items.indices.contains(index) else { return }
        current.items.remove(at: index)
        draft = current
    }

    // MARK: - 动作：确认 / 丢弃

    private func confirm() {
        guard let current = draft, !store.isWriting else { return }
        guard !current.items.isEmpty else {
            localError = "没有可确认的条目。"
            return
        }
        guard current.items.allSatisfy({ $0.isValid }) else {
            localError = "有条目还没填对（标题 / 日期），改好再确认。"
            return
        }
        localError = nil
        Haptics.light()

        Task {
            let result = await store.confirmBatch(
                batchId: current.batchId,
                updatedAt: current.updatedAt,
                items: current.items
            )
            if result != nil {
                Haptics.success()
                dismiss()
                return
            }
            // 409：服务端把当前值带回来了 → 换成它，用户再点一次「确认保存」就能落地
            if store.conflictNotice != nil, var latest = draft {
                latest.updatedAt = store.calendarUpdatedAt
                draft = latest
            }
        }
    }

    private func discardDraft() {
        guard let current = draft, !store.isWriting else { return }
        Task {
            let discarded = await store.discardBatch(current.batchId)
            if discarded {
                Haptics.success()
                draft = nil
                store.clearConflictNotice()
            }
        }
    }

    // MARK: - 动作：手动录入

    private func saveManual() {
        guard !store.isWriting else { return }
        let title = manualTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else {
            localError = "先填一个标题。"
            return
        }
        guard ActivityClock.isRealDayKey(manualStart) else {
            localError = "开始日期不合法。"
            return
        }
        guard ActivityClock.isRealDayKey(manualEnd) else {
            localError = "结束日期不合法。"
            return
        }
        guard manualEnd >= manualStart else {
            localError = "结束日期不能早于开始日期。"
            return
        }
        localError = nil
        Haptics.light()

        let event = ActivityEvent(
            type: manualType.rawValue,
            title: title,
            startDate: manualStart,
            endDate: manualEnd,
            allDay: true,
            needsReview: false,
            reviewReason: "",
            source: ActivitySource()
        )

        Task {
            let saved = await store.saveEvent(event, isNew: true)
            guard saved != nil else { return }
            Haptics.success()
            dismiss()
        }
    }
}

// MARK: - 输入框外观

/// 表单输入框的统一外观（与收益页 `SecureField` 同一套：玻璃底 + 小圆角 + 细描边）。
///
/// 收成一个 `ViewModifier` 而不是每处手写四行：字段有 6 处（标题 / 正文 / 草稿 3 个 / 手动标题），
/// 各写一份迟早会有一个少一层描边。
private struct ActivityFieldChrome: ViewModifier {
    func body(content: Content) -> some View {
        content
            .font(Typography.bodySmall)
            .foregroundStyle(Theme.textPrimary)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background {
                RoundedRectangle(cornerRadius: Radius.smallCard, style: .continuous)
                    .fill(Theme.glassFill)
            }
            .overlay {
                RoundedRectangle(cornerRadius: Radius.smallCard, style: .continuous)
                    .strokeBorder(Theme.divider, lineWidth: 1)
            }
    }
}

private extension View {
    /// 套上表单输入框外观（仅本文件使用）
    func activityFieldChrome() -> some View {
        return modifier(ActivityFieldChrome())
    }
}
