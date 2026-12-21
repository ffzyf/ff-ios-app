import Foundation

// MARK: - 快手开播打卡 · 数据契约（iOS 侧解码模型）
//
// 全部字段名与 `/api/v1/live-checkin/*` 的线上 JSON **逐一对应**，一个键都不改
// （服务端 camelCase，因此这里不设 `keyDecodingStrategy`，与 `APIJSON.decoder` 一致）。
//
// 三条硬约束：
// 1. **端侧零计算**：`summary` 里的有效天数 / 金额 / 档位全部是服务端 `computeSummary` 算好的，
//    本文件与 `LiveCheckinStore` 只做「解码 → 上屏」，绝不本地重算金额；
// 2. 金额展示一律走 `EarningsMoney.formatCents(_:)`（全工程唯一入口）；
// 3. 缺字段不崩：每个类型都写了容错 `init(from:)`，服务端少给一个键也不该让整页打不开。
//
// 该文件住在 `Sources/Shared/`，会被编进 Widget target —— 因此只 import Foundation，
// 且不引用任何 Services / Features 里的类型。

// MARK: - 信封

/// 统一信封：成功 `{ok:true,data:…,error:null}`；失败 `{ok:false,data:null,error:{code,message}}`。
///
/// 注意：HTTP 200 也可能是业务失败（服务端 `fail()` 的约定），所以调用方**必须**看 `ok`，
/// 不能只看 HTTP 状态码。
struct LiveCheckinEnvelope<T: Decodable>: Decodable {
    let ok: Bool
    let data: T?
    let error: LiveCheckinAPIError?

    private enum CodingKeys: String, CodingKey { case ok, data, error }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = (try? c.decode(Bool.self, forKey: .ok)) ?? false
        // `data` 是 null / 类型对不上时读成 nil（由调用方按"业务失败"处理）
        data = try? c.decode(T.self, forKey: .data)
        error = try? c.decode(LiveCheckinAPIError.self, forKey: .error)
    }
}

/// 错误体：`{code, message}`。`code` 取值见 `LiveCheckinContract.errorCodes`。
struct LiveCheckinAPIError: Decodable, Sendable {
    let code: String
    let message: String

    private enum CodingKeys: String, CodingKey { case code, message }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        code = (try? c.decode(String.self, forKey: .code)) ?? ""
        message = (try? c.decode(String.self, forKey: .message)) ?? ""
    }

    init(code: String, message: String) {
        self.code = code
        self.message = message
    }

    /// 可直接上屏的一句话（服务端没给 message 时给兜底）
    var displayMessage: String {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty == false { return trimmed }
        switch code {
        case LiveCheckinContract.ErrorCode.unauthorized.rawValue:
            return "登录已过期，重新登录一下。"
        case LiveCheckinContract.ErrorCode.conflict.rawValue:
            return "数据已变更，已为你刷新。"
        case LiveCheckinContract.ErrorCode.rateLimited.rawValue:
            return "操作太快了，稍等一下。"
        case LiveCheckinContract.ErrorCode.monthNotFound.rawValue:
            return "这个月还没有记录。"
        default:
            return "操作没成功，稍后再试。"
        }
    }
}

// MARK: - 单日记录

/// 某一天的打卡数据（`days["YYYY-MM-DD"]` 的值）。
///
/// `valid` 由服务端按 cfg 现算（改 cfg 后历史日期的 valid 会一起变），端侧**不重算**。
struct LiveCheckinDay: Codable, Sendable {
    /// 时长（分钟）。0 在服务端语义里等于"未播"（写入时会被删掉）
    var min: Int
    /// 平均 ACU（小数）
    var acu: Double
    /// 观看人数
    var viewers: Int
    /// 备注
    var note: String
    /// 是否计入有效日（服务端判定）
    var valid: Bool

    private enum CodingKeys: String, CodingKey { case min, acu, viewers, note, valid }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        min = (try? c.decode(Int.self, forKey: .min)) ?? 0
        acu = (try? c.decode(Double.self, forKey: .acu)) ?? 0
        viewers = (try? c.decode(Int.self, forKey: .viewers)) ?? 0
        note = (try? c.decode(String.self, forKey: .note)) ?? ""
        valid = (try? c.decode(Bool.self, forKey: .valid)) ?? false
    }

    init(min: Int, acu: Double, viewers: Int, note: String, valid: Bool) {
        self.min = min
        self.acu = acu
        self.viewers = viewers
        self.note = note
        self.valid = valid
    }

    /// 是不是"填了东西"（决定月历格子的显示强度；不是有效日判定）
    var hasRecord: Bool { min > 0 || acu > 0 || viewers > 0 || note.isEmpty == false }
}

// MARK: - 配置

/// 周打卡档位：`{tier, days, cashCent}`。`tier` 取 `LiveCheckinContract.fansTiers` 之一。
struct LiveCheckinWeeklyTier: Codable, Sendable {
    var tier: String
    var days: Int
    var cashCent: Int

    private enum CodingKeys: String, CodingKey { case tier, days, cashCent }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tier = (try? c.decode(String.self, forKey: .tier)) ?? LiveCheckinContract.fansTiers.first ?? "<1w"
        days = (try? c.decode(Int.self, forKey: .days)) ?? 0
        cashCent = (try? c.decode(Int.self, forKey: .cashCent)) ?? 0
    }

    init(tier: String, days: Int, cashCent: Int) {
        self.tier = tier
        self.days = days
        self.cashCent = cashCent
    }
}

/// 月度瓜分奖池档位：`{needDays, poolCent, capCent}`。
struct LiveCheckinPoolTier: Codable, Sendable {
    var needDays: Int
    var poolCent: Int
    var capCent: Int

    private enum CodingKeys: String, CodingKey { case needDays, poolCent, capCent }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        needDays = (try? c.decode(Int.self, forKey: .needDays)) ?? 0
        poolCent = (try? c.decode(Int.self, forKey: .poolCent)) ?? 0
        capCent = (try? c.decode(Int.self, forKey: .capCent)) ?? 0
    }

    init(needDays: Int, poolCent: Int, capCent: Int) {
        self.needDays = needDays
        self.poolCent = poolCent
        self.capCent = capCent
    }
}

/// 勤奋榜档位：`{rankMin, rankMax, cashCent}`。
struct LiveCheckinDiligenceTier: Codable, Sendable {
    var rankMin: Int
    var rankMax: Int
    var cashCent: Int

    private enum CodingKeys: String, CodingKey { case rankMin, rankMax, cashCent }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        rankMin = (try? c.decode(Int.self, forKey: .rankMin)) ?? 0
        rankMax = (try? c.decode(Int.self, forKey: .rankMax)) ?? 0
        cashCent = (try? c.decode(Int.self, forKey: .cashCent)) ?? 0
    }

    init(rankMin: Int, rankMax: Int, cashCent: Int) {
        self.rankMin = rankMin
        self.rankMax = rankMax
        self.cashCent = cashCent
    }
}

/// 当月活动配置（`cfg`）。字段与契约 `cfgKeys` 逐字一致。
struct LiveCheckinCfg: Codable, Sendable {
    var enabled: Bool
    var minMinute: Int
    var minAcu: Double
    var weeklyTiers: [LiveCheckinWeeklyTier]
    /// 我的粉丝档（`LiveCheckinContract.fansTiers` 之一）
    var myFansTier: String
    var poolTiers: [LiveCheckinPoolTier]
    /// 预计参与人数（可为 null）
    var expectedJoiners: Int?
    var diligenceTiers: [LiveCheckinDiligenceTier]
    /// 勤奋榜门槛（有效天数）
    var minDays: Int
    /// 我的排名（可为 null）
    var myRank: Int?
    var note: String

    private enum CodingKeys: String, CodingKey {
        case enabled, minMinute, minAcu, weeklyTiers, myFansTier
        case poolTiers, expectedJoiners, diligenceTiers, minDays, myRank, note
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = (try? c.decode(Bool.self, forKey: .enabled)) ?? true
        minMinute = (try? c.decode(Int.self, forKey: .minMinute)) ?? 0
        minAcu = (try? c.decode(Double.self, forKey: .minAcu)) ?? 0
        weeklyTiers = (try? c.decode([LiveCheckinWeeklyTier].self, forKey: .weeklyTiers)) ?? []
        myFansTier = (try? c.decode(String.self, forKey: .myFansTier))
            ?? LiveCheckinContract.fansTiers.first ?? "<1w"
        poolTiers = (try? c.decode([LiveCheckinPoolTier].self, forKey: .poolTiers)) ?? []
        expectedJoiners = try? c.decode(Int.self, forKey: .expectedJoiners)
        diligenceTiers = (try? c.decode([LiveCheckinDiligenceTier].self, forKey: .diligenceTiers)) ?? []
        minDays = (try? c.decode(Int.self, forKey: .minDays)) ?? 0
        myRank = try? c.decode(Int.self, forKey: .myRank)
        note = (try? c.decode(String.self, forKey: .note)) ?? ""
    }

    init(
        enabled: Bool,
        minMinute: Int,
        minAcu: Double,
        weeklyTiers: [LiveCheckinWeeklyTier],
        myFansTier: String,
        poolTiers: [LiveCheckinPoolTier],
        expectedJoiners: Int?,
        diligenceTiers: [LiveCheckinDiligenceTier],
        minDays: Int,
        myRank: Int?,
        note: String
    ) {
        self.enabled = enabled
        self.minMinute = minMinute
        self.minAcu = minAcu
        self.weeklyTiers = weeklyTiers
        self.myFansTier = myFansTier
        self.poolTiers = poolTiers
        self.expectedJoiners = expectedJoiners
        self.diligenceTiers = diligenceTiers
        self.minDays = minDays
        self.myRank = myRank
        self.note = note
    }

    /// 空配置（解码兜底 / 表单初值）：所有阈值与档位清零，`enabled = false`
    static let empty = LiveCheckinCfg(
        enabled: false,
        minMinute: 0,
        minAcu: 0,
        weeklyTiers: [],
        myFansTier: LiveCheckinContract.fansTiers.first ?? "<1w",
        poolTiers: [],
        expectedJoiners: nil,
        diligenceTiers: [],
        minDays: 0,
        myRank: nil,
        note: ""
    )
}

// MARK: - 汇总（服务端算，端侧只读）

/// 周维度汇总：`{weekStart, weekEnd, validDays, cashCent, nextTierGap}`。
struct LiveCheckinWeekly: Codable, Sendable {
    var weekStart: String
    var weekEnd: String
    var validDays: Int
    var cashCent: Int
    /// 距离下一档还差几天（0 = 已到最高档或没有档位）
    var nextTierGap: Int

    private enum CodingKeys: String, CodingKey { case weekStart, weekEnd, validDays, cashCent, nextTierGap }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        weekStart = (try? c.decode(String.self, forKey: .weekStart)) ?? ""
        weekEnd = (try? c.decode(String.self, forKey: .weekEnd)) ?? ""
        validDays = (try? c.decode(Int.self, forKey: .validDays)) ?? 0
        cashCent = (try? c.decode(Int.self, forKey: .cashCent)) ?? 0
        nextTierGap = (try? c.decode(Int.self, forKey: .nextTierGap)) ?? 0
    }

    init(weekStart: String, weekEnd: String, validDays: Int, cashCent: Int, nextTierGap: Int) {
        self.weekStart = weekStart
        self.weekEnd = weekEnd
        self.validDays = validDays
        self.cashCent = cashCent
        self.nextTierGap = nextTierGap
    }
}

/// 月度瓜分：`{reachedTier, estimateCent, joiners, capped}`。
///
/// `estimateCent` 为 null 表示**算不出金额**（未达档或没填预计参与人数），
/// UI 一律显示「—」，绝不当作 0。
struct LiveCheckinPool: Codable, Sendable {
    /// 已达成的档位（needDays）；nil = 一档都没到
    var reachedTier: Int?
    /// 预计瓜分金额（分）；nil = 算不出
    var estimateCent: Int?
    /// 预计参与人数
    var joiners: Int?
    /// 是否被单人上限截断
    var capped: Bool

    private enum CodingKeys: String, CodingKey { case reachedTier, estimateCent, joiners, capped }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        reachedTier = try? c.decode(Int.self, forKey: .reachedTier)
        estimateCent = try? c.decode(Int.self, forKey: .estimateCent)
        joiners = try? c.decode(Int.self, forKey: .joiners)
        capped = (try? c.decode(Bool.self, forKey: .capped)) ?? false
    }

    init(reachedTier: Int?, estimateCent: Int?, joiners: Int?, capped: Bool) {
        self.reachedTier = reachedTier
        self.estimateCent = estimateCent
        self.joiners = joiners
        self.capped = capped
    }
}

/// 勤奋榜：`{eligible, rank, cashCent, status}`。
///
/// `status` 用 `String` 而不是枚举：服务端将来加一个状态值时，
/// 枚举会让整条 summary 解码失败（整页白屏），字符串只是多一个未知词。
struct LiveCheckinDiligence: Codable, Sendable {
    var eligible: Bool
    var rank: Int?
    var cashCent: Int
    /// 取值见 `LiveCheckinContract.diligenceStatuses`
    var status: String

    private enum CodingKeys: String, CodingKey { case eligible, rank, cashCent, status }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        eligible = (try? c.decode(Bool.self, forKey: .eligible)) ?? false
        rank = try? c.decode(Int.self, forKey: .rank)
        cashCent = (try? c.decode(Int.self, forKey: .cashCent)) ?? 0
        status = (try? c.decode(String.self, forKey: .status)) ?? ""
    }

    init(eligible: Bool, rank: Int?, cashCent: Int, status: String) {
        self.eligible = eligible
        self.rank = rank
        self.cashCent = cashCent
        self.status = status
    }

    /// 是否「待定」（达标了但排名还没填）—— 只做展示判断，不改任何金额
    var isPending: Bool { status == LiveCheckinContract.DiligenceStatus.pending.rawValue }
}

/// 月度汇总（`summary`）。字段与契约 `summaryKeys` 逐字一致。
struct LiveCheckinSummary: Codable, Sendable {
    var validDays: Int
    var totalMinutes: Int
    var avgAcu: Double
    var weekly: [LiveCheckinWeekly]
    var pool: LiveCheckinPool
    var diligence: LiveCheckinDiligence
    /// 预计总收益（分）—— 服务端把三条赛道加起来，端侧不再求和
    var totalEstimateCent: Int
    /// 本月是否已写入收益账本
    var committed: Bool

    private enum CodingKeys: String, CodingKey {
        case validDays, totalMinutes, avgAcu, weekly, pool, diligence, totalEstimateCent, committed
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        validDays = (try? c.decode(Int.self, forKey: .validDays)) ?? 0
        totalMinutes = (try? c.decode(Int.self, forKey: .totalMinutes)) ?? 0
        avgAcu = (try? c.decode(Double.self, forKey: .avgAcu)) ?? 0
        weekly = (try? c.decode([LiveCheckinWeekly].self, forKey: .weekly)) ?? []
        pool = (try? c.decode(LiveCheckinPool.self, forKey: .pool))
            ?? LiveCheckinPool(reachedTier: nil, estimateCent: nil, joiners: nil, capped: false)
        diligence = (try? c.decode(LiveCheckinDiligence.self, forKey: .diligence))
            ?? LiveCheckinDiligence(eligible: false, rank: nil, cashCent: 0, status: "")
        totalEstimateCent = (try? c.decode(Int.self, forKey: .totalEstimateCent)) ?? 0
        committed = (try? c.decode(Bool.self, forKey: .committed)) ?? false
    }

    init(
        validDays: Int,
        totalMinutes: Int,
        avgAcu: Double,
        weekly: [LiveCheckinWeekly],
        pool: LiveCheckinPool,
        diligence: LiveCheckinDiligence,
        totalEstimateCent: Int,
        committed: Bool
    ) {
        self.validDays = validDays
        self.totalMinutes = totalMinutes
        self.avgAcu = avgAcu
        self.weekly = weekly
        self.pool = pool
        self.diligence = diligence
        self.totalEstimateCent = totalEstimateCent
        self.committed = committed
    }
}

// MARK: - 月视图（GET /{YYYY-MM}）

/// `GET /{month}` 的 data，同时也是 409 CONFLICT 时 `error.current` 的形状。
struct LiveCheckinMonthView: Codable, Sendable {
    var month: String
    var schemaVersion: Int
    /// `"YYYY-MM-DD"` → 当日记录（服务端只返回有记录的日期）
    var days: [String: LiveCheckinDay]
    var cfg: LiveCheckinCfg
    var summary: LiveCheckinSummary
    /// `cfg.enabled == false` 时是 `"本月暂无活动"`，否则 null
    var notice: String?
    /// 服务端乐观锁版本（毫秒时间戳）；写请求可带回，不等则 409
    var updatedAt: Int64

    private enum CodingKeys: String, CodingKey {
        case month, schemaVersion, days, cfg, summary, notice, updatedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        month = (try? c.decode(String.self, forKey: .month)) ?? ""
        schemaVersion = (try? c.decode(Int.self, forKey: .schemaVersion)) ?? LiveCheckinContract.version
        days = (try? c.decode([String: LiveCheckinDay].self, forKey: .days)) ?? [:]
        cfg = (try? c.decode(LiveCheckinCfg.self, forKey: .cfg)) ?? LiveCheckinCfg.empty
        summary = (try? c.decode(LiveCheckinSummary.self, forKey: .summary))
            ?? LiveCheckinSummary(
                validDays: 0,
                totalMinutes: 0,
                avgAcu: 0,
                weekly: [],
                pool: LiveCheckinPool(reachedTier: nil, estimateCent: nil, joiners: nil, capped: false),
                diligence: LiveCheckinDiligence(eligible: false, rank: nil, cashCent: 0, status: ""),
                totalEstimateCent: 0,
                committed: false
            )
        notice = try? c.decode(String.self, forKey: .notice)
        updatedAt = (try? c.decode(Int64.self, forKey: .updatedAt)) ?? 0
    }

    init(
        month: String,
        schemaVersion: Int,
        days: [String: LiveCheckinDay],
        cfg: LiveCheckinCfg,
        summary: LiveCheckinSummary,
        notice: String?,
        updatedAt: Int64
    ) {
        self.month = month
        self.schemaVersion = schemaVersion
        self.days = days
        self.cfg = cfg
        self.summary = summary
        self.notice = notice
        self.updatedAt = updatedAt
    }
}

// MARK: - 写接口的 data 形状

/// `PUT /{month}/days/{date}` 的 data。`day == nil` 表示 `min = 0` 被服务端删掉了。
struct LiveCheckinDayWriteData: Codable, Sendable {
    var month: String
    var date: String
    var day: LiveCheckinDay?
    var summary: LiveCheckinSummary
    var notice: String?
    var updatedAt: Int64

    private enum CodingKeys: String, CodingKey { case month, date, day, summary, notice, updatedAt }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        month = (try? c.decode(String.self, forKey: .month)) ?? ""
        date = (try? c.decode(String.self, forKey: .date)) ?? ""
        day = try? c.decode(LiveCheckinDay.self, forKey: .day)
        summary = (try? c.decode(LiveCheckinSummary.self, forKey: .summary))
            ?? LiveCheckinSummary(
                validDays: 0,
                totalMinutes: 0,
                avgAcu: 0,
                weekly: [],
                pool: LiveCheckinPool(reachedTier: nil, estimateCent: nil, joiners: nil, capped: false),
                diligence: LiveCheckinDiligence(eligible: false, rank: nil, cashCent: 0, status: ""),
                totalEstimateCent: 0,
                committed: false
            )
        notice = try? c.decode(String.self, forKey: .notice)
        updatedAt = (try? c.decode(Int64.self, forKey: .updatedAt)) ?? 0
    }
}

/// `DELETE /{month}/days/{date}` 的 data（`deleted` 表示删之前是否存在）。
struct LiveCheckinDeleteData: Codable, Sendable {
    var month: String
    var date: String
    var deleted: Bool
    var summary: LiveCheckinSummary
    var notice: String?
    var updatedAt: Int64

    private enum CodingKeys: String, CodingKey { case month, date, deleted, summary, notice, updatedAt }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        month = (try? c.decode(String.self, forKey: .month)) ?? ""
        date = (try? c.decode(String.self, forKey: .date)) ?? ""
        deleted = (try? c.decode(Bool.self, forKey: .deleted)) ?? false
        summary = (try? c.decode(LiveCheckinSummary.self, forKey: .summary))
            ?? LiveCheckinSummary(
                validDays: 0,
                totalMinutes: 0,
                avgAcu: 0,
                weekly: [],
                pool: LiveCheckinPool(reachedTier: nil, estimateCent: nil, joiners: nil, capped: false),
                diligence: LiveCheckinDiligence(eligible: false, rank: nil, cashCent: 0, status: ""),
                totalEstimateCent: 0,
                committed: false
            )
        notice = try? c.decode(String.self, forKey: .notice)
        updatedAt = (try? c.decode(Int64.self, forKey: .updatedAt)) ?? 0
    }
}

/// `PUT /{month}/cfg` 的 data（整份 cfg 归一后的结果 + 新 summary）。
struct LiveCheckinCfgWriteData: Codable, Sendable {
    var month: String
    var cfg: LiveCheckinCfg
    var summary: LiveCheckinSummary
    var notice: String?
    var updatedAt: Int64

    private enum CodingKeys: String, CodingKey { case month, cfg, summary, notice, updatedAt }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        month = (try? c.decode(String.self, forKey: .month)) ?? ""
        cfg = (try? c.decode(LiveCheckinCfg.self, forKey: .cfg)) ?? LiveCheckinCfg.empty
        summary = (try? c.decode(LiveCheckinSummary.self, forKey: .summary))
            ?? LiveCheckinSummary(
                validDays: 0,
                totalMinutes: 0,
                avgAcu: 0,
                weekly: [],
                pool: LiveCheckinPool(reachedTier: nil, estimateCent: nil, joiners: nil, capped: false),
                diligence: LiveCheckinDiligence(eligible: false, rank: nil, cashCent: 0, status: ""),
                totalEstimateCent: 0,
                committed: false
            )
        notice = try? c.decode(String.self, forKey: .notice)
        updatedAt = (try? c.decode(Int64.self, forKey: .updatedAt)) ?? 0
    }
}

/// `POST /{month}/commit` 的 data（把本月预计收益写进收益账本）。
struct LiveCheckinCommitData: Codable, Sendable {
    var month: String
    var committed: Bool
    /// true = 收益账本里本来就有本月这一笔（幂等去重命中，没有新建条目）
    var alreadyCommitted: Bool
    var entryId: String?
    /// 实际写入的金额（分）
    var amountCent: Int?
    var summary: LiveCheckinSummary
    var notice: String?
    var updatedAt: Int64

    private enum CodingKeys: String, CodingKey {
        case month, committed, alreadyCommitted, entryId, amountCent, summary, notice, updatedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        month = (try? c.decode(String.self, forKey: .month)) ?? ""
        committed = (try? c.decode(Bool.self, forKey: .committed)) ?? false
        alreadyCommitted = (try? c.decode(Bool.self, forKey: .alreadyCommitted)) ?? false
        entryId = try? c.decode(String.self, forKey: .entryId)
        amountCent = try? c.decode(Int.self, forKey: .amountCent)
        summary = (try? c.decode(LiveCheckinSummary.self, forKey: .summary))
            ?? LiveCheckinSummary(
                validDays: 0,
                totalMinutes: 0,
                avgAcu: 0,
                weekly: [],
                pool: LiveCheckinPool(reachedTier: nil, estimateCent: nil, joiners: nil, capped: false),
                diligence: LiveCheckinDiligence(eligible: false, rank: nil, cashCent: 0, status: ""),
                totalEstimateCent: 0,
                committed: false
            )
        notice = try? c.decode(String.self, forKey: .notice)
        updatedAt = (try? c.decode(Int64.self, forKey: .updatedAt)) ?? 0
    }
}

/// `GET /{month}/summary` 的 data。
struct LiveCheckinSummaryData: Codable, Sendable {
    var month: String
    var summary: LiveCheckinSummary
    var notice: String?
    var updatedAt: Int64

    private enum CodingKeys: String, CodingKey { case month, summary, notice, updatedAt }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        month = (try? c.decode(String.self, forKey: .month)) ?? ""
        summary = (try? c.decode(LiveCheckinSummary.self, forKey: .summary))
            ?? LiveCheckinSummary(
                validDays: 0,
                totalMinutes: 0,
                avgAcu: 0,
                weekly: [],
                pool: LiveCheckinPool(reachedTier: nil, estimateCent: nil, joiners: nil, capped: false),
                diligence: LiveCheckinDiligence(eligible: false, rank: nil, cashCent: 0, status: ""),
                totalEstimateCent: 0,
                committed: false
            )
        notice = try? c.decode(String.self, forKey: .notice)
        updatedAt = (try? c.decode(Int64.self, forKey: .updatedAt)) ?? 0
    }
}

// MARK: - 请求体

/// `PUT /{month}/days/{date}` 的请求体：`{min, acu, viewers, note, requestId, updatedAt?}`。
///
/// `requestId` 是幂等键（服务端按它缓存 24h 的首次成功响应）——
/// 重发同一个 requestId 不会写出第二条记录，这也是离线队列重放安全的前提。
struct LiveCheckinDayInput: Encodable, Sendable {
    var min: Int
    var acu: Double
    var viewers: Int
    var note: String
    var requestId: String
    /// 乐观锁版本；nil 就不带这个键（服务端跳过校验）
    var updatedAt: Int64?
}

/// `PUT /{month}/days` 批量请求体里的一项。
struct LiveCheckinBatchItem: Encodable, Sendable {
    var date: String
    var min: Int
    var acu: Double
    var viewers: Int
    var note: String
}

/// `PUT /{month}/days` 批量请求体：`{items:[…], requestId, updatedAt?}`。
struct LiveCheckinBatchInput: Encodable, Sendable {
    var items: [LiveCheckinBatchItem]
    var requestId: String
    var updatedAt: Int64?
}

/// `PUT /{month}/cfg` 的请求体：**整份 cfg 平铺** + `requestId` / `updatedAt`。
///
/// 为什么不用 `{cfg: {...}}` 包裹：服务端两种都吃，但平铺写法下 `requestId` / `updatedAt`
/// 与 cfg 字段在同一层，读起来与契约里的"body = 整份 cfg"一字不差。
/// 服务端 `normalizeCfg` 只挑自己认识的 11 个键，多出来的两个键会被忽略。
struct LiveCheckinCfgInput: Encodable, Sendable {
    var cfg: LiveCheckinCfg
    var requestId: String
    var updatedAt: Int64?

    private enum CodingKeys: String, CodingKey {
        case enabled, minMinute, minAcu, weeklyTiers, myFansTier
        case poolTiers, expectedJoiners, diligenceTiers, minDays, myRank, note
        case requestId, updatedAt
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(cfg.enabled, forKey: .enabled)
        try c.encode(cfg.minMinute, forKey: .minMinute)
        try c.encode(cfg.minAcu, forKey: .minAcu)
        try c.encode(cfg.weeklyTiers, forKey: .weeklyTiers)
        try c.encode(cfg.myFansTier, forKey: .myFansTier)
        try c.encode(cfg.poolTiers, forKey: .poolTiers)
        try c.encodeIfPresent(cfg.expectedJoiners, forKey: .expectedJoiners)
        try c.encode(cfg.diligenceTiers, forKey: .diligenceTiers)
        try c.encode(cfg.minDays, forKey: .minDays)
        try c.encodeIfPresent(cfg.myRank, forKey: .myRank)
        try c.encode(cfg.note, forKey: .note)
        try c.encode(requestId, forKey: .requestId)
        try c.encodeIfPresent(updatedAt, forKey: .updatedAt)
    }
}

/// `POST /{month}/commit` 的请求体（`requestId` 幂等 + 可选乐观锁）。
struct LiveCheckinCommitInput: Encodable, Sendable {
    var requestId: String
    var updatedAt: Int64?
}

// MARK: - 离线写队列（持久化在 UserDefaults）

/// 一条待同步的写操作。`kind` 取值 `day` / `delete` / `cfg`。
///
/// 队列元素**自带 requestId**：重放时带同一个幂等键，
/// 即使上一次其实已经写成功（只是回包丢了），服务端也会原样返回首次结果，不会写两遍。
struct LiveCheckinPendingOp: Codable, Sendable, Identifiable {
    /// 与 `requestId` 同值（Identifiable 用）
    var id: String
    var requestId: String
    var kind: String
    var month: String
    var date: String?
    var min: Int?
    var acu: Double?
    var viewers: Int?
    var note: String?
    var cfg: LiveCheckinCfg?

    private enum CodingKeys: String, CodingKey {
        case id, requestId, kind, month, date, min, acu, viewers, note, cfg
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(String.self, forKey: .id)) ?? ""
        requestId = (try? c.decode(String.self, forKey: .requestId)) ?? id
        kind = (try? c.decode(String.self, forKey: .kind)) ?? LiveCheckinPendingKind.day.rawValue
        month = (try? c.decode(String.self, forKey: .month)) ?? ""
        date = try? c.decode(String.self, forKey: .date)
        min = try? c.decode(Int.self, forKey: .min)
        acu = try? c.decode(Double.self, forKey: .acu)
        viewers = try? c.decode(Int.self, forKey: .viewers)
        note = try? c.decode(String.self, forKey: .note)
        cfg = try? c.decode(LiveCheckinCfg.self, forKey: .cfg)
    }

    init(
        requestId: String,
        kind: LiveCheckinPendingKind,
        month: String,
        date: String? = nil,
        min: Int? = nil,
        acu: Double? = nil,
        viewers: Int? = nil,
        note: String? = nil,
        cfg: LiveCheckinCfg? = nil
    ) {
        self.id = requestId
        self.requestId = requestId
        self.kind = kind.rawValue
        self.month = month
        self.date = date
        self.min = min
        self.acu = acu
        self.viewers = viewers
        self.note = note
        self.cfg = cfg
    }
}

/// 队列元素的种类（`day` 单日写入 / `delete` 删除单日 / `cfg` 配置）。
enum LiveCheckinPendingKind: String, Codable, Sendable {
    case day
    case delete
    case cfg
}

// MARK: - 月份 / 日期的时区口径

/// 打卡的"今天 / 本月"口径：**固定 Asia/Shanghai**。
///
/// 为什么不用设备时区：服务端的月份与日期都是北京时区的自然日
/// （`/api/v1/live-checkin/2026-10`），设备漂到别的时区时，
/// 若用设备日历算"本月"，跨零点前后会打到另一个月，用户会看到"昨天的记录不见了"。
/// 这里与 `RedstoneClock` 同一套做法（公历 + 固定时区），只是时区标识写成 `Asia/Shanghai`。
enum LiveCheckinClock {

    /// 北京时区（拿不到就退回固定偏移，最后才退回设备时区）
    static let timeZone: TimeZone = TimeZone(identifier: "Asia/Shanghai")
        ?? TimeZone(secondsFromGMT: 8 * 3600)
        ?? TimeZone.current

    /// 打卡专用日历（公历 + Asia/Shanghai + 中文）
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        calendar.locale = Locale(identifier: "zh_CN")
        return calendar
    }()

    /// 当前月 `"YYYY-MM"`（按北京时区算）
    static func currentMonth(_ now: Date = Date()) -> String {
        let parts = calendar.dateComponents([.year, .month], from: now)
        return String(format: "%04d-%02d", parts.year ?? 1970, parts.month ?? 1)
    }

    /// 今天 `"YYYY-MM-DD"`（按北京时区算）
    static func todayKey(_ now: Date = Date()) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: now)
        return String(format: "%04d-%02d-%02d", parts.year ?? 1970, parts.month ?? 1, parts.day ?? 1)
    }

    /// `"YYYY-MM"` 是否合法（01~12）。非法月份不拿去拼 URL。
    static func isValidMonth(_ raw: String) -> Bool {
        let parts = raw.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2,
              parts[0].count == 4,
              parts[1].count == 2,
              let year = Int(parts[0]),
              let month = Int(parts[1]),
              year >= 1970,
              (1...12).contains(month) else { return false }
        return true
    }

    /// `"YYYY-MM-DD"` 是否落在该月内
    static func isDate(_ date: String, inMonth month: String) -> Bool {
        return date.count == 10 && date.hasPrefix(month + "-")
    }

    /// 未来日期（`"YYYY-MM-DD"` 字典序即时间序，两个都是定长零填充格式）
    static func isFuture(_ date: String, today: String) -> Bool {
        return date > today
    }

    /// 该月 1 号零点（北京）。月历画格子用。
    static func monthStart(_ month: String) -> Date? {
        let parts = month.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2,
              let year = Int(parts[0]),
              let monthValue = Int(parts[1]),
              (1...12).contains(monthValue) else { return nil }
        var components = DateComponents()
        components.year = year
        components.month = monthValue
        components.day = 1
        components.hour = 0
        components.minute = 0
        components.second = 0
        components.timeZone = timeZone
        return calendar.date(from: components)
    }

    /// 月份加减。用 `Calendar.date(byAdding:)` 而不是手写 `month + offset`：
    /// 跨年（12 月 +1 = 次年 1 月）由日历负责，手写一定会漏。
    static func month(adding offset: Int, to monthKey: String) -> String {
        guard let start = monthStart(monthKey) else { return monthKey }
        // 中午 12 点：任何时区下都不会因零点漂移退到上月
        guard let base = calendar.date(byAdding: .hour, value: 12, to: start),
              let shifted = calendar.date(byAdding: .month, value: offset, to: base) else {
            return monthKey
        }
        let parts = calendar.dateComponents([.year, .month], from: shifted)
        return String(format: "%04d-%02d", parts.year ?? 1970, parts.month ?? 1)
    }

    /// 该月天数（28–31）
    static func dayCount(in month: String) -> Int {
        guard let start = monthStart(month),
              let range = calendar.range(of: .day, in: .month, for: start) else { return 30 }
        return range.count
    }

    /// 该月 1 号在「周一为首列」网格里的列号（周一 = 0 … 周日 = 6）。
    ///
    /// `Calendar.component(.weekday)` 是 1 = 周日 … 7 = 周六，所以要 +5 再 %7 才能把周一挪到 0。
    static func mondayOffset(ofMonth month: String) -> Int {
        guard let start = monthStart(month) else { return 0 }
        let weekday = calendar.component(.weekday, from: start)
        return (weekday + 5) % 7
    }

    /// 拼某一天的 key：`("2026-10", 3)` → `"2026-10-03"`
    static func dayKey(month: String, day: Int) -> String {
        return month + "-" + String(format: "%02d", day)
    }
}

// MARK: - 配置表单的「元 ↔ 分」

/// **只服务于配置表单输入框**的换算。
///
/// 汇总 / 赛道 / 合计的金额一律走 `EarningsMoney.formatCents(_:)`（全工程唯一展示入口）。
/// 这里存在的原因只有一个：cfg 表单里的金额是**可编辑的输入框**，
/// 输入框里要显示人能改的「元」（没有 ¥ 符号、没有千分位），提交时再换回整数分。
enum LiveCheckinMoney {

    /// 分 → 输入框里的元（`12345` → `"123.45"`，`10000` → `"100"`）
    static func yuanText(fromCents cents: Int) -> String {
        let yuan = Double(cents) / 100.0
        if yuan == yuan.rounded() {
            return String(format: "%.0f", yuan)
        }
        return String(format: "%.2f", yuan)
    }

    /// 输入框里的元 → 整数分（四舍五入）。非法输入返回 nil（调用方保留原值并提示）。
    static func cents(fromYuanText text: String) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty == false else { return nil }
        guard let value = Double(trimmed), value.isFinite, value >= 0 else { return nil }
        let cents = (value * 100).rounded()
        guard cents.isFinite, cents >= 0, cents <= Double(Int.max) else { return nil }
        return Int(cents)
    }

    /// 非负整数输入（阈值 / 天数 / 人数这类字段）
    static func int(fromText text: String) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty == false else { return nil }
        guard let value = Int(trimmed), value >= 0 else { return nil }
        return value
    }

    /// 非负小数输入（ACU）
    static func double(fromText text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty == false else { return nil }
        guard let value = Double(trimmed), value.isFinite, value >= 0 else { return nil }
        return value
    }
}

/// 表单里「数字 ↔ 文本」的显示口径（只服务于输入框 / 只读数值展示）。
enum LiveCheckinNumber {

    /// 输入框里的数：去掉多余的 0（`12.00` → `"12"`，`3.50` → `"3.5"`）
    static func inputText(_ value: Double) -> String {
        if value == value.rounded() {
            return String(format: "%.0f", value)
        }
        return String(format: "%.2f", value)
    }

    /// 展示用的数（最多两位小数、不补零）。服务端 `avgAcu` 已经是两位小数口径，
    /// 这里只负责别把 `3.5` 显示成 `3.5000000000000004`。
    static func displayText(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = 2
        formatter.locale = Locale(identifier: "zh_CN")
        return formatter.string(from: NSNumber(value: value)) ?? String(format: "%.2f", value)
    }
}
