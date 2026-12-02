import SonglineCore
import SonglineState
import SwiftUI

/// 设置窗口（⌘, 或菜单「Songline → 设置…」）。
public struct SettingsView: View {
    @Bindable var model: SonglineAppModel

    public init(model: SonglineAppModel) { self.model = model }

    public var body: some View {
        Form {
            Section {
                Picker("识别时", selection: $model.yieldMode) {
                    ForEach(YieldMode.allCases) { mode in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(mode.title)
                            Text(mode.detail).font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 3)
                        .tag(mode)
                    }
                }
                .pickerStyle(.radioGroup)
            } footer: {
                Text("识别歌词时会占满显卡，所以电脑会卡。改了马上生效，正在识别的也一样。")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
    }
}

extension YieldMode {
    var title: String {
        switch self {
        case .auto: "不打扰我，离开电脑后全速（推荐）"
        case .always: "一直不打扰"
        case .off: "一直全速"
        }
    }

    var detail: String {
        switch self {
        case .auto: "你在用电脑时放慢识别，电脑不卡；离开电脑 2 分钟后全速。"
        case .always: "电脑一直不卡，但识别一直慢一半左右。"
        case .off: "识别最快，但识别时电脑会卡。"
        }
    }
}
