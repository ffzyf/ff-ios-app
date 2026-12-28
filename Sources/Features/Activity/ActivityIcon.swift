import SwiftUI

/// **活动类型 → 图标资源的唯一映射表**（PRD D-02 / N-07）。
///
/// 服务端只返回 `type` 枚举，不返回任何图片地址；所有"长什么样"的知识都收在这一个文件里。
/// 素材 ZIP 到位后**只需要把 `ic_activity_<key>` 放进 Assets 或改这里的映射表**，
/// 网格 / 详情 / 预览 / 导入页一行都不用动（PRD D-14）。
///
/// 当前状态：素材已接入（`ic_activity_*` imageset）→ `assetImage` 返回原色彩色图；
/// 若某个 asset 缺失则返回 nil → 自动回退 SF Symbol（占位也能跑）。
/// 部分活动按**标题关键词**使用专属变体（红蜡 / 升华 → 红蜡图标；珍珠季 / 美食季 → 季节变体），
/// 未命中关键词一律回退基础 `ic_activity_<key>`。
enum ActivityIcon {

    /// 图标 key（契约 `typeIconKeys`，与 Web 端 `assets/activity/<key>.png` 同名）
    static func key(for type: ActivityType) -> String {
        return ActivityCalendarContract.typeIconKeys[type.rawValue] ?? type.rawValue
    }

    /// iOS 资产名：`ic_activity_<key>`（契约 `iconAssets.ios`）
    static func assetName(for type: ActivityType) -> String {
        return "ic_activity_" + key(for: type)
    }

    /// 按标题关键词选择变体图标，未命中则回退基础资产名。
    ///
    /// - `candle` + 标题含「红蜡」或「升华」→ `ic_activity_redcandle`
    /// - `season` + 标题含「珍珠」→ `ic_activity_season_pearl`
    /// - `season` + 标题含「美食」→ `ic_activity_season_food`
    ///
    /// 「珍珠」优先于「美食」：同一标题同时命中时取更具体的珍珠季。
    static func assetName(for type: ActivityType, title: String) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return assetName(for: type) }
        switch type {
        case .candle:
            if trimmed.contains("红蜡") || trimmed.contains("升华") {
                return "ic_activity_redcandle"
            }
        case .season:
            if trimmed.contains("珍珠") {
                return "ic_activity_season_pearl"
            }
            if trimmed.contains("美食") {
                return "ic_activity_season_food"
            }
        case .heart, .spark, .event:
            break
        }
        return assetName(for: type)
    }

    /// 占位 SF Symbol（素材没到位时用）
    ///
    /// 五个符号都选了"实心"形态：12pt 的尺寸下线性图标会糊成一根线，实心才有辨识度。
    static func symbolName(for type: ActivityType) -> String {
        switch type {
        case .candle: return "flame.fill"
        case .heart: return "heart.fill"
        case .spark: return "sparkle"
        case .season: return "leaf.fill"
        case .event: return "circle.fill"
        }
    }

    /// 图标着色（**仅用于 SF Symbol 回退**）。
    ///
    /// 活动类型**没有专属色 token**（PRD 的颜色表只定义了品牌 / 状态 / 文字三族），
    /// 这里刻意复用既有 token 而不是新造 hex：
    /// 爱心=涨红、蜡烛=警示黄、星火=品牌字色、季节=跌绿、其他=中性灰。
    /// 彩色素材按原色渲染，不走 tint —— 否则会被染成单色剪影。
    static func tint(for type: ActivityType) -> Color {
        switch type {
        case .heart: return Theme.riseRed
        case .candle: return Theme.statusWarn
        case .spark: return Theme.limeInk
        case .season: return Theme.fallGreen
        case .event: return Theme.textSecondary
        }
    }

    /// 素材图（不存在返回 nil → 调用方回退 SF Symbol）
    ///
    /// `UIImage(named:) == nil` 是这套回退机制的唯一判据：asset 缺失（如 `event` 类型
    /// 本就不提供素材）时返回 nil，调用方回退 SF Symbol。
    /// `title` 默认空串，保持旧调用点 `assetImage(for:)` 兼容。
    static func assetImage(for type: ActivityType, title: String = "") -> Image? {
        #if canImport(UIKit)
        guard let image = UIImage(named: assetName(for: type, title: title)) else { return nil }
        return Image(uiImage: image)
        #else
        return nil
        #endif
    }
}

/// 统一的活动图标视图（全工程只通过它画活动图标）。
struct ActivityIconView: View {
    let type: ActivityType
    /// 视觉边长（网格 12pt / 详情 14pt）
    var size: CGFloat = 12
    /// 活动标题：用于按关键词挑选变体图标（默认空串 → 基础 asset）
    var title: String = ""

    var body: some View {
        Group {
            if let image = ActivityIcon.assetImage(for: type, title: title) {
                // 彩色素材按原色渲染：不加 renderingMode(.template)、不套 foregroundStyle，
                // 否则会被压成单色剪影
                image
                    .resizable()
                    .scaledToFit()
            } else {
                Image(systemName: ActivityIcon.symbolName(for: type))
                    // 11pt 是 HIG 闸门的下限（信息文本 ≥11pt），图标同理不往更小走
                    .font(.system(size: max(11, size * 0.86), weight: .semibold))
                    .foregroundStyle(ActivityIcon.tint(for: type))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// 类型徽标：图标 + 类型中文名（+ 倍率，如 `×2`）。
///
/// 倍率**独立成字段**（PRD AC-18），所以这里也独立成一小段，不塞进标题文字里 ——
/// 「双倍爱心」在数据里是 `heart` + `×2`，展示上也必须是两件事。
struct ActivityTypeBadge: View {
    let type: ActivityType
    var multiplier: String = ""
    /// 活动标题（可选）：传入后可按标题关键词显示变体图标
    var title: String = ""

    var body: some View {
        HStack(spacing: 4) {
            ActivityIconView(type: type, size: 12, title: title)
            Text(type.displayName)
                .font(Typography.captionXS)
                .foregroundStyle(Theme.textSecondary)
            if let text = ActivityTypeBadge.multiplierText(multiplier) {
                Text(text)
                    .font(Typography.captionXS)
                    .foregroundStyle(Theme.limeInk)
                    .monospacedDigit()
            }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background { Capsule().fill(Theme.surfaceTint2) }
        .overlay { Capsule().strokeBorder(Theme.divider, lineWidth: 1) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    /// 倍率文案：服务端已归一成 `×2` 这种形态，空串整段不渲染（绝不显示 `—`）
    static func multiplierText(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private var accessibilityText: String {
        if let text = ActivityTypeBadge.multiplierText(multiplier) {
            return type.displayName + "，倍率 " + text
        }
        return type.displayName
    }
}
