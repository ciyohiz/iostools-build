import SwiftUI

enum EinkToolMode: String, CaseIterable, Identifiable {
    case moink
    case eslTag
    case gu440

    var id: String { rawValue }

    var title: String {
        switch self {
        case .moink: return "墨印相框"
        case .eslTag: return "DA14585"
        case .gu440: return "NFC价签"
        }
    }

    var icon: String {
        switch self {
        case .moink: return "photo.on.rectangle.angled"
        case .eslTag: return "tag"
        case .gu440: return "dot.radiowaves.left.and.right"
        }
    }
}

/// 「墨屏」总入口：墨印 MoInk、DA14585 蓝牙价签与 NFC 价签工具。
struct EinkHubView: View {

    @StateObject private var moink = MoInkStore()
    @StateObject private var eslTag = ESLTagClient()
    @AppStorage("eink.mode") private var modeRaw = EinkToolMode.moink.rawValue

    private var mode: EinkToolMode {
        EinkToolMode(rawValue: modeRaw) ?? .moink
    }

    var body: some View {
        VStack(spacing: 0) {
            modeBar
            Divider().opacity(0.35)

            if mode == .moink {
                MoInkRootView(store: moink)
            } else if mode == .eslTag {
                ESLTagView(tag: eslTag)
            } else {
                GU440TagView()
            }
        }
        .background(Theme.page.ignoresSafeArea())
    }

    private var modeBar: some View {
        HStack(spacing: 3) {
            ForEach(EinkToolMode.allCases) { item in
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        modeRaw = item.rawValue
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: item.icon)
                            .font(.system(size: 12, weight: .semibold))
                        Text(item.title)
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                    }
                    .foregroundColor(mode == item ? .white : Theme.accent)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(mode == item ? Theme.accent : Color.clear)
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Theme.accent.opacity(0.08))
        )
        .padding(.horizontal, 18)
        .padding(.top, 8)
        .padding(.bottom, 9)
    }
}
