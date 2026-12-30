import Combine
import Foundation

/// 活动日历的唯一状态源。
///
/// 职责边界（系统设计 §8）：
/// 1. **读**走公开只读端点 `GET /api/app/calendar?month=`（匿名可读，带 ETag），
///    离线降级全部交给 `CachedLoader` + `SnapshotCache`，按月分键
///    `activity.calendar.v1.<YYYY-MM>` —— 与红石（`rock.schedule.v1.*`）完全分开，
///    互不覆盖、互不失效；
/// 2. **写**走 `/api/v1/calendar/*`（`ce_auth`），凭证只从 `EarningsAuth.shared.cookieHeader` 取、
///    手写 `Cookie: ce_auth=…`（与 `LiveCheckinStore` 同一套纪律）；
/// 3. **端侧零推算**：日期、类型归一、去重、稳定 id 全部由服务端算（`activity-calendar-core.js`），
///    本层只做「解码 → 赋值 → 上屏」；
/// 4. **未确认不上架**（PRD N-02）：`importText` 只产生草稿批次，只有 `confirmBatch` /
///    `saveEvent` / `deleteEvent` 会改动正式日历；每次写成功都强制重拉当前月。
///
/// 为什么是 `@MainActor` 单例而不是 `@EnvironmentObject`：它会被嵌在 `RockCalendarView`
/// 的滚动内容里、也会在 `sheet` 模态里被 `ActivityImportView` 读写 —— 模态呈现不保证继承
/// 环境对象，单例 + `@ObservedObject` 能彻底绕开这条依赖（与 `EarningsAuth` 同一理由）。
@MainActor
final class ActivityStore: ObservableObject {

    /// 全 App 唯一实例
    static let shared = ActivityStore()

    // MARK: - 状态

    /// `"2027-01"` → 该月响应（含 items / updated / range / warning）
    @Published private(set) var months: [String: ActivityResponse] = [:]
    /// 当前显示的月份（默认按 Asia/Shanghai 算的当月）
    @Published private(set) var visibleMonth: String
    /// 有请求在飞（首屏 / 翻月按钮态）
    @Published private(set) var isLoading: Bool = false
    /// 本次请求失败（有旧值时不清空内容，只挂离线条）
    @Published private(set) var lastError: APIError?
    /// 是否处于「离线降级」（本次请求失败但保留了上次的值）
    @Published private(set) var isOffline: Bool = false
    /// 批次摘要（`GET /batches` 的最近 20 条）。本批没有列表 UI，留给后续批次直接用
    @Published private(set) var batches: [ActivityBatchSummary] = []
    /// 需要登录（401 或本地没有凭证）→ 导入入口据此显示登录引导
    @Published private(set) var requiresLogin: Bool = false
    /// 409 冲突提示（`error.current.updatedAt` 已带回并写进 `calendarUpdatedAt`）
    @Published private(set) var conflictNotice: String?
    /// 最近一次写操作的人话结果（识别失败 / 手动录入失败 / 上一步还在提交）
    @Published private(set) var lastImportMessage: String?
    /// 识别请求在飞（按钮禁用 + 转圈 + 防重复提交）
    @Published private(set) var isImporting: Bool = false
    /// 写请求在飞（确认 / 手动录入 / 删除共用一把锁）
    @Published private(set) var isWriting: Bool = false
    /// AI 通道不可用（`AI_UNAVAILABLE` / `AI_FAILED`）→ UI 直接给「改用手动录入」
    @Published private(set) var aiUnavailable: Bool = false
    /// 一次性的成功提示（已保存到活动日历 / 已删除）
    @Published private(set) var toastMessage: String?

    /// 最近一次已知的 `cal_events_v1.updated`（毫秒）。
    ///
    /// **乐观锁的唯一真值**：月响应里的 `updated` 就是它，写响应里的 `calendarUpdatedAt` 也是它。
    /// 手动录入 / 删除默认带这个值；确认草稿用的是 import 那一刻返回的值（由调用方持有）。
    private(set) var calendarUpdatedAt: Int = 0

    // MARK: - 依赖

    private let loader: CachedLoader
    private let client: APIClient
    private let auth: EarningsAuth
    /// 正在飞的月份，防止翻月来回点触发同月重复请求
    private var loadingMonths: Set<String> = []
    /// 正在后台静默预取的月份。
    ///
    /// 与 `loadingMonths` 分开两本账：预取不置 `isLoading`、不参与前台 loading 态，
    /// 但同一个月只允许一发预取在飞（翻月来回点时不会攒出一串重复请求）。
    private var prefetchingMonths: Set<String> = []

    /// 识别请求专用的客户端。
    ///
    /// 为什么不能直接用 `APIClient.shared`：它的 `timeoutIntervalForResource = 30`，
    /// 而导入接口会在服务端**逐个候选模型**试（单个 25s 超时，契约 `limits.aiTimeoutMs`）——
    /// 30 秒会把一次正常的两模型回退掐成「网络好像断了一下」，用户看到的是假故障。
    /// 这里单独放宽到 90s，只服务 `/import` 这一条，别的请求一点不动。
    private lazy var importClient: APIClient = {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 90
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.httpAdditionalHeaders = ["User-Agent": "FFWang/2.0 (iOS)"]
        return APIClient(session: URLSession(configuration: configuration))
    }()

    /// 按月分键的缓存前缀：`activity.calendar.v1.2027-01`。
    /// 与红石的 `rock.schedule.v1.*` 平行 —— 活动数据绝不写进红石的键（PRD N-01）。
    private static let monthKeyPrefix = "activity.calendar.v1."

    /// 409 的统一文案（PRD AC-13 指定原文）
    static let conflictText = "已被他人更新，请重新加载"

    init(
        loader: CachedLoader = .shared,
        client: APIClient = .shared,
        auth: EarningsAuth = .shared,
        now: Date = Date()
    ) {
        self.loader = loader
        self.client = client
        self.auth = auth
        self.visibleMonth = ActivityClock.todayMonthKey(now)
    }

    // MARK: - 派生（页面只读这些，不再自己算）

    /// 今天所在月（与 `visibleMonth` 无关）
    var currentMonthKey: String { return ActivityClock.todayMonthKey() }

    /// 北京时区的今天所在月（`"2027-01"`）。
    ///
    /// 与 `currentMonthKey` 同一个值，单独留一个方法是为了让"今天是哪个月"这件事在调用点
    /// 一眼可读（翻月器 / 空态「回到本月」）。唯一来源是 `ActivityClock`（Asia/Shanghai）——
    /// **禁止**用 `Date()` 的 UTC 切片算日期（PRD R-01：北京 00:00–08:00 会差一天）。
    func todayMonthKey() -> String {
        return ActivityClock.todayMonthKey()
    }

    /// 北京时区的今天（月历高亮用）
    var todayKey: String { return ActivityClock.todayKey() }

    var visibleResponse: ActivityResponse? { return months[visibleMonth] }

    /// 月历要画的这个月的活动
    var visibleEvents: [ActivityEvent] { return visibleResponse?.items ?? [] }

    /// 是否至少拿到过一份响应（决定空态说"本月暂无活动"还是"正在读取"）
    var hasLoadedAnyMonth: Bool { return !months.isEmpty }

    /// 服务端给的人话提示（如「3 条活动待确认，请核对后再安排」）。无则 nil，整条不渲染
    var warningText: String? {
        guard let warning = visibleResponse?.warning else { return nil }
        let trimmed = warning.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// 某一天的活动（详情浮层用）：闭区间命中，按 `typePriority` → 开始日 → id 排序
    func events(on dayKey: String) -> [ActivityEvent] {
        let matched = visibleEvents.filter { $0.covers(dayKey: dayKey) }
        return matched.sorted { lhs, rhs in
            let lp = lhs.activityType.priorityIndex
            let rp = rhs.activityType.priorityIndex
            if lp != rp { return lp < rp }
            if lhs.startDate != rhs.startDate { return lhs.startDate < rhs.startDate }
            return lhs.id < rhs.id
        }
    }

    // MARK: - 读

    /// 加载某个月的活动。
    ///
    /// - Parameters:
    ///   - month: 目标月份，默认当前显示月
    ///   - force: 下拉刷新 / 写后重拉 / 409 后刷新传 true（忽略"已加载过"的短路，但仍会先展示缓存）
    func load(month: String? = nil, force: Bool = false) async {
        let target = month ?? visibleMonth
        guard ActivityClock.isValidMonthKey(target) else { return }
        // 已有内存值：短路不发请求 —— 但相邻月预取照旧（翻回看过的月份时顺手把邻居备好）
        if !force, months[target] != nil {
            prefetchNeighbors(of: target)
            return
        }
        guard !loadingMonths.contains(target) else { return }

        loadingMonths.insert(target)
        isLoading = true
        // 无论成功、失败还是被取消，`loadingMonths` 与 `isLoading` 都必须收干净
        defer {
            loadingMonths.remove(target)
            isLoading = !loadingMonths.isEmpty
            prefetchNeighbors(of: target)
        }

        let cacheKey = ActivityStore.monthKeyPrefix + target
        // 请求放进**非结构化**的独立 `Task`：SwiftUI 的 `.task` 在切段 / 离开页面时会取消外层任务，
        // 结构化子任务会跟着被取消（把一次正常请求变成 `APIError.cancelled`，缓存也写不进去）。
        // 非结构化任务不继承取消，已发出的请求照常跑完、照常落盘与落地。
        let task = Task { [weak self] in
            guard let self = self else { return }
            await self.loader.load(
                key: cacheKey,
                // 5 分钟新鲜窗：只影响"缓存这次要不要标成可能过期"，不影响展示
                maxAge: 300,
                fetch: { [weak self] in
                    guard let self = self else { throw APIError.cancelled }
                    return try await self.fetchMonth(target)
                },
                emit: { [weak self] result in
                    self?.apply(result, month: target)
                }
            )
        }
        await task.value
    }

    // MARK: - 预取（静默：只填 `months`，不碰任何可见状态）

    /// 拉某个月的原始请求。前景 `load` 与后台 `prefetch` 共用这一份，避免两处闭包漂移。
    private func fetchMonth(_ target: String) async throws -> ActivityResponse {
        guard let url = API.activityCalendar(month: target) else {
            throw APIError.server(code: 0, message: "地址拼错了。")
        }
        let response = try await client.get(url, as: ActivityResponse.self)
        guard response.ok else {
            throw APIError.server(code: 200, message: "活动日历暂时读不到，稍后再试。")
        }
        return response
    }

    /// 预取 `month ± 1`（只预取左右各一个月，不扩散）。
    func prefetchNeighbors(of month: String) {
        guard ActivityClock.isValidMonthKey(month) else { return }
        prefetch(month: ActivityClock.month(adding: -1, to: month))
        prefetch(month: ActivityClock.month(adding: 1, to: month))
    }

    /// 静默预取某个月：已有值 / 正在前台加载 / 正在预取 → 直接跳过。
    ///
    /// 三条纪律：
    /// 1. **绝不改可见状态**（`lastError` / `isOffline` / `isLoading` / `calendarUpdatedAt` 一律不碰）；
    /// 2. 落值只在「没值」或 `value.updated > existing.updated` 时（慢回包不能把新值盖回旧值）；
    /// 3. 同一月正在前台加载时丢弃预取结果 —— 前台那份才是用户正在等的。
    func prefetch(month: String) {
        guard ActivityClock.isValidMonthKey(month) else { return }
        guard months[month] == nil else { return }
        guard !loadingMonths.contains(month) else { return }
        guard !prefetchingMonths.contains(month) else { return }

        prefetchingMonths.insert(month)
        let cacheKey = ActivityStore.monthKeyPrefix + month
        // 本方法是 `@MainActor`，`Task` 继承主 actor 隔离 → 闭包里可以直接改 `prefetchingMonths`
        // 并让 `emit` 回到主 actor 上写状态（与 `MonitorStore` 的冷却计时同一手法）。
        Task(priority: .utility) { [weak self] in
            guard let self = self else { return }
            defer { self.prefetchingMonths.remove(month) }
            await self.loader.load(
                key: cacheKey,
                maxAge: 300,
                fetch: { [weak self] in
                    guard let self = self else { throw APIError.cancelled }
                    return try await self.fetchMonth(month)
                },
                emit: { [weak self] result in
                    self?.applyPrefetched(result, month: month)
                }
            )
        }
    }

    /// 切到某个月并加载（先落 `visibleMonth`，界面立刻响应）
    func selectMonth(_ month: String) async {
        let trimmed = month.trimmingCharacters(in: .whitespacesAndNewlines)
        guard ActivityClock.isValidMonthKey(trimmed) else { return }
        guard trimmed != visibleMonth else {
            await load(month: trimmed, force: true)
            return
        }
        visibleMonth = trimmed
        lastError = nil
        await load(month: trimmed)
    }

    /// 翻月（±1）。先切 `visibleMonth` 让界面立刻响应，再按需加载
    func shiftMonth(by offset: Int) {
        let target = ActivityClock.month(adding: offset, to: visibleMonth)
        guard target != visibleMonth else { return }
        visibleMonth = target
        lastError = nil
        Task { await load(month: target) }
    }

    /// 回到今天所在月
    func returnToCurrentMonth() {
        let target = currentMonthKey
        guard target != visibleMonth else { return }
        visibleMonth = target
        lastError = nil
        Task { await load(month: target) }
    }

    /// 下拉刷新 / ⌘R：强制重拉当前月
    func refresh() async {
        await load(month: visibleMonth, force: true)
    }

    // MARK: - 结果落地

    /// 把一次 `LoadResult` 写进状态。
    ///
    /// 关键一条：`updated` 没变就**不重写**字典 —— `@Published` 一写就整页重建，
    /// 内容没变就不该惊动视图（与 `RockStore` 同一手法）。
    private func apply(_ result: LoadResult<ActivityResponse>, month: String) {
        // 取消（SwiftUI 拆 `.task`、快速切段）不是失败：忽略错误，绝不挂离线条
        if let apiError = result.error as? APIError, apiError.isCancelled {
            applyValueOnly(result, month: month)
            return
        }

        if let value = result.value {
            writeIfNewer(value, month: month)
            calendarUpdatedAt = max(calendarUpdatedAt, value.updated)
            lastError = result.error as? APIError
            isOffline = (result.error != nil)
        } else {
            // 一点值都没有（首装 + 断网）：错误态；已有内容时不会走到这里
            lastError = (result.error as? APIError) ?? .network
            isOffline = true
        }
    }

    /// 取消分支：有值仍按正常规则落值（`>` 比较 + `calendarUpdatedAt` 取大），但不动错误态
    private func applyValueOnly(_ result: LoadResult<ActivityResponse>, month: String) {
        guard let value = result.value else { return }
        writeIfNewer(value, month: month)
        calendarUpdatedAt = max(calendarUpdatedAt, value.updated)
    }

    /// 预取结果落地：**静默**（不写任何可见状态），且只在新值时写。
    ///
    /// 同一月正在前台加载时整份丢弃 —— 前台那份回来会走 `apply`，别让预取抢跑。
    private func applyPrefetched(_ result: LoadResult<ActivityResponse>, month: String) {
        guard let value = result.value else { return }
        guard !loadingMonths.contains(month) else { return }
        writeIfNewer(value, month: month)
    }

    /// 唯一的落值规则：没值就写，有值只在 `value.updated` **更大**时写
    /// （慢的预取 / 慢的重试回包不能把更新的数据盖回旧值）。
    private func writeIfNewer(_ value: ActivityResponse, month: String) {
        if let existing = months[month], value.updated <= existing.updated { return }
        months[month] = value
    }

    // MARK: - 写：导入识别（只产生草稿批次，不碰正式日历）

    /// 公告文本 → AI 抽取 → 草稿批次。
    ///
    /// - Parameters:
    ///   - rawText: 公告正文（≤ 12000 字，超了服务端回 `TOO_LARGE`）
    ///   - publishDate: 公告发布日 `YYYY-MM-DD`（相对日期的唯一基准，必填）
    ///   - sourceTitle: 公告标题（可选，服务端截断到 120 字）
    /// - Returns: 草稿批次；失败返回 nil，原因在 `lastImportMessage`（AI 不可用时 `aiUnavailable = true`）
    @discardableResult
    func importText(rawText: String, publishDate: String, sourceTitle: String) async -> ActivityBatch? {
        guard beginImport() else { return nil }
        defer { isImporting = false }

        lastImportMessage = nil
        aiUnavailable = false
        conflictNotice = nil

        let trimmedText = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedText.isEmpty else {
            lastImportMessage = "先粘贴公告正文。"
            return nil
        }
        // 与服务端 JS 的 `rawText.length` 同一口径（UTF-16 码元数），避免"客户端说没超、服务端说超了"
        guard rawText.utf16.count <= ActivityCalendarContract.Limits.rawTextMax else {
            lastImportMessage = "公告正文超过 \(ActivityCalendarContract.Limits.rawTextMax) 字，拆成几段再导入。"
            return nil
        }
        guard ActivityClock.isRealDayKey(publishDate) else {
            lastImportMessage = "公告发布日期不合法（应为 YYYY-MM-DD）。"
            return nil
        }
        guard let cookie = auth.cookieHeader else {
            handleMissingLogin()
            lastImportMessage = "导入公告需要收益站登录态，先登录一次。"
            return nil
        }
        guard let url = API.activityV1("/import") else {
            lastImportMessage = "地址拼错了。"
            return nil
        }

        let input = ActivityImportInput(
            requestId: UUID().uuidString,
            rawText: rawText,
            publishDate: publishDate.trimmingCharacters(in: .whitespacesAndNewlines),
            sourceTitle: sourceTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        guard let body = try? JSONEncoder().encode(input) else {
            lastImportMessage = "请求体编码失败。"
            return nil
        }
        let request = makeWriteRequest(url: url, method: "POST", cookie: cookie, body: body)

        switch await sendWrite(request, as: ActivityImportData.self, using: importClient) {
        case .ok(let data):
            requiresLogin = false
            calendarUpdatedAt = data.calendarUpdatedAt
            guard let batch = data.batch else {
                lastImportMessage = "识别结果读不出来，稍后再试。"
                return nil
            }
            return batch
        case .unauthorized:
            handleUnauthorized()
            lastImportMessage = "登录已过期，重新登录一下。"
            return nil
        case .conflict(let current):
            await handleConflict(currentUpdatedAt: current)
            lastImportMessage = ActivityStore.conflictText
            return nil
        case .rejected(let code, let message):
            handleImportRejection(code: code, message: message)
            return nil
        case .serverError(let message):
            lastImportMessage = message
            return nil
        case .offline:
            lastImportMessage = "网络好像断了一下，稍后再试。"
            return nil
        }
    }

    /// 把 `AI_UNAVAILABLE` / `AI_FAILED` / 校验类错误翻成一句人话。
    ///
    /// 两个 AI 错误码都置 `aiUnavailable = true`：UI 据此直接露出「改用手动录入」通道
    /// （PRD AC-16 / D-12：AI 挂掉不影响手工通道）。
    private func handleImportRejection(code: String, message: String) {
        // 用 if / else if 而不是 `case X.rawValue:`：`rawValue` 是计算属性，表达式模式在
        // 不同 Swift 版本上对它的接受度不一，等值比较没有这个不确定性。
        if code == ActivityCalendarContract.WriteErrorCode.aiUnavailable.rawValue {
            aiUnavailable = true
            lastImportMessage = "AI 识别通道当前不可用，先改用手动录入。"
        } else if code == ActivityCalendarContract.WriteErrorCode.aiFailed.rawValue {
            aiUnavailable = true
            lastImportMessage = "识别失败，可改用手动录入。"
        } else if code == ActivityCalendarContract.WriteErrorCode.tooLarge.rawValue {
            lastImportMessage = message.isEmpty
                ? "公告正文超过 \(ActivityCalendarContract.Limits.rawTextMax) 字，拆成几段再导入。"
                : message
        } else if code == ActivityCalendarContract.WriteErrorCode.badRequest.rawValue {
            lastImportMessage = message.isEmpty ? "提交的内容不合法，检查一下公告日期与正文。" : message
        } else if code == ActivityCalendarContract.WriteErrorCode.unauthorized.rawValue {
            handleUnauthorized()
            lastImportMessage = "登录已过期，重新登录一下。"
        } else {
            lastImportMessage = message.isEmpty ? "识别没成功，稍后再试。" : message
        }
    }

    // MARK: - 写：确认草稿（唯一把 AI 结果落正式日历的入口）

    /// 确认草稿：`POST /batches/{id}/confirm`（乐观锁）。
    ///
    /// - Parameters:
    ///   - batchId: 批次 id
    ///   - updatedAt: **import 那一刻返回的 `calendarUpdatedAt`**（不是端侧自己算的）
    ///   - items: 用户编辑后的草稿条目（`toEvent()` 后的形状）
    /// - Returns: 服务端新的 `calendarUpdatedAt`；失败返回 nil（原因见 `lastImportMessage` / `conflictNotice`）
    @discardableResult
    func confirmBatch(batchId: String, updatedAt: Int, items: [ActivityDraftItem]) async -> Int? {
        guard beginWriting() else { return nil }
        defer { isWriting = false }

        lastImportMessage = nil
        conflictNotice = nil

        guard !batchId.isEmpty else {
            lastImportMessage = "批次号是空的，重新识别一次。"
            return nil
        }
        let events = items.map { $0.toEvent() }
        guard !events.isEmpty else {
            lastImportMessage = "没有可确认的条目。"
            return nil
        }
        guard events.count <= ActivityCalendarContract.Limits.itemsMax else {
            lastImportMessage = "一次最多确认 \(ActivityCalendarContract.Limits.itemsMax) 条，删掉一些再试。"
            return nil
        }
        guard let cookie = auth.cookieHeader else {
            handleMissingLogin()
            lastImportMessage = "确认草稿需要收益站登录态，先登录一次。"
            return nil
        }
        guard let url = API.activityV1(API.activityV1Subpath(["batches", batchId, "confirm"])) else {
            lastImportMessage = "地址拼错了。"
            return nil
        }

        let input = ActivityConfirmInput(
            requestId: UUID().uuidString,
            updatedAt: updatedAt,
            items: events
        )
        guard let body = try? JSONEncoder().encode(input) else {
            lastImportMessage = "请求体编码失败。"
            return nil
        }
        let request = makeWriteRequest(url: url, method: "POST", cookie: cookie, body: body)

        switch await sendWrite(request, as: ActivityConfirmData.self) {
        case .ok(let data):
            requiresLogin = false
            calendarUpdatedAt = data.calendarUpdatedAt
            // 写成功 → 强制重拉当前月（正式表变了，月历必须立刻反映）
            await load(month: visibleMonth, force: true)
            return data.calendarUpdatedAt
        case .unauthorized:
            handleUnauthorized()
            lastImportMessage = "登录已过期，重新登录一下。"
            return nil
        case .conflict(let current):
            await handleConflict(currentUpdatedAt: current)
            lastImportMessage = ActivityStore.conflictText
            return nil
        case .rejected(let code, let message):
            handleWriteRejection(code: code, message: message)
            return nil
        case .serverError(let message):
            lastImportMessage = message
            return nil
        case .offline:
            lastImportMessage = "网络好像断了一下，稍后再试。"
            return nil
        }
    }

    // MARK: - 写：手动录入 / 编辑（AI 不可用时的兜底通道）

    /// 手动新增（`POST /events`）或编辑（`PUT /events/{id}`）一条活动。
    ///
    /// 新建时客户端手里没有 id，**必须走 POST**：id 由服务端按稳定规则算（`ac_` + djb2）；
    /// 编辑走 PUT，若改动了身份字段（type / startDate / title）服务端会重算 id 并删旧写新，
    /// 所以返回值以服务端的 `id` 为准。
    ///
    /// - Returns: 服务端归一后的那条活动；失败返回 nil（原因见 `lastImportMessage`）
    @discardableResult
    func saveEvent(_ event: ActivityEvent, isNew: Bool) async -> ActivityEvent? {
        guard beginWriting() else { return nil }
        defer { isWriting = false }

        lastImportMessage = nil
        conflictNotice = nil

        guard let cookie = auth.cookieHeader else {
            handleMissingLogin()
            lastImportMessage = "手动录入需要收益站登录态，先登录一次。"
            return nil
        }
        let segments: [String] = isNew ? ["events"] : ["events", event.id]
        if !isNew && event.id.isEmpty {
            lastImportMessage = "缺少活动 id，刷新一下再试。"
            return nil
        }
        guard let url = API.activityV1(API.activityV1Subpath(segments)) else {
            lastImportMessage = "地址拼错了。"
            return nil
        }

        let input = ActivityEventWriteInput(
            requestId: UUID().uuidString,
            updatedAt: calendarUpdatedAt > 0 ? calendarUpdatedAt : nil,
            event: event
        )
        guard let body = try? JSONEncoder().encode(input) else {
            lastImportMessage = "请求体编码失败。"
            return nil
        }
        let request = makeWriteRequest(url: url, method: isNew ? "POST" : "PUT", cookie: cookie, body: body)

        switch await sendWrite(request, as: ActivityEventWriteData.self) {
        case .ok(let data):
            requiresLogin = false
            calendarUpdatedAt = data.calendarUpdatedAt
            // 写成功 → 强制重拉当前月（活动可能落在别的月份，但当前月也要刷新 updated 与待确认计数）
            await load(month: visibleMonth, force: true)
            toastMessage = isNew ? "已添加一条活动" : "已保存修改"
            return data.event ?? event
        case .unauthorized:
            handleUnauthorized()
            lastImportMessage = "登录已过期，重新登录一下。"
            return nil
        case .conflict(let current):
            await handleConflict(currentUpdatedAt: current)
            lastImportMessage = ActivityStore.conflictText
            return nil
        case .rejected(let code, let message):
            handleWriteRejection(code: code, message: message)
            return nil
        case .serverError(let message):
            lastImportMessage = message
            return nil
        case .offline:
            lastImportMessage = "网络好像断了一下，稍后再试。"
            return nil
        }
    }

    // MARK: - 写：删除一条活动

    /// 删除一条活动（`DELETE /events/{id}?requestId=&updatedAt=`，真删）。
    ///
    /// **`updatedAt` 必填且参与乐观锁**（服务端 `handleDeleteEvent`：缺失/非数字 → 400，
    /// 与 `cal_events_v1.updated` 不一致 → 409 + `error.current.updatedAt`）。
    /// 所以签名收成 `Int` 而不是 `Int?` —— 调用点不可能再漏传。
    ///
    /// - Parameters:
    ///   - id: 活动 id
    ///   - updatedAt: 乐观锁值，取 `calendarUpdatedAt`（`<= 0` 说明这一份月数据还没读到过，
    ///     先刷新再删，不要赌一个 0 去撞 409）
    /// - Returns: 是否删除成功
    @discardableResult
    func deleteEvent(id: String, updatedAt: Int) async -> Bool {
        guard beginWriting() else { return false }
        defer { isWriting = false }

        lastImportMessage = nil
        conflictNotice = nil

        guard !id.isEmpty else {
            lastImportMessage = "缺少活动 id，刷新一下再试。"
            return false
        }
        guard updatedAt > 0 else {
            // 还没拿到过 `cal_events_v1.updated`（月响应 / 写响应都没回来）→ 先刷新，别硬删
            lastImportMessage = "还没拿到最新版本号，先下拉刷新一次再删。"
            return false
        }
        guard let cookie = auth.cookieHeader else {
            handleMissingLogin()
            lastImportMessage = "删除需要收益站登录态，先登录一次。"
            return false
        }

        // `updatedAt` 必带：缺了服务端直接 400
        let query: [URLQueryItem] = [
            URLQueryItem(name: "requestId", value: UUID().uuidString),
            URLQueryItem(name: "updatedAt", value: String(updatedAt))
        ]
        guard let url = API.activityV1(API.activityV1Subpath(["events", id]), query: query) else {
            lastImportMessage = "地址拼错了。"
            return false
        }
        let request = makeWriteRequest(url: url, method: "DELETE", cookie: cookie, body: nil)

        switch await sendWrite(request, as: ActivityDeleteData.self) {
        case .ok(let data):
            requiresLogin = false
            calendarUpdatedAt = data.calendarUpdatedAt
            await load(month: visibleMonth, force: true)
            toastMessage = data.deleted ? "已删除这条活动" : "这条活动已经不在了"
            return true
        case .unauthorized:
            handleUnauthorized()
            lastImportMessage = "登录已过期，重新登录一下。"
            return false
        case .conflict(let current):
            await handleConflict(currentUpdatedAt: current)
            lastImportMessage = ActivityStore.conflictText
            return false
        case .rejected(let code, let message):
            handleWriteRejection(code: code, message: message)
            return false
        case .serverError(let message):
            lastImportMessage = message
            return false
        case .offline:
            lastImportMessage = "网络好像断了一下，稍后再试。"
            return false
        }
    }

    // MARK: - 写：丢弃草稿

    /// 丢弃草稿批次（`DELETE /batches/{id}?requestId=`）。草稿丢弃后不可恢复。
    @discardableResult
    func discardBatch(_ batchId: String) async -> Bool {
        guard beginWriting() else { return false }
        defer { isWriting = false }

        lastImportMessage = nil
        conflictNotice = nil

        guard !batchId.isEmpty else { return false }
        guard let cookie = auth.cookieHeader else {
            handleMissingLogin()
            lastImportMessage = "丢弃草稿需要收益站登录态，先登录一次。"
            return false
        }
        let query = [URLQueryItem(name: "requestId", value: UUID().uuidString)]
        guard let url = API.activityV1(API.activityV1Subpath(["batches", batchId]), query: query) else {
            lastImportMessage = "地址拼错了。"
            return false
        }
        let request = makeWriteRequest(url: url, method: "DELETE", cookie: cookie, body: nil)

        switch await sendWrite(request, as: ActivityDiscardData.self) {
        case .ok:
            requiresLogin = false
            return true
        case .unauthorized:
            handleUnauthorized()
            lastImportMessage = "登录已过期，重新登录一下。"
            return false
        case .conflict(let current):
            await handleConflict(currentUpdatedAt: current)
            lastImportMessage = ActivityStore.conflictText
            return false
        case .rejected(let code, let message):
            handleWriteRejection(code: code, message: message)
            return false
        case .serverError(let message):
            lastImportMessage = message
            return false
        case .offline:
            lastImportMessage = "网络好像断了一下，稍后再试。"
            return false
        }
    }

    // MARK: - 批次历史（本批只提供数据，UI 留给后续）

    /// 拉最近 20 条批次摘要（`GET /batches`，需登录态）。失败不清空已有列表。
    func loadBatches() async {
        guard let cookie = auth.cookieHeader else {
            handleMissingLogin()
            return
        }
        guard let url = API.activityV1(API.activityV1Subpath(["batches"])) else { return }
        let request = makeWriteRequest(url: url, method: "GET", cookie: cookie, body: nil)

        switch await sendWrite(request, as: ActivityBatchListData.self) {
        case .ok(let data):
            requiresLogin = false
            batches = data.items
        case .unauthorized:
            handleUnauthorized()
        case .conflict(let current):
            await handleConflict(currentUpdatedAt: current)
        case .rejected(let code, let message):
            handleWriteRejection(code: code, message: message)
        case .serverError, .offline:
            // 批次列表是辅助信息，拿不到就不动已有内容
            break
        }
    }

    // MARK: - 一次性提示

    /// 清掉一次性成功提示（页面收起 toast 时调）
    func clearToast() {
        toastMessage = nil
    }

    /// 清掉 409 冲突提示
    func clearConflictNotice() {
        conflictNotice = nil
    }

    /// 清掉识别 / 写失败提示
    func clearImportMessage() {
        lastImportMessage = nil
    }

    /// 清掉「AI 不可用」标记（重新识别时用）
    func clearAIUnavailable() {
        aiUnavailable = false
    }

    /// 登录态回来了（用户在收益页登录成功）→ 清掉「需要登录」标记
    func clearRequiresLogin() {
        if auth.isLoggedIn {
            requiresLogin = false
        }
    }

    // MARK: - 鉴权

    /// 401 / 本地没凭证：清凭证 + 置 `requiresLogin`，由 UI 回到登录引导
    private func handleUnauthorized() {
        auth.invalidate()
        requiresLogin = true
    }

    /// 本地压根没有凭证（还没登录过）—— 不发那一发必然 401 的请求
    private func handleMissingLogin() {
        requiresLogin = true
    }

    /// 409 落地：把服务端给的当前值写回，挂提示，并按需重拉当前月
    private func handleConflict(currentUpdatedAt: Int?) async {
        if let current = currentUpdatedAt {
            calendarUpdatedAt = current
        }
        conflictNotice = ActivityStore.conflictText
        await load(month: visibleMonth, force: true)
    }

    /// 写请求的业务拒绝（非 AI 类）：把服务端原话转给用户
    private func handleWriteRejection(code: String, message: String) {
        if code == ActivityCalendarContract.WriteErrorCode.unauthorized.rawValue {
            handleUnauthorized()
            lastImportMessage = "登录已过期，重新登录一下。"
        } else if code == ActivityCalendarContract.WriteErrorCode.notFound.rawValue {
            lastImportMessage = message.isEmpty ? "这条记录不存在或已过期。" : message
        } else if code == ActivityCalendarContract.WriteErrorCode.badRequest.rawValue {
            // 400：参数被服务端拒了（例如删除时缺 updatedAt）—— 服务端说了人话就照原样转给用户
            lastImportMessage = message.isEmpty ? "请求参数不对，刷新一次再试。" : message
        } else {
            lastImportMessage = message.isEmpty ? "操作没成功，稍后再试。" : message
        }
    }

    // MARK: - 写请求的公共件

    /// 写操作的几种结果。区分 `rejected`（4xx 业务拒绝，重放无用）与 `serverError`（5xx）
    /// 是因为 UI 要据此决定「改用手动录入」还是「稍后重试」。
    private enum WriteOutcome<T> {
        case ok(T)
        /// 409：乐观锁冲突（`error.current.updatedAt` 已解析出来）
        case conflict(currentUpdatedAt: Int?)
        /// 401：凭证废了
        case unauthorized
        /// 4xx 业务拒绝：带契约错误码（`AI_UNAVAILABLE` / `AI_FAILED` / `BAD_REQUEST` …）与文案
        case rejected(code: String, message: String)
        /// 5xx：服务端临时问题
        case serverError(String)
        /// 网络失败（离线 / 超时）
        case offline
    }

    /// 防连点（识别）
    private func beginImport() -> Bool {
        guard isImporting == false else {
            lastImportMessage = "上一次识别还在跑，稍等一下。"
            return false
        }
        isImporting = true
        return true
    }

    /// 防连点（确认 / 手动录入 / 删除共用一把锁）
    private func beginWriting() -> Bool {
        guard isWriting == false else {
            lastImportMessage = "上一步还在提交，稍等一下。"
            return false
        }
        isWriting = true
        return true
    }

    /// 发一次写请求并解信封。`2xx` 才解 `data`；`401 / 409` 分开给；其余按 4xx / 5xx 分。
    ///
    /// - Parameter api: 用哪个客户端发（默认 `client`；`/import` 传 `importClient` 放宽超时）
    private func sendWrite<T: Decodable>(
        _ request: URLRequest,
        as type: T.Type,
        using api: APIClient? = nil
    ) async -> WriteOutcome<T> {
        let sender = api ?? client
        do {
            let raw = try await sender.send(request)
            switch raw.statusCode {
            case 200..<300:
                guard let envelope = try? APIJSON.decoder.decode(ActivityEnvelope<T>.self, from: raw.data) else {
                    return .serverError("数据格式对不上，稍后再试。")
                }
                guard envelope.ok, let data = envelope.data else {
                    let info = ActivityFailureEnvelope.parse(raw.data)
                    let text = info.message.isEmpty ? "操作没成功，稍后再试。" : info.message
                    return .rejected(code: info.code, message: text)
                }
                return .ok(data)
            case 401:
                return .unauthorized
            case 409:
                let info = ActivityFailureEnvelope.parse(raw.data)
                return .conflict(currentUpdatedAt: info.currentUpdatedAt)
            case 400..<500:
                let info = ActivityFailureEnvelope.parse(raw.data)
                let text = info.message.isEmpty ? "操作没成功，稍后再试。" : info.message
                return .rejected(code: info.code, message: text)
            default:
                let info = ActivityFailureEnvelope.parse(raw.data)
                return .serverError(info.message.isEmpty ? "服务器打了个喷嚏。" : info.message)
            }
        } catch let error as APIError {
            switch error {
            case .network:
                return .offline
            case .cancelled:
                return .rejected(code: "", message: "请求已取消。")
            case .decoding:
                return .serverError("数据格式对不上，稍后再试。")
            case .server(let code, let message):
                let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
                let text = trimmed.isEmpty ? "操作没成功，稍后再试。" : trimmed
                if code == 401 { return .unauthorized }
                if code == 409 { return .conflict(currentUpdatedAt: nil) }
                if (400..<500).contains(code) { return .rejected(code: "", message: text) }
                return .serverError(text)
            }
        } catch {
            return .offline
        }
    }

    /// 造一个写 / 鉴权请求：方法 + JSON body + `Cookie: ce_auth=…`（凭证来源与读请求同一份）
    private func makeWriteRequest(url: URL, method: String, cookie: String, body: Data?) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(cookie, forHTTPHeaderField: "Cookie")
        if let body = body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        request.cachePolicy = .reloadIgnoringLocalCacheData
        // AI 识别单次上游超时是 25s（契约 limits.aiTimeoutMs），客户端给到 45s 才不会被自己掐断
        request.timeoutInterval = method == "POST" && url.path.hasSuffix("/import") ? 45 : 20
        return request
    }
}
