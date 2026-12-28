import Foundation

// MARK: - 日期口径（Asia/Shanghai）

/// 活动日历的日期与月份换算。
///
/// **唯一时区来源是 `RedstoneClock.beijing`**（北京 UTC+8，无夏令时）。本文件一行日期算术都不写：
/// 全部转调 `RedstoneClock`，避免出现"活动日历与红石差一天"这种最难查的分叉。
///
/// 另一条硬约束（PRD R-01 / D-04）：**日期一律是 `YYYY-MM-DD` 字符串，不解析成 `Date`**。
/// 需要 `Date` 的地方只有两处 —— 月历网格的列偏移（`mondayOffset`）与 `DatePicker` 的绑定，
/// 两者都必须带北京时间时区，否则跨时区用户会看到"今天"漂到前一天。
enum ActivityClock {

    /// 北京时间（唯一时区来源）
    static var beijing: TimeZone { return RedstoneClock.beijing }

    /// 公历 + 北京时区 + 中文（唯一日历来源）
    static var calendar: Calendar { return RedstoneClock.calendar }

    /// 北京时区的今天：`"2027-01-05"`
    static func todayKey(_ now: Date = Date()) -> String {
        return RedstoneClock.dayKey(now)
    }

    /// 北京时区的今天所在月：`"2027-01"`
    static func todayMonthKey(_ now: Date = Date()) -> String {
        return RedstoneClock.monthKey(now)
    }

    /// 某时刻所在月
    static func monthKey(_ date: Date) -> String {
        return RedstoneClock.monthKey(date)
    }

    /// 月份加减（跨年由日历负责）
    static func month(adding offset: Int, to monthKey: String) -> String {
        return RedstoneClock.month(adding: offset, to: monthKey)
    }

    /// 该月天数（28–31）
    static func dayCount(in monthKey: String) -> Int {
        return RedstoneClock.dayCount(in: monthKey)
    }

    /// 该月 1 号在「周一为首列」网格里的列号（周一 = 0 … 周日 = 6）
    static func mondayOffset(ofMonth monthKey: String) -> Int {
        return RedstoneClock.mondayOffset(ofMonth: monthKey)
    }

    /// `("2027-01", 5)` → `"2027-01-05"`
    static func dayKey(month: String, day: Int) -> String {
        return month + String(format: "-%02d", day)
    }

    /// `"2027-01-05"` → 该日**北京零点**。解析失败返回 nil（脏日期不参与任何换算）
    static func startOfDay(_ dayKey: String) -> Date? {
        return RedstoneClock.startOfDay(dayKey: dayKey)
    }

    /// 某个 `Date` 的北京日键（`DatePicker` 回写用）
    static func dayKey(from date: Date) -> String {
        return RedstoneClock.dayKey(date)
    }

    /// 是否是**真实存在**的 `YYYY-MM-DD`（`2027-02-30` 为 false，草稿编辑校验用）
    static func isRealDayKey(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count == 10, let date = RedstoneClock.startOfDay(dayKey: trimmed) else {
            return false
        }
        // 往返比对：`2027-1-5` / `2027-02-30` 都会在这里被挡掉
        return RedstoneClock.dayKey(date) == trimmed
    }

    /// 是否是合法的月键（`YYYY-MM`，01–12）
    static func isValidMonthKey(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[0].count == 4, let year = Int(parts[0]), year > 0,
              let month = Int(parts[1]), (1...12).contains(month) else {
            return false
        }
        return true
    }
}

// MARK: - 容错解码小工具

/// 契约里的字段大多"服务端缺省而不是给 null"，合成解码遇到缺键会整份作废。
/// 这里把「逐个字段 `try?` + 默认值」收成一组泛型函数，避免每个模型各写几十行重复代码。
enum ActivityJSON {

    static func string<K: CodingKey>(_ container: KeyedDecodingContainer<K>, _ key: K) -> String {
        if let value = try? container.decode(String.self, forKey: key) { return value }
        if let number = try? container.decode(Int.self, forKey: key) { return String(number) }
        if let flag = try? container.decode(Bool.self, forKey: key) { return flag ? "true" : "false" }
        return ""
    }

    static func optionalString<K: CodingKey>(_ container: KeyedDecodingContainer<K>, _ key: K) -> String? {
        guard let value = try? container.decode(String.self, forKey: key) else { return nil }
        return value
    }

    static func int<K: CodingKey>(_ container: KeyedDecodingContainer<K>, _ key: K) -> Int {
        if let value = try? container.decode(Int.self, forKey: key) { return value }
        if let number = try? container.decode(Double.self, forKey: key) { return Int(number) }
        return 0
    }

    static func optionalInt<K: CodingKey>(_ container: KeyedDecodingContainer<K>, _ key: K) -> Int? {
        if let value = try? container.decode(Int.self, forKey: key) { return value }
        if let number = try? container.decode(Double.self, forKey: key) { return Int(number) }
        return nil
    }

    static func bool<K: CodingKey>(_ container: KeyedDecodingContainer<K>, _ key: K, fallback defaultValue: Bool) -> Bool {
        if let value = try? container.decode(Bool.self, forKey: key) { return value }
        if let number = try? container.decode(Int.self, forKey: key) { return number != 0 }
        return defaultValue
    }

    static func stringArray<K: CodingKey>(_ container: KeyedDecodingContainer<K>, _ key: K) -> [String] {
        if let value = try? container.decode([String].self, forKey: key) { return value }
        return []
    }
}

// MARK: - 来源公告

/// 一条活动的来源公告（契约 `sourceKeys`）：`batchId / title / publishDate / excerpt / url`。
///
/// 五个字段全部做兜底：草稿批次 30 天后过期，但正式事件的 `source` 仍然留着
/// `title / publishDate / excerpt`（PRD N-06 审计不断链），所以缺字段是正常状态而不是错误。
struct ActivitySource: Codable, Sendable, Equatable {
    let batchId: String
    let title: String
    let publishDate: String
    let excerpt: String
    let url: String

    private enum CodingKeys: String, CodingKey {
        case batchId, title, publishDate, excerpt, url
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        batchId = ActivityJSON.string(container, .batchId)
        title = ActivityJSON.string(container, .title)
        publishDate = ActivityJSON.string(container, .publishDate)
        excerpt = ActivityJSON.string(container, .excerpt)
        url = ActivityJSON.string(container, .url)
    }

    init(
        batchId: String = "",
        title: String = "",
        publishDate: String = "",
        excerpt: String = "",
        url: String = ""
    ) {
        self.batchId = batchId
        self.title = title
        self.publishDate = publishDate
        self.excerpt = excerpt
        self.url = url
    }

    /// 是否真的带了可展示的来源（标题或发布日有一个就算）
    var hasDisplayable: Bool {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return !name.isEmpty || !publishDate.isEmpty
    }
}

// MARK: - 类型展示优先级

extension ActivityType {

    /// 展示优先级（契约 `typePriority`：heart → candle → spark → season → event）。
    ///
    /// 月历格子里"最多 2 个图标"与"首日标题取哪个"都按这个顺序取 —— 顺序只在契约里写一份，
    /// 网格、详情、Store 都读它，不会出现"网格里爱心在前、详情里蜡烛在前"。
    var priorityIndex: Int {
        let list = ActivityCalendarContract.typePriority
        return list.firstIndex(of: rawValue) ?? list.count
    }

    /// 中文名（契约 `typeLabels`）
    var displayName: String {
        return ActivityCalendarContract.typeLabels[rawValue]
            ?? ActivityCalendarContract.typeLabels["event"]
            ?? "其他"
    }
}

// MARK: - 一条活动

/// 一条活动（= 契约 `eventKeys`，字段名逐字对齐，不做二次命名）。
///
/// 三条硬约定：
/// 1. **`type` 存 `String` 而不是枚举**：契约是封闭枚举，但服务端可能给到脏数据；
///    存字符串 + `activityType` 兜底成 `.event` 才不会因为一个坏值让整月解码失败；
/// 2. **日期全是 `String`**（`YYYY-MM-DD`，Asia/Shanghai），不解析成 `Date` ——
///    解析一次就可能被设备时区漂成前一天（PRD R-01）；
/// 3. **可编码回传**：`confirm` / `POST|PUT /events` 直接把本结构放进请求体，
///    服务端 `normalizeEventInput` 读的正是这批键（`id / type / title / startDate /
///    endDate / allDay / startTime / endTime / multiplier / season / needsReview /
///    reviewReason / note / source / createdAt`），少一个字段就会被当"没给"。
struct ActivityEvent: Codable, Sendable, Equatable, Identifiable {
    let id: String
    let type: String
    let title: String
    let startDate: String
    let endDate: String
    let allDay: Bool
    let startTime: String
    let endTime: String
    let multiplier: String
    let season: String
    let needsReview: Bool
    let reviewReason: String
    let note: String
    let source: ActivitySource
    let createdAt: Int
    let updatedAt: Int

    private enum CodingKeys: String, CodingKey {
        case id, type, title, startDate, endDate, allDay, startTime, endTime
        case multiplier, season, needsReview, reviewReason, note, source
        case createdAt, updatedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = ActivityJSON.string(container, .id)
        type = ActivityJSON.string(container, .type)
        title = ActivityJSON.string(container, .title)
        startDate = ActivityJSON.string(container, .startDate)
        endDate = ActivityJSON.string(container, .endDate)
        // allDay 缺键时默认 true（契约：没给时刻就是全天）
        allDay = ActivityJSON.bool(container, .allDay, fallback: true)
        startTime = ActivityJSON.string(container, .startTime)
        endTime = ActivityJSON.string(container, .endTime)
        multiplier = ActivityJSON.string(container, .multiplier)
        season = ActivityJSON.string(container, .season)
        needsReview = ActivityJSON.bool(container, .needsReview, fallback: false)
        reviewReason = ActivityJSON.string(container, .reviewReason)
        note = ActivityJSON.string(container, .note)
        source = (try? container.decode(ActivitySource.self, forKey: .source)) ?? ActivitySource()
        createdAt = ActivityJSON.int(container, .createdAt)
        updatedAt = ActivityJSON.int(container, .updatedAt)
    }

    init(
        id: String = "",
        type: String = ActivityType.event.rawValue,
        title: String = "",
        startDate: String = "",
        endDate: String = "",
        allDay: Bool = true,
        startTime: String = "",
        endTime: String = "",
        multiplier: String = "",
        season: String = "",
        needsReview: Bool = false,
        reviewReason: String = "",
        note: String = "",
        source: ActivitySource = ActivitySource(),
        createdAt: Int = 0,
        updatedAt: Int = 0
    ) {
        self.id = id
        self.type = type
        self.title = title
        self.startDate = startDate
        self.endDate = endDate
        self.allDay = allDay
        self.startTime = startTime
        self.endTime = endTime
        self.multiplier = multiplier
        self.season = season
        self.needsReview = needsReview
        self.reviewReason = reviewReason
        self.note = note
        self.source = source
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    // MARK: 派生

    /// 枚举外的值一律按「其他」处理（与服务端 `inferType` 同一口径）
    var activityType: ActivityType {
        return ActivityType(rawValue: type) ?? .event
    }

    /// 类型中文名（来自契约 `typeLabels`，不在视图里另写一份）
    var typeLabel: String {
        return ActivityCalendarContract.typeLabels[type] ?? ActivityCalendarContract.typeLabels["event"] ?? "其他"
    }

    /// 结束日（缺省 = 开始日；服务端 P9 已保证 `endDate` 不空，这里再兜一层脏数据）
    var endDayKey: String {
        return endDate.isEmpty ? startDate : endDate
    }

    /// 这一天是否落在这条活动里（闭区间，纯字符串比较 —— `YYYY-MM-DD` 字典序即时间序）
    func covers(dayKey: String) -> Bool {
        guard !startDate.isEmpty, !dayKey.isEmpty else { return false }
        return dayKey >= startDate && dayKey <= endDayKey
    }

    /// `"01/05–01/07"`；单日活动只有 `"01/05"`（AC-05 要求跨天活动写明起止）
    var rangeText: String {
        let start = ActivityEvent.monthDayText(startDate)
        let end = ActivityEvent.monthDayText(endDayKey)
        if start.isEmpty { return "" }
        if end.isEmpty || end == start { return start }
        return start + "–" + end
    }

    /// `"2027-01-05"` → `"01/05"`（date-only 串不转 Date，避免时区漂移）
    static func monthDayText(_ dayKey: String) -> String {
        let parts = dayKey.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return dayKey }
        return String(parts[1]) + "/" + String(parts[2])
    }
}

// MARK: - 月查询响应

/// 生效范围回显（`{"from":"2027-01-01","to":"2027-01-31"}`）
struct ActivityRange: Codable, Sendable, Equatable {
    let from: String
    let to: String

    private enum CodingKeys: String, CodingKey {
        case from, to
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        from = ActivityJSON.string(container, .from)
        to = ActivityJSON.string(container, .to)
    }

    init(from: String = "", to: String = "") {
        self.from = from
        self.to = to
    }
}

/// `GET /api/app/calendar?month=YYYY-MM` 的响应（契约 `readResponseKeys`）。
///
/// 沿用 `app/redstone.js` 的扁平形状：`{ok, apiVersion, serverTime, updated, source, range,
/// items, warning?}`。空月是**正常业务状态**（200 + `items: []`），不是错误。
///
/// `serverTime` 刻意存 `String?` 而不是 `Date`：它是 ISO 串，App 不拿它做任何日期运算，
/// 存字符串就少一条解析失败的可能性（本模块的日期一律是 `YYYY-MM-DD` 字符串）。
struct ActivityResponse: Codable, Sendable {
    let ok: Bool
    let apiVersion: Int?
    let serverTime: String?
    /// `cal_events_v1.updated`（毫秒）。**乐观锁的唯一真值**：写请求带的就是这个数
    let updated: Int
    let source: String
    let range: ActivityRange?
    let items: [ActivityEvent]
    /// 整月有待确认条目时服务端给的人话提示，无则缺省
    let warning: String?

    private enum CodingKeys: String, CodingKey {
        case ok, apiVersion, serverTime, updated, source, range, items, warning
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        ok = ActivityJSON.bool(container, .ok, fallback: false)
        apiVersion = ActivityJSON.optionalInt(container, .apiVersion)
        serverTime = ActivityJSON.optionalString(container, .serverTime)
        updated = ActivityJSON.int(container, .updated)
        source = ActivityJSON.string(container, .source)
        range = try? container.decode(ActivityRange.self, forKey: .range)
        items = (try? container.decode([ActivityEvent].self, forKey: .items)) ?? []
        warning = ActivityJSON.optionalString(container, .warning)
    }

    init(
        ok: Bool = true,
        apiVersion: Int? = ActivityCalendarContract.apiVersion,
        serverTime: String? = nil,
        updated: Int = 0,
        source: String = "",
        range: ActivityRange? = nil,
        items: [ActivityEvent] = [],
        warning: String? = nil
    ) {
        self.ok = ok
        self.apiVersion = apiVersion
        self.serverTime = serverTime
        self.updated = updated
        self.source = source
        self.range = range
        self.items = items
        self.warning = warning
    }
}

// MARK: - 草稿批次

/// 导入批次全文（契约 `batchKeys`）。
///
/// `status`：`draft` / `confirmed` / `discarded`；`model` 是实际调通的模型名（审计用，PRD N-06）。
/// `items` 是**已解析成正式事件形状**的草稿条目（服务端 `resolveDraft` 的产物），
/// 所以客户端拿到之后可以逐条改成 `ActivityDraftItem` 再原样确认回去。
struct ActivityBatch: Codable, Sendable, Equatable, Identifiable {
    let batchId: String
    let status: String
    let model: String
    let publishDate: String
    let sourceTitle: String
    let sourceUrl: String
    let rawText: String
    let items: [ActivityEvent]
    let warnings: [String]
    let createdAt: Int
    let updatedAt: Int
    /// import 那一刻的 `cal_events_v1.updated` —— **确认时当乐观锁用**
    let calendarUpdatedAt: Int

    /// `Identifiable`：`sheet(item:)` / `ForEach` 直接用 `batchId`
    var id: String { return batchId }

    private enum CodingKeys: String, CodingKey {
        case batchId, status, model, publishDate, sourceTitle, sourceUrl, rawText
        case items, warnings, createdAt, updatedAt, calendarUpdatedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        batchId = ActivityJSON.string(container, .batchId)
        status = ActivityJSON.string(container, .status)
        model = ActivityJSON.string(container, .model)
        publishDate = ActivityJSON.string(container, .publishDate)
        sourceTitle = ActivityJSON.string(container, .sourceTitle)
        sourceUrl = ActivityJSON.string(container, .sourceUrl)
        rawText = ActivityJSON.string(container, .rawText)
        items = (try? container.decode([ActivityEvent].self, forKey: .items)) ?? []
        warnings = ActivityJSON.stringArray(container, .warnings)
        createdAt = ActivityJSON.int(container, .createdAt)
        updatedAt = ActivityJSON.int(container, .updatedAt)
        calendarUpdatedAt = ActivityJSON.int(container, .calendarUpdatedAt)
    }

    init(
        batchId: String = "",
        status: String = "draft",
        model: String = "",
        publishDate: String = "",
        sourceTitle: String = "",
        sourceUrl: String = "",
        rawText: String = "",
        items: [ActivityEvent] = [],
        warnings: [String] = [],
        createdAt: Int = 0,
        updatedAt: Int = 0,
        calendarUpdatedAt: Int = 0
    ) {
        self.batchId = batchId
        self.status = status
        self.model = model
        self.publishDate = publishDate
        self.sourceTitle = sourceTitle
        self.sourceUrl = sourceUrl
        self.rawText = rawText
        self.items = items
        self.warnings = warnings
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.calendarUpdatedAt = calendarUpdatedAt
    }

    /// 是否已确认（确认后的批次不能再确认 / 丢弃）
    var isConfirmed: Bool { return status == "confirmed" }
}

/// 批次摘要（契约 `batchSummaryKeys`，`GET /batches` 的 `items`）
struct ActivityBatchSummary: Codable, Sendable, Equatable, Identifiable {
    let batchId: String
    let status: String
    let model: String
    let publishDate: String
    let sourceTitle: String
    let count: Int
    let needsReviewCount: Int
    let createdAt: Int
    let updatedAt: Int

    var id: String { return batchId }

    private enum CodingKeys: String, CodingKey {
        case batchId, status, model, publishDate, sourceTitle
        case count, needsReviewCount, createdAt, updatedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        batchId = ActivityJSON.string(container, .batchId)
        status = ActivityJSON.string(container, .status)
        model = ActivityJSON.string(container, .model)
        publishDate = ActivityJSON.string(container, .publishDate)
        sourceTitle = ActivityJSON.string(container, .sourceTitle)
        count = ActivityJSON.int(container, .count)
        needsReviewCount = ActivityJSON.int(container, .needsReviewCount)
        createdAt = ActivityJSON.int(container, .createdAt)
        updatedAt = ActivityJSON.int(container, .updatedAt)
    }

    init(
        batchId: String = "",
        status: String = "draft",
        model: String = "",
        publishDate: String = "",
        sourceTitle: String = "",
        count: Int = 0,
        needsReviewCount: Int = 0,
        createdAt: Int = 0,
        updatedAt: Int = 0
    ) {
        self.batchId = batchId
        self.status = status
        self.model = model
        self.publishDate = publishDate
        self.sourceTitle = sourceTitle
        self.count = count
        self.needsReviewCount = needsReviewCount
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

// MARK: - 可编辑草稿条目

/// 预览页里的**一条可编辑草稿**。
///
/// 为什么单独一个结构而不是直接改 `ActivityEvent`：`ActivityEvent` 是"服务端说了什么"的
/// 只读投影（全 `let`），而草稿是"用户正在改成什么"的可变状态 —— 两者生命周期不同，
/// 混成一个结构会让"确认前不落正式日历"这条纪律（PRD N-02）变得难以自证。
///
/// 它保存了确认时服务端需要的**全部字段**（`toEvent()` 一字不差地还原成 `ActivityEvent`），
/// 这样"用户改了什么就是什么"（R-10）不需要服务端再猜任何默认值。
struct ActivityDraftItem: Identifiable, Equatable, Sendable {
    /// 本地行标识（`ForEach` 用，与 `eventId` 无关 —— 编辑身份字段后服务端会重算 id）
    let localId: String
    /// 服务端算出的稳定 id（确认时回传，服务端据此找回 `createdAt` 与既有来源）
    var eventId: String
    var type: ActivityType
    var title: String
    var startDate: String
    var endDate: String
    var allDay: Bool
    var startTime: String
    var endTime: String
    var multiplier: String
    var season: String
    var needsReview: Bool
    var reviewReason: String
    var note: String
    var source: ActivitySource
    var createdAt: Int
    var updatedAt: Int

    var id: String { return localId }

    init(localId: String = UUID().uuidString, event: ActivityEvent) {
        self.localId = localId
        self.eventId = event.id
        self.type = event.activityType
        self.title = event.title
        self.startDate = event.startDate
        self.endDate = event.endDayKey
        self.allDay = event.allDay
        self.startTime = event.startTime
        self.endTime = event.endTime
        self.multiplier = event.multiplier
        self.season = event.season
        self.needsReview = event.needsReview
        self.reviewReason = event.reviewReason
        self.note = event.note
        self.source = event.source
        self.createdAt = event.createdAt
        self.updatedAt = event.updatedAt
    }

    /// 从批次条目列表建草稿列表
    static func list(from events: [ActivityEvent]) -> [ActivityDraftItem] {
        return events.map { ActivityDraftItem(event: $0) }
    }

    /// 编码回传用的形状（= 服务端 `normalizeEventInput` 认的那批键）
    func toEvent() -> ActivityEvent {
        return ActivityEvent(
            id: eventId,
            type: type.rawValue,
            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
            startDate: startDate.trimmingCharacters(in: .whitespacesAndNewlines),
            endDate: endDate.trimmingCharacters(in: .whitespacesAndNewlines),
            allDay: allDay,
            startTime: startTime,
            endTime: endTime,
            multiplier: multiplier,
            season: season,
            needsReview: needsReview,
            reviewReason: reviewReason,
            note: note,
            source: source,
            createdAt: createdAt,
            updatedAt: updatedAt
        )
    }

    /// 本地能否提交：标题非空 + 起止日期都是真实的 `YYYY-MM-DD` + 结束不早于开始
    /// （服务端还会再校验一次，这里只是把明显写错的挡在提交按钮之前）
    var isValid: Bool {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else { return false }
        guard ActivityClock.isRealDayKey(startDate) else { return false }
        let trimmedEnd = endDate.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedEnd.isEmpty { return true }
        guard ActivityClock.isRealDayKey(trimmedEnd) else { return false }
        return trimmedEnd >= startDate.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 校验没过时给一句人话（预览行里的红字）
    var validationHint: String? {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedTitle.isEmpty { return "标题不能为空" }
        if !ActivityClock.isRealDayKey(startDate) { return "开始日期应为 YYYY-MM-DD" }
        let trimmedEnd = endDate.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedEnd.isEmpty && !ActivityClock.isRealDayKey(trimmedEnd) { return "结束日期应为 YYYY-MM-DD" }
        if !trimmedEnd.isEmpty && trimmedEnd < startDate.trimmingCharacters(in: .whitespacesAndNewlines) {
            return "结束日期不能早于开始日期"
        }
        return nil
    }
}

// MARK: - 写接口信封与响应

/// 写接口统一信封 `{ok, data, error}`（契约 `writeEnvelopeKeys`）
struct ActivityEnvelope<T: Decodable>: Decodable {
    let ok: Bool
    let data: T?
    let error: ActivityErrorBody?
}

/// 错误体 `{code, message, current?}`（契约 `errorKeys`）
struct ActivityErrorBody: Decodable {
    let code: String?
    let message: String?
    let current: ActivityConflictCurrent?

    private enum CodingKeys: String, CodingKey {
        case code, message, current
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        code = ActivityJSON.optionalString(container, .code)
        message = ActivityJSON.optionalString(container, .message)
        current = try? container.decode(ActivityConflictCurrent.self, forKey: .current)
    }

    /// 可直接上屏的中文；抽不出给空串，由调用方兜底文案接管
    var displayMessage: String {
        return (message ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// 409 冲突时服务端带回的当前值（`error.current = {updatedAt: <当前值>}`）
struct ActivityConflictCurrent: Decodable {
    let updatedAt: Int

    private enum CodingKeys: String, CodingKey {
        case updatedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        updatedAt = ActivityJSON.int(container, .updatedAt)
    }
}

/// 只关心 `error` 的轻量信封（非 2xx 响应体解析用）
struct ActivityFailureEnvelope: Decodable {
    let ok: Bool?
    let error: ActivityErrorBody?

    private enum CodingKeys: String, CodingKey {
        case ok, error
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        ok = try? container.decode(Bool.self, forKey: .ok)
        error = try? container.decode(ActivityErrorBody.self, forKey: .error)
    }

    /// 从响应体里抽 `{code, message, currentUpdatedAt}`；解析不出给空值，绝不编造
    ///
    /// 这里用 **Foundation 的 `JSONDecoder()`**，不能用工程里的 `APIJSON.decoder`：
    /// 后者定义在 `Sources/Services/APIClient.swift`，而 `Sources/Shared` 会被 Widget target
    /// 单独编译（不依赖 Services），引用它会让小组件 target 直接编译失败。
    /// 该信封只有 `String` / `Int` / `Bool` 字段、**没有 `Date`**，不需要自定义日期策略。
    static func parse(_ data: Data) -> (code: String, message: String, currentUpdatedAt: Int?) {
        guard !data.isEmpty,
              let envelope = try? JSONDecoder().decode(ActivityFailureEnvelope.self, from: data),
              let error = envelope.error else {
            return ("", "", nil)
        }
        return (error.code ?? "", error.displayMessage, error.current?.updatedAt)
    }
}

/// `POST /import` 的 `data`：`{batch, warnings, calendarUpdatedAt}`
struct ActivityImportData: Decodable {
    let batch: ActivityBatch?
    let warnings: [String]
    let calendarUpdatedAt: Int

    private enum CodingKeys: String, CodingKey {
        case batch, warnings, calendarUpdatedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        batch = try? container.decode(ActivityBatch.self, forKey: .batch)
        warnings = ActivityJSON.stringArray(container, .warnings)
        calendarUpdatedAt = ActivityJSON.int(container, .calendarUpdatedAt)
    }
}

/// `POST /batches/{id}/confirm` 的 `data`：`{batchId, status, applied, calendarUpdatedAt}`
struct ActivityConfirmData: Decodable {
    struct Applied: Decodable {
        let created: Int
        let updated: Int

        private enum CodingKeys: String, CodingKey {
            case created, updated
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            created = ActivityJSON.int(container, .created)
            updated = ActivityJSON.int(container, .updated)
        }

        /// 自定义 `init(from:)` 会吃掉自动合成的 memberwise init，解码失败兜底要用它
        init(created: Int = 0, updated: Int = 0) {
            self.created = created
            self.updated = updated
        }
    }

    let batchId: String
    let status: String
    let applied: Applied
    let calendarUpdatedAt: Int

    private enum CodingKeys: String, CodingKey {
        case batchId, status, applied, calendarUpdatedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        batchId = ActivityJSON.string(container, .batchId)
        status = ActivityJSON.string(container, .status)
        applied = (try? container.decode(Applied.self, forKey: .applied))
            ?? Applied(created: 0, updated: 0)
        calendarUpdatedAt = ActivityJSON.int(container, .calendarUpdatedAt)
    }
}

/// `POST|PUT /events` 的 `data`：`{id, event, calendarUpdatedAt}`
struct ActivityEventWriteData: Decodable {
    let id: String
    let event: ActivityEvent?
    let calendarUpdatedAt: Int

    private enum CodingKeys: String, CodingKey {
        case id, event, calendarUpdatedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = ActivityJSON.string(container, .id)
        event = try? container.decode(ActivityEvent.self, forKey: .event)
        calendarUpdatedAt = ActivityJSON.int(container, .calendarUpdatedAt)
    }
}

/// `DELETE /events/{id}` 的 `data`：`{id, deleted, calendarUpdatedAt}`
struct ActivityDeleteData: Decodable {
    let id: String
    let deleted: Bool
    let calendarUpdatedAt: Int

    private enum CodingKeys: String, CodingKey {
        case id, deleted, calendarUpdatedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = ActivityJSON.string(container, .id)
        deleted = ActivityJSON.bool(container, .deleted, fallback: false)
        calendarUpdatedAt = ActivityJSON.int(container, .calendarUpdatedAt)
    }
}

/// `DELETE /batches/{id}` 的 `data`：`{batchId, status}`
struct ActivityDiscardData: Decodable {
    let batchId: String
    let status: String

    private enum CodingKeys: String, CodingKey {
        case batchId, status
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        batchId = ActivityJSON.string(container, .batchId)
        status = ActivityJSON.string(container, .status)
    }
}

/// `GET /batches` 的 `data`：`{items:[batchSummary], updated}`
struct ActivityBatchListData: Decodable {
    let items: [ActivityBatchSummary]
    let updated: Int

    private enum CodingKeys: String, CodingKey {
        case items, updated
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        items = (try? container.decode([ActivityBatchSummary].self, forKey: .items)) ?? []
        updated = ActivityJSON.int(container, .updated)
    }
}

// MARK: - 写请求体（字段名按服务端校验）

/// `POST /import`：`{requestId, rawText, publishDate, sourceTitle?}`
struct ActivityImportInput: Encodable {
    let requestId: String
    let rawText: String
    let publishDate: String
    let sourceTitle: String
}

/// `POST /batches/{id}/confirm`：`{requestId, updatedAt, items}`
struct ActivityConfirmInput: Encodable {
    let requestId: String
    let updatedAt: Int
    let items: [ActivityEvent]
}

/// `POST /events` / `PUT /events/{id}`：`{requestId, updatedAt?, event}`
struct ActivityEventWriteInput: Encodable {
    let requestId: String
    let updatedAt: Int?
    let event: ActivityEvent
}
