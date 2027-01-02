import SwiftUI

/// 「工具」主页面：计算器、网络（Ping / 局域网扫描）等通用小工具入口。
struct ToolsHubView: View {

    private let networkTint = Color(red: 0.15, green: 0.62, blue: 0.56)

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("工具")
                            .font(.system(size: 26, weight: .bold, design: .rounded))
                        Text("计算器 · 网络检测")
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                    }
                    .padding(.horizontal, 4)
                    .padding(.bottom, 2)

                    NavigationLink(destination: CalculatorView()) {
                        toolCard(icon: "plus.forwardslash.minus",
                                 tint: Theme.accent,
                                 title: "计算器",
                                 subtitle: "四则运算 · 括号 · 百分比")
                    }
                    .buttonStyle(PlainButtonStyle())

                    NavigationLink(destination: NetworkToolView()) {
                        toolCard(icon: "wifi",
                                 tint: networkTint,
                                 title: "网络",
                                 subtitle: "Ping 主机 · 扫描局域网设备")
                    }
                    .buttonStyle(PlainButtonStyle())
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 90)
            }
            .background(Theme.page.ignoresSafeArea())
            .navigationBarHidden(true)
        }
        .navigationViewStyle(StackNavigationViewStyle())
    }

    private func toolCard(icon: String,
                          tint: Color,
                          title: String,
                          subtitle: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 20, weight: .semibold))
                .foregroundColor(.white)
                .frame(width: 46, height: 46)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(tint)
                )

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(.primary)
                Text(subtitle)
                    .font(.system(size: 12.5))
                    .foregroundColor(.secondary)
            }

            Spacer(minLength: 4)

            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(Color(UIColor.tertiaryLabel))
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Theme.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Theme.hairline, lineWidth: 0.6)
        )
    }
}
