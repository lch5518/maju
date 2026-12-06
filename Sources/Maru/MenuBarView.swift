import MaruCore
import SwiftUI

/// 메뉴 막대 창: 시작/정지, 범위, 방향, 최근 자막.
struct MenuBarView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("마루").font(.headline)
                Spacer()
                StartStopButton(compact: true)
            }
            ScopeCard(showsAll: false)
            HStack(spacing: 10) {
                ModePicker()
                DecisionToggle()
            }
            DirectionPicker()
            if let latest = model.session.store.latest {
                Divider()
                CaptionRow(caption: latest, translationSize: 17, sourceSize: 12)
                    .lineLimit(4)
            }
            if let error = model.session.errorMessage {
                Text(error).font(.caption).foregroundStyle(.orange)
            }
            Divider()
            HStack {
                Button("메인 창") {
                    openWindow(id: WindowID.main)
                    NSApp.activate()
                }
                Button("자막 창") { openWindow(id: WindowID.captions) }
                SettingsLink { Text("설정…") }
                Spacer()
                Button("종료") { NSApp.terminate(nil) }
            }
            .buttonStyle(.borderless)
        }
        .padding(14)
        .frame(width: 380)
    }
}
