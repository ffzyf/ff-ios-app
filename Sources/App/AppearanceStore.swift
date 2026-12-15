import SwiftUI
import UIKit

/// 外观偏好的唯一状态源（PRD §3.6：跟随系统 / 始终浅色 / 始终深色）。
///
/// 为什么是 `ObservableObject` 单例而不是在 View 里直接写 `@AppStorage`：
/// 1. `@AppStorage` 是 `DynamicProperty`，只有装进 `View` 才会随值变化刷新 ——
///    塞进 `ObservableObject` 里也不会发 `objectWillChange`。而外观要"立即整屏生效"，
///    必须让 App 级视图重新求值 `preferredColorScheme`；
/// 2. 需要**跨文件、跨层级**同时被两处读：`FFWangApp`（决定窗口外观）与设置页（决定选中态）。
///    单例 + `@StateObject` / `@ObservedObject` 是最省代码且不会出现"两份状态不同步"的写法。
///
/// 落盘仍然是 `UserDefaults`（键名 `appearance`，存 `AppearanceMode.rawValue`），
/// 与 `@AppStorage("appearance")` 完全等价 —— 换成 `@AppStorage` 只是少写两行，
/// 代价是外观开关点了不生效，不能接受。
final class AppearanceStore: ObservableObject {

    /// 全 App 唯一实例
    static let shared = AppearanceStore()

    /// `@AppStorage` 用的同一个键名。改这里等于让所有老用户回到"跟随系统"，不要随手改。
    static let storageKey = "appearance"

    /// 配色主题的持久化键（与深浅分开存：两者是正交的，一套主题 × 三种深浅都要能组合）
    static let themeStorageKey = "app.theme.id"

    /// 一次性迁移标记：桌面上残留的备用图标是否已恢复为主图标。
    /// 只写一次、永不清除 —— `setAlternateIconName(nil)` 每次调用都会弹系统确认框。
    static let iconMigrationKey = "app.icon.migratedToPrimary"

    /// 真正参与 `objectWillChange` 的存储（对外只暴露 `mode`）
    @Published private var stored: AppearanceMode

    /// 当前配色主题的 id（`Theme.Palette.id`）。改它会立刻换肤。
    @Published private(set) var themeId: String

    private let defaults: UserDefaults

    /// 当前外观三态
    var mode: AppearanceMode {
        get { stored }
        set {
            // 同值赋值不发通知：设置页点同一项时会连带触发一次整窗重解析，白费
            guard newValue != stored else { return }
            stored = newValue
            defaults.set(newValue.rawValue, forKey: Self.storageKey)
        }
    }

    /// 直接喂给 `preferredColorScheme`。`nil` = 跟随系统。
    var scheme: ColorScheme? {
        return stored.scheme
    }

    /// 当前配色（只读，给设置页画选中态）
    var theme: Theme.Palette {
        return Theme.Palette.with(id: themeId)
    }

    /// 换配色。
    ///
    /// 只做三件事：写 `Theme.active`（全局 token 立刻改读新值）、落盘、发通知让 `RootView`
    /// 换 `.id` 重建子树。**不重建窗口** —— 深浅模式由 `preferredColorScheme` 单独管，
    /// 两者互不干扰，可以「暮紫 + 始终浅色」这样任意组合。
    ///
    /// **桌面图标不受本方法影响**：图标始终使用主图标（`AppIcon.appiconset` 已配好
    /// light / dark / tinted 三种 luminosity 变体），随系统深浅自动切换。
    /// 备用图标是静态 PNG，原生不支持深浅外观变体；用户已放弃"换肤联动彩色桌面图标"，
    /// 因此这里不再调用 `setAlternateIconName`。老用户残留的备用图标由
    /// `migrateToPrimaryIconIfNeeded()` 在 scene 首次 active 时一次性恢复。
    func selectTheme(_ id: String) {
        guard id != themeId else { return }
        themeId = id
        Theme.active = Theme.Palette.with(id: id)
        defaults.set(id, forKey: Self.themeStorageKey)
    }

    /// 一次性迁移：把老用户桌面残留的静态备用图标恢复成主图标。
    ///
    /// 为什么需要：iOS 会记住用户上次选中的备用图标并跨冷启动保持。老用户桌面一直停在
    /// 深色底备用图标上，不会随系统深浅变化；只有主动 `setAlternateIconName(nil)` 才能
    /// 换回支持深浅变体的主图标。但该调用每次都会弹系统确认框，所以用 UserDefaults 标记
    /// 保证**最多一次**。
    ///
    /// 为什么标 `@MainActor`：`UIApplication.shared.alternateIconName` 的读取与
    /// `setAlternateIconName(_:)` 都是主线程 API；由 App 的 `.task(id: scenePhase)` 在
    /// scene 进入 `.active` 时 `await` 调用（此时还能读到真实的 alternateIconName）。
    @MainActor
    func migrateToPrimaryIconIfNeeded() {
        // 迁移标记已写过（无论上次成功失败）→ 直接返回，绝不再弹窗。
        guard !defaults.bool(forKey: Self.iconMigrationKey) else { return }

        // 模拟器 / 不支持备用图标的环境静默降级：写标记后退出，避免每次启动都走一遍。
        guard UIApplication.shared.supportsAlternateIcons else {
            defaults.set(true, forKey: Self.iconMigrationKey)
            return
        }

        // 只有当前桌面确实是备用图标才需要恢复；本来就是主图标的用户不该被打扰。
        guard UIApplication.shared.alternateIconName != nil else {
            defaults.set(true, forKey: Self.iconMigrationKey)
            return
        }

        // 先写标记做重入保护：`.task(id: scenePhase)` 每次回前台都会跑，
        // 若 completion 延迟回调，第二次进来会再弹一次系统确认框。
        defaults.set(true, forKey: Self.iconMigrationKey)
        // 捕获 defaults 而非 self：completion 可能不在主线程，UserDefaults 本身线程安全，
        // 且这样不会把 @MainActor 的实例带进非隔离的回调里。
        let store = defaults
        UIApplication.shared.setAlternateIconName(nil) { error in
            if let error {
                #if DEBUG
                print("[AppearanceStore] restore primary icon failed: \(error.localizedDescription)")
                #else
                _ = error  // Release 下避免 "error 未使用" 编译警告
                #endif
            }
            // completion 里再写一次（幂等）：把"已尝试过、不再重试"无论成功失败都落定。
            store.set(true, forKey: AppearanceStore.iconMigrationKey)
        }
    }

    /// 默认 `UserDefaults.standard`；测试或预览可注入独立 suite
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let raw = defaults.string(forKey: Self.storageKey) ?? AppearanceMode.system.rawValue
        // 存值损坏（手改 plist / 老版本枚举名变了）→ 回落到"跟随系统"，绝不让 App 起不来
        self.stored = AppearanceMode(rawValue: raw) ?? .system

        // 配色：5.7.0 redesign 后，从未主动选过主题的（含老用户与全新安装）走新默认暮金；
        // 主动选过的照常读回自己的选择 —— 绝不擅自覆盖用户偏好。
        let savedTheme = defaults.string(forKey: Self.themeStorageKey) ?? Theme.Palette.dusk.id
        self.themeId = Theme.Palette.with(id: savedTheme).id
        // 启动即生效：不等设置页被打开，首帧就是用户上次选的那套
        Theme.active = Theme.Palette.with(id: savedTheme)

        // 这里刻意不碰任何图标 API：桌面图标始终使用主图标，随系统深浅自动切换，
        // 与主题色无关。且 App.init() 阶段读 UIApplication.shared.alternateIconName
        // 拿到的可能不是真实桌面状态，恢复动作放到 scene 首次 active 后由
        // migrateToPrimaryIconIfNeeded() 执行（一次性，标记见 iconMigrationKey）。
    }
}
