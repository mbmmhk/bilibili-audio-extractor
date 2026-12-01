import AppKit
import SonglineBackend
import SwiftUI

/// 首次启动：步骤清单（准备环境 → 下载语音模型 → 启动识别服务），出错时给出说明和重试。
struct OnboardingView: View {
    var backend: BackendRuntime
    var retry: () -> Void

    private enum Step: Int, CaseIterable {
        case environment, model, service

        var title: String {
            switch self {
            case .environment: "准备 Python 环境"
            case .model: "下载语音识别模型"
            case .service: "启动识别服务"
            }
        }
    }

    /// 当前在第几步；从安装说明里判断是在装环境还是下模型。
    private var current: Step {
        switch backend.state {
        case let .installing(step, _): step.contains("模型") ? .model : .environment
        default: .service
        }
    }

    private var failed: Bool { if case .failed = backend.state { true } else { false } }
    private var firstRun: Bool { if case .installing = backend.state { true } else { false } }

    var body: some View {
        ZStack {
            LinearGradient(colors: [Theme.accent.opacity(0.18), Theme.canvas, Theme.canvas], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
            VStack(spacing: 28) {
                ZStack {
                    RoundedRectangle(cornerRadius: 26, style: .continuous)
                        .fill(LinearGradient(colors: [Color(red: 0.98, green: 0.47, blue: 0.52), Color(red: 0.86, green: 0.24, blue: 0.42)],
                                             startPoint: .top, endPoint: .bottom))
                        .frame(width: 96, height: 96)
                        .shadow(color: Theme.accent.opacity(0.4), radius: 22, y: 10)
                    Image(systemName: "waveform").font(.system(size: 42, weight: .semibold)).foregroundStyle(.white)
                        .symbolEffect(.variableColor.iterative, isActive: !failed)
                }
                VStack(spacing: 8) {
                    Text(firstRun ? "欢迎使用 Songline" : "Songline").font(.system(size: 30, weight: .bold))
                    Text(firstRun ? "第一次打开需要准备一下，只需要一次。" : "正在启动…")
                        .foregroundStyle(.secondary)
                }
                if firstRun || failed { checklist } else { ProgressView().controlSize(.small) }
                if case let .failed(message, detail) = backend.state { failure(message: message, detail: detail) }
            }
            .frame(maxWidth: 460)
            .padding(48)
        }
        .animation(Theme.Motion.standard, value: backend.state)
    }

    private var checklist: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Step.allCases, id: \.self) { step in
                HStack(alignment: .top, spacing: 12) {
                    icon(for: step).frame(width: 22, height: 22)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(step.title)
                            .font(.system(size: 14, weight: step == current ? .semibold : .regular))
                            .foregroundStyle(step.rawValue > current.rawValue ? .secondary : .primary)
                        if step == current, case let .installing(detail, progress) = backend.state {
                            if let progress {
                                ProgressView(value: progress).tint(Theme.accent)
                            } else {
                                ProgressView().progressViewStyle(.linear).tint(Theme.accent)
                            }
                            Text(detail).font(.system(size: 12)).foregroundStyle(.secondary).monospacedDigit()
                        }
                    }
                }
            }
        }
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.background.opacity(0.7)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.separator))
    }

    @ViewBuilder private func icon(for step: Step) -> some View {
        if step.rawValue < current.rawValue {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).font(.system(size: 18))
        } else if step == current {
            if failed {
                Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.red).font(.system(size: 18))
            } else {
                ProgressView().controlSize(.small)
            }
        } else {
            Image(systemName: "circle").foregroundStyle(.tertiary).font(.system(size: 18))
        }
    }

    private func failure(message: String, detail: String) -> some View {
        VStack(spacing: 14) {
            Text(message).multilineTextAlignment(.center).foregroundStyle(.red)
            HStack {
                Button("重试", action: retry).buttonStyle(PrimaryButtonStyle())
                Button("查看日志") { NSWorkspace.shared.open(backend.paths.log) }.buttonStyle(SecondaryButtonStyle())
            }
            DisclosureGroup("技术细节") {
                ScrollView {
                    Text(detail).font(.system(size: 11).monospaced()).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 140)
            }
            .font(.system(size: 12))
        }
    }
}
