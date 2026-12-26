import SwiftUI

/// 夜空版月盘：写实球体月亮（天光页 / 天光小组件 / 月相卡共用的唯一月亮模型）。
///
/// ## 几何：与 `MoonPhaseMath` 严格同源
///
/// - 亮面形状仍是同一套 even-odd 几何：一个大圆减掉横向偏移的同尺寸
///   阴影圆，偏移量来自 `MoonPhaseMath.shadowOffset(for:radius:)` 的反解
///   （亮面面积占比 = 照明度）。算法一个字都没改 —— 月相永远准确。
/// - 盈月（`isWaxing == true`）亮面在右 → 阴影圆往左推；亏月反向。
///
/// ## 画法：单次 `Canvas`，确定性、零随机、零 blur、零 Timer
///
/// 1. **地照（earthshine）**：整圆铺一层很淡的冷白（`bright` 5%–14%），中心略亮、
///    边缘渐暗 —— 暗面是一整块球体而不是"悬空香蕉"；暗面上也叠极淡月海纹理。
/// 2. **亮面**：裁在 even-odd 亮面路径内，实色 `bright` 打底，其上依次叠：
///    月海暗斑（7 块固定归一化椭圆）→ 环形山（固定圆坑 + 朝光侧亮弧）→
///    晨昏线压暗（从明暗界线往受光侧 transparent）。
/// 3. **球体收口**：整盘径向 limb darkening（中心透明 → 边缘 black 约 20%）+
///    受光外缘一条极细亮边（rim light），让圆盘"立"起来。
///
/// **颜色纪律**：本文件不造任何新色 —— 只用传入的 `bright`（调用方给 `sky.ink`）
/// 与 `Color.black` 的透明度派生，深浅色与 8 套配色主题自动自适应。
///
/// **尺寸纪律**：全部几何由 `diameter` 推导；直径小时自动降细节 —— 月海在 22pt 以下
/// 最淡、22→44pt 线性加深；环形山 26pt 及以下不画、26→38pt 线性增强。
/// 小组件约 20–34pt、天光页 44pt、月相卡大号 148pt 都清晰，不会糊成一团脏点。
///
/// ## 参数兼容
///
/// 公开签名保留 `MoonPhaseDisc(illumination:isWaxing:diameter:bright:)`；
/// 光晕（两段式径向渐变）是可选的 `glowDiameter` / `glowAlpha`，默认 0 = 不画，
/// 旧调用点一个参数都不用加。
struct MoonPhaseDisc: View {

    /// 照明度 0…1（`MoonPhaseMath.illumination(fraction:)`）
    let illumination: Double
    /// 盈月（亮面在右）还是亏月（亮面在左）
    let isWaxing: Bool
    /// 月盘直径（pt）
    let diameter: CGFloat
    /// 亮面颜色（调用方给 `Theme.sky(phase).ink` 之类既有 token）
    let bright: Color
    /// 月光晕直径（pt）。0 = 不画光晕（默认，兼容旧调用点）
    let glowDiameter: CGFloat
    /// 光晕中心不透明度（0 = 不画光晕）
    let glowAlpha: Double

    init(illumination: Double,
         isWaxing: Bool,
         diameter: CGFloat,
         bright: Color,
         glowDiameter: CGFloat = 0,
         glowAlpha: Double = 0) {
        self.illumination = illumination
        self.isWaxing = isWaxing
        self.diameter = diameter
        self.bright = bright
        self.glowDiameter = glowDiameter
        self.glowAlpha = glowAlpha
    }

    var body: some View {
        let side = max(diameter, glowDiameter)

        return ZStack {
            if glowDiameter > diameter, glowAlpha > 0 {
                glow
            }

            Canvas(opaque: false,
                   colorMode: .nonLinear,
                   rendersAsynchronously: false) { context, size in
                MoonSphereRenderer.draw(context: &context,
                                        size: size,
                                        illumination: illumination,
                                        isWaxing: isWaxing,
                                        bright: bright)
            }
            .frame(width: diameter, height: diameter)
        }
        // 显式给尺寸：光晕存在时 ZStack 由它撑开，月盘仍在正中央
        .frame(width: side, height: side)
    }

    // MARK: - 月光晕（两段式：紧贴月盘的淡内晕 + 更大更淡的外晕）

    /// 一圈 `RadialGradient`（零 blur）：内晕贴着月盘边缘、外晕铺到 `glowDiameter`。
    /// 分档位置按「月盘半径 / 光晕半径」推导 —— 月盘越大，内晕自然越宽。
    private var glow: some View {
        let outer = max(glowDiameter, 1)
        let innerStop = min(max(diameter / outer, 0.05), 0.60)
        let midStop = min(innerStop + 0.30, 0.92)

        return Circle()
            .fill(
                RadialGradient(
                    gradient: Gradient(stops: [
                        .init(color: bright.opacity(glowAlpha), location: 0),
                        .init(color: bright.opacity(glowAlpha * 0.58), location: innerStop),
                        .init(color: bright.opacity(glowAlpha * 0.16), location: midStop),
                        .init(color: bright.opacity(0), location: 1)
                    ]),
                    center: .center,
                    startRadius: 0,
                    endRadius: outer / 2
                )
            )
            .frame(width: outer, height: outer)
    }
}

// MARK: - 月面渲染

/// 月面的确定性绘制：纯静态数据 + 单次 `Canvas`。
///
/// 全部坐标是**相对月心 / 半径的归一化值**（x 右、y 下，单位圆内），
/// 所以同一份纹理在 20pt 的小组件和 148pt 的月相卡上都是同一个构图的月亮。
private enum MoonSphereRenderer {

    /// 月海（maria）的柔和暗斑：固定归一化椭圆，构图参考月球正面。
    struct MariaPatch {
        /// 月心归一化坐标（单位圆）
        let x: CGFloat
        /// 月心归一化坐标（单位圆）
        let y: CGFloat
        /// 横向半径（相对月盘半径）
        let radiusX: CGFloat
        /// 纵向半径（相对月盘半径）
        let radiusY: CGFloat
        /// 旋转（弧度）
        let rotation: CGFloat
        /// 中心黑度
        let alpha: Double
    }

    /// 环形山：固定小圆坑 + 朝光侧一段亮弧。
    struct Crater {
        /// 月心归一化坐标（单位圆）
        let x: CGFloat
        /// 月心归一化坐标（单位圆）
        let y: CGFloat
        /// 坑半径（相对月盘半径）
        let radius: CGFloat
        /// 坑底黑度
        let depth: Double
    }

    /// 7 块月海：雨海（左上）/ 风暴洋（左）/ 澄海（右中上）/ 静海（右中）/
    /// 危海（右上独立小块）/ 丰富海（右）/ 云海（下中）。
    static let maria: [MariaPatch] = [
        MariaPatch(x: -0.30, y: -0.34, radiusX: 0.26, radiusY: 0.19, rotation: -0.30, alpha: 0.15),
        MariaPatch(x: -0.60, y: -0.02, radiusX: 0.19, radiusY: 0.32, rotation: 0.10, alpha: 0.12),
        MariaPatch(x: 0.06, y: -0.26, radiusX: 0.16, radiusY: 0.13, rotation: 0.20, alpha: 0.14),
        MariaPatch(x: 0.26, y: -0.04, radiusX: 0.18, radiusY: 0.14, rotation: 0.15, alpha: 0.14),
        MariaPatch(x: 0.52, y: -0.36, radiusX: 0.10, radiusY: 0.08, rotation: 0.00, alpha: 0.13),
        MariaPatch(x: 0.44, y: 0.08, radiusX: 0.14, radiusY: 0.11, rotation: -0.10, alpha: 0.11),
        MariaPatch(x: -0.10, y: 0.34, radiusX: 0.19, radiusY: 0.14, rotation: 0.20, alpha: 0.12)
    ]

    /// 8 个环形山：哥白尼 / 第谷 / 阿里斯塔克斯 / 开普勒 / 柏拉图 / 格里马尔迪 /
    /// 朗伦纳斯 / 西奥菲勒斯。直径 >26pt 才画（26→38pt 线性增强，更小尺寸省略，避免脏点）。
    static let craters: [Crater] = [
        Crater(x: -0.12, y: -0.18, radius: 0.075, depth: 0.13),
        Crater(x: 0.05, y: 0.52, radius: 0.080, depth: 0.12),
        Crater(x: -0.42, y: -0.30, radius: 0.050, depth: 0.11),
        Crater(x: -0.46, y: 0.10, radius: 0.045, depth: 0.11),
        Crater(x: -0.10, y: -0.58, radius: 0.050, depth: 0.12),
        Crater(x: -0.66, y: 0.18, radius: 0.055, depth: 0.10),
        Crater(x: 0.48, y: 0.20, radius: 0.060, depth: 0.12),
        Crater(x: 0.22, y: -0.30, radius: 0.055, depth: 0.13)
    ]

    /// 画一轮月亮。`size` 是 Canvas 的实际像素尺寸（等于月盘直径）。
    static func draw(context: inout GraphicsContext,
                     size: CGSize,
                     illumination: Double,
                     isWaxing: Bool,
                     bright: Color) {
        let diameter = min(size.width, size.height)
        guard diameter > 0 else { return }

        let radius = diameter / 2
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let discRect = CGRect(x: center.x - radius,
                              y: center.y - radius,
                              width: diameter,
                              height: diameter)
        let discPath = Path(ellipseIn: discRect)

        // 精确月相几何：亮面 = 大圆 − 偏移同尺寸圆（even-odd），偏移量来自唯一真值源
        let offset = CGFloat(MoonPhaseMath.shadowOffset(for: illumination, radius: Double(radius)))
        let shift: CGFloat = isWaxing ? -offset : offset
        /// 受光侧方向：+1 = 右（盈月），-1 = 左（亏月）
        let lightDirection: CGFloat = isWaxing ? 1 : -1

        var litPath = Path()
        litPath.addEllipse(in: discRect)
        litPath.addEllipse(in: discRect.offsetBy(dx: shift, dy: 0))

        // 细节强度随直径缩放：月海 22pt 以下最淡、22→44pt 线性加深；
        // 环形山 26pt 及以下不画、26→38pt 线性增强
        let diameterPt = Double(diameter)
        let detail = min(max((diameterPt - 22) / 22, 0), 1)
        let mariaScale = 0.62 + 0.38 * detail
        let craterScale = min(max((diameterPt - 26) / 12, 0), 1)
        let clampedIllumination = min(max(illumination, 0), 1)

        // ① 地照：整圆淡冷白，中心略亮、边缘渐暗 —— 暗面是一个可见的球体
        context.fill(discPath, with: .radialGradient(
            Gradient(stops: [
                .init(color: bright.opacity(0.14), location: 0),
                .init(color: bright.opacity(0.10), location: 0.62),
                .init(color: bright.opacity(0.05), location: 1)
            ]),
            center: center,
            startRadius: 0,
            endRadius: radius))

        // ② 暗面月海：极淡（0.34×），只让地照有纹理，不做第二个月亮
        var darkSide = context
        darkSide.clip(to: discPath)
        fillMaria(into: &darkSide,
                  center: center,
                  radius: radius,
                  scale: mariaScale * 0.34)

        // ③ 亮面：所有表面细节裁在 even-odd 亮面内
        var lit = context
        lit.clip(to: discPath)
        lit.clip(to: litPath, style: FillStyle(eoFill: true))

        // 3a 实色打底（= 受光最亮处）
        lit.fill(Path(discRect), with: .color(bright))

        // 3b 月海（亮面上的正常强度）
        fillMaria(into: &lit,
                  center: center,
                  radius: radius,
                  scale: mariaScale)

        // 3c 环形山（小尺寸自动省略）
        if craterScale > 0 {
            drawCraters(into: &lit,
                        center: center,
                        radius: radius,
                        lightDirection: lightDirection,
                        scale: craterScale,
                        bright: bright)
        }

        // 3d 晨昏线压暗：从明暗界线往受光侧衰减（线性渐变，零模糊）
        let terminatorX = center.x + lightDirection * (radius - offset)
        // 随照明度更快归零：满月没有晨昏线（0），凸月/上弦/月牙依次保留明显界线
        let terminatorAlpha = 0.26 * pow(1 - clampedIllumination, 0.6)
        lit.fill(Path(discRect), with: .linearGradient(
            Gradient(stops: [
                .init(color: Color.black.opacity(terminatorAlpha), location: 0),
                .init(color: Color.black.opacity(0), location: 1)
            ]),
            startPoint: CGPoint(x: terminatorX, y: center.y),
            endPoint: CGPoint(x: terminatorX + lightDirection * radius * 1.20,
                              y: center.y)))

        // ④ limb darkening：整盘径向压暗边缘，球体才有体积
        var globe = context
        globe.clip(to: discPath)
        globe.fill(Path(discRect), with: .radialGradient(
            Gradient(stops: [
                .init(color: Color.black.opacity(0), location: 0),
                .init(color: Color.black.opacity(0), location: 0.62),
                .init(color: Color.black.opacity(0.20), location: 1)
            ]),
            center: center,
            startRadius: 0,
            endRadius: radius))

        // ⑤ rim light：受光侧外缘一条极细亮边
        let rimWidth = max(0.7, radius * 0.055)
        let rimRadius = max(radius - rimWidth * 0.5, 0.5)
        // 满月时亮边更克制，且展宽到整圈（受光半球 180°）；月牙只亮受光外缘
        let rimAlpha = 0.42 * (1 - 0.30 * clampedIllumination)
        let rimHalfSweep = 76 + 104 * clampedIllumination
        let rim = litArcPath(center: center,
                             radius: rimRadius,
                             halfSweepDegrees: rimHalfSweep,
                             direction: lightDirection,
                             segments: 36)
        context.stroke(rim,
                       with: .color(bright.opacity(rimAlpha)),
                       style: StrokeStyle(lineWidth: rimWidth, lineCap: .round))
    }

    // MARK: - 构件

    /// 月海：每块是"变换到椭圆 + 圆形径向渐变"的软边暗斑（零 blur）。
    private static func fillMaria(into context: inout GraphicsContext,
                                  center: CGPoint,
                                  radius: CGFloat,
                                  scale: Double) {
        guard scale > 0 else { return }

        for patch in maria {
            let cx = center.x + patch.x * radius
            let cy = center.y + patch.y * radius
            let rx = patch.radiusX * radius
            let ry = patch.radiusY * radius
            guard rx > 0.2, ry > 0.2 else { continue }

            var spot = context
            spot.translateBy(x: cx, y: cy)
            spot.rotate(by: .radians(Double(patch.rotation)))
            spot.scaleBy(x: 1, y: ry / rx)

            let alpha = patch.alpha * scale
            let gradient = Gradient(stops: [
                .init(color: Color.black.opacity(alpha), location: 0),
                .init(color: Color.black.opacity(alpha * 0.72), location: 0.55),
                .init(color: Color.black.opacity(0), location: 1)
            ])
            spot.fill(Path(ellipseIn: CGRect(x: -rx, y: -rx, width: rx * 2, height: rx * 2)),
                      with: .radialGradient(gradient,
                                            center: .zero,
                                            startRadius: 0,
                                            endRadius: rx))
        }
    }

    /// 环形山：软边暗坑 + 朝光侧一段亮弧（亮弧同样裁在亮面里）。
    private static func drawCraters(into context: inout GraphicsContext,
                                    center: CGPoint,
                                    radius: CGFloat,
                                    lightDirection: CGFloat,
                                    scale: Double,
                                    bright: Color) {
        for crater in craters {
            let cx = center.x + crater.x * radius
            let cy = center.y + crater.y * radius
            let cr = crater.radius * radius
            guard cr > 0.5 else { continue }

            let pitAlpha = crater.depth * scale
            var pit = context
            pit.translateBy(x: cx, y: cy)
            pit.fill(Path(ellipseIn: CGRect(x: -cr, y: -cr, width: cr * 2, height: cr * 2)),
                     with: .radialGradient(
                        Gradient(stops: [
                            .init(color: Color.black.opacity(pitAlpha), location: 0),
                            .init(color: Color.black.opacity(pitAlpha * 0.70), location: 0.62),
                            .init(color: Color.black.opacity(0), location: 1)
                        ]),
                        center: .zero,
                        startRadius: 0,
                        endRadius: cr))

            let arc = litArcPath(center: CGPoint(x: cx, y: cy),
                                 radius: cr * 0.80,
                                 halfSweepDegrees: 55,
                                 direction: lightDirection,
                                 segments: 8)
            context.stroke(arc,
                           with: .color(bright.opacity(0.38 * scale)),
                           style: StrokeStyle(lineWidth: max(0.55, cr * 0.32),
                                              lineCap: .round))
        }
    }

    /// 受光侧一段圆弧（以受光方向为 0°，正负 `halfSweepDegrees`）。
    ///
    /// 用显式采样折线而不是 `Path.addArc`：SwiftUI 的坐标系 y 轴朝下，
    /// `clockwise` 参数的方向含义在两种语境里正好相反，采样没有这层歧义。
    private static func litArcPath(center: CGPoint,
                                   radius: CGFloat,
                                   halfSweepDegrees: Double,
                                   direction: CGFloat,
                                   segments: Int) -> Path {
        var path = Path()
        let steps = max(segments, 1)
        let half = halfSweepDegrees * Double.pi / 180

        for index in 0...steps {
            let t = -half + (2 * half) * Double(index) / Double(steps)
            let point = CGPoint(x: center.x + direction * CGFloat(cos(t)) * radius,
                                y: center.y + CGFloat(sin(t)) * radius)
            if index == 0 {
                path.move(to: point)
            } else {
                path.addLine(to: point)
            }
        }
        return path
    }
}
