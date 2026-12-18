import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// 颜色 token —— 一套名字，两套值（PRD §3.1 第 1 条）。
///
/// 三条不可动摇的规则：
/// 1. **深色值逐字沿用 V2**（`dyn(dark:)` 那一位），一个 hex 都没改 —— 这是「切回深色与 V2 逐像素一致」的保证；
/// 2. **浅色值逐字来自 PRD §3.2 表格**，代码里能用 grep 直接对回评审表，不做二次调色；
/// 3. **透明度只允许出现在本文件的 `dyn` / `dyna` 里**（PRD §3.4 第 1 条）。View 层要「更淡一点」时
///    只能写 `Theme.<token>.opacity(n)`（`opacity` 作用在已解析的动态色外层，不破坏随外观切换），
///    绝不允许再出现 `Color.white.opacity(n)` 这种"就地造色"。
///
/// 为什么用动态 `UIColor` 而不是 EnvironmentKey 注入：见设计文档 §1.1.1 的对照表 ——
/// 84 个文件的 `Theme.*` 调用点零改动、切换外观不重建视图树（滚动位置与分页数据都留住）、
/// Widget 扩展可以跨进程复用同一份 token。`UIColor(dynamicProvider:)` 的闭包在**每次解析 trait** 时执行，
/// 所以 `Color(uiColor:)` 包一层之后依然是动态的。
enum Theme {

    // MARK: - 当前配色（V3.2 主题系统）

    /// 当前生效的一套配色。改它 → 下一次视图重算就换肤。
    ///
    /// 为什么用 `static var` 而不是 Environment 注入：全工程 100+ 处 `Theme.xxx` 调用点
    /// **一处都不用改** —— 这是主题化能做到的最低风险路径。代价是 SwiftUI 感知不到
    /// 这个变量的变化，所以 `RootView` 在切换时给内容区换 `.id(themeId)` 强制重建子树。
    ///
    /// 默认 `.lime`：与 V2 逐像素一致，也是 Widget 进程里读不到 App 偏好时的兜底。
    /// 默认 `.dusk`（5.7.0 redesign）：日晕金 + 深靛夜空，来自产品自身的材料。
    /// 老用户主动选过的主题照常保留（见 AppearanceStore）；只有从未选过的走新默认。
    static var active: Palette = .dusk

    // MARK: - 背景三层（同一条规则：越靠前越亮，浅色下越靠前越白）

    /// 屏幕最底（窗口底、Tab 栏外侧）
    static var bgBase: Color { dyn(active.bgBase) }
    /// 页面大面积渐变主段
    static var bgRaise: Color { dyn(active.bgRaise) }
    /// 页面渐变的**最底段**。
    ///
    /// 只给 `PageBackground` 的 `LinearGradient` 当第三个停靠点用（`bgRaise → bgBase → bgDeep`），
    /// **不是窗口底色、不替代 `bgBase`**：窗口底、Tab 栏外侧、安全区外露出的那块仍然必须是 `bgBase`，
    /// 因为 `bgBase` 是全工程（含 Widget）对齐过的基线，换掉它等于让"顶部未滚动"那一帧也变。
    ///
    /// 它存在的唯一理由：`bgRaise` 与 `bgBase` 只差一档，浅色下（`#F7F9F6` → `#EDF1EC`）
    /// 整页看起来就是"一片白"，越往下滑越没有沉下去的感觉。压暗 5–6% 的第三段
    /// 让页脚有一点重量，滚动光影"沉下去"才有承托。
    ///
    /// 浅色这一档是"用户说背景太白"的直接回应 —— 底部要比 `bgBase` 明显深一档（约 L\* 差 5–6），
    /// 不然从顶到底还是一张白纸；但不能压到 8% 以上，否则页脚与白玻璃卡的对比会翻过来
    /// （卡比底还暗）。
    static var bgDeep: Color { dyn(active.bgDeep) }
    /// 比页面更前的非玻璃块（视频未加载底、输入框底）
    static var bgElevated: Color { dyn(active.bgElevated) }
    /// 弹层遮罩
    static var scrim: Color { dyna(active.scrim) }

    // MARK: - 玻璃层（PRD §3.2 玻璃层 7 条）

    /// 卡片底
    ///
    /// 3.31.0（B「技能原味」配方）：深色 6% → **9%**。手工玻璃的材质降到 78% 之后
    /// 背后的天光与云透得更多，白叠层必须略补一点，否则深色卡在亮天空上会"陷"进背景。
    /// 借的是 CSS 原型的 14%，但我们底下还压着一层 Material，直接上 14 会过白，9% 是折中。
    /// **浅色 72% 不动**。
    static let glassFill = dyna(dark: ("#FFFFFF", 0.09), light: ("#FFFFFF", 0.72))
    /// 弹层 / Tab 栏
    ///
    /// 3.31.0：深色 10% → **12%**（理由同 `glassFill`：材质变薄后需要一点白兜住）。
    /// 浅色 88% 不动 —— 白底上它已经接近实色，再加就没有"玻璃"可言了。
    static let glassFillStrong = dyna(dark: ("#FFFFFF", 0.12), light: ("#FFFFFF", 0.88))
    /// 上缘描边：深色「接光」，浅色「提亮」。深色下这是玻璃与背景唯一的分界线，不能省
    static let glassStrokeTop = dyna(dark: ("#FFFFFF", 0.18), light: ("#FFFFFF", 0.90))
    /// 下缘描边
    static let glassStrokeBottom = dyna(dark: ("#FFFFFF", 0.04), light: ("#0F1A26", 0.08))
    /// 内侧顶部 1pt 高光（模拟折射）
    static let glassHighlight = dyna(dark: ("#FFFFFF", 0.14), light: ("#FFFFFF", 0.95))
    /// 高光 / 渐变的「透明端」。深色浅色都是 0 —— 它存在的唯一意义是让渐变两端都是 token，
    /// View 层因此不必再写 `.opacity(0)`（设计文档 §1.1.2 第 3 行）。
    static let glassHighlightFade = dyna(dark: ("#FFFFFF", 0.00), light: ("#FFFFFF", 0.00))
    /// 玻璃顶部向内渐亮（V2 手工玻璃里写死的 white 3.5%）
    static let glassSheen = dyna(dark: ("#FFFFFF", 0.035), light: ("#FFFFFF", 0.30))

    // MARK: - 玻璃斜面（3.31.0 · 「技能原味」B 配方）
    //
    // 厚度感 = **四向内斜面 + 0.5pt 双轮廓**，不是把 Material 加厚。
    // 下面六个 token 一一对应 CSS 原型里的六条 inset shadow，几何由 `GlassBevel` 统一画；
    // App 与小组件共用同一套几何，只是小组件恒深色、强度另给（见 `WidgetGlassCasing`）。
    //
    // 浅色为什么整体更高、底部为什么换黑：白斜面叠在白玻璃上是"白上白" ——
    // 这就是 `glassStaticStroke` 那条老教训（浅底白描边等于没描边）。
    // 所以浅色顶部必须推到 85% 才看得见，左右降档保住方向感，底部只能靠**黑**表达暗边。

    /// 顶部内斜面 —— CSS `inset 0 12px 14px -12px rgba(255,255,255,0.50)`。
    /// 全卡最亮的一条：光从左上斜射进来。浅色 85%（白玻璃上 50% 的白几乎不可见）。
    static let glassBevelTop = dyna(dark: ("#FFFFFF", 0.50), light: ("#FFFFFF", 0.85))
    /// 左侧内斜面 —— CSS `inset 10px 0 16px -14px rgba(255,255,255,0.22)`（顺光侧，次亮）。
    /// 浅色 55%：比顶部低一档，"光从顶上来"的方向感才成立。
    static let glassBevelLeft = dyna(dark: ("#FFFFFF", 0.22), light: ("#FFFFFF", 0.55))
    /// 右侧内斜面 —— CSS `inset -10px 0 16px -14px rgba(255,255,255,0.12)`（逆光侧，最弱）。
    /// 浅色 35%：右侧若与左侧同亮，四条斜面会退化成"一圈描边"，方向感全丢。
    static let glassBevelRight = dyna(dark: ("#FFFFFF", 0.12), light: ("#FFFFFF", 0.35))
    /// 底缘暗边 —— CSS `inset 0 -12px 16px -12px rgba(0,0,0,0.06)`。
    /// 没有它卡片是"贴在背景上"而不是浮着：底边一旦也亮，整块就没有向下收的厚度。
    /// 浅色 5%（比深色略低）：白底上黑影的可见度天然更高，同值会显脏。
    static let glassBevelBottom = dyna(dark: ("#000000", 0.06), light: ("#000000", 0.05))
    /// 0.5pt 内轮廓 —— CSS `inset 0 0 0 0.5px rgba(255,255,255,0.30)`。
    /// 斜面负责"厚度"，轮廓负责"切边干净"，两条缺一不可。浅色 60%：同理白底要更亮。
    static let glassOutlineInner = dyna(dark: ("#FFFFFF", 0.30), light: ("#FFFFFF", 0.60))
    /// 0.5pt 外轮廓 —— CSS `0 0 0 0.5px rgba(0,0,0,0.12)`。
    /// 内白 + 外黑这一对是"玻璃有实体边界"的信号。浅色 10%，且**用纯黑不用 `#1B2E3F`**：
    /// 这是一根发丝边界线而不是投影，只有投影才需要那个灰蓝（见 `glassShadowNear`）。
    static let glassOutlineOuter = dyna(dark: ("#000000", 0.12), light: ("#000000", 0.10))
    /// 外投影（弹层 / Tab 栏 / 导航条）
    static let glassShadow = dyna(dark: ("#000000", 0.45), light: ("#1B2E3F", 0.10))
    /// 卡片层级的外投影比弹层轻一档。
    ///
    /// 3.31.0（B 配方）：深色 0.35 → **0.20**。CSS 原型的外投影是
    /// `0 4px 16px rgba(0,0,0,0.10)` —— 卡片是"轻轻浮起"，而 0.35 投在薄材质上
    /// 会把刚做出来的"清透"重新压回"厚重"。浅色 0.08 不动（本来就是双层灰蓝）。
    /// 注意 `glassShadow`（弹层 / Tab 栏）**保持 0.45 不动**：Tab 栏要压得住滚动内容，
    /// 那是既有结论，不参与本次调薄。
    static let glassShadowSoft = dyna(dark: ("#000000", 0.20), light: ("#1B2E3F", 0.08))
    /// 浅色专属「近场接触影」。深色下全透明 → 画了等于没画，深色零变化。
    /// PRD §3.1 第 4 条：浅色不能靠黑影做投影（发灰、显脏），必须双层灰蓝。
    static let glassShadowNear = dyna(dark: ("#000000", 0.00), light: ("#1B2E3F", 0.05))
    /// 状态类卡片的青柠染色
    static var glassTintLime: Color { dyna(active.glassTint) }

    // MARK: - 二级玻璃（静态配方，不采样背景，B 批次新增）

    /// 静态玻璃填充：比真玻璃更深一档的实色感，
    /// 不采样背景也能立住（列表卡用，单屏几十张也不重）。
    /// 3.8.1（用户"太玻璃、要毛玻璃"）浅色 / 深色各 **+8%**：深 白 16% / 浅 白 86%，
    /// 更雾一层。只动这一个 token 定义，全部 `glassStatic` 调用点自动跟随。
    static let glassStaticFill = dyna(dark: ("#FFFFFF", 0.16), light: ("#FFFFFF", 0.86))
    /// 顶缘 1pt 半透高光：深底白 12% / 浅底黑 8%（任务 B1 指定的反向配色）。
    static let glassStaticHighlight = dyna(dark: ("#FFFFFF", 0.12), light: ("#0F1A26", 0.08))
    /// 1pt 描边（与高光反向）：深底黑 8% / 浅底白 12%，保证深浅双主题都"有边"。
    ///
    /// 3.31.0 起 `StaticGlass` 不再用它 —— 静态玻璃改画四向斜面 + 双轮廓（`GlassBevel`），
    /// 单条 1pt 描边正是"看起来像一块平板"的旧配方。token 保留：它是深浅双主题
    /// "都有边"这个结论的唯一定义处，删掉会让将来想回头用它的地方无处可依。
    static let glassStaticStroke = dyna(dark: ("#0F1A26", 0.08), light: ("#FFFFFF", 0.12))

    // MARK: - 品牌青柠（面 / 字 / 面上字 三分，PRD §3.2）

    /// 【面】只允许出现在 `fill` / `strokeBorder` / `LinearGradient` / 徽标底 / 进度条填充。
    /// **禁止** `foregroundStyle(Theme.lime)` —— 需要"青柠色的字"请用 `limeInk`。
    /// 浅色 `#3FA83A` 作为面 ≥3:1，配 `onLime` 文字 5.4:1。
    static var lime: Color { dyn(active.lime) }
    /// 【字】≤17pt 的青柠色文字、可点击图标、状态标签。深色与 `lime` 同值（`#6BDB5C`），
    /// 所以全项目"把文字色从 lime 改成 limeInk"在深色下**零像素变化** —— 这是无回归的保证。
    /// 浅色 `#1F6B22`，6.2:1。
    static var limeInk: Color { dyn(active.limeInk) }
    /// 【面上的字】只与 `Theme.lime` 背景成对出现。深色 `#0A0D14` 9.3:1 / 浅色 `#0F2410` 5.4:1
    static var onLime: Color { dyn(active.onLime) }
    /// 渐变第二停靠点（仅作面，不承载文字）
    static var limeBright: Color { dyn(active.limeBright) }
    /// 按下态、渐变暗端
    static var limeDeep: Color { dyn(active.limeDeep) }
    /// 光晕。浅色必须减半，否则整屏发绿
    static var limeGlow: Color { dyna(active.limeGlow) }
    /// 图表柱（Swift Charts 的 `BarMark`）。值与 `lime` 完全相同，单独命名的唯一理由：
    /// lint 规则 4 会把 `foregroundStyle(Theme.lime)` 判成「lime 当文字色」，
    /// 而图表柱是**面**。给它一个独立 token，View 层既不用写 hex，也不用 `lint:allow` 破例。
    static var chartBar: Color { dyn(active.lime) }

    // MARK: - 文字三级 + 元信息（PRD 已实测对比度）

    /// 标题、正文强调。浅色 16.6:1
    static let textPrimary = dyn(dark: "#F2F5FA", light: "#0F1A26")
    /// 正文（比纯白柔和，长文不刺眼）。浅色 11.4:1
    static let textBody = dyn(dark: "#E6EAF2", light: "#2A3947")
    /// 摘要、次级说明。浅色 6.2:1
    static let textSecondary = dyn(dark: "#A8B2C4", light: "#4F5F6E")
    /// 时间、元信息、图注。实测：白卡 / secondaryBackground 上约 4.9:1，
    /// 裸 bgBase 上只有约 4.3–4.4:1 —— 所以仅用于卡片之上；
    /// 页面裸底的元信息改用 textSecondary（6.2:1）。token 值不动。
    static let textTertiary = dyn(dark: "#8A94A6", light: "#64727F")

    // MARK: - 状态色

    /// 有新版本。与 `limeInk` 两个值都相同，是**有意合并**的（设计文档 §1.1.3），评审时不要"修回去"
    static let statusNew = dyn(dark: "#6BDB5C", light: "#1F6B22")
    /// 已是最新（中性灰；绿色只代表「有变化」）
    static let statusOk = dyn(dark: "#8A94A6", light: "#64727F")
    /// 检查中 / 待确认的**文字与图标**。`#FFC24B` 在白底只有 1.6:1，所以浅色压到 `#8A5B00`
    static let statusWarn = dyn(dark: "#FFC24B", light: "#8A5B00")
    /// 待确认徽标的**填充块**底色（PRD 明确：浅色下 `#FFC24B` 只能当底色，不能当字色）
    static let statusWarnFill = dyn(dark: "#FFC24B", light: "#FFC24B")
    /// 接口失败。浅色 5.0:1
    static let statusError = dyn(dark: "#FF8F7A", light: "#C43B22")

    // MARK: - 涨跌（设计报告 §5 第 5 项）

    /// 涨（中国习惯：涨红）。
    ///
    /// 为什么不能直接借 `statusError`：那是"出错了"的红，`+12%` 用它会读成报错。
    /// 像素值与现有红色家族**刻意相同**（深 `#FF6B5A` / 浅 `#C43B22`），所以本 token 落地时
    /// 不产生任何视觉漂移，只是把正确的语义名补上；Widget target 也编译本文件，故与其它 token
    /// 一样走 `dyn`，不引入任何只在 App 可用的类型。
    static let riseRed = dyn(dark: "#FF6B5A", light: "#C43B22")
    /// 跌（跌绿）。同理不借 `statusNew` —— 那是"有新版本"的绿
    static let fallGreen = dyn(dark: "#6BDB5C", light: "#1F6B22")

    // MARK: - 其他

    /// 分割线
    static let divider = dyna(dark: ("#FFFFFF", 0.08), light: ("#0F1A26", 0.08))
    /// 代码块底（比页面更深一档 / 更浅一档）
    static let codeBg = dyn(dark: "#0D1117", light: "#F1F4EF")
    /// 骨架块。**浅色下绝不能沿用深色的白 7%，否则完全看不见，等于没有加载态**（PRD §4 #6）
    static let skeleton = dyna(dark: ("#FFFFFF", 0.07), light: ("#0F1A26", 0.06))
    /// 图片 / 视频首帧的 1pt 描边。浅色下图片边缘与白底粘连，是最常见的"显廉价"来源（PRD §3.4 第 3 条）
    static let imageHairline = dyna(dark: ("#FFFFFF", 0.10), light: ("#0F1A26", 0.10))
    /// 骨架微光带的暗段
    static let skeletonShimmerLow = dyna(dark: ("#FFFFFF", 0.08), light: ("#0F1A26", 0.06))
    /// 骨架微光带的高光段
    static let skeletonShimmerMid = dyna(dark: ("#FFFFFF", 0.18), light: ("#0F1A26", 0.12))
    // MARK: - 轨迹卡（V3.1 返工：首页卡与桌面小组件共用同一套配色）
    //
    // 这 4 个 token 是"卡片自己的底色"，不能复用 `bgRaise`：页面底色是偏绿的深空，
    // 而参考设计里的轨迹卡是偏蓝的深靛 —— 压在页面玻璃层上才有"一块独立的夜"的感觉。
    // 浅色下反过来：卡片要比页面白，靠描边而不是靠阴影立起来。

    /// 轨迹卡渐变起始（左上）
    static let trackTop = dyn(dark: "#182131", light: "#FFFFFF")
    /// 轨迹卡渐变结束（右下）
    static let trackBottom = dyn(dark: "#0C111C", light: "#EDF1F6")
    /// 轨迹卡的那条光轨 / 发光节点（参考图里的淡蓝紫）
    static let trackArc = dyn(dark: "#AFC2EE", light: "#5C74A8")
    /// 轨迹卡上的次要文字（比 textSecondary 更淡一点，压在渐变上才不抢戏）
    static let trackTextDim = dyna(dark: ("#F2F5FA", 0.62), light: ("#0F1A26", 0.55))
    /// 轨迹卡右侧列表的竖向分割线
    static let trackDivider = dyna(dark: ("#FFFFFF", 0.12), light: ("#0F1A26", 0.10))
    /// Tab 栏右上角的红色徽标（面）。深色下提亮一档，压在半透玻璃上才看得见
    static let badgeRed = dyn(dark: "#FF6B5A", light: "#E03A22")
    /// 徽标上的数字（面上的字）。与 `badgeRed` 成对出现，实测 ≥4.5:1
    static let badgeRedInk = dyn(dark: "#2A0B06", light: "#FFFFFF")

    /// 二维码等**机器可读图形**的专用底色（批次 3 增补）。
    ///
    /// 唯一一个"两种外观同值"的 token，原因是物理限制而不是偷懒：
    /// 二维码的 quiet zone 必须是浅色，否则相机在深色底上识别率骤降。
    /// 它不属于界面配色，所以不参与明暗切换；给它一个 token 名只是为了守住
    /// 「View 层不出现裸颜色字面量」这条闸门（PRD §3.4 第 1 条）。
    static let qrCanvas = dyn(dark: "#FFFFFF", light: "#FFFFFF")

    // MARK: - 微底 4 档（把 V2 里随手写的 0.02 / 0.04 / 0.06 / 0.08 收敛成有名字的档位）
    //
    // 为什么必须有名字：浅色模式要为这 4 个不透明度各补一个值，如果留在 View 里就地写透明度，
    // 就会出现 4 个没人审过的浅色值（设计文档 §1.1.2 第 5 行）。

    static let surfaceTint1 = dyna(dark: ("#FFFFFF", 0.02), light: ("#0F1A26", 0.03))
    static let surfaceTint2 = dyna(dark: ("#FFFFFF", 0.04), light: ("#0F1A26", 0.05))
    static let surfaceTint3 = dyna(dark: ("#FFFFFF", 0.06), light: ("#0F1A26", 0.07))
    static let surfaceTint4 = dyna(dark: ("#FFFFFF", 0.08), light: ("#0F1A26", 0.09))

    // MARK: - 程序化封面的 4 组渐变（PRD §3.2 末表，逐行照抄）
    //
    // 浅色统一规律：第一停靠点换到浅色域、第二停靠点换到 `limeDeep` 级别的深色，
    // 否则封面在白底上会"飘"起来。每个停靠点各自是动态色，渐变会随外观整体重解析。

    /// 0 青柠斜向
    static let coverLime: [Color] = [
        dyna(dark: ("#6BDB5C", 0.55), light: ("#6BDB5C", 0.85)),
        dyna(dark: ("#3FA83A", 0.85), light: ("#2F7A2C", 0.95))
    ]
    /// 1 深空到青柠
    static let coverDeep: [Color] = [
        dyna(dark: ("#171F2E", 1.00), light: ("#E4EBE3", 1.00)),
        dyna(dark: ("#6BDB5C", 0.40), light: ("#3FA83A", 0.55))
    ]
    /// 2 青柠到琥珀
    static let coverAmber: [Color] = [
        dyna(dark: ("#6BDB5C", 0.42), light: ("#6BDB5C", 0.60)),
        dyna(dark: ("#B9803A", 0.78), light: ("#9A6420", 0.88))
    ]
    /// 3 冷灰到青柠
    static let coverCool: [Color] = [
        dyna(dark: ("#2A3446", 1.00), light: ("#C9D3D2", 1.00)),
        dyna(dark: ("#6BDB5C", 0.34), light: ("#3FA83A", 0.50))
    ]

    /// 封面标题首字水印（V2 是 white 12%）。浅色封面第一停靠点仍是亮绿，
    /// 白 12% 在上面几乎消失，所以浅色提到 42%（同一色相、只调"看得见"这一件事）。
    static let coverWatermark = dyna(dark: ("#FFFFFF", 0.12), light: ("#FFFFFF", 0.42))
    /// 封面噪点（V2 是 white 5%，`.blendMode(.overlay)`）
    static let coverGrain = dyna(dark: ("#FFFFFF", 0.05), light: ("#FFFFFF", 0.08))

    /// seed → 4 组渐变（seed 由服务端 fnv1a(id) % 4 给出）。
    static func coverColors(seed: Int) -> [Color] {
        let index = ((seed % 4) + 4) % 4
        switch index {
        case 0: return coverLime
        case 1: return coverDeep
        case 2: return coverAmber
        default: return coverCool
        }
    }

    // MARK: - 天气语义色（3.19.0）

    /// 预警色：服务端给的是 `#RRGGBB` 字符串（由和风 `severityColor` 映射而来）。
    ///
    /// 为什么不在模型里直接 `Color(hex:)`：主题闸门第 1 条就是「View 层与模型层不得出现
    /// 硬编码颜色」，所有色值必须从 Theme 这一个出口出去。服务端来的色值虽然是运行时数据，
    /// 但它同样属于"颜色"，走同一个出口才能保证深色模式下不会有一块刺眼的纯色。
    ///
    /// 解析失败回落 `badgeRed`（最坏的假设：当成红色预警提醒用户），
    /// **不回落灰色** —— 灰色会让「暴雨红色预警」看起来像一条无足轻重的通知。
    static func alertColor(_ hex: String?) -> Color {
        guard let hex, hex.hasPrefix("#"), hex.count == 7 || hex.count == 9 else {
            return badgeRed
        }
        return Color(hex: hex)
    }

    /// 空气质量分档色。分档来自 `AirQuality.Level`，色值在这里定。
    ///
    /// 用 AQI 的国际通用色阶（绿→黄→橙→红→紫→褐）：用户对这个色阶有肌肉记忆，
    /// 换个"更好看"的配色反而要多读一遍数字才知道好坏。
    static func aqiColor(_ level: AirQuality.Level) -> Color {
        switch level {
        case .good: return Color(hex: "#4CAF50")
        case .moderate: return Color(hex: "#EAB308")
        case .unhealthySensitive: return Color(hex: "#F97316")
        case .unhealthy: return Color(hex: "#EF4444")
        case .veryUnhealthy: return Color(hex: "#A855F7")
        case .hazardous: return Color(hex: "#7F1D1D")
        }
    }

    // MARK: - 唯一构造入口（透明度只允许出现在这两个函数里，PRD §3.4 第 1 条）

    /// 不透明动态色。
    ///
    /// `.unspecified`（离屏渲染 / Widget 首次快照等场景）按**深色**兜底：
    /// 深色是 V2 的基线，兜底到深色最坏也只是"没换成浅色"，而不是闪一下白。
    private static func dyn(dark: String, light: String) -> Color {
        #if canImport(UIKit)
        return Color(uiColor: UIColor { trait in
            let hex = (trait.userInterfaceStyle == .light) ? light : dark
            return UIColor(Color(hex: hex))
        })
        #else
        // 非 UIKit 平台（本工程只有 iOS target，走不到这里）退回深色静态值，绝不 crash
        return Color(hex: dark)
        #endif
    }

    /// `dyn` 的配色对重载：`Palette` 里存的是 `(dark, light)` 字面量，
    /// 用这个入口让 12 个主题 token 的写法保持一行（不必在 body 里拆两次调用）。
    private static func dyn(_ spec: (dark: String, light: String)) -> Color {
        dyn(dark: spec.dark, light: spec.light)
    }

    /// 带透明度的动态色 —— 这一条替代了全项目 30 处 `Color.white.opacity(...)`。
    ///
    /// 注意透明度是在**闭包内部**算进 UIColor 的：同一份 alpha 对两种外观各自生效，
    /// 不会出现"先 `.opacity()` 再包动态色"导致动态性丢失的写法。
    private static func dyna(dark: (String, Double), light: (String, Double)) -> Color {
        #if canImport(UIKit)
        return Color(uiColor: UIColor { trait in
            let spec = (trait.userInterfaceStyle == .light) ? light : dark
            return UIColor(Color(hex: spec.0)).withAlphaComponent(CGFloat(spec.1))
        })
        #else
        return Color(hex: dark.0).opacity(dark.1)
        #endif
    }

    /// `dyna` 的配色对重载（带 alpha 的版本），与 `dyn(_:)` 同理。
    private static func dyna(_ spec: (dark: (String, Double), light: (String, Double))) -> Color {
        dyna(dark: spec.dark, light: spec.light)
    }
}

// MARK: - 主题配色（V3.2 新增）

extension Theme {

    /// 一套主题配色。
    ///
    /// 只包含**品牌色 + 背景三层**。文字 / 玻璃 / 状态 / 骨架 / 封面这些中性 token
    /// 八套主题共用 —— 换主题不该让任何一处的对比度失守，PRD 里那批实测值继续有效。
    ///
    /// 每个值都是 `(深色, 浅色)` 一对：**深色模式不是"另一套主题"**，而是同一套的第二个值。
    /// 所以每套主题天然自带深色版本，不需要单独维护 8×2 份配色。
    struct Palette: Identifiable {
        let id: String
        let name: String
        let bgBase: (dark: String, light: String)
        let bgRaise: (dark: String, light: String)
        /// 页面渐变最底段（压暗 5–6%）。**只给页面渐变用**，不做窗口底色 —— 理由见 `Theme.bgDeep`
        let bgDeep: (dark: String, light: String)
        let bgElevated: (dark: String, light: String)
        let scrim: (dark: (String, Double), light: (String, Double))
        /// 品牌面色
        let lime: (dark: String, light: String)
        /// 品牌字色
        let limeInk: (dark: String, light: String)
        /// 面上的字
        let onLime: (dark: String, light: String)
        let limeBright: (dark: String, light: String)
        let limeDeep: (dark: String, light: String)
        let limeGlow: (dark: (String, Double), light: (String, Double))
        let glassTint: (dark: (String, Double), light: (String, Double))
    }
}

extension Theme.Palette {

    /// 九套主题（设置页按这个顺序排，`ForEach` 直接吃数组 —— 加一套不用动 UI）
    ///
    /// 顺序即叙述：前五套是 1.0 起的老面孔，后三套是"看腻了彩色"之后补的 ——
    /// 极光（冷青绿）/ 余烬（砖红）/ 石墨（中性银），色相与明度都刻意和前五套错开。
    static let all: [Theme.Palette] = [
        .dusk, .lime, .violet, .sand, .ocean, .sakura, .aurora, .ember, .graphite
    ]

    /// 按 id 取主题；认不出就退回青柠（**绝不崩**，旧版本写入的 id 也能开机）
    static func with(id: String) -> Theme.Palette {
        all.first { $0.id == id } ?? .dusk
    }
}

extension Theme.Palette {

    /// 色板预览用的品牌面。
    ///
    /// 放在这里而不是设置页里，是为了守住「hex 只出现在 Theme.swift」这条闸门：
    /// View 层只需要 `palette.swatch`，不碰任何颜色字面量。
    /// 跟随外观取值（浅色用浅色那一档），所以设置页在深色下看到的就是深色下的观感。
    var swatch: Color {
        #if canImport(UIKit)
        return Color(uiColor: UIColor { trait in
            let hex = (trait.userInterfaceStyle == .light) ? lime.light : lime.dark
            return UIColor(Color(hex: hex))
        })
        #else
        return Color(hex: lime.dark)
        #endif
    }

    /// ★ 暮金 —— 5.7.0 新默认。日晕金取自太阳本身，深靛夜空是它唯一的背景。
    ///
    /// 对比度自查（WCAG 相对亮度）：深 `#F2C879` 面 + `#1A1206` 字 ≈ 9.6:1；
    /// 浅 `#A8761C` 面 + `#1A1206` 字 ≈ 4.65:1。金面一律配深字 ——
    /// 旧注释写"浅面 + `#FFFFFF` 字 ≈ 5.1:1"是笔误：白字实测只有 3.98:1，
    /// 低于 13pt 正文 4.5:1 的门槛；浅金面改配深字，与 sakura / ember 同一条道理。
    static let dusk = Theme.Palette(
        id: "dusk", name: "暮金",
        bgBase: ("#0A0E1A", "#F5F2EA"),
        bgRaise: ("#121829", "#FAF8F2"),
        bgDeep: ("#080B15", "#E9E3D6"),
        bgElevated: ("#1A2235", "#FFFFFF"),
        scrim: (("#000000", 0.50), ("#1A1206", 0.28)),
        lime: ("#F2C879", "#A8761C"),
        limeInk: ("#F2C879", "#8A5F14"),
        onLime: ("#1A1206", "#1A1206"),
        limeBright: ("#FFE0A3", "#D9A94F"),
        limeDeep: ("#C99B45", "#7A5210"),
        limeGlow: (("#F2C879", 0.38), ("#A8761C", 0.16)),
        glassTint: (("#F2C879", 0.10), ("#A8761C", 0.08))
    )

    /// 0 青柠 —— 品牌原色，V2 至今的基线（深色值逐字沿用，零像素变化）
    static let lime = Theme.Palette(
        id: "lime", name: "青柠",
        bgBase: ("#0A0D14", "#EDF1EC"),
        bgRaise: ("#121826", "#F7F9F6"),
        // 在 bgBase 基础上压暗 5–6%：浅色靠它把白压住、深色靠它给页脚一点重量
        bgDeep: ("#080B11", "#DFE6DD"),
        bgElevated: ("#171F2E", "#FFFFFF"),
        scrim: (("#000000", 0.45), ("#0F1A26", 0.28)),
        lime: ("#6BDB5C", "#3FA83A"),
        limeInk: ("#6BDB5C", "#1F6B22"),
        onLime: ("#0A0D14", "#0F2410"),
        limeBright: ("#D4F36E", "#A8E88F"),
        limeDeep: ("#3FA83A", "#2F7A2C"),
        limeGlow: (("#6BDB5C", 0.35), ("#6BDB5C", 0.16)),
        glassTint: (("#6BDB5C", 0.08), ("#3FA83A", 0.08))
    )

    /// 1 暮紫 —— 夜航感，背景往靛紫压（不是把绿换成紫就完事）
    static let violet = Theme.Palette(
        id: "violet", name: "暮紫",
        bgBase: ("#0B0912", "#F3F1F8"),
        bgRaise: ("#14101F", "#FAF9FC"),
        // 在 bgBase 基础上压暗 5–6%：浅色靠它把白压住、深色靠它给页脚一点重量
        bgDeep: ("#080611", "#E6E3EF"),
        bgElevated: ("#1A1528", "#FFFFFF"),
        scrim: (("#000000", 0.45), ("#1A1528", 0.28)),
        lime: ("#A78BFA", "#7C5CE0"),
        limeInk: ("#A78BFA", "#5B3FB8"),
        onLime: ("#120E1F", "#FFFFFF"),
        limeBright: ("#C4B5FD", "#A78BFA"),
        limeDeep: ("#7C3AED", "#5B3FB8"),
        limeGlow: (("#A78BFA", 0.38), ("#7C5CE0", 0.16)),
        glassTint: (("#A78BFA", 0.10), ("#7C5CE0", 0.08))
    )

    /// 2 暖砂 —— 米纸 + 琥珀，长文阅读最不刺眼的一套
    static let sand = Theme.Palette(
        id: "sand", name: "暖砂",
        bgBase: ("#12100C", "#F6F2EA"),
        bgRaise: ("#1B1813", "#FBF8F2"),
        // 在 bgBase 基础上压暗 5–6%：浅色靠它把白压住、深色靠它给页脚一点重量
        bgDeep: ("#0E0C09", "#EBE5D9"),
        bgElevated: ("#221E17", "#FFFFFF"),
        scrim: (("#000000", 0.45), ("#221E17", 0.28)),
        lime: ("#E8B96A", "#B37D2A"),
        limeInk: ("#E8B96A", "#7A5212"),
        onLime: ("#1A1206", "#2A1C05"),
        limeBright: ("#F5D89A", "#D9AE6A"),
        limeDeep: ("#C4913F", "#8F6120"),
        limeGlow: (("#E8B96A", 0.32), ("#B37D2A", 0.15)),
        glassTint: (("#E8B96A", 0.10), ("#B37D2A", 0.08))
    )

    /// 3 海蓝 —— 冷调，配红石/夜空的卡最协调
    static let ocean = Theme.Palette(
        id: "ocean", name: "海蓝",
        bgBase: ("#060D14", "#EDF3F7"),
        bgRaise: ("#0D1822", "#F7FAFC"),
        // 在 bgBase 基础上压暗 5–6%：浅色靠它把白压住、深色靠它给页脚一点重量
        bgDeep: ("#050A11", "#DCE7EE"),
        bgElevated: ("#13202C", "#FFFFFF"),
        scrim: (("#000000", 0.45), ("#0D1822", 0.28)),
        lime: ("#4FC3F7", "#1E88C7"),
        limeInk: ("#4FC3F7", "#0F5C8A"),
        onLime: ("#04141C", "#04202E"),
        limeBright: ("#9CE4FF", "#7FD0F0"),
        limeDeep: ("#2196C9", "#14688F"),
        limeGlow: (("#4FC3F7", 0.36), ("#1E88C7", 0.16)),
        glassTint: (("#4FC3F7", 0.10), ("#1E88C7", 0.08))
    )

    /// 4 樱粉 —— 唯一一套"面浅字深"的：浅色下粉底必须压深字，白字对比不够
    static let sakura = Theme.Palette(
        id: "sakura", name: "樱粉",
        bgBase: ("#100A0E", "#F9EFF3"),
        bgRaise: ("#191016", "#FDF8FA"),
        // 在 bgBase 基础上压暗 5–6%：浅色靠它把白压住、深色靠它给页脚一点重量
        bgDeep: ("#0B0709", "#EDE1E9"),
        bgElevated: ("#20141B", "#FFFFFF"),
        scrim: (("#000000", 0.45), ("#20141B", 0.28)),
        lime: ("#F79BB8", "#D9598A"),
        limeInk: ("#F79BB8", "#A3325C"),
        onLime: ("#1F0A12", "#3A0D1E"),
        limeBright: ("#FFC2D6", "#F2A7C0"),
        limeDeep: ("#E07A9E", "#B04068"),
        limeGlow: (("#F79BB8", 0.32), ("#D9598A", 0.15)),
        glassTint: (("#F79BB8", 0.10), ("#D9598A", 0.08))
    )

    /// 5 极光 —— 青绿：比 lime 的黄绿更冷、比 ocean 的天蓝更绿，背景走墨青而不是蓝黑
    ///
    /// 对比度自查（WCAG 相对亮度公式算的，两个档都过 4.5:1）：
    /// 深 `#2FD6B5` 面 + `#04140F` 字 = **10.26:1**；浅 `#0F7F72` 面 + `#FFFFFF` 字 = **4.88:1**。
    /// 为什么浅档面不是初稿的 `#12897A`：那个值配白字只有 4.30:1、配暗字 4.39:1 —— 两种字色都不够，
    /// 只能把面压深一格到 `#0F7F72`（色相不变，只降明度），白字才站得住。
    static let aurora = Theme.Palette(
        id: "aurora", name: "极光",
        bgBase: ("#07110F", "#ECF5F2"),
        bgRaise: ("#0C1A17", "#F6FBF9"),
        // 压暗规则与另外七套一致：浅档 L* 95.8 → 91.6（−4.4%），深档各通道 ×0.85（#07110F → #060E0D）
        bgDeep: ("#060E0D", "#E0E9E6"),
        bgElevated: ("#10201C", "#FFFFFF"),
        scrim: (("#000000", 0.45), ("#10201C", 0.28)),
        lime: ("#2FD6B5", "#0F7F72"),
        limeInk: ("#2FD6B5", "#0A5C52"),
        onLime: ("#04140F", "#FFFFFF"),
        limeBright: ("#8CF0DA", "#5FD6C0"),
        limeDeep: ("#1FB39A", "#0B6B60"),
        limeGlow: (("#2FD6B5", 0.34), ("#0F7F72", 0.16)),
        glassTint: (("#2FD6B5", 0.09), ("#0F7F72", 0.08))
    )

    /// 6 余烬 —— 砖红落日：比 sand 的琥珀更红更沉，背景带暖褐，是唯一"红底"的一套
    ///
    /// 对比度自查：深 `#F0714B` 面 + `#1A0803` 字 = **6.64:1**；浅 `#C2472A` 面 + `#FFFFFF` 字 = **4.97:1**。
    /// 深档用暗字而不是白字：橙红面上白字会糊成一片（#F0714B 配白 ≈ 2.6:1），
    /// 这和 sakura 是同一个道理 —— 面够亮就必须配暗字。
    static let ember = Theme.Palette(
        id: "ember", name: "余烬",
        bgBase: ("#140C08", "#F8EFE9"),
        bgRaise: ("#1F140E", "#FDF7F3"),
        // 压暗规则：浅档 L* 95.0 → 90.8（−4.4%），深档各通道 ×0.85（#140C08 → #110A07）
        bgDeep: ("#110A07", "#ECE3DD"),
        bgElevated: ("#261813", "#FFFFFF"),
        scrim: (("#000000", 0.45), ("#261813", 0.28)),
        lime: ("#F0714B", "#C2472A"),
        limeInk: ("#F0714B", "#8F2F17"),
        onLime: ("#1A0803", "#FFFFFF"),
        limeBright: ("#FFA98A", "#E88462"),
        limeDeep: ("#C2472A", "#9A3520"),
        limeGlow: (("#F0714B", 0.33), ("#C2472A", 0.15)),
        glassTint: (("#F0714B", 0.10), ("#C2472A", 0.08))
    )

    /// 7 石墨 —— 中性冷银：最克制的一套，给"彩色都看腻了"的人一个不带情绪的选择
    ///
    /// 对比度自查：深 `#A8B6C6` 面 + `#0B0C0E` 字 = **9.48:1**；浅 `#5C6B7A` 面 + `#FFFFFF` 字 = **5.47:1**。
    /// 为什么背景必须是中性近黑（`#0B0C0E`，三通道差值 ≤3）而不是"深一点的蓝"：
    /// 这套的全部卖点就是"无色偏"，底色一旦偏蓝/偏紫，它立刻退化成又一个 ocean / violet。
    /// 品牌色也刻意做成低饱和钢蓝 —— 在这套里它读起来是"银/灰"，不是"蓝"。
    static let graphite = Theme.Palette(
        id: "graphite", name: "石墨",
        bgBase: ("#0B0C0E", "#EEF0F2"),
        bgRaise: ("#14161A", "#F8F9FA"),
        // 压暗规则：浅档 L* 94.7 → 90.5（−4.4%），深档各通道 ×0.85（#0B0C0E → #090A0C），三通道等量降 → 不偏色
        bgDeep: ("#090A0C", "#E2E4E6"),
        bgElevated: ("#1A1D22", "#FFFFFF"),
        scrim: (("#000000", 0.45), ("#1A1D22", 0.28)),
        lime: ("#A8B6C6", "#5C6B7A"),
        limeInk: ("#A8B6C6", "#3E4A56"),
        onLime: ("#0B0C0E", "#FFFFFF"),
        limeBright: ("#CBD6E2", "#8D9AA8"),
        limeDeep: ("#7C8A99", "#4A5764"),
        limeGlow: (("#A8B6C6", 0.30), ("#5C6B7A", 0.15)),
        glassTint: (("#A8B6C6", 0.08), ("#5C6B7A", 0.08))
    )
}

// MARK: - 天际线配色（V3.2 简报卡）

extension Theme {

    /// 天空卡的五段色。
    ///
    /// 这些是**物理天空色**，不随 App 的深浅外观切换 —— 你开了浅色模式，天空也不会变白。
    /// 所以这里用固定 hex（不走 `dyn`），由卡片自己保证文字对比度：
    /// 天空底上永远压浅色字，地面底上永远压半透浅字。
    struct SkyColors {
        /// 天空顶
        let top: Color
        /// 地平线附近的天色
        let horizon: Color
        /// 地面（弧线以下）
        let ground: Color
        /// 地平线亮边
        let edge: Color
        /// 卡上的主文字
        let ink: Color
        /// 卡上的次要文字
        let inkDim: Color
    }

    /// 按时段取天空色（七档，逐档手调，不用公式插值 —— 插值出来的中间色总是发灰）
    ///
    /// ## 蓝调两档为什么必须 R < G < B（3.23.0）
    ///
    /// 「蓝调时刻」是民用暮光（太阳高度 0 ~ −6°）：直射光已经没了，天里只剩瑞利散射的**短波**，
    /// 所以抬头看到的是一家子蓝 —— 从蓝到靛，**红通道永远最低**。
    /// 这条判据是可验证的，四支 hex 的 RGB 三值都在这里，以后改色先算一遍：
    /// `#16305C` = 22/48/92、`#6E9AC4` = 110/154/196、
    /// `#0E1E42` = 14/30/66、`#44679B` = 68/103/155 —— 全部严格递增。
    /// 递增值一断（红冒到最高），这一档就不再是 blue hour 了。
    ///
    /// 之前错在哪：`blueDawn` 的 horizon / edge 是紫灰（`#6E4E7A` / `#C08BD0`），
    /// `blueDusk` 的 top 更是 `#C9486F` = **201/72/111，红通道最高** —— 那是"晚霞残余"的观感，
    /// 方向和物理刚好相反。用户原话："蓝调时刻应该是蓝的嘛，咋可能是紫色的。"
    /// 天光的色名是**肉眼可证伪**的：抬头是蓝天（或阴天的灰），屏幕一片紫，这一档就废了。
    ///
    /// 两档的区分不靠色相（色相都必须是蓝），靠**明度与饱和度**：
    /// 晨间更亮更青（天在变亮），暮间更深更靛（正在入夜）—— 一眼分得出早晚，又都还是蓝。
    static func sky(_ phase: SkyPhase) -> SkyColors {
        let ink = Color(hex: "#F5F8FF")
        let inkDim = Color(hex: "#F5F8FF").opacity(0.72)

        switch phase {
        case .night:
            return SkyColors(top: Color(hex: "#05070E"), horizon: Color(hex: "#101A2C"),
                             ground: Color(hex: "#02040A"), edge: Color(hex: "#2E4068"),
                             ink: ink, inkDim: inkDim)
        case .blueDawn:
            // 晨间蓝调：天在变亮，蓝里带青、地平线最亮
            return SkyColors(top: Color(hex: "#16305C"), horizon: Color(hex: "#6E9AC4"),
                             ground: Color(hex: "#050A14"), edge: Color(hex: "#B6D4EE"),
                             ink: ink, inkDim: inkDim)
        case .sunrise:
            return SkyColors(top: Color(hex: "#E8894A"), horizon: Color(hex: "#FFD9A0"),
                             ground: Color(hex: "#2A1608"), edge: Color(hex: "#FFEBC8"),
                             ink: ink, inkDim: inkDim)
        case .golden:
            return SkyColors(top: Color(hex: "#5FB6EA"), horizon: Color(hex: "#FFC46B"),
                             ground: Color(hex: "#1C1106"), edge: Color(hex: "#FFD89A"),
                             ink: ink, inkDim: inkDim)
        case .day:
            return SkyColors(top: Color(hex: "#3E8FD6"), horizon: Color(hex: "#BFE4FF"),
                             ground: Color(hex: "#0B1620"), edge: Color(hex: "#EAF7FF"),
                             ink: ink, inkDim: inkDim)
        case .sunset:
            return SkyColors(top: Color(hex: "#DD5530"), horizon: Color(hex: "#FFB067"),
                             ground: Color(hex: "#180A05"), edge: Color(hex: "#FFD0A0"),
                             ink: ink, inkDim: inkDim)
        case .blueDusk:
            // 暮间蓝调：正在入夜，比晨间更深更靛，但仍是蓝
            return SkyColors(top: Color(hex: "#0E1E42"), horizon: Color(hex: "#44679B"),
                             ground: Color(hex: "#03060C"), edge: Color(hex: "#9DB8D6"),
                             ink: ink, inkDim: inkDim)
        }
    }
}

// MARK: - 天气氛围色（V3.7 简报卡按当天天气换一套氛围；3.7.1 起纸面跟着系统浅色/深色走）

extension Theme {

    /// 「今天的天气」的八档氛围色 —— 简报卡的**纸基 + 中心柔光 + 墨色**。
    ///
    /// **为什么要有两张纸（3.7.1 修的就是这一条）**：3.7 起八档天气的 `top` 全是近黑
    /// （阴天 `#15181C`、雷 `#100E18`），渐变终点又固定是 `sky(.night).ground`（`#02040A`），
    /// 于是**不管什么天气，这张卡在桌面上都是一块黑砖** —— 12%~30% 的柔光与粒子压在近黑底上
    /// 根本看不见；而用户在浅色系统里把 App 用成浅色，桌面这张卡却是一块黑砖，完全不合群。
    /// 所以纸面改成**跟着系统的浅色 / 深色走**，八档天气在两种纸面上都看得出来。
    ///
    /// 三条不变量：
    /// 1. **深色纸基 = 3.6.0 那张夜纸**（`sky(.night).top` → `sky(.night).ground`，墨 = `sky(.night).ink`）：
    ///    **深色纸基与墨色未变；八档天气的 `top` 是*有意*提亮了一到两档**（阴天 `#15181C → #262C33`、
    ///    雷 `#100E18 → #1A1526`）—— 底色得先亮起来，粒子和柔光在深色纸上才看得见。
    ///    这是"黑砖"的直接解药；
    /// 2. **浅色纸是"被天气染过的纸"**（`#F1EDE3` → `#E3DDCE` + 高明度低饱和的天气顶色），
    ///    不是彩色块，也不是第二块黑；墨是深灰 `#24262A` 而不是纯黑 —— 粒子用 ink 与 glow
    ///    画出来才有层次；
    /// 3. **没有天气（`nil`）不许兜底成晴天**：两张纸各自退回自己的纸基，
    ///    与 `WeatherKind.from(code:)` 拒绝兜底是同一条原则。
    ///
    /// **为什么不用 `Palette`、不走 `dyn`（不参与换肤）**：换肤改的是界面自己的情绪
    /// （青柠 / 暮紫 / 暖砂 / 海蓝 / 樱粉），而天气是**物理事实** —— 切到樱粉主题时把「下雨」
    /// 染成粉色，这张卡就不再是天气报表，而是一张装饰插画了。所以八档仍是固定 hex：
    /// 五套主题下同一场雨永远是同一种蓝。深浅不是主题，是系统外观，由 `Paper` 表达。
    enum Weather {

        /// 纸面档位 —— 由**系统浅色 / 深色**决定，与 App 的三态设置无关。
        ///
        /// 为什么用一个枚举表达而不是在每个 View 里各判一次：Widget 进程里只有 `BriefFace`
        /// 那唯一一处能读 `colorScheme`（Widget 扩展没有 `ThemeScope`），其余组件只收这个枚举 ——
        /// 于是"深浅"在整张简报卡里**只有一个来源**，漏改一处也不会出现半浅半深。
        enum Paper {
            /// 浅色系统：米纸 + 深灰墨
            case light
            /// 深色系统：3.6.0 的夜纸 + 近白墨
            case dark
        }

        // MARK: 纸基与墨色

        /// 纸基两端（渐变起点 / 终点）。
        ///
        /// 深色那一支刻意**直接取 `sky(.night)`** 而不是再抄一遍 hex：3.6.0 的深色卡就是这两支，
        /// 这样"深色纸基与墨色未变"才是可验证的（将来调 `sky(.night)` 这张卡跟着走）。
        /// 变的是八档天气的 `top`（有意提亮一到两档，见 `hexes`）—— 纸基这一层一个 hex 都没动。
        static func paperBase(_ paper: Paper) -> (top: Color, bottom: Color) {
            switch paper {
            case .light:
                // 米纸：高明度、低饱和。看起来是"纸"，而不是又一块白板
                return (top: Color(hex: "#F1EDE3"), bottom: Color(hex: "#E3DDCE"))
            case .dark:
                let night = Theme.sky(.night)
                return (top: night.top, bottom: night.ground)
            }
        }

        /// 墨色（字 / 轨迹刻度 / 光点 / 粒子）。
        ///
        /// 浅色下是**深灰** `#24262A` 而不是纯黑：纯黑压在米纸上像加粗，深灰才有"印上去"的层次，
        /// 粒子用它再叠 `glow` 也分得出前后。深色下沿用 `sky(.night).ink`（`#F5F8FF`）——
        /// 深色**墨色**与 3.6.0 逐点相同（提亮的是八档 `top`，不是墨）。
        static func ink(_ paper: Paper) -> Color {
            switch paper {
            case .light:
                return Color(hex: "#24262A")
            case .dark:
                return Theme.sky(.night).ink
            }
        }

        // MARK: 八档

        /// 天气 → (底色, 柔光, 墨色)。
        ///
        /// - 底色 `top`：线性渐变**起点**（终点是 `paperBase(_:)` 的 `bottom`，两张纸各一张）；
        /// - 柔光 `glow`：比底色亮一档，**必须靠 `opacity` 压成光**再叠上去（0.12~0.30，
        ///   由云量反向决定，见 `BriefMetrics.glowAlpha(cloudiness:)`）—— 直接用会变成一块色斑；
        /// - 墨色 `ink`：字与粒子。天气只改"面"，但**纸换了墨必须跟着换** —— 这正是 3.7 那块
        ///   黑砖的根因：纸是近黑、墨是近白，两者绑死，浅色系统里没有出路。
        ///
        /// - Parameters:
        ///   - kind: 天气类型。**`nil` 时返回这张纸自己的两个底色**（不含任何天气氛围）：
        ///     没拿到天气就退回"这张纸本来的样子"，绝不用晴天兜底。
        ///   - paper: 纸面档位（由 `BriefFace` 那唯一一处 `colorScheme` 给出）
        static func of(_ kind: WeatherKind?, paper: Paper) -> (top: Color, glow: Color, ink: Color) {
            let base = paperBase(paper)
            let ink = self.ink(paper)
            guard let kind = kind else {
                // 没有天气：起点 / 终点就是这张纸本身，`glow` 也回到底色 ——
                // 调用方因此拿不到任何天气氛围（浅色纸上尤其重要：不需要那层青柠光）
                return (top: base.top, glow: base.bottom, ink: ink)
            }
            let hex = hexes(kind, paper: paper)
            return (top: Color(hex: hex.top), glow: Color(hex: hex.glow), ink: ink)
        }

        /// 旧签名：等价于 `of(kind, paper: .dark)`。
        ///
        /// **保留、不改签名**：3.7 的那些调用点（以及天光组件的备用路径）按两元组写的，
        /// 改签名会把"只错在简报卡"升级成"整个 Widget target 编译失败"。
        /// 需要纸面档位的新代码请用 `of(_:paper:)`；这一支永远只给 3.6.0 的深色观感。
        static func of(_ kind: WeatherKind?) -> (top: Color, glow: Color) {
            let mood = of(kind, paper: .dark)
            return (top: mood.top, glow: mood.glow)
        }

        /// 八档 × 两张纸的 hex 表 —— **全工程唯一**写天气色的地方。
        ///
        /// 两张表的意图完全不同，别当成同一张表的明暗版：
        /// · 浅色是"被天气染过的纸"：高明度、低饱和，只差色相与一点点明度；
        /// · 深色是"夜里的天光"：整体提亮一到两档（阴天 `#15181C` → `#262C33`、
        ///   雷 `#100E18` → `#1A1526`），靠色相 + 柔光区分天气。
        private static func hexes(_ kind: WeatherKind, paper: Paper) -> (top: String, glow: String) {
            switch paper {
            case .light:
                switch kind {
                case .clear:    return ("#F7E4C0", "#C08A3A")  // 晒暖的米纸 + 琥珀
                case .partly:   return ("#E4EAF1", "#5B7794")  // 薄云蓝灰 + 银蓝
                case .overcast: return ("#D3D8DE", "#6E7A87")  // 无色彩倾向的冷灰
                case .fog:      return ("#DCE1DF", "#6E7C7A")  // 微青灰：湿度而不是雨
                case .drizzle:  return ("#D6E2E2", "#4C7C80")  // 水汽青
                case .rain:     return ("#D5E0EC", "#43679A")  // 最"正"的雨天色，蓝得比毛毛雨深
                case .snow:     return ("#E6ECF3", "#6A8298")  // 冷到发光，但不刺眼
                case .thunder:  return ("#DED8EC", "#5A4787")  // 雷暴的电是紫的
                }
            case .dark:
                switch kind {
                case .clear:    return ("#241C12", "#C08A3E")  // 暖褐 + 暖金（云量 0，柔光最亮）
                case .partly:   return ("#1B232C", "#6E87A3")  // 深蓝灰 + 银蓝
                case .overcast: return ("#262C33", "#8B96A3")  // 原来最黑的那一档，提亮两档
                case .fog:      return ("#232B2D", "#8C9A9C")  // 灰青
                case .drizzle:  return ("#16232A", "#5E9298")  // 深青
                case .rain:     return ("#131E2C", "#5A7FAC")  // 深蓝
                case .snow:     return ("#1C2530", "#93A8BC")  // 冷青白：亮的是落下来的点
                case .thunder:  return ("#1A1526", "#8A6FBF")  // 近黑紫（闪电本身用 `glow` 画）
                }
            }
        }
    }
}

// MARK: - 平台品牌色（收益页「平台」网格，A+B 混合方案）

extension Theme {

    /// 平台品牌色：**固定色相，不参与主题换肤**。
    ///
    /// 为什么不放进 `Palette`（和其他品牌色一起换）：
    /// 换肤改的是「面」—— 背景 / 玻璃 / 强调色，那是**界面自己的情绪**；
    /// 而平台身份是**数据自带的属性**，必须稳定。五套主题（青柠 / 暮紫 / 暖砂 / 海蓝 / 樱粉）
    /// 里如果平台色也跟着走，切到樱粉主题时抖音、快手、小红书、网易全变成一片粉，
    /// 用户就认不出哪张卡是哪个平台了 —— 那正是这五个颜色存在的唯一理由。
    ///
    /// 所以这里走固定 hex（不经 `dyn` / `dyna`）：深色与浅色下同一个平台永远是同一种红。
    /// 代价是浅色底上的对比度不如中性 token 稳，因此**颜色只做圆点与小细条**（面），
    /// 平台名与金额一律用 `textPrimary` —— 文字不依赖品牌色也能读，
    /// 这同时也是「抖音 / 快手 / 小红书 三张红卡并排」不糊掉的办法。
    enum Platform {

        /// 抖音（品牌红）
        static let douyin = Color(hex: "FE2C55")
        /// 快手（品牌橙红）
        static let kuaishou = Color(hex: "FF5000")
        /// 小红书（品牌红）
        static let xiaohongshu = Color(hex: "FF2442")
        /// 网易创作酱（品牌红）
        static let netease = Color(hex: "E60026")
        /// 网易光遇追光计划（品牌蓝）
        static let neteaseSky = Color(hex: "2E9BFF")
        /// 兜底：自定义平台（用户能自己填平台名，见 `EarningsPlatformPreset`）。
        ///
        /// 刻意选一档中性灰蓝而不是随手一个亮色：五个固定平台里有四个是红/橙，
        /// 兜底如果也偏红，"自定义平台"就会被误读成某个大平台。灰蓝的意思是"这个平台没有品牌色"。
        static let fallback = Color(hex: "8A94A6")

        /// 平台名 → 品牌色（含模糊匹配）。
        ///
        /// 为什么必须容错：平台名是**用户/服务端自由填的字符串**，不是枚举 ——
        /// 同一次响应里既可能出现预设的「网易光遇追光计划」，也可能出现用户自己建的「光遇」，
        /// 甚至「抖音星图」。精确相等会让一半平台掉到兜底灰，所以这里用 `contains`。
        ///
        /// 判定顺序有讲究：**长名先于短名** —— 「网易光遇追光计划」同时含「网易」与「光遇」，
        /// 若先判「网易」它会拿到创作酱的红色，和短名「光遇」的蓝色对不上，同一个平台两种色。
        /// - Parameter name: 服务端返回的平台名（可为空 / 带空格）
        /// - Returns: 品牌色；认不出的平台返回 `fallback`
        static func of(_ name: String) -> Color {
            let text = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard text.isEmpty == false else { return fallback }

            // 1. 光遇系列（长名先判：覆盖「网易光遇追光计划」「光遇」「追光计划」）
            if text.contains("光遇") || text.contains("追光") || text.contains("sky") {
                return neteaseSky
            }
            // 2. 抖音 / TikTok
            if text.contains("抖音") || text.contains("douyin") || text.contains("tiktok") {
                return douyin
            }
            // 3. 快手
            if text.contains("快手") || text.contains("kuaishou") {
                return kuaishou
            }
            // 4. 小红书
            if text.contains("小红书") || text.contains("xiaohongshu") || text.contains("redbook") {
                return xiaohongshu
            }
            // 5. 网易系（创作酱是网易的另一个计划，放在光遇之后判）
            if text.contains("网易") || text.contains("创作酱") || text.contains("netease") {
                return netease
            }
            return fallback
        }
    }
}

// MARK: - HIG 迭代（T03）语义色出口
//
// 系统语义色（background / label / separator / systemFill / tint …）统一在
// Sources/Shared/Theme/SemanticColors.swift 的 `Theme.Semantic` 命名空间里定义，
// 只供新增元素使用。本文件既有品牌 token 的数值一个都没有改动。
