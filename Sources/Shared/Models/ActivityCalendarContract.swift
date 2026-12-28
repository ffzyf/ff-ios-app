// AUTO-GENERATED from shared/activity-calendar-contract.json — DO NOT EDIT (node shared/gen-activity-calendar-contract.mjs)
import Foundation

/// 活动类型封闭枚举（契约 types；枚举外一律归 event，见 core.inferType）。
enum ActivityType: String, CaseIterable, Codable {
    case candle, heart, spark, season, event
}

/// 活动日历契约常量（由 shared/gen-activity-calendar-contract.mjs 生成，禁止手改）。
enum ActivityCalendarContract {
    static let version = 1
    static let project = "activity_calendar"
    static let prefix = "/api/v1/calendar"
    static let readPath = "/api/app/calendar"
    static let apiVersion = 1
    static let timezone = "Asia/Shanghai"
    static let cacheControl = "public, max-age=60, s-maxage=300"
    static let modelEnvKey = "ACTIVITY_AI_MODEL"
    static let types: [String] = ["candle", "heart", "spark", "season", "event"]
    static let typeLabels: [String: String] = ["candle": "蜡烛", "heart": "爱心", "spark": "星火", "season": "季节", "event": "其他"]
    static let typeIconKeys: [String: String] = ["candle": "candle", "heart": "heart", "spark": "spark", "season": "season", "event": "event"]
    static let iconAssets: [String: String] = ["ios": "ic_activity_{key}", "web": "assets/activity/{key}.svg"]
    static let typePriority: [String] = ["heart", "candle", "spark", "season", "event"]
    static let batchStatuses: [String] = ["draft", "confirmed", "discarded"]
    static let errorCodes: [String] = ["UNAUTHORIZED", "BAD_REQUEST", "NOT_FOUND", "CONFLICT", "TOO_LARGE", "AI_UNAVAILABLE", "AI_FAILED", "INTERNAL"]
    static let httpStatus: [String: Int] = ["UNAUTHORIZED": 401, "BAD_REQUEST": 400, "NOT_FOUND": 404, "CONFLICT": 409, "TOO_LARGE": 413, "AI_UNAVAILABLE": 503, "AI_FAILED": 502, "INTERNAL": 500]
    static let readErrorCodes: [String] = ["bad_request", "method_not_allowed", "kv_unavailable", "internal"]
    static let writeEnvelopeKeys: [String] = ["ok", "data", "error"]
    static let errorKeys: [String] = ["code", "message", "current"]
    static let readResponseKeys: [String] = ["ok", "apiVersion", "serverTime", "updated", "source", "range", "items", "warning"]
    static let rangeKeys: [String] = ["from", "to"]
    static let eventKeys: [String] = ["id", "type", "title", "startDate", "endDate", "allDay", "startTime", "endTime", "multiplier", "season", "needsReview", "reviewReason", "note", "source", "createdAt", "updatedAt"]
    static let sourceKeys: [String] = ["batchId", "title", "publishDate", "excerpt", "url"]
    static let batchKeys: [String] = ["batchId", "status", "model", "publishDate", "sourceTitle", "sourceUrl", "rawText", "items", "warnings", "createdAt", "updatedAt", "calendarUpdatedAt"]
    static let batchSummaryKeys: [String] = ["batchId", "status", "model", "publishDate", "sourceTitle", "count", "needsReviewCount", "createdAt", "updatedAt"]
    static let importRequestKeys: [String] = ["requestId", "rawText", "publishDate", "sourceTitle", "sourceUrl"]
    static let confirmRequestKeys: [String] = ["requestId", "updatedAt", "items"]
    static let eventWriteRequestKeys: [String] = ["requestId", "updatedAt", "event"]
    static let importResponseKeys: [String] = ["batch", "warnings", "calendarUpdatedAt"]
    static let confirmResponseKeys: [String] = ["batchId", "status", "applied", "calendarUpdatedAt"]
    static let appliedKeys: [String] = ["created", "updated"]
    static let eventWriteResponseKeys: [String] = ["id", "event", "calendarUpdatedAt"]
    static let deleteResponseKeys: [String] = ["id", "deleted", "calendarUpdatedAt"]
    static let models: [String] = ["deepseek-chat", "deepseek-flash"]
    static let reviewReasons: [String] = ["结束日期未给出", "类型未识别", "跨度异常", "结束早于开始", "维护时刻未给出", "跨年推断", "周期性刷新需人工确认"]
    static let kvEventsKey = "cal_events_v1"
    static let kvBatchesKey = "cal_batches_v1"
    static let kvBatchPrefix = "cal_batch:"
    static let kvReqPrefix = "cal_req:"

    static let idPrefix = "ac_"
    static let idLength = 16
    static let idAlgorithm = "djb2-base36"

    enum Limits {
        static let rawTextMax = 12000
        static let itemsMax = 100
        static let batchListMax = 20
        static let batchTtlDays = 30
        static let requestIdMaxLen = 128
        static let requestIdTtlSeconds = 86400
        static let titleMax = 60
        static let noteMax = 200
        static let excerptMax = 120
        static let maxSpanDays = 120
        static let yearLookbackDays = 180
        static let aiTimeoutMs = 25000
        static let maxIconsPerCell = 2
        static let weekStartsOn = 1
    }

    enum WriteErrorCode: String, CaseIterable {
        case unauthorized = "UNAUTHORIZED"
        case badRequest = "BAD_REQUEST"
        case notFound = "NOT_FOUND"
        case conflict = "CONFLICT"
        case tooLarge = "TOO_LARGE"
        case aiUnavailable = "AI_UNAVAILABLE"
        case aiFailed = "AI_FAILED"
        case internalError = "INTERNAL"
    }
}
