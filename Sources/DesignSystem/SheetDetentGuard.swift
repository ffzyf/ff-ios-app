import SwiftUI
import UIKit

/// iOS 18+ SwiftUI sheet 的 detent 兜底修复（FB17115890）。
///
/// 背景：`.presentationDetents([.height(...)])` 在关闭后快速重开、或同一 `.sheet` 切换内容时，
/// 系统偶尔会忽略自定义高度、弹成 `.large` 全屏（时好时坏、无规律）。
/// Apple 论坛 FB17115890 / Stack Overflow 77033853（`.sheet(item:)` 直接换 item 丢 detents）
/// 与 79360585（快速开关偶发）记录的都是这件事。
///
/// 调用方（`RockCalendarView` / `ActivityCalendarView`）用系统 `.sheet(item:)` 呈现
/// （**不再自写 presented / dismissing 状态机** —— 那套排队状态在快速连点时会被
/// 绑定写回与 `onDismiss` 的回调顺序卡死，导致弹层再也弹不出来），根级 detents 由
/// `RockSheetContent` / `ActivitySheetContent` 按当前内容统一挂、并用 `.id` 重建内容。
/// 于是「iOS 18 丢 detent」只剩这里一层兜底：内容出现后**多次**复查
/// `UISheetPresentationController`（0.1s / 0.6s，另加 `didMove(toParent:)` 补排），
/// **只有在系统真的退化成只有 `.large` 时**才用 UIKit 把自定义高度补回去。
/// 正常情况（detents 已被 SwiftUI 正确应用）一行不改 —— 这层是兜底，不是主路径。
///
/// 用法（只用于「自定义高度 detent」的 sheet，不要挂在 `.large` 的 sheet 上）：
/// ```swift
/// ScrollView { ... }
///     .background { SheetDetentGuard(height: 320) }
/// ```
/// `.background` 不参与布局，所以不会把 ScrollView 的内容高度算进去。
struct SheetDetentGuard: UIViewControllerRepresentable {

    /// 期望的 sheet 高度（pt，与 `.presentationDetents([.height(...)])` 同一个值）
    let height: CGFloat

    // MARK: - UIViewControllerRepresentable

    /// 注意：`GuardController` 不能声明成 `private` —— `makeUIViewController` 是协议要求的
    /// internal 方法，返回类型不能比它更私密（Swift 的可访问性检查会报
    /// "method must be declared private because its result uses a private type"）。
    /// 嵌在 `SheetDetentGuard` 内部已经把它圈在本组件的命名空间里，外部不会误用。
    func makeUIViewController(context: Context) -> GuardController {
        let controller = GuardController()
        controller.sync(height: height)
        return controller
    }

    func updateUIViewController(_ uiViewController: GuardController, context: Context) {
        // 高度可能随数据变化（当天场次 / 活动条数变了）：同步过去，必要时再补一次
        uiViewController.sync(height: height)
    }

    // MARK: - 兜底控制器

    /// 只做一件事的宿主控制器：找到自己所在的 `UISheetPresentationController`，
    /// 发现它退化成「只剩 `.large`」时把自定义高度补回去。
    final class GuardController: UIViewController {

        /// 期望高度（由 `SheetDetentGuard` 同步进来）
        private(set) var height: CGFloat = 0

        /// 是否已经为当前高度排过检查（避免 `viewDidAppear` + `updateUIViewController`
        /// 双触发时重复调度同一轮检查）
        private var hasScheduledCheck = false
        /// 上一次排检查时的高度：高度真的变了才允许再排一次
        private var scheduledHeight: CGFloat = 0

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            // 无条件排多次复查（见 `scheduleMultiCheck`）
            scheduleMultiCheck()
        }

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            // 被挂进 SwiftUI 的宿主链 / 被摘下时各排一次：挂上的那一刻 sheet 控制器才可见，
            // 摘下（parent == nil）时排的检查会因为找不到宿主而直接返回，无副作用
            if parent != nil {
                scheduleMultiCheck()
            }
        }

        /// 同步期望高度（`updateUIViewController` 调用）。
        /// 高度变化时允许重新排一次检查：`ActivityDaySheet` 删掉一条活动后高度会变。
        func sync(height newHeight: CGFloat) {
            guard newHeight > 0 else { return }
            guard abs(newHeight - height) > 0.5 else { return }
            height = newHeight
            scheduleCheckIfNeeded()
        }

        /// 排一次延迟检查：等 0.1s 让 SwiftUI 先把自己的 detents 应用上去，
        /// 再去读 `detents` 判断系统有没有丢掉它。
        private func scheduleCheckIfNeeded() {
            guard height > 0 else { return }
            if hasScheduledCheck && abs(scheduledHeight - height) < 0.5 { return }
            hasScheduledCheck = true
            scheduledHeight = height
            scheduleRepair(after: 0.1)
        }

        /// 无条件排**两次**复查（`viewDidAppear` / `didMove(toParent:)` 用）：
        /// 0.1s 那次可能太早 —— 宿主 sheet 控制器还没就位（`hostSheetController()` 返回 nil）
        /// 或 SwiftUI 尚未把 detents 应用上去；0.6s 那次补上。
        /// `repairIfDegraded()` 幂等（修好后再查时 detents 已不是 `.large`，直接跳过），多查无害。
        private func scheduleMultiCheck() {
            guard height > 0 else { return }
            hasScheduledCheck = true
            scheduledHeight = height
            scheduleRepair(after: 0.1)
            scheduleRepair(after: 0.6)
        }

        /// 延迟排队一次「退化检查」。主队列 + `[weak self]`，不持有控制器。
        private func scheduleRepair(after delay: TimeInterval) {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.repairIfDegraded()
            }
        }

        /// 找自己所在的 sheet 控制器：从 self 沿 `parent` 链向上找，
        /// 三个来源逐个试（sheet 控制器本身就是呈现者 / presentationController / 另一个呈现者）。
        private func hostSheetController() -> UISheetPresentationController? {
            var current: UIViewController? = self
            while let controller = current {
                if let sheet = controller.sheetPresentationController { return sheet }
                if let sheet = controller.presentationController as? UISheetPresentationController { return sheet }
                if let sheet = controller.presentingViewController?.sheetPresentationController { return sheet }
                current = controller.parent
            }
            return nil
        }

        /// 只在「系统退化」时动手。
        ///
        /// 判定：`detents.count == 1 && detents[0].identifier == .large`。
        /// SwiftUI 正常应用 `.height(h)` 时，`detents` 里是它自己生成的自定义 detent
        /// （identifier 不是 `.large`），所以这条判定不会误伤正常 sheet。
        /// 找不到宿主控制器（已经 dismiss 掉）时直接返回，不崩。
        private func repairIfDegraded() {
            guard height > 0, let sheet = hostSheetController() else { return }
            guard sheet.detents.count == 1, sheet.detents[0].identifier == .large else { return }

            let identifier = UISheetPresentationController.Detent.Identifier("sky.sheetDetentGuard")
            let detent = UISheetPresentationController.Detent.custom(identifier: identifier) { [weak self] context in
                // 夹在系统给的最大高度内（横屏 / iPad 上 maximumDetentValue 会更小）
                min(self?.height ?? 0, context.maximumDetentValue)
            }
            sheet.detents = [detent]
            sheet.selectedDetentIdentifier = identifier
            // 与 SwiftUI 的 `.presentationDragIndicator(.visible)` 视觉一致
            sheet.prefersGrabberVisible = true
        }
    }
}
