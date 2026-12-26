import Foundation
import SwiftUI

/// 「设置 → 天光测试」的调试控制台（sheet）。
///
/// 六块：① 接管开关 / 恢复默认 / 打开天光页预览 ② 时刻与天色 ③ 天气 ④ 月相
/// ⑤ 能见度 ⑥ 底部说明。所有选择只写 `SkyRoomDebugStore` 的内存态，
/// 选任意一档都会自动打开接管；「恢复默认」把整份状态清空。
struct SkyRoomDebugConsoleView: View {

    @ObservedObject private var store = SkyRoomDebugStore.shared

    /// 关掉这个 sheet 的动作留在调用方：本视图不认识自己被怎么呈现的。
    private let onClose: () -> Void

    /// 全屏预览天光页（关掉后回到本控制台，方便反复调参）
    @State private var showsPreview: Bool = false
    /// 「恢复默认」之后就地的轻提示（1.8s 自动消失）
    @State private var feedback: String?

    init(onClose: @escaping () -> Void = {}) {
        self.onClose = onClose
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.sectionGap) {
                header
                statusCard
                timeCard
                weatherCard
                moonCard
                visibilityCard
                footnote
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Spacing.page)
            .padding(.top, 18)
            .padding(.bottom, Spacing.sectionGap)
            // 列宽 640（表单页口径）：iPad 上不让控件横拉整屏
            .pageColumn(Layout.formMaxWidth)
        }
        .scrollIndicators(.hidden)
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .fullScreenCover(isPresented: $showsPreview) {
            // 直接呈现天光页本身：这一页读的就是 `SkyRoomDebugStore.shared`，
            // 关掉后回到控制台继续调参
            SkyRoomView()
        }
        .task(id: feedback) {
            guard feedback != nil else { return }
            try? await Task.sleep(for: .seconds(1.8))
            withAnimation(Motion.glassOut) {
                feedback = nil
            }
        }
    }

    // MARK: - 形参绑定

    /// 接管总开关：直接读写 store，但经 Binding 走一遍，便于后续插入反馈
    private var enabledBinding: Binding<Bool> {
        return Binding(get: {
            return store.enabled
        }, set: { newValue in
            store.enabled = newValue
        })
    }

    /// 自定义时刻的 DatePicker 绑定：读 store 的时 / 分，写回时取北京时间的时 / 分。
    ///
    /// 没选自定义时刻时展示「当前生效的钟面」（选了预设就显示预设时刻，否则显示真实
    /// 时刻）；点动 DatePicker 即视为选自定义，并自动打开接管。
    private var customTimeBinding: Binding<Date> {
        return Binding(get: {
            if let time = store.overrideTime {
                return dateOnBeijingToday(hour: time.hour, minute: time.minute)
            }
            let components = Self.beijingCalendar.dateComponents([.hour, .minute], from: Date())
            return dateOnBeijingToday(hour: components.hour ?? 12,
                                      minute: components.minute ?? 0)
        }, set: { newValue in
            let components = Self.beijingCalendar.dateComponents([.hour, .minute], from: newValue)
            store.selectCustomTime(hour: components.hour ?? 12,
                                   minute: components.minute ?? 0)
        })
    }

    private static var beijingCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = RedstoneClock.beijing
        calendar.locale = Locale(identifier: "zh_CN")
        return calendar
    }

    private func dateOnBeijingToday(hour: Int, minute: Int) -> Date {
        var components = Self.beijingCalendar.dateComponents([.year, .month, .day], from: Date())
        components.hour = hour
        components.minute = minute
        components.second = 0
        return Self.beijingCalendar.date(from: components) ?? Date()
    }

    // MARK: - 页头

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Spacer(minLength: 0)
                IconGlassButton(icon: "xmark", size: 36) {
                    onClose()
                }
                .accessibilityLabel("关闭")
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("天光测试台")
                    .font(Typography.titleL)
                    .tracking(Typography.trackingLarge)
                    .foregroundStyle(Theme.textPrimary)
                Text("挑一档时刻 / 天色 / 天气 / 月相 / 能见度，看天光页怎么显示；只影响 App 内这一页。")
                    .font(Typography.footnote)
                    .foregroundStyle(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - ① 接管开关与操作

    private var statusCard: some View {
        GlassCard(level: .card, cornerRadius: Radius.smallCard) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    Image(systemName: store.enabled ? "sun.max.fill" : "sun.max")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(store.enabled ? Theme.limeInk : Theme.textTertiary)
                        .frame(width: 22, alignment: .center)

                    VStack(alignment: .leading, spacing: 2) {
                        Text("接管天光页显示")
                            .font(Typography.callout)
                            .foregroundStyle(Theme.textPrimary)
                        Text(store.summary)
                            .font(Typography.captionXS)
                            .foregroundStyle(Theme.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Spacer(minLength: 8)

                    Toggle("", isOn: enabledBinding)
                        .labelsHidden()
                        .tint(Theme.lime)
                        .accessibilityLabel("接管天光页显示")
                }

                HStack(spacing: 10) {
                    Button {
                        Haptics.light()
                        showsPreview = true
                    } label: {
                        Text("打开天光页预览")
                    }
                    .buttonStyle(PrimaryCTAStyle())
                    .accessibilityHint("全屏打开天光页，关掉后回到这里")

                    Button {
                        Haptics.success()
                        store.reset()
                        withAnimation(Motion.glassIn) {
                            feedback = "已恢复默认"
                        }
                    } label: {
                        Text("恢复默认")
                    }
                    .buttonStyle(SecondaryCTAStyle())

                    Spacer(minLength: 0)
                }

                if let feedback {
                    Text(feedback)
                        .font(Typography.captionXS)
                        .foregroundStyle(Theme.limeInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(Spacing.cardPadding)
        }
    }

    // MARK: - ② 时刻 / 天色

    private var timeCard: some View {
        GlassCard(level: .card, cornerRadius: Radius.smallCard) {
            VStack(alignment: .leading, spacing: 10) {
                blockTitle("时刻 / 天色")

                LazyVGrid(columns: chipColumns, alignment: .leading, spacing: 8) {
                    chip("自动（真实时刻）",
                         selected: store.timePreset == nil && store.customTime == nil) {
                        store.selectTimePreset(nil)
                    }
                    ForEach(SkyRoomDebugTimePreset.allCases) { preset in
                        chip("\(preset.title) \(preset.clockText)",
                             selected: store.timePreset == preset) {
                            let isSelected = (store.timePreset == preset)
                            store.selectTimePreset(isSelected ? nil : preset)
                        }
                    }
                }

                customTimeRow

                Text(timeStatusText)
                    .font(Typography.captionXS)
                    .foregroundStyle(Theme.textTertiary)
                    .lineSpacing(Typography.lineSpacing(fontSize: 11, multiple: 1.5))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(Spacing.cardPadding)
        }
    }

    /// 自定义时刻（只要时 / 分）
    private var customTimeRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "clock")
                .font(Typography.caption)
                .foregroundStyle(Theme.textTertiary)

            Text("自定义时刻")
                .font(Typography.footnote)
                .foregroundStyle(Theme.textPrimary)

            Spacer(minLength: 8)

            DatePicker(
                "自定义时刻",
                selection: customTimeBinding,
                displayedComponents: .hourAndMinute
            )
            .labelsHidden()
            .datePickerStyle(.compact)
            .environment(\.locale, Locale(identifier: "zh_CN"))
            .tint(Theme.lime)
            .accessibilityLabel("自定义时刻")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background {
            RoundedRectangle(cornerRadius: Radius.smallCard, style: .continuous)
                .fill(Theme.glassStaticFill)
        }
        .overlay {
            RoundedRectangle(cornerRadius: Radius.smallCard, style: .continuous)
                .strokeBorder(Theme.divider, lineWidth: 1)
        }
    }

    private var timeStatusText: String {
        if let custom = store.customTime {
            return "自定义 \(custom.clockText)：在真实时刻所在的北京日上合成这个钟面；整页（天色档位 / 倒计时 / 太阳月亮 / 天光卡）统一按合成日出 06:45 / 日落 17:30 计算。未选天气预设时，天气现象与温度仍来自真实天气。"
        }
        if let preset = store.timePreset {
            return "已选「\(preset.title)」\(preset.clockText)：整页（天色档位 / 顶栏倒计时 / 太阳月亮弧线 / 今日天光卡）统一按合成日出 06:45 / 日落 17:30 计算。未选天气预设时，天气现象与温度仍来自真实天气。"
        }
        return "使用真实时刻。天色与太阳位置取自天气接口的日出日落（缺了按定位算）；任选一档时刻预设即改按合成 06:45 / 17:30 计算。"
    }

    // MARK: - ③ 天气

    private var weatherCard: some View {
        GlassCard(level: .card, cornerRadius: Radius.smallCard) {
            VStack(alignment: .leading, spacing: 10) {
                blockTitle("天气")

                LazyVGrid(columns: chipColumns, alignment: .leading, spacing: 8) {
                    chip("自动（真实天气）", selected: store.weatherPreset == nil) {
                        store.selectWeatherPreset(nil)
                    }
                    ForEach(SkyRoomDebugWeatherPreset.allCases) { preset in
                        chip(preset.title, selected: store.weatherPreset == preset) {
                            let isSelected = (store.weatherPreset == preset)
                            store.selectWeatherPreset(isSelected ? nil : preset)
                        }
                    }
                }

                Text(weatherStatusText)
                    .font(Typography.captionXS)
                    .foregroundStyle(Theme.textTertiary)
                    .lineSpacing(Typography.lineSpacing(fontSize: 11, multiple: 1.5))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(Spacing.cardPadding)
        }
    }

    private var weatherStatusText: String {
        guard let preset = store.weatherPreset else {
            return "使用真实天气快照（不改缓存、不写回）。"
        }
        let cloud = Int(preset.cloudPercent)
        return "合成天气：\(preset.title)（WMO \(preset.code)）· 21°（最高 24° / 最低 15°）· 云量 \(cloud)% · 风 2.5 m/s 东北 · 合成日出 06:45 / 日落 17:30。"
    }

    // MARK: - ④ 月相

    private var moonCard: some View {
        let fraction = effectiveMoonFraction
        let illumination = MoonPhaseMath.illumination(fraction: fraction)

        return GlassCard(level: .card, cornerRadius: Radius.smallCard) {
            VStack(alignment: .leading, spacing: 10) {
                blockTitle("月相")

                LazyVGrid(columns: chipColumns, alignment: .leading, spacing: 8) {
                    chip("自动", selected: store.moonPreset == nil) {
                        store.selectMoonPreset(nil)
                    }
                    ForEach(SkyRoomDebugMoonPreset.allCases) { preset in
                        chip(preset.title, selected: store.moonPreset == preset) {
                            let isSelected = (store.moonPreset == preset)
                            store.selectMoonPreset(isSelected ? nil : preset)
                        }
                    }
                }

                Text(String(format: "当前照明度 %.0f%%（月相进度 %.3f）", illumination * 100, fraction))
                    .font(Typography.captionXS)
                    .foregroundStyle(Theme.textSecondary)
                    .monospacedDigit()

                Text("新月（照明度 <2%）按既有规则不绘制月盘；月亮仅在 夜 / 晨蓝 / 暮蓝 且天气未封死（isStarry）时出现在夜空。")
                    .font(Typography.captionXS)
                    .foregroundStyle(Theme.textTertiary)
                    .lineSpacing(Typography.lineSpacing(fontSize: 11, multiple: 1.5))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(Spacing.cardPadding)
        }
    }

    /// 当前生效的月相进度：覆盖优先，否则用天文计算（与天光页同一条 `MoonPhaseMath`）
    private var effectiveMoonFraction: Double {
        if let override = store.moonFractionOverride { return override }
        return MoonPhaseMath.fraction(weather: nil,
                                      on: store.effectiveNow(Date()))
    }

    // MARK: - ⑤ 能见度

    private var visibilityCard: some View {
        GlassCard(level: .card, cornerRadius: Radius.smallCard) {
            VStack(alignment: .leading, spacing: 10) {
                blockTitle("能见度")

                LazyVGrid(columns: chipColumns, alignment: .leading, spacing: 8) {
                    chip("自动（真实能见度）", selected: store.visibilityPreset == nil) {
                        store.selectVisibilityPreset(nil)
                    }
                    ForEach(SkyRoomDebugVisibilityPreset.allCases) { preset in
                        chip(preset.title, selected: store.visibilityPreset == preset) {
                            let isSelected = (store.visibilityPreset == preset)
                            store.selectVisibilityPreset(isSelected ? nil : preset)
                        }
                    }
                }

                Text(visibilityStatusText)
                    .font(Typography.captionXS)
                    .foregroundStyle(Theme.textTertiary)
                    .lineSpacing(Typography.lineSpacing(fontSize: 11, multiple: 1.5))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(Spacing.cardPadding)
        }
    }

    private var visibilityStatusText: String {
        guard let preset = store.visibilityPreset else {
            return "使用真实能见度（天气接口 / 独立探测）；没有数据时画面不起雾。"
        }
        return "合成能见度 \(preset.title)（\(Int(preset.meters)) 米）：同时写进合成天气的 visibilityMeters，雾浓度与景观判定一起跟着变。"
    }

    // MARK: - ⑥ 底部说明

    private var footnote: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("仅作用于 App 内天光页的显示：不改真实数据与缓存，不影响桌面小组件与实时活动。")
            Text("重启 App 后自动恢复默认；预警与分钟降水卡仍读真实数据。")
        }
        .font(Typography.captionXS)
        .foregroundStyle(Theme.textTertiary)
        .lineSpacing(Typography.lineSpacing(fontSize: 11, multiple: 1.5))
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 4)
    }

    // MARK: - 控件

    private var chipColumns: [GridItem] {
        return [GridItem(.adaptive(minimum: 104), spacing: 8, alignment: .leading)]
    }

    private func blockTitle(_ text: String) -> some View {
        return Text(text)
            .font(Typography.captionXS)
            .foregroundStyle(Theme.textTertiary)
    }

    /// 单选胶囊：选中态是青柠实心面（字走 `onLime`），未选中是静态玻璃底。
    private func chip(_ title: String,
                      selected: Bool,
                      action: @escaping () -> Void) -> some View {
        return Button {
            Haptics.selection()
            action()
        } label: {
            Text(title)
                .font(Typography.captionXS)
                .foregroundStyle(selected ? Theme.onLime : Theme.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity)
                .background {
                    Capsule().fill(selected ? Theme.lime : Theme.glassStaticFill)
                }
                .overlay {
                    Capsule().strokeBorder(Theme.divider, lineWidth: 1)
                }
                .contentShape(Capsule())
        }
        .buttonStyle(PressableStyle())
        .accessibilityAddTraits(selected ? AccessibilityTraits.isSelected : AccessibilityTraits())
    }
}
