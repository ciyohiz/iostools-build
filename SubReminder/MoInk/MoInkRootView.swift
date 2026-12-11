import SwiftUI

enum MoInkTheme {
    static let paper = Color(UIColor.systemGroupedBackground)
    static let card = Color(UIColor.secondarySystemGroupedBackground)
    static let ink = Color(UIColor.label)
    static let muted = Color(UIColor.secondaryLabel)
    static let accent = Color(red: 0.88, green: 0.45, blue: 0.20)
    static let line = Color(UIColor.separator)
}

enum MoInkSection: String, CaseIterable, Identifiable {
    case device
    case calendar
    case editor
    case settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .device: return "设备"
        case .calendar: return "日历"
        case .editor: return "编辑"
        case .settings: return "设置"
        }
    }

    var icon: String {
        switch self {
        case .device: return "square.grid.2x2"
        case .calendar: return "calendar"
        case .editor: return "photo"
        case .settings: return "gearshape"
        }
    }
}

/// 墨印 MoInk 在「墨屏」页里的主面板。
/// 保留原有五个功能区，但改成页内胶囊导航，避免与工具箱底部标签栏叠两层。
struct MoInkRootView: View {

    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject var store: MoInkStore
    @StateObject private var location = MoInkLocationController()
    @State private var section: MoInkSection = .device

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                sectionBar
                Divider().opacity(0.35)
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(MoInkTheme.paper.ignoresSafeArea())
            .navigationBarHidden(true)
        }
        .navigationViewStyle(StackNavigationViewStyle())
        .accentColor(MoInkTheme.accent)
        .onAppear { store.refresh() }
        .onDisappear {
            if store.ble.isScanning { store.ble.stopScan() }
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active { store.refresh() }
        }
    }

    // MARK: - 功能区切换

    private var sectionBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(MoInkSection.allCases) { item in
                    Button {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            section = item
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: item.icon)
                                .font(.system(size: 11, weight: .semibold))
                            Text(item.title)
                                .font(.system(size: 12.5, weight: .semibold))
                        }
                        .foregroundColor(section == item ? Color(UIColor.systemBackground) : MoInkTheme.ink)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 7)
                        .background(
                            Capsule().fill(section == item ? Color(UIColor.label) : MoInkTheme.card)
                        )
                        .overlay(
                            Capsule().stroke(section == item ? Color.clear : MoInkTheme.line,
                                             lineWidth: 0.8)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 9)
        }
    }

    @ViewBuilder
    private var content: some View {
        switch section {
        case .device:
            MoInkDeviceView()
                .environmentObject(store)
        case .calendar:
            MoInkCalendarView()
                .environmentObject(store)
                .environmentObject(location)
        case .editor:
            MoInkEditorView()
                .environmentObject(store)
        case .settings:
            MoInkSettingsView()
                .environmentObject(store)
        }
    }
}
