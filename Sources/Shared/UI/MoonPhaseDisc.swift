import SwiftUI

/// 夜空版月盘：亮面 = 传入的月光色，暗面**不填色**、直接透出背后的夜空。
///
/// 与 `MoonDisc`（月相卡）的关系：两者共用同一套 `MoonPhaseMath.shadowOffset`
/// 几何（等圆透镜面积公式，图上亮面比例 = 照明度），但暗面的处理不同 ——
/// `MoonDisc` 在独立卡片上填 `sky.ground` 实色；天光页 / 天光卡的月亮挂在真实
/// 夜空渐变里，填实色会像一块灰饼，所以这里用 even-odd 填充把阴影圆**挖掉**，
/// 让暗面就是夜空本身（含后面的星点、云与天幕色）。
///
/// 画法（零 blur、零色值字面量、零混合模式）：
/// - 一条 path 里放两个同尺寸椭圆：月盘圆 + 阴影圆（横向偏移 `shadowOffset`）；
/// - `eoFill` 下交叠区被取消 → 留下的恰好是**亮面月牙 / 凸月**；
/// - 阴影圆溢到月盘外的部分被 `clipShape(Circle())` 裁掉。
///
/// 盈月（`isWaxing == true`）亮面在右 → 阴影圆往左推；亏月反向（与 `MoonDisc` 同号）。
struct MoonPhaseDisc: View {

    /// 照明度 0…1（`MoonPhaseMath.illumination(fraction:)`）
    let illumination: Double
    /// 盈月（亮面在右）还是亏月（亮面在左）
    let isWaxing: Bool
    /// 月盘直径（pt）
    let diameter: CGFloat
    /// 亮面颜色（调用方给 `Theme.sky(phase).ink` 之类既有 token）
    let bright: Color

    var body: some View {
        let radius = Double(diameter / 2)
        let offset = MoonPhaseMath.shadowOffset(for: illumination, radius: radius)
        let shift: CGFloat = isWaxing ? -CGFloat(offset) : CGFloat(offset)

        return MoonLitShape(shadowOffset: shift)
            .fill(bright, style: FillStyle(eoFill: true))
            .frame(width: diameter, height: diameter)
            .clipShape(Circle())
    }
}

/// 月盘亮面的形状：大圆（rect）与横向偏移的同尺寸圆按 even-odd 相减。
private struct MoonLitShape: Shape {

    /// 阴影圆相对月盘的横向偏移（pt，负 = 往左）
    let shadowOffset: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addEllipse(in: rect)
        path.addEllipse(in: rect.offsetBy(dx: shadowOffset, dy: 0))
        return path
    }
}
