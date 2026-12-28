import Foundation

/// **全工程唯一出现域名的地方**（设计文档 §2.1 / §5 数据层）：
/// 除本文件外，`Sources/` 下不允许出现任何协议前缀字面量，也不允许出现裸域名。
/// QA 用 `grep -rn "https://" Sources | grep -v Endpoint.swift` 卡这一条。
///
/// 站点各自的身份（PRD §1.1）：
///   · 红石（待发收益工作台 + 日程 + 攻略）→ `rockBase`
///   · 问卷工作台（列表 / 填答 / 结果）    → `surveyBase`
///   · 光遇简报 + 推送监控                 → `briefBase`
///   · 博客文章                            → `blogBase`
///   · 能见度探针（天气的上游）             → `openMeteoBase`（唯一一个**不是自己家**的站点）
///
/// 为什么把域名和路径拆成两层：域名是"部署事实"（随时可能换域名），路径是"接口契约"（改一次要动后端）。
/// 拆开之后换域名只改 4 行，而 `API` / 各 Store 里全是路径常量的引用。
enum Endpoint {

    // MARK: - 站点根（五个）

    /// 红石站：日程日历 / 规律 / 攻略
    static let rockBase = "https://creator-earnings-tracker.pages.dev"
    /// 问卷站：管理列表 / 公开填答 / 结果看板
    static let surveyBase = "https://wj.skyzyf335.top"
    /// 简报站：今日简报 / 光遇版本 / 推送监控（只读快照，绝不触发 brief 生成）
    static let briefBase = "https://app.skyzyf335.top"
    /// 博客站：文章列表 / 详情
    static let blogBase = "https://skyzyf335.top"

    /// Open-Meteo：**第三方**上游（免费、无密钥），只给 `VisibilityProbe` 读当前能见度用。
    ///
    /// 为什么不经 `/api/app/weather` 透传：那个后端已经上线、源码不在本仓库，
    /// 加字段等于赌它下次部署不会覆盖掉；而能见度只服务画面（雾浓度），
    /// 缺了也只是"画面不动"，不会让天气卡说错话。见 `Shared/Domain/VisibilityProbe.swift`。
    static let openMeteoBase = "https://api.open-meteo.com"

    // MARK: - 路径（本批先定稿命名，批次 2/3/4 直接引用，避免各写一遍拼错）

    /// 红石日程（合并 schedule + rules）
    static let redstonePath = "/api/app/redstone"
    /// 攻略图文流
    static let guidePath = "/api/app/guide"
    /// 攻略图片代理（**返回图片二进制**，`Content-Type` 由上游透传；批次 2 起不再返回 data URL）
    static let guideImagePath = "/api/app/guide/image"
    /// 推送监控状态（只读）
    static let monitorPath = "/api/app/monitor"
    /// 手动检查（有 60s 限频，超了 429）
    static let monitorCheckPath = "/api/app/monitor/check"
    /// 问卷列表
    static let surveysPath = "/api/app/surveys"
    /// 文章列表
    static let feedPath = "/api/app/feed"
    /// 文章详情
    static let articlePath = "/api/app/article"
    /// 今日简报
    static let briefPath = "/api/app/brief"
    /// 天气实况（**属于简报站**：与 `briefPath` 同一台机器、同一份上游缓存）
    ///
    /// 为什么归简报站而不是红石站：简报里的 `weather` / `windText` / `rain` 三处就是从它派生的，
    /// 两者共用一次上游请求。分到别的站根下，迟早会出现"卡片说小雨、简报说晴"的分叉。
    static let weatherPath = "/api/app/weather"
    /// 天气预警（3.19.0）。**独立于 weatherPath**：预警的时效是分钟级，
    /// 塞进 30 分钟的整包缓存等于把「暴雨红色预警」延迟半小时。
    static let alertsPath = "/api/app/alerts"
    /// 分钟级降水（3.19.0）。同样独立：5 分钟一格的预报不能压 30 分钟。
    static let minutelyPath = "/api/app/minutely"
    /// 语音合成（**属于简报站**，与 weather / brief 同一台机器，密钥在服务端）。
    ///
    /// `POST {text, voice}` → `{ok, url, chars}`，`url` 是 24 小时有效的预签名直链，
    /// App 侧直接交给 `AVPlayer`，不落盘（见 `Services/SpeechStore.swift`）。
    /// 归简报站而不另开域名：它读的是同一份服务端密钥，拆到别的站根等于多一套部署。
    static let ttsPath = "/api/app/tts"
    /// 主 App 与桌面小组件共享的「家」坐标（3.17.0 起为**单条记录**）。
    ///
    /// `POST {lat, lon, name}` 由 App 上报，`GET`（**无 query**）由 Widget 读取 ——
    /// 服务端只存一条「当前位置」，两端读同一条，所以**不需要任何设备标识**
    /// （不要用 IDFV：侧载安装下主程序与扩展推导出的值不同，
    /// 详见 `Shared/Domain/HomeCoordinate.swift` 的类型注释）。
    ///
    /// 归简报站（与 `weatherPath` 同一台机器）：它存在的唯一目的就是让天气 / 能见度
    /// 与 App 用同一个坐标，换到别的站根等于把这条因果关系拆散。
    static let homePath = "/api/app/home"
    /// 收益总览（**需要 `ce_auth` 会话**，是 `/api/app/*` 里唯一不给匿名豁免的接口）
    static let earningsPath = "/api/app/earnings"
    /// 追加一笔收益条目（`POST`，同样**需要 `ce_auth`**）。
    ///
    /// 三个只有这个接口才有的行为（`EarningsStore.addEntry` 全部要接住）：
    /// · 请求体是 `EarningsEntryInput`（`title`/`type`、`amount`/`amountCents`、`date`/`time` 双写）；
    /// · `paid` 由服务端 `buildNewEntry` 决定（新记的恒为待发），请求体里**没有**这个字段；
    /// · 并发写冲突返回 **409 + `retry: true`**（服务端乐观锁），不是普通的参数错误。
    static let earningsEntryPath = "/api/app/earnings/entry"
    /// 云控更新：最新版本元数据（`GET`，**匿名可读**，`Cache-Control: public, max-age=60`）。
    ///
    /// 成功时 `latest` 是一个版本对象；站点**一次都没发布过**时 `latest` 是 `null`
    /// —— 那是"没有更新"，**不是**错误（App 侧据此不弹任何东西）。
    /// 失败时是统一信封 `{ok:false, error:{code,message}}`，传输层看不出来，由 `UpdateStore` 判。
    static let appVersionPath = "/api/app/version"
    /// 云控远程配置（热更通道，3.9.0）：`GET` **匿名可读**（`Cache-Control: public, max-age=60`），
    /// `POST` 与发布接口同一套鉴权（`x-release-token` / `ce_auth` 会话）。
    ///
    /// `appVersionPath` 管"要不要弹更新"，这里管"运行时可调的展示配置"：
    /// 公告横幅 / 强更门槛（minBuild）/ 安装引导页地址。换这些不用重新发版 ——
    /// 这正是热更通道存在的意义。App 侧唯一消费者是 `RemoteConfigStore`。
    static let appConfigPath = "/api/app/config"
    /// 安装引导页（**静态页**，`app.skyzyf335.top/install/`）。
    ///
    /// 只有一个用处：唤起全能签失败（设备上没装那个 App）时的回退落点 ——
    /// 那页讲三件事：没有全能签怎么装、复制 ipa 直链、在「网页打开」里粘贴直链。
    /// 它是页面不是接口，所以**没有** `/api/` 前缀。
    static let installGuidePath = "/install/"

    /// 新建一个活动（`POST`，同样**需要 `ce_auth`**）。
    ///
    /// 为什么需要它：服务端的账本是两层结构（活动 → 条目），entry 的 `activityId` 必填。
    /// 没有这个接口时 App 只能在网页端建好活动再回来记账 —— 手机上就断了一环。
    ///
    /// 三个只有这个接口才有的行为（`EarningsStore.addActivity` 全部要接住）：
    /// · 请求体是 `{name, platform}` 两个字符串（平台不是独立实体，跟着活动走）；
    /// · 服务端用与网页端 `addActivity` 相同的读-改-写 + CAS 乐观锁写回，
    ///   **同平台重名 → 409 +「该平台下已有同名活动」**（这个 409 不可重试，是业务规则）；
    /// · 成功后活动列表会因为 `unshift` 而变长，`summary.activityCount / platformCount` 也跟着变
    ///   —— 所以 App 不本地拼接，直接重拉一次总览。
    static let earningsActivityPath = "/api/app/earnings/activity"

    // MARK: - 追光计划瓜分计算（`/api/zg/*`，T11）
    //
    // 与收益工作台同站（`rockBase`）：服务端 Functions 同在工程 `site/functions/api/zg/`，
    // 读接口公开只读，写接口（忽略话题 / 确认合并 / 计算）由服务端 admin 校验。
    static let zgBase = rockBase
    static let zgResultPath = "/api/zg/result"
    static let zgTopicsPath = "/api/zg/topics"
    static let zgMergePath = "/api/zg/merge"
    static let zgRulesPath = "/api/zg/rules"
    static let zgCleanReportPath = "/api/zg/clean-report"
    static let zgCalcPath = "/api/zg/calc"
    static let zgTopicIgnorePath = "/api/zg/topics/ignore"
    static let zgMergeConfirmPath = "/api/zg/merge/confirm"

    // MARK: - AI 聊天（`/api/ai/*`）
    //
    // 六个端点全部归**简报站**（`briefBase` = `app.skyzyf335.top`）：AI 那一套与简报同一个
    // Pages 项目、同一个 KV 绑定、同一个部署 —— 拆到别的站根就是多一套部署与一份密钥。
    //
    // 全部要求 `x-ai-token`（唯一持有者是 `Services/AIKeychain.swift`）。
    // 注意它**不是** `x-release-token`：那个能传包、能删版本（管理权限），
    // 绝对不能进 App；AI token 只有"问一句答一句 + 读自己的历史"这一档窄权限。

    /// 模型清单 + auto 判据回显 + 今日配额（`GET`）
    static let aiModelsPath = "/api/ai/models"

    /// 流式聊天（`POST`，响应是 **SSE**：`data: {"delta":"光遇"}` … 末帧 `data: {"done":true,…}`）。
    ///
    /// 客户端不能走 `data(for:)`（它要等整个响应结束才返回，逐字上屏就没了），
    /// 必须 `URLSession.bytes(for:)` + `bytes.lines`。见 `AIChatStore.performStream`。
    static let aiChatPath = "/api/ai/chat"

    /// 历史会话列表（`GET`，游标分页 `?cursor=`）
    static let aiConversationsPath = "/api/ai/conversations"

    /// 单个会话：`GET ?id=` 读详情（会话 + 全部消息），`DELETE ?id=` 删掉。
    ///
    /// 读写同一条路径、只靠 HTTP 方法区分（服务端 `conversation.js` 就是按方法分发的）。
    /// 这里坚持"一个路径一个常量"，不为了命名好看拆成两条 —— 拆了一定会有一次只改一半。
    static let aiConversationPath = "/api/ai/conversation"

    /// 穿搭建议（`POST`，非流式）。
    ///
    /// 服务端按「坐标 + 日期」缓存 6 小时（`ai:outfit:<lat>,<lon>:<yyyyMMdd>`），
    /// 所以同一个地方同一天问两次只花一次上游的钱。
    static let aiOutfitPath = "/api/ai/outfit"

    // MARK: - 5.1.2 · 天气预警推送 / 联网能力（R2 / R4a）
    //
    // 三条路径全部归简报站（`briefBase`）：与 `alerts` / `tts` / `ai/*` 是同一个
    // Pages 项目、同一份 KV 绑定、同一次部署。域名仍然只在上面「站点根」那一节出现，
    // 下面只写路径 —— 换域名时依旧只改 4 行。

    /// 天气预警推送配置（`GET` 匿名只读 / `POST` 用 `x-ai-token`，架构 §3.4）。
    ///
    /// 网页 `settings.js` 与 App 本端点是**两个写入口、一个真相源**：都读写
    /// KV `alert_push_config`。本文件只负责给出地址，不关心谁在写。
    static let alertPushConfigPath = "/api/app/alert-push-config"

    /// 天气预警差异检测 / Bark 推送（cron-job.org 第三个任务，`GET`）。
    ///
    /// 归 `/api/push/*`：`_middleware.js` 对这一族直接放行，cron 请求不带任何请求头。
    /// `?dry=1` 是只读预演（不推 Bark、不写去重 KV），需登录态。
    static let alertPushRunPath = "/api/push/weather-alert"

    /// 联网能力状态的查询地址。
    ///
    /// **刻意不新开端点**：能力状态随 `GET /api/ai/models` 响应的
    /// `capabilities.webSearch` 一段下发（架构 §1.5.1 / §3.4），旧响应缺该段即「不可用」。
    /// 这里给的是语义化别名，值必须与 `aiModelsPath` 逐字相同 —— 另写一条字符串
    /// 迟早会让「能力查询」与「模型清单」读到两份不同的部署事实。
    static let aiSearchConfigPath = aiModelsPath

    /// 预警数据源的完整地址（诊断区固定显示这一行，Q7 / AC1-5）。
    ///
    /// 「接口 + 最近结果 + 时刻」里的接口只认这一个拼接：预警不设第二上游。
    /// 放在 `Endpoint` 里是因为 `briefBase` 这个域名只允许在本文件出现。
    static var alertsEndpointText: String {
        return briefBase + alertsPath
    }

    // MARK: - 快手开播打卡（`/api/v1/live-checkin/*`）
    //
    // 与收益工作台**同站**（`rockBase`）：服务端 Functions 在 `site/functions/api/v1/live-checkin/`，
    // 读写的是同一份 `EARNINGS_KV`，鉴权也是同一套 `ce_auth` 会话（凭证由 `EarningsAuth` 持有）。
    // 换域名时这里一个字都不用改（只改上面「站点根」那 4 行）。
    //
    // 路径形状：月份是路径段（`/2026-10`），日期是再下一段（`/2026-10/days/2026-10-03`），
    // 每个动态段都过 `escapedPathComponent` —— 边界不猜（一个带 `/` 的脏参数会静默打到别的接口上）。

    /// 打卡接口前缀
    static let liveCheckinPath = "/api/v1/live-checkin"

    /// 月视图：`GET /{YYYY-MM}`
    static func liveCheckinMonthPath(_ month: String) -> String {
        return liveCheckinPath + "/" + escapedPathComponent(month)
    }

    /// 单日写入 / 删除：`PUT` / `DELETE /{YYYY-MM}/days/{date}`
    static func liveCheckinDayPath(_ month: String, _ date: String) -> String {
        return liveCheckinMonthPath(month) + "/days/" + escapedPathComponent(date)
    }

    /// 批量写入：`PUT /{YYYY-MM}/days`
    static func liveCheckinDaysPath(_ month: String) -> String {
        return liveCheckinMonthPath(month) + "/days"
    }

    /// 保存整份配置：`PUT /{YYYY-MM}/cfg`
    static func liveCheckinCfgPath(_ month: String) -> String {
        return liveCheckinMonthPath(month) + "/cfg"
    }

    /// 只要汇总：`GET /{YYYY-MM}/summary`
    static func liveCheckinSummaryPath(_ month: String) -> String {
        return liveCheckinMonthPath(month) + "/summary"
    }

    /// 写入收益账本：`POST /{YYYY-MM}/commit`
    static func liveCheckinCommitPath(_ month: String) -> String {
        return liveCheckinMonthPath(month) + "/commit"
    }

    /// 导出 CSV：`GET /{YYYY-MM}/export.csv`（**需要 `ce_auth`**，所以 App 内是带 Cookie 下载后分享）
    static func liveCheckinExportPath(_ month: String) -> String {
        return liveCheckinMonthPath(month) + "/export.csv"
    }

    // MARK: - 活动日历（`/api/app/calendar` 读 + `/api/v1/calendar/*` 写）
    //
    // 与收益工作台**同站**（`rockBase`）：服务端 Functions 在 `site/functions/api/v1/calendar/`
    // 与 `site/functions/api/app/calendar.js`，读的是同一份 `EARNINGS_KV`，
    // 写接口的鉴权也是同一套 `ce_auth` 会话（凭证由 `EarningsAuth` 持有）。
    // 域名仍然只在本文件的「站点根」那一节出现 —— 换域名时这里一个字都不用改。

    /// 活动日历只读月查询（公开，匿名可读）：`GET ?month=YYYY-MM`
    static let activityCalendarPath = "/api/app/calendar"

    /// 活动日历写 / 管理接口前缀（**需要 `ce_auth`**，统一信封 `{ok,data,error}`）
    ///
    /// 路径形状：`/import`、`/batches`、`/batches/{id}`、`/batches/{id}/confirm`、
    /// `/events`、`/events/{id}` —— 动态段由 `API.activityV1Subpath(_:)` 统一转义。
    static let activityV1Path = "/api/v1/calendar"

    // MARK: - 构造

    /// 统一的 URL 构造入口。`query` 为空时不写 `queryItems`，
    /// 否则 `URLComponents` 会给出一个带 `?` 尾巴的 URL（某些服务端会因此 400）。
    static func url(base: String, path: String, query: [URLQueryItem] = []) -> URL? {
        guard var components = URLComponents(string: base + path) else { return nil }
        if !query.isEmpty {
            components.queryItems = query
        }
        return components.url
    }

    /// 问卷详情的路径（`id` 拼在路径里，不是 query）。
    /// 转义一次：问卷 id 目前是短随机串，但边界不猜 —— 一个带 `/` 的 id 会静默打到别的接口上。
    static func surveyDetailPath(id: String) -> String {
        return surveysPath + "/" + escapedPathComponent(id)
    }

    /// 问卷结果
    static func surveyResultPath(id: String) -> String {
        return surveysPath + "/" + escapedPathComponent(id) + "/result"
    }

    // MARK: - 问卷站的其余接口（批次 3：登录 / 公开填答 / 发布截止）

    /// 管理登录：`POST {password}` → 200 + `Set-Cookie: qw_auth=…`
    ///
    /// **凭证只能从响应头拿**：JSON 里只有 `{"ok":true}`，没有 token。
    static let authLoginPath = "/api/auth/login"
    /// 会话校验（30 天有效期内也可能失效，进工作台前查一次）
    static let authStatusPath = "/api/auth/status"
    /// 登出（失败也无所谓，本地清 Keychain 即可）
    static let authLogoutPath = "/api/auth/logout"

    /// 公开填答题面（**无需 Cookie**：survey 站中间件对 `/(public|submit)$` 白名单放行）
    static func surveyPublicPath(id: String) -> String {
        return "/api/surveys/" + escapedPathComponent(id) + "/public"
    }

    /// 公开提交答卷（无需 Cookie）
    static func surveySubmitPath(id: String) -> String {
        return "/api/surveys/" + escapedPathComponent(id) + "/submit"
    }

    /// 发布 / 截止（需要 Cookie，body 是 `{"action":"publish"|"close"}`）
    static func surveyActionsPath(id: String) -> String {
        return "/api/surveys/" + escapedPathComponent(id) + "/actions"
    }

    /// 单个路径段的百分号转义（`/` 之类的脏字符会静默打到别的接口上，边界不猜）。
    ///
    /// 从 `private` 放开到 `internal`（活动日历 T5）：`API.activityV1Subpath(_:)` 也要拼
    /// `batches/{batchId}` / `events/{eventId}` 这类动态段，而「转义只写一份」比「各拼一份」
    /// 重要 —— 两处实现迟早会有一处漏转义。
    static func escapedPathComponent(_ raw: String) -> String {
        return raw.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? raw
    }
}
