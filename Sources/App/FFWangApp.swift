import SwiftUI

/// App 入口。
///
/// 采用 SwiftUI 生命周期（`App` + `WindowGroup`），**没有** UIApplicationDelegate / SceneDelegate，
/// 因此 Info.plist 里也不写 `UIApplicationSceneManifest`（写了反而可能让 SwiftUI 找不到 scene）。
///
/// 外观（批次 1 改动，PRD §3.4 第 4 条）：
/// V2 这里写死了 `.preferredColorScheme(.dark)`，并且 `Info.plist` 里还有
/// `UIUserInterfaceStyle = Dark` —— 两条一起把整个 App 的 trait 钉在深色上，
/// 设置里的三态开关会"点了没反应且编译器不报错"。现在：
///   · 写死的 `.dark` 换成 `AppearanceStore.shared.scheme`（`ColorScheme?`，nil = 跟随系统）；
///   · `Info.plist` 里那两条 key 已删除（见 Resources/Info.plist）；
///   · 根视图外面套 `ThemeScope`，把"生效后的外观"翻译成数值 token（光斑半径/强度）往下传。
///
/// 为什么 `preferredColorScheme` 挂在根视图而不是每个页面：
/// 它是窗口级偏好，值一变，整棵树用新的 trait **重新解析动态色**（不重建视图树，Tab 选中、
/// 滚动位置、已加载分页全部保留）。绝对不能用 `.id(appearance)` 强制重建 ——
/// 那会把 5 个常驻页面销毁，等于每次切外观都"重启一次 App"。
@main
struct FFWangApp: App {
    /// 全局唯一的只读数据容器，向下用 environmentObject 注入。
    @StateObject private var model: AppModel
    /// 外观三态的唯一状态源。用 `@StateObject` 包住单例，是为了让 App 的 body 订阅它的变化。
    @StateObject private var appearance: AppearanceStore
    /// 红石日程与规律（批次 2）。放在 App 层而不是页面里：概览卡与红石日历都要用，
    /// 页面级持有会导致"切一次 Tab 重建一次 Store、缓存白存"。
    @StateObject private var rock: RockStore
    /// 攻略流（批次 2）。单独一个 Store：它的生命周期与日历不同（二级入口、24h 缓存）
    @StateObject private var rockGuide: RockGuideStore
    /// 推送监控（批次 4）。放在 App 层：监控页、简报页底部那一行、「更多」行的状态字都要读它
    @StateObject private var monitor: MonitorStore
    /// 云控更新（3.8.0）。放在 App 层只有一个理由：**更新弹层要挂在 `RootView()` 外面**
    /// （见 `body` 里的注释），而它跟 `RootView` 一样由 App 持有最自然 ——
    /// 监控页那一行与冷启动检查读的是同一个单例，不需要走环境对象。
    @StateObject private var update: UpdateStore
    /// 场景阶段：实时活动**只在 `.active` 期间**评估（PRD §5.4 硬规则 + 决策 3）
    @Environment(\.scenePhase) private var scenePhase

    init() {
        // 协议缓存必须在第一个请求之前配好：靠服务端 ETag 白拿 304，App 侧不手写 If-None-Match。
        ImageCache.configure()
        // 本地通知的「前台可见」代理（5.6.2 BugFix）：
        // 不引 UIApplicationDelegateAdaptor —— 本项目是纯 SwiftUI 生命周期（见文件头注释），
        // 一个全局单例代理足以覆盖「设置页测试通知」与「AlertStore 天气预警」两条链路，
        // 且不必碰 Info.plist / scene 配置。必须在任何通知投递之前挂好：
        // App.init() 先于 RootView 的 .task 与用户点击执行，不会漏掉任何一条通知。
        NotificationCenterDelegate.install()
        _model = StateObject(wrappedValue: AppModel())
        _appearance = StateObject(wrappedValue: AppearanceStore.shared)
        _rock = StateObject(wrappedValue: RockStore())
        _rockGuide = StateObject(wrappedValue: RockGuideStore())
        _monitor = StateObject(wrappedValue: MonitorStore.shared)
        _update = StateObject(wrappedValue: UpdateStore.shared)
    }

    var body: some Scene {
        WindowGroup {
            // HIG 迭代（L2）：最外层套 HIGChromeScope，只注入 higChrome 基准值并在
            // scenePhase 变化时复位。窗口内所有 .task / 绑定 / sheet 逐字不动。
            // 为让 diff 只显示新增行，下方既有作用域保持原缩进（Swift 不要求缩进对齐）。
            HIGChromeScope {
            // 注入顺序有讲究：ThemeScope 必须在 preferredColorScheme 的子树里才拿得到"生效后"的外观；
            // LayoutMetricsScope 必须在 ThemeScope **内部** —— 它不是要靠外观，而是"越靠近 RootView
            // 越能保证量到的就是 RootView 真正拿到的容器尺寸"。反过来套（Scope 在外）也能量，
            // 但一旦将来 ThemeScope 自身引入 padding 就会量偏，所以按"由外到内 = 由粗到细"排列。
            ThemeScope {
                LayoutMetricsScope {
                    RootView()
                        // 更新弹层挂在 `LayoutMetricsScope` **内部**、`RootView()` **外面**
                        // （设计文档 §5 T7 的 iPhone 回归风险点）：
                        // · 不进 `RootView` 的 body → 不动它那两条 `.transaction { $0.animation = nil }`，
                        //   也不动 B3 的条件渲染；
                        // · 在 `LayoutMetricsScope` 内部 → 弹层里读得到 `@Environment(\.layoutMetrics)`，
                        //   与页面里同一套宽/窄判定。
                        //
                        // 用 `.sheet(item:)` 而不是 `.sheet(isPresented:)`：内容闭包拿到的是
                        // **非可选**的 `AppRelease`，弹层里不需要再判空，也就没有"空弹层"这种中间态。
                        .sheet(item: $update.presentedRelease) { release in
                            UpdateSheet(release: release)
                        }
                }
            }
            .environmentObject(model)
            .environmentObject(rock)
            .environmentObject(rockGuide)
            .environmentObject(monitor)
            .preferredColorScheme(appearance.scheme)
            // 桌面图标一次性迁移（5.7.x BugFix）：老用户桌面被旧版切成了静态备用图标，
            // 切系统深浅时图标不变。这里在 scene 首次进入 .active 时恢复成主图标。
            //
            // 为什么放这里而不是 App.init()：
            // · init() 阶段 UIApplication.shared.alternateIconName 可能读不到真实桌面状态，
            //   scene active 后系统已完成交接，读到的值才可靠；
            // · 恢复动作会弹系统确认框，必须在窗口已可见时调用才稳妥；
            // · 复用下面的 scenePhase 信号是本项目既有写法；方法内部有一次性标记 +
            //   supportsAlternateIcons 保护，之后每次回前台重跑只是两次布尔判断，不会重复弹窗。
            // 必须用 await：.task 闭包是非隔离的 @Sendable async，而迁移方法是 @MainActor。
            .task(id: scenePhase) {
                guard scenePhase == .active else { return }
                await appearance.migrateToPrimaryIconIfNeeded()
            }
            // 实时活动的前台循环（PRD §5.4 硬规则「仅前台」）：
            // · scenePhase == .active → 这个 task 开始跑，协调器每 60 秒评估一次
            //   （进窗口就启动 / 落地换文案 / 到点结束）；
            // · scenePhase 变化 → `.task(id:)` 取消旧任务 → 协调器的 defer 收尾，
            //   把仍在跑的活动按 `endAt` 交给系统移除（R19 保险，不依赖进程存活）。
            //
            // 排期数组每次 tick 现取（`rock.allLoadedDays`），不把它钉在闭包里 ——
            // 否则用户翻月 / 下拉刷新之后，活动判定用的还是启动那一刻的数据。
            .task(id: scenePhase) {
                guard scenePhase == .active else { return }
                await LiveActivityCoordinator.shared.monitorForeground {
                    rock.allLoadedDays
                }
            }
            // 天光实时活动（第二个实时活动）：同样挂在 scenePhase 上。
            // 两个 `.task(id: scenePhase)` 是允许的 —— 同一个 id 的两个 task 各自独立
            // 启动、各自独立取消，这正是 SwiftUI 给"一个信号多个消费者"的写法；
            // 天光不吃排期数据（日出日落在 `SunClock` 里现算），所以连闭包参数都没有。
            .task(id: scenePhase) {
                guard scenePhase == .active else { return }
                await DaylightActivityCoordinator.shared.monitorForeground()
            }
            // 天气（3.18.0）：每次回到前台都拉一次「当地此刻」的天气。
            // 内部有 60 秒防抖（`refreshOnForeground`）—— 切出去回条消息再回来
            // 不该再打一次接口，那是白烧高德配额；而真正隔了几分钟再打开，
            // 用户看到的一定是新数据（缓存窗 30 分钟只约束"不刷新时"的重复调用）。
            //
            // 3.26.0 在拉天气**之前**先补一次定位：人可能是在后台这段时间里换了城市，
            // 只刷天气会让"新坐标"和"旧城市"错过彼此 —— 先定位、再由
            // `didUpdateLocations` 里那条距离判定强制重取，顺序才对。
            //
            // 为什么这里有 `await`：`.task` 的闭包是非隔离的 `@Sendable async`，
            // 而 `refreshIfNeeded()` / `refreshOnForeground()` 都在 `@MainActor` 的
            // `LocationStore` / `WeatherStore` 上 —— 由编译器插一次 hop（见 `RootView` 里
            // 那段同样的注释）。它内部有 60 秒冷却，所以这一行在频繁切前台时几乎零成本。
            .task(id: scenePhase) {
                guard scenePhase == .active else { return }
                await LocationStore.shared.refreshIfNeeded()
                await WeatherStore.shared.refreshOnForeground()
            }
            // 天气预警 + 分钟降水（3.19.0）：与天气同一个 scenePhase 信号，但各自 10 分钟闸门。
            //
            // 为什么不合并进上一个 task：天气要「每次打开都新」（60 秒防抖），
            // 预警要「10 分钟内别重复问」（额度与通知去重都依赖这个窗口）。
            // 两个闸门塞进一个 task 只会互相迁就，最后两个都不对。
            //
            // 退到非 active 时必须显式 `stopPolling()`：`.task(id:)` 取消的是**这个闭包**，
            // 闭包里 `startPolling()` 起的那个 `Task` 是独立生命周期的，不显式停就会一直空转
            // （iOS 会挂起进程，但真机上切出去接个电话再回来，那几分钟是白耗电）。
            .task(id: scenePhase) {
                guard scenePhase == .active else {
                    AlertStore.shared.stopPolling()
                    MinutelyStore.shared.stopPolling()
                    // 远程通知的轮询 Task 也是独立生命周期，必须显式停 ——
                    // 不靠 .task(id:) 的取消（见上方 AlertStore 那段同样的注释）。
                    RemoteNotificationStore.shared.stopPolling()
                    return
                }
                await AlertStore.shared.refresh(force: false)
                await MinutelyStore.shared.refresh(force: false)
                // 远程通知：与上面两条链路共用同一个 scenePhase 信号，但闸门各自独立
                // （60s vs 预警 10min；它不订阅 RemoteConfigStore 的 1h 闸门）。
                // force=true：回前台 / 冷启动立刻拉一次，不等内部 60s 闸门。
                await RemoteNotificationStore.shared.refreshAndDeliver(force: true)
                AlertStore.shared.startPolling()
                MinutelyStore.shared.startPolling()
                RemoteNotificationStore.shared.startPolling()
                // 通知点击时 open 可能早于 scene 就绪而失败；回前台补一次（R5 兜底）。
                await RemoteNotificationStore.shared.flushPendingRoute()
            }
            // 远程配置（3.9.0）：挂在云控更新**之前**的第四个同 id task ——
            // 配置（minBuild / installGuideURL）是更新判定的输入，先到先备好。
            // 1 小时闸门在 `refreshIfNeeded()` 内部；失败静默、不清空旧值。
            .task(id: scenePhase) {
                guard scenePhase == .active else { return }
                await RemoteConfigStore.shared.refreshIfNeeded()
            }
            // 云控更新（3.8.0）：同样挂在 scenePhase 上，第三个同 id 的 task
            // （与上面两个各自独立启动、独立取消，这是 SwiftUI 给"一个信号多个消费者"的写法）。
            //
            // **不要**每次回前台都真发请求 —— `checkIfNeeded()` 内部有 6 小时闸门，
            // 一天最多 4 次；它同时保证"有新版本"的弹层不会反复弹出来烦人。
            // 冷启动这一次会在里面延后 3 秒，避开首屏那批并发请求。
            .task(id: scenePhase) {
                guard scenePhase == .active else { return }
                await UpdateStore.shared.checkIfNeeded()
            }
            } // HIGChromeScope（最外层，仅注入 higChrome；上面的 task 全部原样留在 content 内）
        }
    }
}
