import Combine
import SwiftUI

struct DiagnosticsView: View {
    @ObservedObject var model: AppModel
    @StateObject private var local = DiagnosticsLocalState()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                taskStatusSection
                summaryGrid
                recordsSection
                logsSection
            }
            .padding(22)
        }
        .frame(width: 780, height: 680)
        .background(OpenDiveTheme.windowBackground)
        .task {
            while !Task.isCancelled {
                await model.refreshTelemetry()
                try? await Task.sleep(for: .seconds(1))
            }
        }
        .onAppear {
            Task { await model.refreshTelemetry() }
        }
    }

    @ViewBuilder
    private var taskStatusSection: some View {
        if let summary = model.hud.stopSummary {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: summary.reason == .modelFinish
                        ? "checkmark.circle.fill"
                        : "pause.circle.fill")
                        .foregroundStyle(summary.reason == .modelFinish
                            ? OpenDiveTheme.success
                            : OpenDiveTheme.warning)
                    Text("最近一次任务结束原因")
                        .font(.system(size: 12, weight: .semibold))
                    Spacer()
                    Text(summary.reason.title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(summary.reason == .modelFinish
                            ? OpenDiveTheme.success
                            : OpenDiveTheme.danger)
                }
                Text(summary.message)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 16) {
                    Label("\(summary.steps) 步", systemImage: "number")
                    Label(
                        summary.lastStepDurationMs.map { "单步 \(Int($0.rounded())) ms" } ?? "单步 —",
                        systemImage: "timer"
                    )
                    Label("连续无变化 \(summary.consecutiveNoChange)", systemImage: "arrow.triangle.2.circlepath")
                    Label("连续失败 \(summary.consecutiveFailures)", systemImage: "exclamationmark.triangle")
                }
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.secondary)
            }
            .openDiveCard(padding: 12)
        } else if let mode = model.hud.taskMode, let goal = model.hud.taskGoal {
            HStack(spacing: 9) {
                ProgressView().controlSize(.small)
                VStack(alignment: .leading, spacing: 2) {
                    Text("任务进行中 · \(mode.title) · 第 \(model.hud.taskStep) 步")
                        .font(.system(size: 12, weight: .semibold))
                    Text(goal)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer()
                if let ms = model.hud.lastStepDurationMs {
                    Text("上一步 \(Int(ms.rounded())) ms")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }
            }
            .openDiveCard(padding: 12)
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            OpenDiveLogo(size: 38)
            VStack(alignment: .leading, spacing: 2) {
                Text("诊断面板")
                    .font(.system(size: 21, weight: .bold, design: .rounded))
                Text("6 阶段耗时、Token 缓存命中与费用账本")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                Task {
                    local.isRefreshing = true
                    await model.refreshTelemetry()
                    local.isRefreshing = false
                }
            } label: {
                Label("刷新", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.bordered)
            .disabled(local.isRefreshing)
        }
    }

    private var summaryGrid: some View {
        let snapshot = model.telemetrySnapshot
        return HStack(spacing: 10) {
            metricCard(
                title: "平均 TTFT",
                value: snapshot.averageTTFTms.map { "\(Int($0.rounded())) ms" } ?? "—",
                detail: "首次请求 → 首 token",
                color: OpenDiveTheme.accent
            )
            metricCard(
                title: "缓存命中率",
                value: snapshot.totalPromptTokens > 0 ? String(format: "%.1f%%", snapshot.cacheHitRate * 100) : "—",
                detail: "\(snapshot.totalCacheHitTokens) / \(snapshot.totalPromptTokens) tokens",
                color: OpenDiveTheme.success
            )
            metricCard(
                title: "累计 Token",
                value: "\(snapshot.totalPromptTokens + snapshot.totalCompletionTokens)",
                detail: "输出 \(snapshot.totalCompletionTokens)",
                color: OpenDiveTheme.accentSecondary
            )
            metricCard(
                title: "估算费用",
                value: String(format: "$%.4f", snapshot.totalCostUSD),
                detail: "约 ¥\(String(format: "%.3f", snapshot.totalCostUSD * 7.2))",
                color: OpenDiveTheme.warning
            )
        }
    }

    private func metricCard(title: String, value: String, detail: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 19, weight: .bold, design: .rounded))
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(detail)
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .openDiveCard(padding: 12)
    }

    private var recordsSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("交互记录")
                    .font(.system(size: 14, weight: .semibold))
                Spacer()
                Text("\(model.telemetrySnapshot.records.count) 条")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Button("清空统计") {
                    Task {
                        await model.telemetry.reset()
                        await model.refreshTelemetry()
                    }
                }
                .buttonStyle(.borderless)
                .font(.system(size: 11))
            }

            if model.telemetrySnapshot.records.isEmpty {
                emptyState(
                    icon: "waveform.path.ecg",
                    title: "尚无交互记录",
                    detail: "在设置中测试连接，或开始一次语音操控后，这里会显示 T1–T4 耗时与 Token 账本。"
                )
            } else {
                VStack(spacing: 8) {
                    ForEach(model.telemetrySnapshot.records.prefix(20)) { record in
                        recordRow(record)
                    }
                }
            }
        }
    }

    private func recordRow(_ record: TelemetryRecord) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Text(record.startedAt.formatted(.dateTime.hour().minute().second()))
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
                Text(record.intent.isEmpty ? "（无转写）" : record.intent)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                Spacer()
                Text(record.outcome)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(record.error == nil ? OpenDiveTheme.success : OpenDiveTheme.danger)
            }
            HStack(spacing: 12) {
                stageChip("T1 语音", record.t1ms)
                stageChip("T2 感知", record.t2ms)
                stageChip("T3 TTFT", record.t3ms)
                stageChip("T4 执行", record.t4ms)
                Spacer()
                if let usage = record.usage {
                    Text("in \(usage.promptTokens) · cache \(usage.cacheHitTokens) · out \(usage.completionTokens)")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                if let cost = record.costUSD {
                    Text(String(format: "$%.4f", cost))
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }
            if record.axMs != nil || record.captureMs != nil || record.ocrMs != nil || record.sleepMs != nil {
                HStack(spacing: 10) {
                    stageChip("AX", record.axMs)
                    stageChip(record.streamCacheHit == true ? "流缓存帧" : "单次抓帧", record.captureMs)
                    stageChip("OCR", record.ocrMs)
                    stageChip("SoM", record.somMs)
                    stageChip("等待", record.sleepMs)
                    Spacer()
                }
                .padding(.top, 1)
            }
            HStack(spacing: 6) {
                Text("\(record.provider) · \(record.model)")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.tertiary)
                if record.actionCount > 0 {
                    Text("· \(record.actionCount) 个动作")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                }
                if let error = record.error {
                    Text("· \(error)")
                        .font(.system(size: 10))
                        .foregroundStyle(OpenDiveTheme.danger)
                        .lineLimit(1)
                }
            }
        }
        .openDiveCard(padding: 11)
    }

    private func stageChip(_ title: String, _ milliseconds: Double?) -> some View {
        HStack(spacing: 3) {
            Text(title)
                .foregroundStyle(.secondary)
            Text(milliseconds.map { "\(Int($0.rounded()))ms" } ?? "—")
                .foregroundStyle(milliseconds == nil ? .tertiary : .primary)
                .monospacedDigit()
        }
        .font(.system(size: 10, design: .monospaced))
    }

    private var logsSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("运行日志")
                .font(.system(size: 14, weight: .semibold))
            if model.logs.isEmpty {
                emptyState(icon: "text.alignleft", title: "暂无日志", detail: "启动、权限与动作事件会按时间倒序显示在这里。")
            } else {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(model.logs.prefix(60)) { entry in
                        HStack(alignment: .top, spacing: 8) {
                            Text(entry.timestamp.formatted(.dateTime.hour().minute().second()))
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.tertiary)
                                .frame(width: 56, alignment: .leading)
                            Image(systemName: icon(for: entry.level))
                                .font(.system(size: 10))
                                .foregroundStyle(color(for: entry.level))
                                .frame(width: 12)
                            Text(entry.message)
                                .font(.system(size: 11))
                                .foregroundStyle(entry.level == .error ? OpenDiveTheme.danger : .primary)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                    }
                }
                .openDiveCard(padding: 12)
            }
        }
    }

    private func emptyState(icon: String, title: String, detail: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 22))
                .foregroundStyle(.tertiary)
            Text(title)
                .font(.system(size: 12, weight: .semibold))
            Text(detail)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
        .openDiveCard(padding: 14)
    }

    private func icon(for level: AppLogEntry.Level) -> String {
        switch level {
        case .info: return "info.circle"
        case .warning: return "exclamationmark.triangle"
        case .error: return "xmark.octagon"
        case .action: return "bolt"
        }
    }

    private func color(for level: AppLogEntry.Level) -> Color {
        switch level {
        case .info: return OpenDiveTheme.accent
        case .warning: return OpenDiveTheme.warning
        case .error: return OpenDiveTheme.danger
        case .action: return OpenDiveTheme.accentSecondary
        }
    }
}

@MainActor
private final class DiagnosticsLocalState: ObservableObject {
    @Published var isRefreshing = false
}
