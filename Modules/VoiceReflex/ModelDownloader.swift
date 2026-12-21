import FluidAudio
import Foundation

/// Multi-source model download coordinator built on FluidAudio's `ModelHub`.
///
/// `ModelHub` provides byte-range resume for interrupted downloads (`*.partial`
/// staging files with HTTP Range requests) and validates HF LFS artifacts
/// against their SHA256 OIDs. This wrapper adds mirror selection, sequential
/// progress aggregation, cache readiness checks and a local SHA256 baseline.
public actor VoiceModelDownloader {
    public let locator: VoiceModelLocator

    public init(locator: VoiceModelLocator = .live) {
        self.locator = locator
    }

    /// Configures FluidAudio's registry before any download/load call.
    public func configureMirror(_ sources: VoiceDownloadSources) throws {
        let baseURL: String
        switch sources.mirror {
        case .huggingFace:
            baseURL = "https://huggingface.co"
        case .hfMirror:
            baseURL = "https://hf-mirror.com"
        case .custom:
            let trimmed = sources.customMirrorBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let url = URL(string: trimmed),
                  let scheme = url.scheme?.lowercased(),
                  scheme == "http" || scheme == "https",
                  let host = url.host, !host.isEmpty
            else {
                throw VoiceModelDownloadError.unsupportedMirrorBaseURL(trimmed)
            }
            baseURL = trimmed.hasSuffix("/") ? String(trimmed.dropLast()) : trimmed
        }
        ModelRegistry.baseURL = baseURL
    }

    public func statuses() -> [VoiceModelStatus] {
        locator.statuses()
    }

    public func integrityDigest() throws -> String {
        try VoiceModelIntegrity.digest(of: locator.archiveDirectories())
    }

    /// Downloads all required voice models sequentially, reporting aggregate
    /// progress. Already-present files are skipped by FluidAudio's cache.
    public func downloadAll(
        sources: VoiceDownloadSources,
        progress: @escaping @Sendable (VoiceDownloadProgress) -> Void
    ) async throws {
        try configureMirror(sources)

        let kinds = VoiceModelKind.allCases
        let missingBefore = locator.missingModels

        if missingBefore.isEmpty {
            // Verify the local SHA256 baseline when all models are already cached.
            try verifyOrRecordBaseline()
            progress(
                VoiceDownloadProgress(
                    model: kinds.last ?? .kokoroMandarin,
                    modelFraction: 1,
                    overallFraction: 1,
                    phase: "模型已就绪（SHA256 基线一致）"
                )
            )
            return
        }

        for (index, kind) in kinds.enumerated() {
            if locator.isCached(kind) {
                progress(
                    VoiceDownloadProgress(
                        model: kind,
                        modelFraction: 1,
                        overallFraction: Double(index + 1) / Double(kinds.count),
                        phase: "\(kind.title) 已缓存，跳过下载"
                    )
                )
                continue
            }
            try Task.checkCancellation()
            progress(
                VoiceDownloadProgress(
                    model: kind,
                    modelFraction: 0,
                    overallFraction: Double(index) / Double(kinds.count),
                    phase: "准备下载 \(kind.title)"
                )
            )

            let handler: ProgressHandler = { update in
                let fraction = min(max(update.fractionCompleted, 0), 1)
                progress(
                    VoiceDownloadProgress(
                        model: kind,
                        modelFraction: fraction,
                        overallFraction: (Double(index) + fraction) / Double(kinds.count),
                        phase: Self.phaseDescription(update.phase)
                    )
                )
            }

            switch kind {
            case .sileroVAD:
                _ = try await VadManager(
                    config: VadConfig(
                        defaultThreshold: 0.5,
                        debugMode: false,
                        computeUnits: .cpuAndNeuralEngine
                    ),
                    progressHandler: handler
                )
            case .localVQE:
                _ = try await LocalVqeManager(
                    config: LocalVqeConfig(
                        variant: .v13,
                        chunk: .realtime16ms,
                        computeUnits: .cpuOnly
                    ),
                    progressHandler: handler
                )
            case .paraformerZh:
                _ = try await ParaformerModels.download(
                    precision: .int8,
                    progressHandler: handler
                )
            case .kokoroMandarin:
                let repoDirectory = try await KokoroAneResourceDownloader.ensureModels(
                    variant: .mandarin,
                    progressHandler: handler
                )
                _ = try await KokoroAneResourceDownloader.ensureMandarinG2P(
                    repoDirectory: repoDirectory
                )
                _ = await KokoroAneResourceDownloader.ensureMandarinJiebaHmm(
                    repoDirectory: repoDirectory
                )
                _ = await KokoroAneResourceDownloader.ensureMandarinG2pw(
                    repoDirectory: repoDirectory
                )
            }

            progress(
                VoiceDownloadProgress(
                    model: kind,
                    modelFraction: 1,
                    overallFraction: Double(index + 1) / Double(kinds.count),
                    phase: "\(kind.title) 下载完成"
                )
            )
        }

        let stillMissing = locator.missingModels
        guard stillMissing.isEmpty else {
            throw VoiceModelDownloadError.downloadIncomplete(stillMissing)
        }
        try recordBaseline()
        progress(
            VoiceDownloadProgress(
                model: kinds.last ?? .kokoroMandarin,
                modelFraction: 1,
                overallFraction: 1,
                phase: "全部模型已就绪并记录 SHA256 基线"
            )
        )
    }

    /// Verifies the current SHA256 cache digest against the baseline recorded
    /// after the first complete download. No baseline yet only records one.
    public func verifyOrRecordBaseline() throws {
        let digest = try integrityDigest()
        let baselineURL = baselineFileURL()
        if let stored = try? String(contentsOf: baselineURL, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !stored.isEmpty
        {
            guard stored == digest else {
                throw VoiceModelDownloadError.integrityMismatch
            }
        } else {
            try writeBaseline(digest)
        }
    }

    private func recordBaseline() throws {
        try writeBaseline(try integrityDigest())
    }

    private func writeBaseline(_ digest: String) throws {
        let url = baselineFileURL()
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try digest.write(to: url, atomically: true, encoding: .utf8)
    }

    private func baselineFileURL() -> URL {
        let appSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent("OpenDive", isDirectory: true)
            .appendingPathComponent("voice-model-sha256.txt")
    }

    private static func phaseDescription(_ phase: DownloadPhase) -> String {
        switch phase {
        case .listing:
            return "读取模型文件清单"
        case .downloading(let completedFiles, let totalFiles):
            return "下载模型文件 \(completedFiles)/\(totalFiles)"
        case .compiling(let modelName):
            return "编译 \(modelName)"
        }
    }
}
