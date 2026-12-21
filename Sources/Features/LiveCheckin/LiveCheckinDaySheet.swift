import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// 当日录入（点月历某一格弹出来的 sheet）。
///
/// 两个用户可见字段：**时长（分钟）** + **备注**。ACU 与观看人数已从录入移除，
/// 只在契约里兼容保留（保存时固定传 0）。
/// 有效判定只看时长（服务端 `min ≥ cfg.minMinute` 即有效），端侧**不做判定计算**，
/// 页面只渲染服务端返回的 `summary`。
/// 保存走 `LiveCheckinStore.saveDay`（带 `requestId` 幂等 + `updatedAt` 乐观锁），
/// 删除走 `deleteDay`。保存成功即关闭，页面靠 `store.view` 的更新重绘 —— 本页不拼任何数字。
///
/// 一个容易踩的点：服务端 `min == 0` 的语义是「这一天没播」= 删掉这条记录。
/// 所以「保存」时如果时长留空或填 0，效果与「删除」相同 —— 这里在字段下写了提示，不让用户意外。
///
/// 空白日（还没填的那一天）打开时时长预填 `cfg.minMinute` —— 有效判定只看时长，
/// 所以用户直接点「保存」就是一条有效打卡（一键打卡）。
struct LiveCheckinDaySheet: View {

    let date: String

    @ObservedObject private var store = LiveCheckinStore.shared
    @Environment(\.dismiss) private var dismiss

    @State private var minText: String = ""
    @State private var noteText: String = ""
    @State private var localError: String?
    @State private var isSaving: Bool = false
    /// 只回填一次：`onAppear` 可能在重新出现时再触发，那时用户已经在打字了
    @State private var didPrefill: Bool = false

    /// 拿不到 `cfg.minMinute`（还没读到这份月数据 / 服务端给的是 0）时的兜底值
    private static let fallbackMinute: Int = 60

    /// 显式 init（不碰 Store）：本 View 的存储属性全是私有 `@State` / `@ObservedObject`，
    /// 走 memberwise init 会被降级成 `private`。字段回填放在 `onAppear` —— 与
    /// `EarningsRecordSheet` 同一个做法（不在 init 里读单例，避免"首帧读到的是上一个状态"）。
    init(date: String) {
        self.date = date
    }

    /// 这一天现在有没有记录（决定「删除」能不能点）
    private var hasRecord: Bool {
        return store.view?.days[date] != nil
    }

    var body: some View {
        ZStack(alignment: .top) {
            PageBackground(glow: false)

            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.sectionGap) {
                    header
                    fields
                    buttons
                    if let message = localError ?? store.errorText {
                        Text(message)
                            .font(Typography.captionXS)
                            .foregroundStyle(Theme.statusError)
                            .lineSpacing(Typography.lineSpacing(fontSize: 11, multiple: 1.5))
                            .padding(.horizontal, 4)
                    }
                    hintNote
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

    /// 把这一天已有的值填进输入框；**没有记录（空白日）时时长预填 `cfg.minMinute`**
    /// —— 有效判定只看时长，直接点保存就是一条有效打卡（一键打卡）。
    private func prefill() {
        guard didPrefill == false else { return }
        didPrefill = true
        guard let day = store.view?.days[date] else {
            minText = String(defaultMinute)
            return
        }
        minText = String(day.min)
        noteText = day.note
    }

    /// 空白日预填的分钟数：取服务端那份 `cfg.minMinute`，拿不到（或为 0）才退回通用默认值
    private var defaultMinute: Int {
        let configured = store.view?.cfg.minMinute ?? 0
        return configured > 0 ? configured : LiveCheckinDaySheet.fallbackMinute
    }

    // MARK: - 头部

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(Formatters.dayTitleWithWeekday(date))
                    .font(Typography.titleL)
                    .tracking(Typography.trackingLarge)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(hasRecord ? "改完点保存" : "这一天还没填")
                    .font(Typography.captionXS)
                    .foregroundStyle(Theme.textTertiary)
            }
            Spacer(minLength: 8)
            IconGlassButton(icon: "xmark", size: 36) {
                dismiss()
            }
            .accessibilityLabel("关闭")
        }
    }

    // MARK: - 表单

    private var fields: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: Spacing.cardGap) {
                labelledField("时长（分钟）", text: $minText, keyboard: .numberPad, placeholder: "0")
                VStack(alignment: .leading, spacing: 4) {
                    Text("备注")
                        .font(Typography.captionXS)
                        .foregroundStyle(Theme.textTertiary)
                    TextField("例如：连麦 2 小时", text: $noteText)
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
            .padding(Spacing.cardPadding)
        }
    }

    private func labelledField(
        _ label: String,
        text: Binding<String>,
        keyboard: UIKeyboardType = .numberPad,
        placeholder: String = ""
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(Typography.captionXS)
                .foregroundStyle(Theme.textTertiary)
            TextField(placeholder, text: text)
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

    // MARK: - 动作

    private var buttons: some View {
        HStack(spacing: 10) {
            Button {
                save()
            } label: {
                if isSaving {
                    ProgressView().controlSize(.small).tint(Theme.onLime)
                } else {
                    Text("保存")
                }
            }
            .buttonStyle(PrimaryCTAStyle())
            .disabled(isSaving)

            Button {
                remove()
            } label: {
                Text("删除")
            }
            .buttonStyle(SecondaryCTAStyle())
            .disabled(isSaving || hasRecord == false)
            .opacity(hasRecord ? 1 : 0.4)

            Spacer(minLength: 0)
        }
    }

    private var hintNote: some View {
        Text("时长填 0（或留空）等于「这一天没播」，效果与删除相同；数据以服务端返回为准，保存后本页直接关闭。")
            .font(Typography.captionXS)
            .foregroundStyle(Theme.textTertiary)
            .lineSpacing(Typography.lineSpacing(fontSize: 11, multiple: 1.5))
            .padding(.horizontal, 4)
    }

    private func save() {
        localError = nil

        var minValue = 0
        let minRaw = minText.trimmingCharacters(in: .whitespacesAndNewlines)
        if minRaw.isEmpty == false {
            guard let parsed = LiveCheckinMoney.int(fromText: minRaw) else {
                localError = "时长要填非负整数（分钟）"
                return
            }
            minValue = parsed
        }

        let note = noteText.trimmingCharacters(in: .whitespacesAndNewlines)

        Haptics.light()
        isSaving = true
        Task {
            // 契约兼容：ACU / 观看人数已从录入移除，固定传 0（Store 方法签名保持不变）
            let ok = await store.saveDay(
                date: date, min: minValue, acu: 0, viewers: 0, note: note
            )
            isSaving = false
            if ok {
                Haptics.success()
                dismiss()
            }
        }
    }

    private func remove() {
        localError = nil
        Haptics.light()
        isSaving = true
        Task {
            let ok = await store.deleteDay(date: date)
            isSaving = false
            if ok {
                Haptics.success()
                dismiss()
            }
        }
    }
}
