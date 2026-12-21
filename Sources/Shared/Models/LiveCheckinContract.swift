// AUTO-GENERATED from shared/live-checkin-contract.json — DO NOT EDIT (node shared/gen-live-checkin-contract.mjs)
import Foundation

enum LiveCheckinContract {
    static let version = 1
    static let prefix = "/api/v1/live-checkin"
    static let noticeNoActivity = "本月暂无活动"
    static let errorCodes: [String] = ["UNAUTHORIZED", "INVALID_ARGUMENT", "MONTH_NOT_FOUND", "CONFIG_MISSING", "CONFLICT", "RATE_LIMITED", "INTERNAL"]
    static let summaryKeys: [String] = ["validDays", "totalMinutes", "avgAcu", "weekly", "pool", "diligence", "totalEstimateCent", "committed"]
    static let weeklyKeys: [String] = ["weekStart", "weekEnd", "validDays", "cashCent", "nextTierGap"]
    static let poolKeys: [String] = ["reachedTier", "estimateCent", "joiners", "capped"]
    static let diligenceKeys: [String] = ["eligible", "rank", "cashCent", "status"]
    static let dayKeys: [String] = ["min", "acu", "viewers", "note", "valid"]
    static let cfgKeys: [String] = ["enabled", "minMinute", "minAcu", "weeklyTiers", "myFansTier", "poolTiers", "expectedJoiners", "diligenceTiers", "minDays", "myRank", "note"]
    static let fansTiers: [String] = ["<1w", ">1w", ">1w新"]
    static let diligenceStatuses: [String] = ["pending", "awarded", "ineligible", "unmatched"]

    enum ErrorCode: String {
        case unauthorized = "UNAUTHORIZED"
        case invalidArgument = "INVALID_ARGUMENT"
        case monthNotFound = "MONTH_NOT_FOUND"
        case configMissing = "CONFIG_MISSING"
        case conflict = "CONFLICT"
        case rateLimited = "RATE_LIMITED"
        case internalError = "INTERNAL"
    }

    enum DiligenceStatus: String {
        case pending = "pending"
        case awarded = "awarded"
        case ineligible = "ineligible"
        case unmatched = "unmatched"
    }
}
