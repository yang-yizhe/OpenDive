import Combine
import SwiftUI

@MainActor
final class VoiceModelDownloadViewModel: ObservableObject {
    @Published var statuses: [VoiceModelStatus]
    @Published var progress: VoiceDownloadProgress?
    @Published var isDownloading = false
    @Published var phaseText = "检查模型缓存…"
    @Published var overallFraction = 0.0
    @Published var errorMessage: String?
    @Published var selectedMirror: ModelMirror {
        didSet { settings.modelMirror = selectedMirror }
    }
    @Published var customMirrorBaseURL: String {
        didSet { settings.customMirrorBaseURL = customMirrorBaseURL }
    }

    let downloader: VoiceModelDownloader
    let settings: SettingsStore
    var onModelsChanged: (@MainActor () -> Void)?

    init(
        downloader: VoiceModelDownloader,
        settings: SettingsStore,
        onModelsChanged: (@MainActor () -> Void)? = nil
    ) {
        self.downloader = downloader
        self.settings = settings
        self.onModelsChanged = onModelsChanged
        self.selectedMirror = settings.modelMirror
        self.customMirrorBaseURL = settings.customMirrorBaseURL
        self.statuses = VoiceModelKind.allCases.map {
            VoiceModelStatus(kind: $0, isCached: false)
        }
    }

    var allCached: Bool {
        statuses.allSatisfy(\.isCached)
    }

    var totalSizeMB: Int {
        VoiceModelKind.allCases.reduce(0) { $0 + $1.approxSizeMB }
    }

    func refresh() async {
        statuses = await downloader.statuses()
        if allCached {
            overallFraction = 1
            phaseText = "全部模型已就绪"
        } else if !isDownloading {
            phaseText = "还需下载 \(statuses.filter { !$0.isCached }.count) 个模型"
        }
        onModelsChanged?()
    }

    func startDownload() {
        guard !isDownloading else { return }
        isDownloading = true
        errorMessage = nil
        phaseText = "准备下载…"
        let sources = VoiceDownloadSources(
            mirror: selectedMirror,
            customMirrorBaseURL: customMirrorBaseURL
        )
        let downloader = self.downloader
        let progressHandler: @Sendable (VoiceDownloadProgress) -> Void = { [weak self] update in
            Task { @MainActor in
                self?.apply(update)
            }
        }
        Task {
            do {
                try await downloader.downloadAll(
                    sources: sources,
                    progress: progressHandler
                )
                await refresh()
            } catch is CancellationError {
                phaseText = "下载已取消"
                await refresh()
            } catch {
                errorMessage = error.localizedDescription
                phaseText = "下载中断，可点击继续下载"
                await refresh()
            }
            isDownloading = false
        }
    }

    private func apply(_ update: VoiceDownloadProgress) {
        guard isDownloading || update.overallFraction >= 1 else { return }
        progress = update
        phaseText = update.phase
        overallFraction = update.overallFraction
        if update.modelFraction >= 1,
           let index = statuses.firstIndex(where: { $0.kind == update.model })
        {
            statuses[index] = VoiceModelStatus(kind: update.model, isCached: true)
        }
    }
}

struct VoiceModelDownloadView: View {
    @ObservedObject var viewModel: VoiceModelDownloadViewModel
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            sourcePicker
            modelList
            progressSection
            footer
        }
        .padding(24)
        .frame(width: 660, height: 590)
        .background(OpenDiveTheme.windowBackground)
        .task {
            await viewModel.refresh()
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            OpenDiveLogo(size: 42)
            VStack(alignment: .leading, spacing: 3) {
                Text("语音模型下载")
                    .font(.system(size: 21, weight: .bold, design: .rounded))
                Text("端侧运行，仅首次下载约 \(viewModel.totalSizeMB) MB；支持断点续传与 SHA256 校验。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            StatusPill(
                text: viewModel.allCached ? "已就绪" : "待下载",
                color: viewModel.allCached ? OpenDiveTheme.success : OpenDiveTheme.warning
            )
        }
    }

    private var sourcePicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("下载源")
                    .font(.system(size: 12, weight: .medium))
                Picker("下载源", selection: $viewModel.selectedMirror) {
                    ForEach(ModelMirror.allCases) { mirror in
                        Text(mirror.displayName).tag(mirror)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(maxWidth: 260, alignment: .leading)
                Spacer()
                Text("ModelScope 未托管 FluidAudio 权重，已改用 HF-Mirror / 自定义 HF 兼容源。")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .lineLimit(2)
                    .frame(maxWidth: 230, alignment: .trailing)
            }
            if viewModel.selectedMirror == .custom {
                TextField("https://your-hf-mirror.example.com", text: $viewModel.customMirrorBaseURL)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12, design: .monospaced))
            }
        }
        .openDiveCard(padding: 12)
    }

    private var modelList: some View {
        VStack(spacing: 8) {
            ForEach(viewModel.statuses) { status in
                modelRow(status)
            }
        }
    }

    private func modelRow(_ status: VoiceModelStatus) -> some View {
        let activeProgress = viewModel.progress?.model == status.kind
            ? viewModel.progress?.modelFraction
            : nil
        return HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(OpenDiveTheme.accent.opacity(0.11))
                Image(systemName: status.kind.symbolName)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(OpenDiveTheme.accent)
            }
            .frame(width: 36, height: 36)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 7) {
                    Text(status.kind.title)
                        .font(.system(size: 13, weight: .semibold))
                    Text("约 \(status.kind.approxSizeMB) MB")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                }
                Text(status.kind.detail)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                if let fraction = activeProgress, !status.isCached {
                    ProgressView(value: fraction)
                        .progressViewStyle(.linear)
                        .tint(OpenDiveTheme.accent)
                        .frame(height: 4)
                }
            }
            Spacer(minLength: 8)
            if status.isCached {
                Label("已就绪", systemImage: "checkmark.circle.fill")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(OpenDiveTheme.success)
            } else if let fraction = activeProgress {
                Text("\(Int((fraction * 100).rounded()))%")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(OpenDiveTheme.accent)
                    .monospacedDigit()
            } else {
                Text("等待下载")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
        .openDiveCard(padding: 11)
    }

    private var progressSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            if viewModel.isDownloading {
                ProgressView(value: viewModel.overallFraction)
                    .progressViewStyle(.linear)
                    .tint(OpenDiveTheme.accent)
            }
            HStack {
                Text(viewModel.phaseText)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer()
                if viewModel.isDownloading {
                    Text("\(Int((viewModel.overallFraction * 100).rounded()))%")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }
            if let error = viewModel.errorMessage {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(OpenDiveTheme.danger)
                    Text(error)
                        .font(.system(size: 11))
                        .foregroundStyle(OpenDiveTheme.danger)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .openDiveCard(padding: 12)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Text("缓存位置：~/Library/Application Support/FluidAudio/Models 与 ~/.cache/fluidaudio/Models")
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
                .lineLimit(2)
            Spacer(minLength: 8)
            Button("重新检查") {
                Task { await viewModel.refresh() }
            }
            .buttonStyle(.bordered)
            .disabled(viewModel.isDownloading)

            Button {
                viewModel.startDownload()
            } label: {
                if viewModel.isDownloading {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("下载中…")
                    }
                } else {
                    Label(viewModel.allCached ? "模型已就绪" : "开始 / 继续下载", systemImage: "arrow.down.circle")
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(viewModel.isDownloading || viewModel.allCached)

            Button(viewModel.allCached ? "完成" : "关闭") {
                onClose()
            }
            .buttonStyle(.bordered)
            .keyboardShortcut(viewModel.allCached ? .defaultAction : .cancelAction)
        }
    }
}
