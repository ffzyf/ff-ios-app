import Combine
import Foundation

// MARK: - 时刻预设（7 档）

/// 天光测试台 · 时刻预设。
///
/// 七档按**固定合成日出 06:45 / 日落 17:30** 选点，逐档落在 `SunClock.phase`
/// 的七个窗口里（窗口阈值：日出前 24 分钟起蓝调、日出后 24 分钟止日出、
/// 日出后 70 分钟止黄金时刻、日落前 70 分钟起日落、日落后 30 分钟止暮间蓝调）：
///
/// | 档位 | 钟面 | 落在哪一档 |
/// |---|---|---|
/// | 清晨蓝调 | 06:30 | 06:21–06:45 → `.blueDawn` |
/// | 日出 | 06:50 | 06:45–07:09 → `.sunrise` |
/// | 黄金时刻 | 07:30 | 07:09–07:55 → `.golden` |
/// | 白天 | 12:00 | 07:55–16:20 → `.day` |
/// | 日落 | 17:00 | 16:20–17:30 → `.sunset` |
/// | 暮间蓝调 | 17:45 | 17:30–18:00 → `.blueDusk` |
/// | 深夜 | 22:00 | 18:00 之后 → `.night` |
///
/// 为什么固定 06:45 / 17:30：真实日出日落每天都在变（北京一年里跨近 3 小时），
/// 不钉一对值就没法「07:30 一定是黄金时刻」——测试台要的是可复现的档位，不是准点天文。
enum SkyRoomDebugTimePreset: String, CaseIterable, Identifiable {

    case blueDawn
    case sunrise
    case golden
    case day
    case sunset
    case blueDusk
    case night

    var id: String { rawValue }

    /// 中文档名（与天色档位的通俗叫法一致）
    var title: String {
        switch self {
        case .blueDawn: return "清晨蓝调"
        case .sunrise: return "日出"
        case .golden: return "黄金时刻"
        case .day: return "白天"
        case .sunset: return "日落"
        case .blueDusk: return "暮间蓝调"
        case .night: return "深夜"
        }
    }

    /// 合成时刻 · 时（北京时间）
    var hour: Int {
        switch self {
        case .blueDawn: return 6
        case .sunrise: return 6
        case .golden: return 7
        case .day: return 12
        case .sunset: return 17
        case .blueDusk: return 17
        case .night: return 22
        }
    }

    /// 合成时刻 · 分（北京时间）
    var minute: Int {
        switch self {
        case .blueDawn: return 30
        case .sunrise: return 50
        case .golden: return 30
        case .day: return 0
        case .sunset: return 0
        case .blueDusk: return 45
        case .night: return 0
        }
    }

    /// `"06:30"` 这样的钟面文案（控件上直接用）
    var clockText: String {
        return String(format: "%02d:%02d", hour, minute)
    }
}

// MARK: - 天气预设（8 档 WMO 代码）

/// 天光测试台 · 天气预设：八档 WMO 4677 代码，`WeatherKind.from(code:)` **全部**能识别。
///
/// 为什么用代码而不是直接存 `WeatherKind`：合成 `WeatherNow` 走的是 JSON 解码，
/// 它的 `kind` 是 `code` 的派生值；预设保留原始代码，页面拿到的就是一条真实形状的数据。
enum SkyRoomDebugWeatherPreset: Int, CaseIterable, Identifiable {

    /// 0 晴
    case clear = 0
    /// 2 多云（partly cloudy）
    case partly = 2
    /// 3 阴（overcast）
    case overcast = 3
    /// 45 雾
    case fog = 45
    /// 51 毛毛雨
    case drizzle = 51
    /// 61 雨
    case rain = 61
    /// 71 雪
    case snow = 71
    /// 95 雷雨
    case thunder = 95

    var id: Int { rawValue }

    /// WMO 4677 天气代码
    var code: Int { rawValue }

    /// 八组视觉类型（全部识别，不会出现 nil）
    var kind: WeatherKind? {
        return WeatherKind.from(code: code)
    }

    /// 中文名：直接取 `WeatherKind.title`（晴 / 多云 / 阴 / 雾 / 毛毛雨 / 雨 / 雪 / 雷雨）
    var title: String {
        return kind?.title ?? "代码 \(code)"
    }

    /// 云量百分比（0…100，取整）：按 `kind.cloudiness * 100` 算，供合成 `WeatherNow.cloud` 用
    var cloudPercent: Double {
        return ((kind?.cloudiness ?? 0) * 100).rounded()
    }
}

// MARK: - 月相预设（8 档）

/// 天光测试台 · 月相预设：0…1 的月相进度，0 = 新月（朔）、0.5 = 满月（望）。
///
/// 八档均分一个朔望月（每档 0.125），照明度由 `MoonPhaseMath.illumination(fraction:)`
/// 现算：新月 0%、上/下弦 50%、满月 100%。
enum SkyRoomDebugMoonPreset: String, CaseIterable, Identifiable {

    case newMoon
    case crescent
    case firstQuarter
    case waxingGibbous
    case fullMoon
    case waningGibbous
    case lastQuarter
    case waningCrescent

    var id: String { rawValue }

    /// 月相进度 0…1（0 = 新月、0.5 = 满月）
    var fraction: Double {
        switch self {
        case .newMoon: return 0
        case .crescent: return 0.125
        case .firstQuarter: return 0.25
        case .waxingGibbous: return 0.375
        case .fullMoon: return 0.5
        case .waningGibbous: return 0.625
        case .lastQuarter: return 0.75
        case .waningCrescent: return 0.875
        }
    }

    /// 中文月相名（八段叫法与后端无契约，纯展示）
    var title: String {
        switch self {
        case .newMoon: return "新月"
        case .crescent: return "蛾眉"
        case .firstQuarter: return "上弦"
        case .waxingGibbous: return "盈凸"
        case .fullMoon: return "满月"
        case .waningGibbous: return "亏凸"
        case .lastQuarter: return "下弦"
        case .waningCrescent: return "残月"
        }
    }
}

// MARK: - 能见度预设（米）

/// 天光测试台 · 能见度预设（米）：对应 `SkyHaze` 曲线上的几档观感
/// （1 km 浓雾、5 km 轻雾、20 km 通透；0.5 km 是「几乎看不见远处」的极端档）。
enum SkyRoomDebugVisibilityPreset: Int, CaseIterable, Identifiable {

    case halfKm = 500
    case oneKm = 1000
    case fiveKm = 5000
    case twentyKm = 20000

    var id: Int { rawValue }

    /// 能见度（米）
    var meters: Double { Double(rawValue) }

    /// 中文短标签
    var title: String {
        switch self {
        case .halfKm: return "0.5 km"
        case .oneKm: return "1 km"
        case .fiveKm: return "5 km"
        case .twentyKm: return "20 km"
        }
    }
}

// MARK: - 自定义时刻

/// 自定义时刻（北京时间钟面，时 0…23 / 分 0…59）。
struct SkyRoomDebugTime: Equatable {

    let hour: Int
    let minute: Int

    /// `"06:30"`
    var clockText: String {
        return String(format: "%02d:%02d", hour, minute)
    }
}

// MARK: - 测试台状态仓库（仅内存态）

/// 天光测试台的状态仓库：**只活在内存里**，不写 `UserDefaults`。
///
/// ## 为什么绝不持久化
///
/// 这是一张「测试台」：用户退出 App 之后期待看到的是真实天光。一旦落盘，
/// 第二天（或小组件刷新后）打开页面会看到一份假的晴天 / 假的深夜，
/// 却没人记得自己上周点过测试开关 —— 那是最难排查的一类「数据不对」。
/// 所以重启即失效，控制台里也有「恢复默认」一键清空。
///
/// ## 覆盖项与页面渲染的关系（唯一注入点）
///
/// 天光页（`SkyRoomView`）把真实值存在 `liveWeatherNow` / `liveVisibilityMeters`，
/// 渲染层只读经本仓库过一遍的有效值：
/// - 时刻：`effectiveNow(_:)`（合成北京日钟面）；日出 / 日落由 `syntheticSunTimes(on:)`
///   统一钉成 06:45 / 17:30（只要接管了时刻或天气**任一**就生效，见该函数注释）
/// - 天气：`effectiveWeather(_:)`（合成 `WeatherNow`，自带合成日出 06:45 / 日落 17:30）
/// - 月相：`moonFractionOverride`（渲染层 `?? MoonPhaseMath.fraction(...)`）
/// - 能见度：`effectiveVisibility(_:)`
///
/// **不碰** `SunClock.applyWeatherSunTimes` 的全局真实链路（那是天气接口与小组件的），
/// 也不碰 `WeatherStore` 缓存：测试台只影响 App 内这一页的显示。
@MainActor
final class SkyRoomDebugStore: ObservableObject {

    static let shared = SkyRoomDebugStore()

    /// 合成日出 / 日落（北京时间钟面）。
    ///
    /// 为什么固定 06:45 / 17:30：七档时刻预设（见 `SkyRoomDebugTimePreset`）的窗口
    /// 就是照这对时刻选的（06:30 落在蓝调、07:30 落在黄金时刻…）；
    /// 只有固定一对值，测试台的每一档天色才可复现、可对照。
    private static let syntheticSunriseClock = "06:45"
    private static let syntheticSunsetClock = "17:30"

    /// 总开关：是否接管天光页的显示（默认关 —— 不动页面任何东西）。
    @Published var enabled: Bool = false

    /// 时刻预设（nil = 未选）
    @Published private(set) var timePreset: SkyRoomDebugTimePreset?
    /// 自定义时刻（nil = 未选；优先于 `timePreset`）
    @Published private(set) var customTime: SkyRoomDebugTime?
    /// 天气预设（nil = 用真实天气）
    @Published private(set) var weatherPreset: SkyRoomDebugWeatherPreset?
    /// 月相预设（nil = 自动按 `MoonPhaseMath`）
    @Published private(set) var moonPreset: SkyRoomDebugMoonPreset?
    /// 能见度预设（nil = 用真实能见度）
    @Published private(set) var visibilityPreset: SkyRoomDebugVisibilityPreset?

    /// 合成天气缓存：滚动期间视图 body 会频繁重算（每帧都会读 `weatherNow`），
    /// 不能每帧都跑一遍 JSON 解码。键 = 预设代码 | 能见度 | 合成日。
    /// 非 `@Published`：缓存本身不该触发重画。
    private var syntheticWeatherCache: (key: String, weather: WeatherNow)?

    // MARK: - 派生状态

    /// 时刻覆盖：自定义优先，其次预设；都为 nil = 真实时刻。
    var overrideTime: SkyRoomDebugTime? {
        if let customTime { return customTime }
        if let timePreset {
            return SkyRoomDebugTime(hour: timePreset.hour, minute: timePreset.minute)
        }
        return nil
    }

    /// 月相覆盖（0…1）；nil = 自动。
    ///
    /// 渲染层的唯一用法：`debug.moonFractionOverride ?? MoonPhaseMath.fraction(weather:on:)`。
    var moonFractionOverride: Double? {
        return moonPreset?.fraction
    }

    /// 能见度覆盖（米）；nil = 自动。
    var visibilityOverride: Double? {
        return visibilityPreset?.meters
    }

    /// 是否有任一覆盖正在生效：`enabled` 且至少选了一档覆盖。
    var isActive: Bool {
        guard enabled else { return false }
        return overrideTime != nil
            || weatherPreset != nil
            || moonPreset != nil
            || visibilityPreset != nil
    }

    /// 设置页那一行的摘要文案："默认" / "已关闭接管" / "测试中 · 深夜 · 满月"
    var summary: String {
        guard enabled else {
            return hasAnyOverride ? "已关闭接管" : "默认"
        }
        guard isActive else { return "接管中 · 未设覆盖" }

        var parts: [String] = []
        if let timePreset {
            parts.append(timePreset.title)
        }
        if let customTime {
            parts.append("自定义 \(customTime.clockText)")
        }
        if let weatherPreset {
            parts.append(weatherPreset.title)
        }
        if let moonPreset {
            parts.append(moonPreset.title)
        }
        if let visibilityPreset {
            parts.append("能见度 \(visibilityPreset.title)")
        }
        return "测试中 · " + parts.joined(separator: " · ")
    }

    private var hasAnyOverride: Bool {
        return overrideTime != nil
            || weatherPreset != nil
            || moonPreset != nil
            || visibilityPreset != nil
    }

    // MARK: - 有效值

    /// 实际用于渲染的「此刻」。
    ///
    /// `enabled` 且设了时刻覆盖时，返回**真实时刻所在北京日**的合成钟面（时 / 分，秒为 0）；
    /// 否则原样返回真实时刻。为什么按北京日重建：`SunClock` 与 `RedstoneClock` 全链路
    /// 都用北京时间，日界必须一致（用设备时区重建会在跨时区时把「今天」漂成昨天 / 明天）。
    func effectiveNow(_ real: Date) -> Date {
        guard enabled, let time = overrideTime else { return real }
        return date(onDayOf: real, hour: time.hour, minute: time.minute) ?? real
    }

    /// 实际用于渲染的天气快照。
    ///
    /// `enabled` 且设了天气覆盖时返回一份合成 `WeatherNow`；否则原样返回真实天气。
    /// 合成天气的 `sunrise` / `sunset` 固定为合成日（`effectiveNow` 的北京日）的
    /// `T06:45` / `T17:30`。只接管了时刻（没选天气档）时这里仍是真实天气 ——
    /// 但天光页的 `sunTimes(now:)` 会**最优先**取 `syntheticSunTimes(on:)`，
    /// 真实天气的 sunrise/sunset 盖不过合成值（见那边注释）。
    func effectiveWeather(_ live: WeatherNow?) -> WeatherNow? {
        guard enabled, let preset = weatherPreset else { return live }
        let dayKey = RedstoneClock.dayKey(effectiveNow(Date()))
        return syntheticWeather(for: preset, dayKey: dayKey)
    }

    /// 合成某天的日出 / 日落：整页（天色档位 / 顶栏倒计时 / 太阳月亮 / 天光卡）的唯一
    /// 日出日落入参，今天与相邻日都按 06:45 / 17:30。
    ///
    /// 生效条件：`enabled` 且**接管了时刻或天气任一**（`overrideTime != nil || weatherPreset != nil`）。
    /// 为什么只选时刻预设也要钉住日出日落：七档时刻是照 06:45 / 17:30 的窗口选的
    /// （见 `SkyRoomDebugTimePreset`），若仍用真实接口的 07:33 / 17:15，冬天点「06:50 日出」
    /// 会得到 `.night`、「17:00 日落」会得到 `.day` —— 测试台就不受控了。
    /// 未接管 / 只选了月相或能见度时返回 nil，页面退回真实来源（不改既有行为）。
    func syntheticSunTimes(on day: Date) -> (sunrise: Date, sunset: Date)? {
        guard enabled, weatherPreset != nil || overrideTime != nil else { return nil }
        let dayKey = RedstoneClock.dayKey(effectiveNow(day))
        return syntheticSunTimes(onDayKey: dayKey)
    }

    /// 实际用于渲染的能见度（米）：覆盖值优先，否则用真实值。
    func effectiveVisibility(_ live: Double?) -> Double? {
        guard enabled, let override = visibilityOverride else { return live }
        return override
    }

    // MARK: - 选择动作（选中非 nil 项时自动打开接管）

    /// 选时刻预设（传 nil = 回到真实时刻）。选中预设时自动打开接管。
    func selectTimePreset(_ preset: SkyRoomDebugTimePreset?) {
        timePreset = preset
        customTime = nil
        if preset != nil { enabled = true }
    }

    /// 选自定义时刻（越界值会被夹到 0…23 / 0…59）。选中即自动打开接管。
    func selectCustomTime(hour: Int, minute: Int) {
        customTime = SkyRoomDebugTime(hour: min(max(hour, 0), 23),
                                      minute: min(max(minute, 0), 59))
        timePreset = nil
        enabled = true
    }

    /// 选天气预设（传 nil = 回到真实天气）。选中预设时自动打开接管。
    func selectWeatherPreset(_ preset: SkyRoomDebugWeatherPreset?) {
        weatherPreset = preset
        if preset != nil { enabled = true }
    }

    /// 选月相预设（传 nil = 自动）。选中预设时自动打开接管。
    func selectMoonPreset(_ preset: SkyRoomDebugMoonPreset?) {
        moonPreset = preset
        if preset != nil { enabled = true }
    }

    /// 选能见度预设（传 nil = 自动）。选中预设时自动打开接管。
    func selectVisibilityPreset(_ preset: SkyRoomDebugVisibilityPreset?) {
        visibilityPreset = preset
        if preset != nil { enabled = true }
    }

    /// 一键恢复默认：清空全部覆盖并关掉接管（只动内存态）。
    func reset() {
        enabled = false
        timePreset = nil
        customTime = nil
        weatherPreset = nil
        moonPreset = nil
        visibilityPreset = nil
    }

    // MARK: - 合成值构造

    /// 北京日的某个钟面时刻（秒恒为 0）。
    private func date(onDayOf reference: Date, hour: Int, minute: Int) -> Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = RedstoneClock.beijing
        var components = calendar.dateComponents([.year, .month, .day], from: reference)
        components.hour = min(max(hour, 0), 23)
        components.minute = min(max(minute, 0), 59)
        components.second = 0
        return calendar.date(from: components)
    }

    /// 合成日的日出 / 日落绝对时刻（`RedstoneClock.date` 与天气接口串同一套北京时间解析）。
    private func syntheticSunTimes(onDayKey dayKey: String) -> (sunrise: Date, sunset: Date)? {
        guard let sunrise = RedstoneClock.date(day: dayKey, time: Self.syntheticSunriseClock),
              let sunset = RedstoneClock.date(day: dayKey, time: Self.syntheticSunsetClock) else {
            return nil
        }
        return (sunrise: sunrise, sunset: sunset)
    }

    /// 合成 `WeatherNow`：用最小 JSON 过 `JSONDecoder`。
    ///
    /// 为什么不是 memberwise init：`WeatherNow` 手写了 `init(from:)` 且属性都是 `let`，
    /// 编译器不再合成逐字段构造器。不塞 `updatedAt` 等 Date 字段 —— 缺省键在 `try?`
    /// 解码下就是 nil，不会被日期策略卡住。
    private func syntheticWeather(for preset: SkyRoomDebugWeatherPreset,
                                  dayKey: String) -> WeatherNow? {
        // 能见度覆盖优先，否则给 20 km（通透）；两个值都会写进合成天气的
        // `visibilityMeters`，这样 `SkyViewing.verdict` 与画面读的是同一个数。
        let visibility = visibilityPreset?.meters ?? 20_000
        let key = "\(preset.code)|\(visibility)|\(dayKey)"
        if let cache = syntheticWeatherCache, cache.key == key {
            return cache.weather
        }

        let payload: [String: Any] = [
            "ok": true,
            "code": preset.code,
            "text": preset.title,
            "temp": 21.0,
            "tMax": 24.0,
            "tMin": 15.0,
            "cloud": preset.cloudPercent,
            "wind": 2.5,
            "windDirText": "东北",
            "visibilityMeters": visibility,
            "sunrise": "\(dayKey)T\(Self.syntheticSunriseClock)",
            "sunset": "\(dayKey)T\(Self.syntheticSunsetClock)",
            "provider": "debug"
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: []),
              let weather = try? JSONDecoder().decode(WeatherNow.self, from: data) else {
            return nil
        }
        syntheticWeatherCache = (key: key, weather: weather)
        return weather
    }
}
