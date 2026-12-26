import SwiftUI

/// 设置页「天光测试」分组：一行入口打开天光测试台控制台。
///
/// 观察单例而不是环境对象：设置页本身是 sheet，`AppearanceSection` / `AccountSection`
/// 已用过同一套（模态呈现不保证继承环境对象）。
struct SkyRoomDebugSection: View {

    @ObservedObject private var store = SkyRoomDebugStore.shared
    @State private var showsConsole: Bool = false

    init() {}

    var body: some View {
        VStack(spacing: 8) {
            GlassListRow(
                icon: "sun.max",
                title: "天光测试台",
                detail: store.summary
            ) {
                showsConsole = true
            }

            Text("测试天光页在任意时刻 / 天色 / 天气 / 月相 / 能见度下的显示，可一键恢复默认；只在内存生效，重启 App 自动失效。")
                .font(Typography.captionXS)
                .foregroundStyle(Theme.textTertiary)
                .lineSpacing(Typography.lineSpacing(fontSize: 11, multiple: 1.5))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
        }
        .sheet(isPresented: $showsConsole) {
            SkyRoomDebugConsoleView(onClose: {
                showsConsole = false
            })
        }
    }
}
