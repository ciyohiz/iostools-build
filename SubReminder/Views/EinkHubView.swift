import SwiftUI

enum EinkToolMode: String, CaseIterable, Identifiable {
    case moink
    case eslTag
    case gu440
    case tl8250
    case rfCc1101

    var id: String { rawValue }

    var title: String {
        switch self {
        case .moink: return "黑印"
        case .eslTag: return "蓝牙价签"
        case .gu440: return "NFC价签"
        case .tl8250: return "8250价签"
        case .rfCc1101: return "射频"
        }
    }

    var icon: String {
        switch self {
        case .moink: return "photo.on.rectangle.angled"
        case .eslTag: return "tag"
        case .gu440: return "dot.radiowaves.left.and.right"
        case .tl8250: return "qrcode"
        case .rfCc1101: return "antenna.radiowaves.left.and.right"
        }
    }
}

/// 「墨屏」总入口：墨印 MoInk、DA14585 蓝牙价签、NFC 价签与 TLSR8250 8250价签工具。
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
            } else if mode == .gu440 {
                GU440TagView()
            } else if mode == .rfCc1101 {
                RFCC1101View()
            } else {
                TLSR8250TagView()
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
                    HStack(spacing: 3) {
                        Image(systemName: item.icon)
                            .font(.system(size: 11, weight: .semibold))
                        Text(item.title)
                            .font(.system(size: 11.5, weight: .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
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
