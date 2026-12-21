import Foundation

/// 快手开播打卡的数据源（`/api/v1/live-checkin/*`）。
///
/// 与 `EarningsStore` 同一套纪律（同一个真相源，不允许另起一套）：
/// 1. 凭证只从 `EarningsAuth.shared.cookieHeader` 取（Keychain 里那一份），手写 `Cookie: ce_auth=…`；
/// 2. **端侧零计算**：`summary` 里的有效天数 / 金额 / 档位全部是服务端 `computeSummary` 算出来的。
///    本层只做「解码 → 赋值 → 上屏」，一个 `÷100`、一个 `valid` 判定都不写
///    （金额展示一律交给 `EarningsMoney.formatCents(_:)`）；
/// 3. 写服务端、不写本地账：月视图每次成功响应都覆盖本地只读缓存（`UserDefaults`
///    `liveCheckin.cache.<month>`），断网时读回来标 `isOffline` —— 那是"上次看到的数"，
///    不是"我算的数"；
/// 4. 每次写请求都带 `requestId`（UUID）→ 服务端按幂等键缓存 24h 的首次成功结果，
///    重发不会写出第二条记录。离线队列重放带的是**同一个** `requestId`。
///
/// 离线写队列（`liveCheckin.pending`，`UserDefaults` 里的数组，重启 App 还在）：
/// 网络失败（`APIError.network`）时把这次写操作原样入队，等下一次 `load` 成功后按序补发。
/// 重放**不带 `updatedAt`**：队列里那条是"当时的版本"，带上去只会换来一串 409，
/// 而它的语义本来就是"我要的改动必须落地"，冲突时让服务端按最后写入者胜出更符合预期。
@MainActor
final class LiveCheckinStore: ObservableObject {

    static let shared = LiveCheckinStore()

    /// 月视图只读缓存的键前缀（`liveCheckin.cache.<YYYY-MM>`）
    private static let cachePrefix = "liveCheckin.cache."
    /// 离线写队列的键（一个 JSON 数组）
    private static let pendingKey = "liveCheckin.pending"
    /// 同月重复 `load` 的新鲜窗（秒）。`force = true` 绕过它
    private static let freshWindow: TimeInterval = 5

    // MARK: - 状态

    /// 当前查看的月份（`YYYY-MM`，默认按 Asia/Shanghai 算的当月）
    @Published private(set) var month: String
    /// 当前月份的完整视图（服务端原样）
    @Published private(set) var view: LiveCheckinMonthView?
    @Published private(set) var isLoading: Bool = false
    /// 当前展示的是本地缓存（这次请求没成功）
    @Published private(set) var isOffline: Bool = false
    /// 可直接上屏的一句话；nil = 没问题
    @Published private(set) var errorText: String?
    /// 写请求在飞（防连点；保存按钮据此转圈）
    @Published private(set) var isWriting: Bool = false
    /// 离线队列里还有几条待同步
    @Published private(set) var pendingCount: Int = 0
    /// 一次性的成功提示（提交收益 / 配置已保存），1.8 秒即逝
    @Published private(set) var toastMessage: String?

    // MARK: - 依赖

    private let client: APIClient
    private let auth: EarningsAuth
    private let defaults: UserDefaults
    /// 读请求的代数：切月 / 并发 `load` 时用来丢弃过期回包（避免旧月的数把新月的盖掉）
    private var loadGeneration: Int = 0
    /// 最近一次成功拿到月视图的时刻（新鲜窗用）
    private var lastLoadedAt: Date?
    /// 队列重放在飞（防重入：`load` 与手动调用可能同时触发）
    private var isFlushing: Bool = false

    init(client: APIClient = .shared, auth: EarningsAuth = .shared, defaults: UserDefaults = .standard) {
        self.client = client
        self.auth = auth
        self.defaults = defaults
        self.month = LiveCheckinClock.currentMonth()
        // 队列长度要在 init 里读一次：重启 App 后 UI 立刻能显示「有 N 条待同步」
        let queued = defaults.data(forKey: Self.pendingKey)
            .flatMap { try? APIJSON.decoder.decode([LiveCheckinPendingOp].self, from: $0) }
        self.pendingCount = queued?.count ?? 0
    }

    // MARK: - 读

    /// 拉当前月的完整视图。
    ///
    /// - Parameter force: `true` 时绕过 5 秒新鲜窗（下拉刷新 / 写后重拉 / 409 后刷新）。
    func load(force: Bool = false) async {
        let target = month

        // 刚拉过就别再打一发：页面 `.task` 与写后重拉很容易撞在一起
        if force == false,
           view?.month == target,
           let last = lastLoadedAt,
           Date().timeIntervalSince(last) < Self.freshWindow {
            return
        }

        // 没凭证就别打接口：直接走缓存 + 提示登录，少一次必然 401 的请求
        guard auth.cookieHeader != nil else {
            errorText = "登录已过期，重新登录一下。"
            fallbackToCache(month: target)
            return
        }

        loadGeneration += 1
        let generation = loadGeneration
        isLoading = true
        defer {
            if loadGeneration == generation { isLoading = false }
        }

        let outcome = await fetchMonth(target)
        // 期间用户切了月（或又发了一发）→ 这份回包已经过期，丢掉
        guard loadGeneration == generation, target == month else { return }

        switch outcome {
        case .ok(let data):
            apply(data)
            // 联网成功 → 把离线时攒下的写操作按序补发（失败就停，等下一次）
            await flushPending()
        case .unauthorized:
            errorText = "登录已过期，重新登录一下。"
            fallbackToCache(month: target)
        case .failure(let message):
            errorText = message
            fallbackToCache(month: target)
        case .offline:
            errorText = "网络好像断了一下。"
            fallbackToCache(month: target)
        }
    }

    /// 拉某个月的完整视图（`GET /{month}`）。`load` 与「复制上月配置」共用这一份。
    private func fetchMonth(_ target: String) async -> FetchOutcome {
        guard let cookie = auth.cookieHeader else { return .unauthorized }
        guard let url = API.liveCheckinMonth(target) else { return .failure("地址拼错了。") }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(cookie, forHTTPHeaderField: "Cookie")
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 15

        do {
            let raw = try await client.send(request)
            if raw.statusCode == 401 { return .unauthorized }
            guard raw.isSuccess else {
                let message = APIErrorEnvelope.anyMessage(from: raw.data)
                return .failure(message.isEmpty ? "读取打卡数据失败，稍后再试。" : message)
            }
            guard let envelope = try? APIJSON.decoder.decode(
                LiveCheckinEnvelope<LiveCheckinMonthView>.self, from: raw.data
            ) else {
                return .failure("数据格式对不上，稍后再试。")
            }
            guard envelope.ok, let data = envelope.data else {
                // HTTP 200 但 ok:false 也是业务失败（服务端 fail() 的约定）
                return .failure(envelope.error?.displayMessage ?? "读取打卡数据失败，稍后再试。")
            }
            return .ok(data)
        } catch let error as APIError {
            switch error {
            case .network:
                return .offline
            case .cancelled:
                return .failure("请求已取消。")
            case .decoding:
                return .failure("数据格式对不上，稍后再试。")
            case .server(let code, let message):
                let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
                let text = trimmed.isEmpty ? "读取打卡数据失败，稍后再试。" : trimmed
                if code == 401 { return .unauthorized }
                return .failure(text)
            }
        } catch {
            return .offline
        }
    }

    /// 读请求的几种结果
    private enum FetchOutcome {
        case ok(LiveCheckinMonthView)
        case unauthorized
        case failure(String)
        case offline
    }

    /// 切月并加载。
    ///
    /// 先把这个月的本地缓存摆上屏（有的话，标 `isOffline`），再联网刷新 ——
    /// 切月时先看到"上次的样子"比先看到一片空白好，联网成功后 `isOffline` 自动落回 false。
    func selectMonth(_ m: String) async {
        let trimmed = m.trimmingCharacters(in: .whitespacesAndNewlines)
        guard LiveCheckinClock.isValidMonth(trimmed) else { return }
        guard trimmed != month else {
            await load(force: true)
            return
        }
        month = trimmed
        errorText = nil
        if let cached = readCache(month: trimmed) {
            view = cached
            isOffline = true
        } else {
            view = nil
            isOffline = false
        }
        await load(force: true)
    }

    // MARK: - 写：单日

    /// 写入 / 覆盖某一天。`min == 0` 时服务端会删掉这一天（回包 `day = null`）。
    ///
    /// - Returns: 是否写成功（离线入队返回 `false`，但那次操作已进队列，不会丢）
    @discardableResult
    func saveDay(date: String, min: Int, acu: Double, viewers: Int, note: String) async -> Bool {
        guard beginWriting() else { return false }
        defer { isWriting = false }

        let requestId = UUID().uuidString
        let target = month
        let outcome = await putDay(
            month: target, date: date, min: min, acu: acu, viewers: viewers, note: note,
            requestId: requestId, updatedAt: view?.updatedAt
        )

        switch outcome {
        case .ok(let data):
            errorText = nil
            if applyDayWrite(data) == false {
                // 本地没有这个月的视图（例如首屏还没拉到）→ 交给服务端那份，重拉一次
                await load(force: true)
            }
            return true
        case .conflict:
            errorText = "数据已变更，已为你刷新。"
            await load(force: true)
            return false
        case .unauthorized:
            errorText = "登录已过期，重新登录一下。"
            return false
        case .rejected(let message), .serverError(let message):
            errorText = message
            return false
        case .offline:
            enqueue(LiveCheckinPendingOp(
                requestId: requestId, kind: .day, month: target,
                date: date, min: min, acu: acu, viewers: viewers, note: note
            ))
            errorText = "网络好像断了一下，已存本地，联网后自动同步。"
            return false
        }
    }

    /// 删除某一天（服务端幂等：不存在也成功）。
    @discardableResult
    func deleteDay(date: String) async -> Bool {
        guard beginWriting() else { return false }
        defer { isWriting = false }

        let requestId = UUID().uuidString
        let target = month
        let outcome = await deleteDayRequest(
            month: target, date: date, requestId: requestId, updatedAt: view?.updatedAt
        )

        switch outcome {
        case .ok(let data):
            errorText = nil
            if applyDeleteWrite(data) == false {
                await load(force: true)
            }
            return true
        case .conflict:
            errorText = "数据已变更，已为你刷新。"
            await load(force: true)
            return false
        case .unauthorized:
            errorText = "登录已过期，重新登录一下。"
            return false
        case .rejected(let message), .serverError(let message):
            errorText = message
            return false
        case .offline:
            enqueue(LiveCheckinPendingOp(
                requestId: requestId, kind: .delete, month: target, date: date
            ))
            errorText = "网络好像断了一下，已存本地，联网后自动同步。"
            return false
        }
    }

    // MARK: - 写：配置

    /// 保存整份配置（一次 PUT）。成功后服务端会按新 cfg 重算每一天的 `valid`，
    /// 但 PUT 回包不带 `days`，所以这里补拉一次月视图 —— 只为了那几个 `valid` 标记，
    /// 端侧绝不自己判定有效日。
    @discardableResult
    func saveCfg(_ cfg: LiveCheckinCfg) async -> Bool {
        guard beginWriting() else { return false }
        defer { isWriting = false }

        let requestId = UUID().uuidString
        let target = month
        let outcome = await putCfg(
            month: target, cfg: cfg, requestId: requestId, updatedAt: view?.updatedAt
        )

        switch outcome {
        case .ok(let data):
            errorText = nil
            toastMessage = "配置已保存"
            _ = applyCfgWrite(data)
            // cfg 换了 → 每一天的 valid 要服务端按新口径重算，补拉一次当月视图（只读，不重算）
            await load(force: true)
            return true
        case .conflict:
            errorText = "数据已变更，已为你刷新。"
            await load(force: true)
            return false
        case .unauthorized:
            errorText = "登录已过期，重新登录一下。"
            return false
        case .rejected(let message), .serverError(let message):
            errorText = message
            return false
        case .offline:
            enqueue(LiveCheckinPendingOp(
                requestId: requestId, kind: .cfg, month: target, cfg: cfg
            ))
            errorText = "网络好像断了一下，已存本地，联网后自动同步。"
            return false
        }
    }

    /// 复制上月配置：`GET 上月` → 把那份 cfg `PUT 到本月`（一次成型，不用用户再点保存）。
    ///
    /// 为什么让 Store 做而不是让表单自己做：这动作的语义是"把上个月的整套规则搬过来"，
    /// 表单只负责展示与改值；搬过来之后仍然走 `putCfg`（同一条写路径、同一个幂等键、同一套错误映射）。
    @discardableResult
    func copyCfgFromLastMonth() async -> Bool {
        guard beginWriting() else { return false }
        defer { isWriting = false }

        let target = month
        let previous = LiveCheckinClock.month(adding: -1, to: target)
        let fetched = await fetchMonth(previous)
        let previousMonth: LiveCheckinMonthView
        switch fetched {
        case .ok(let data):
            previousMonth = data
        case .unauthorized:
            errorText = "登录已过期，重新登录一下。"
            return false
        case .failure(let message):
            errorText = message
            return false
        case .offline:
            errorText = "网络好像断了一下，稍后再试。"
            return false
        }

        let requestId = UUID().uuidString
        let outcome = await putCfg(
            month: target, cfg: previousMonth.cfg, requestId: requestId, updatedAt: view?.updatedAt
        )
        switch outcome {
        case .ok(let written):
            errorText = nil
            toastMessage = "已复制上月配置"
            _ = applyCfgWrite(written)
            // cfg 换了 → 每一天的 valid 都要服务端重算，补拉一次当月视图
            await load(force: true)
            return true
        case .conflict:
            errorText = "数据已变更，已为你刷新。"
            await load(force: true)
            return false
        case .unauthorized:
            errorText = "登录已过期，重新登录一下。"
            return false
        case .rejected(let message), .serverError(let message):
            errorText = message
            return false
        case .offline:
            enqueue(LiveCheckinPendingOp(
                requestId: requestId, kind: .cfg, month: target, cfg: previousMonth.cfg
            ))
            errorText = "网络好像断了一下，已存本地，联网后自动同步。"
            return false
        }
    }

    // MARK: - 写：提交收益

    /// 把本月预计收益写入收益账本（`POST /{month}/commit`）。
    ///
    /// 服务端自带去重（收益账本里已有本月这一笔 → `alreadyCommitted = true`），
    /// 所以重复点不会记两笔账。**不入离线队列**：这是一个需要立刻知道结果的主动动作
    /// （金额写没写进账本，用户要当场看到）。
    @discardableResult
    func commit() async -> Bool {
        guard beginWriting() else { return false }
        defer { isWriting = false }

        let requestId = UUID().uuidString
        let target = month
        let outcome = await postCommit(month: target, requestId: requestId, updatedAt: view?.updatedAt)

        switch outcome {
        case .ok(let data):
            errorText = nil
            let amountText = data.amountCent.map { EarningsMoney.formatCents($0) } ?? "—"
            toastMessage = data.alreadyCommitted
                ? "本月收益已经写入过了（\(amountText)）"
                : "已写入收益 \(amountText)"
            if applySummaryWrite(
                month: data.month, summary: data.summary, notice: data.notice, updatedAt: data.updatedAt
            ) == false {
                await load(force: true)
            }
            return true
        case .conflict:
            errorText = "数据已变更，已为你刷新。"
            await load(force: true)
            return false
        case .unauthorized:
            errorText = "登录已过期，重新登录一下。"
            return false
        case .rejected(let message), .serverError(let message):
            errorText = message
            return false
        case .offline:
            errorText = "网络好像断了一下，稍后再试。"
            return false
        }
    }

    // MARK: - 导出

    /// 导出 CSV 的地址（`GET /{month}/export.csv`）。
    ///
    /// 注意该端点**需要 `ce_auth`**：直接把 URL 交给 Safari 会 401（浏览器没有会话 Cookie）。
    /// App 里的实际路径是 `downloadExport()` → 临时文件 → `ShareSheet`。
    func exportURL() -> URL? {
        return API.liveCheckinExport(month)
    }

    /// 带 Cookie 把 CSV 下载到临时文件，返回文件 URL（分享用）。失败返回 nil 并写 `errorText`。
    func downloadExport() async -> URL? {
        guard let cookie = auth.cookieHeader else {
            errorText = "登录已过期，重新登录一下。"
            return nil
        }
        guard let url = API.liveCheckinExport(month) else {
            errorText = "地址拼错了。"
            return nil
        }
        let target = month

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("text/csv", forHTTPHeaderField: "Accept")
        request.setValue(cookie, forHTTPHeaderField: "Cookie")
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 20

        do {
            let raw = try await client.send(request)
            if raw.statusCode == 401 {
                errorText = "登录已过期，重新登录一下。"
                return nil
            }
            guard raw.isSuccess, raw.data.isEmpty == false else {
                let message = APIErrorEnvelope.anyMessage(from: raw.data)
                errorText = message.isEmpty ? "导出失败，稍后再试。" : message
                return nil
            }
            let file = FileManager.default.temporaryDirectory
                .appendingPathComponent("live-checkin-" + target + ".csv")
            do {
                try raw.data.write(to: file, options: .atomic)
            } catch {
                errorText = "导出失败，稍后再试。"
                return nil
            }
            errorText = nil
            return file
        } catch let error as APIError {
            errorText = error.userMessage
            return nil
        } catch {
            errorText = "网络好像断了一下。"
            return nil
        }
    }

    // MARK: - 离线队列

    /// 按序重放离线队列（带原 `requestId`）。
    ///
    /// - 成功 / 4xx（参数错、月份不存在、限频）→ 出队；
    /// - 网络失败 / 5xx / 401 → **停**，剩下的留在队列里等下一次；
    /// - 只有当月的那几条会把回包里的 `summary` 落到 `view` 上（别的月份不猜）。
    func flushPending() async {
        guard isFlushing == false else { return }
        var ops = loadPending()
        guard ops.isEmpty == false else {
            if pendingCount != 0 { pendingCount = 0 }
            return
        }
        // 没凭证就别重放：那一发必然 401，还会把队列里的操作一条条撞成 401
        guard auth.cookieHeader != nil else { return }

        isFlushing = true
        defer { isFlushing = false }

        while ops.isEmpty == false {
            let op = ops[0]
            let outcome = await replay(op)
            switch outcome {
            case .completed, .discarded:
                ops.removeFirst()
                savePending(ops)
            case .stopped:
                return
            }
        }
    }

    /// 清掉一次性提示
    func clearToast() {
        toastMessage = nil
    }

    // MARK: - 队列重放

    private enum FlushOutcome {
        /// 已写成功（回包也吃下了）
        case completed
        /// 4xx / 数据不全 → 重放也不会有不同结果，丢弃并记录
        case discarded
        /// 网络失败 / 5xx / 401 → 停，剩下的留到下次
        case stopped
    }

    private func replay(_ op: LiveCheckinPendingOp) async -> FlushOutcome {
        guard let kind = LiveCheckinPendingKind(rawValue: op.kind) else { return .discarded }

        switch kind {
        case .day:
            guard let date = op.date, let min = op.min else { return .discarded }
            let outcome = await putDay(
                month: op.month, date: date, min: min,
                acu: op.acu ?? 0, viewers: op.viewers ?? 0, note: op.note ?? "",
                requestId: op.requestId, updatedAt: nil
            )
            switch outcome {
            case .ok(let data):
                _ = applyDayWrite(data)
                return .completed
            case .offline, .serverError, .unauthorized:
                return .stopped
            case .conflict, .rejected:
                // 不带 updatedAt 时不可能 409；真出现就是参数被服务端拒了，重放无用
                return .discarded
            }

        case .delete:
            guard let date = op.date else { return .discarded }
            let outcome = await deleteDayRequest(
                month: op.month, date: date, requestId: op.requestId, updatedAt: nil
            )
            switch outcome {
            case .ok(let data):
                _ = applyDeleteWrite(data)
                return .completed
            case .offline, .serverError, .unauthorized:
                return .stopped
            case .conflict, .rejected:
                return .discarded
            }

        case .cfg:
            guard let cfg = op.cfg else { return .discarded }
            let outcome = await putCfg(
                month: op.month, cfg: cfg, requestId: op.requestId, updatedAt: nil
            )
            switch outcome {
            case .ok(let data):
                if applyCfgWrite(data) {
                    // cfg 变了 → days[].valid 会跟着变，补拉一次当月视图（只读，不重算）
                    if op.month == month { await load(force: true) }
                }
                return .completed
            case .offline, .serverError, .unauthorized:
                return .stopped
            case .conflict, .rejected:
                return .discarded
            }
        }
    }

    private func loadPending() -> [LiveCheckinPendingOp] {
        guard let data = defaults.data(forKey: Self.pendingKey) else { return [] }
        return (try? APIJSON.decoder.decode([LiveCheckinPendingOp].self, from: data)) ?? []
    }

    private func savePending(_ ops: [LiveCheckinPendingOp]) {
        if ops.isEmpty {
            defaults.removeObject(forKey: Self.pendingKey)
        } else if let data = try? JSONEncoder().encode(ops) {
            defaults.set(data, forKey: Self.pendingKey)
        }
        pendingCount = ops.count
    }

    /// 入队（同一个 `requestId` 不重复入队 —— 队列本身也不该长虫）
    private func enqueue(_ op: LiveCheckinPendingOp) {
        var ops = loadPending()
        if ops.contains(where: { $0.requestId == op.requestId }) {
            pendingCount = ops.count
            return
        }
        ops.append(op)
        savePending(ops)
    }

    // MARK: - 本地缓存（只读镜像）

    private func cacheKey(_ month: String) -> String {
        return Self.cachePrefix + month
    }

    private func writeCache(_ value: LiveCheckinMonthView) {
        guard value.month.isEmpty == false,
              let data = try? JSONEncoder().encode(value) else { return }
        defaults.set(data, forKey: cacheKey(value.month))
    }

    private func readCache(month: String) -> LiveCheckinMonthView? {
        guard let data = defaults.data(forKey: cacheKey(month)) else { return nil }
        return try? APIJSON.decoder.decode(LiveCheckinMonthView.self, from: data)
    }

    // MARK: - 落地（全部用服务端返回值，不做任何本地计算）

    private func apply(_ data: LiveCheckinMonthView) {
        view = data
        isOffline = false
        errorText = nil
        lastLoadedAt = Date()
        writeCache(data)
    }

    /// 请求失败时退到本地缓存。没有缓存就保留当前已上屏的内容（同月的话），绝不清空。
    private func fallbackToCache(month target: String) {
        if let cached = readCache(month: target) {
            view = cached
            isOffline = true
            return
        }
        if view?.month != target {
            view = nil
        }
        isOffline = false
    }

    /// 单日写入的回包：`summary` / `notice` / `updatedAt` 直接吃服务端那份，
    /// `days[date]` 用回包里的 `day` 覆盖（`null` 就删掉这一天）。
    @discardableResult
    private func applyDayWrite(_ data: LiveCheckinDayWriteData) -> Bool {
        guard var current = view, current.month == data.month else { return false }
        if let day = data.day {
            current.days[data.date] = day
        } else {
            current.days.removeValue(forKey: data.date)
        }
        current.summary = data.summary
        current.notice = data.notice
        current.updatedAt = data.updatedAt
        view = current
        isOffline = false
        lastLoadedAt = Date()
        writeCache(current)
        return true
    }

    /// 删除单日的回包：把那一天从 `days` 里摘掉，其余同 `applyDayWrite`。
    @discardableResult
    private func applyDeleteWrite(_ data: LiveCheckinDeleteData) -> Bool {
        guard var current = view, current.month == data.month else { return false }
        current.days.removeValue(forKey: data.date)
        current.summary = data.summary
        current.notice = data.notice
        current.updatedAt = data.updatedAt
        view = current
        isOffline = false
        lastLoadedAt = Date()
        writeCache(current)
        return true
    }

    /// 保存配置的回包：`cfg` 用服务端归一后的那一份（不是端侧表单原值）。
    @discardableResult
    private func applyCfgWrite(_ data: LiveCheckinCfgWriteData) -> Bool {
        guard var current = view, current.month == data.month else { return false }
        current.cfg = data.cfg
        current.summary = data.summary
        current.notice = data.notice
        current.updatedAt = data.updatedAt
        view = current
        isOffline = false
        lastLoadedAt = Date()
        writeCache(current)
        return true
    }

    /// 只有 `summary` / `notice` / `updatedAt` 的回包（commit）。
    @discardableResult
    private func applySummaryWrite(
        month: String,
        summary: LiveCheckinSummary,
        notice: String?,
        updatedAt: Int64
    ) -> Bool {
        guard var current = view, current.month == month else { return false }
        current.summary = summary
        current.notice = notice
        current.updatedAt = updatedAt
        view = current
        isOffline = false
        lastLoadedAt = Date()
        writeCache(current)
        return true
    }

    // MARK: - 写请求的公共件

    /// 写操作的几种结果。区分 `rejected`（4xx，重放无用）与 `serverError`（5xx，可以再试）
    /// 是因为离线队列要据此决定「丢弃」还是「停下留到下次」。
    private enum WriteOutcome<T> {
        case ok(T)
        /// 409：乐观锁冲突（`updatedAt` 与当前记录不一致）
        case conflict
        /// 401：凭证废了
        case unauthorized
        /// 4xx 业务拒绝（参数错 / 月份不存在 / 限频）
        case rejected(String)
        /// 5xx：服务端临时问题
        case serverError(String)
        /// 网络失败（离线 / 超时）→ 入队 / 停
        case offline
    }

    /// 防连点。已经在飞就直接给一句提示，不发第二条。
    private func beginWriting() -> Bool {
        guard isWriting == false else {
            errorText = "上一步还在保存，稍等一下。"
            return false
        }
        isWriting = true
        return true
    }

    /// 发一次写请求并解码信封。`2xx` 才解码；`401/409` 分开给；其余按状态码分 4xx / 5xx。
    private func sendWrite<T: Decodable>(_ request: URLRequest, as type: T.Type) async -> WriteOutcome<T> {
        do {
            let raw = try await client.send(request)
            switch raw.statusCode {
            case 200..<300:
                guard let envelope = try? APIJSON.decoder.decode(
                    LiveCheckinEnvelope<T>.self, from: raw.data
                ) else {
                    return .serverError("数据格式对不上，稍后再试。")
                }
                guard envelope.ok, let data = envelope.data else {
                    return .rejected(envelope.error?.displayMessage ?? "操作没成功，稍后再试。")
                }
                return .ok(data)
            case 401:
                return .unauthorized
            case 409:
                return .conflict
            case 400..<500:
                let message = APIErrorEnvelope.anyMessage(from: raw.data)
                return .rejected(message.isEmpty ? "操作没成功，稍后再试。" : message)
            default:
                let message = APIErrorEnvelope.anyMessage(from: raw.data)
                return .serverError(message.isEmpty ? "服务器打了个喷嚏。" : message)
            }
        } catch let error as APIError {
            switch error {
            case .network:
                return .offline
            case .cancelled:
                return .rejected("请求已取消。")
            case .decoding:
                return .serverError("数据格式对不上，稍后再试。")
            case .server(let code, let message):
                let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
                let text = trimmed.isEmpty ? "操作没成功，稍后再试。" : trimmed
                if code == 401 { return .unauthorized }
                if code == 409 { return .conflict }
                if (400..<500).contains(code) { return .rejected(text) }
                return .serverError(text)
            }
        } catch {
            return .offline
        }
    }

    /// 造一个写请求：方法 + JSON body + `Cookie: ce_auth=…`（凭证来源与 `load()` 相同）。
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
        request.timeoutInterval = 15
        return request
    }

    /// `PUT /{month}/days/{date}`
    private func putDay(
        month: String,
        date: String,
        min: Int,
        acu: Double,
        viewers: Int,
        note: String,
        requestId: String,
        updatedAt: Int64?
    ) async -> WriteOutcome<LiveCheckinDayWriteData> {
        guard let cookie = auth.cookieHeader else { return .unauthorized }
        guard let url = API.liveCheckinDay(month, date) else {
            return .rejected("地址拼错了。")
        }
        let payload = LiveCheckinDayInput(
            min: min, acu: acu, viewers: viewers, note: note,
            requestId: requestId, updatedAt: updatedAt
        )
        guard let body = try? JSONEncoder().encode(payload) else {
            return .rejected("请求体编码失败。")
        }
        let request = makeWriteRequest(url: url, method: "PUT", cookie: cookie, body: body)
        return await sendWrite(request, as: LiveCheckinDayWriteData.self)
    }

    /// `DELETE /{month}/days/{date}`（`requestId` / `updatedAt` 走 query，不带 body）
    private func deleteDayRequest(
        month: String,
        date: String,
        requestId: String,
        updatedAt: Int64?
    ) async -> WriteOutcome<LiveCheckinDeleteData> {
        guard let cookie = auth.cookieHeader else { return .unauthorized }
        var query: [URLQueryItem] = [URLQueryItem(name: "requestId", value: requestId)]
        if let updatedAt = updatedAt {
            query.append(URLQueryItem(name: "updatedAt", value: String(updatedAt)))
        }
        guard let url = API.liveCheckinDay(month, date, query: query) else {
            return .rejected("地址拼错了。")
        }
        let request = makeWriteRequest(url: url, method: "DELETE", cookie: cookie, body: nil)
        return await sendWrite(request, as: LiveCheckinDeleteData.self)
    }

    /// `PUT /{month}/cfg`（整份 cfg 平铺 + `requestId` / `updatedAt`）
    private func putCfg(
        month: String,
        cfg: LiveCheckinCfg,
        requestId: String,
        updatedAt: Int64?
    ) async -> WriteOutcome<LiveCheckinCfgWriteData> {
        guard let cookie = auth.cookieHeader else { return .unauthorized }
        guard let url = API.liveCheckinCfg(month) else {
            return .rejected("地址拼错了。")
        }
        let payload = LiveCheckinCfgInput(cfg: cfg, requestId: requestId, updatedAt: updatedAt)
        guard let body = try? JSONEncoder().encode(payload) else {
            return .rejected("请求体编码失败。")
        }
        let request = makeWriteRequest(url: url, method: "PUT", cookie: cookie, body: body)
        return await sendWrite(request, as: LiveCheckinCfgWriteData.self)
    }

    /// `POST /{month}/commit`
    private func postCommit(
        month: String,
        requestId: String,
        updatedAt: Int64?
    ) async -> WriteOutcome<LiveCheckinCommitData> {
        guard let cookie = auth.cookieHeader else { return .unauthorized }
        guard let url = API.liveCheckinCommit(month) else {
            return .rejected("地址拼错了。")
        }
        let payload = LiveCheckinCommitInput(requestId: requestId, updatedAt: updatedAt)
        guard let body = try? JSONEncoder().encode(payload) else {
            return .rejected("请求体编码失败。")
        }
        let request = makeWriteRequest(url: url, method: "POST", cookie: cookie, body: body)
        return await sendWrite(request, as: LiveCheckinCommitData.self)
    }
}
