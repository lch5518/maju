import MaruCore
import SwiftUI

/// 메뉴 막대 창: 시작/정지, 방향, 범위와 그것을 정하는 선택, 최근 자막.
struct MenuBarView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 10) {
                Text("마루")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Theme.text)
                SessionStateView(showsLevel: false)
                Spacer(minLength: 0)
            }
            if model.isDemo || model.showsSampleNotice {
                Label(model.isDemo ? SampleNotice.demoText : SampleNotice.sampleText, systemImage: "theatermasks")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.demoText)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Theme.demoSurface, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            StartStopButton(size: .large, fullWidth: true)
            DirectionChoice(stretch: true, height: 30)

            VStack(alignment: .leading, spacing: 8) {
                ScopeSummary(showsLegendButton: false)
                HStack(spacing: 12) {
                    ModePicker()
                    DecisionToggle()
                }
            }
            .padding(10)
            .background(Theme.scopeTint(model.scope).opacity(0.08),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Theme.scopeTint(model.scope).opacity(0.35)))

            if let latest = model.session.store.latest {
                CaptionRow(caption: latest, translationSize: 18, sourceSize: 13, translationLineLimit: 4)
                    .padding(.vertical, 2)
            }
            if let error = model.errorMessage {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Rectangle().fill(Theme.separator).frame(height: 1)
            HStack(spacing: 14) {
                Button("메인 창") {
                    openWindow(id: WindowID.main)
                    NSApp.activate()
                }
                OverlayToggle()
                SettingsLink { Text("설정…") }
                Spacer()
                Button("종료") { NSApp.terminate(nil) }
            }
            .buttonStyle(.borderless)
            .font(.system(size: 13))
        }
        .padding(14)
        .frame(width: 380)
    }
}
