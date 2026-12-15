import FluidAudio
import Foundation
@testable import OpenDiveKit

private func amplitudeFrame(_ amplitude: Float, count: Int = 256) -> [Float] {
    [Float](repeating: amplitude, count: count)
}

@MainActor
func runPhase5Tests(reporter: TestReporter) async {
    await reporter.test("语音模型目录定位与回退：VAD / LocalVQE / SenseVoice / Kokoro") {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("OpenDiveModelTest-\(UUID().uuidString)", isDirectory: true)
        let fluidRoot = root.appendingPathComponent("FluidAudio", isDirectory: true)
        let ttsRoot = root.appendingPathComponent("ttsModels", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let models = fluidRoot.appendingPathComponent("Models", isDirectory: true)
        let directories = [
            models.appendingPathComponent("silero-vad/silero-vad-unified-256ms-v6.2.1.mlmodelc", isDirectory: true),
            models.appendingPathComponent("localvqe/localvqe-v1.3-4.8M-16ms.mlmodelc", isDirectory: true),
            models.appendingPathComponent("sensevoice-small/SenseVoicePreprocessor.mlmodelc", isDirectory: true),
            models.appendingPathComponent("sensevoice-small/SenseVoiceSmall_int8.mlmodelc", isDirectory: true),
            models.appendingPathComponent("sensevoice-small", isDirectory: true),
            ttsRoot.appendingPathComponent("kokoro-82m-coreml/ANE-zh", isDirectory: true),
        ]
        for directory in directories {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        try Data("{}".utf8).write(to: models.appendingPathComponent("sensevoice-small/vocab.json"))
        try Data("model".utf8).write(to: models.appendingPathComponent("sensevoice-small/SenseVoiceSmall_int8.mlmodelc/weights.bin"))
        try Data("voice".utf8).write(to: ttsRoot.appendingPathComponent("kokoro-82m-coreml/ANE-zh/vocab.json"))

        let locator = VoiceModelLocator(
            fluidAudioDirectory: fluidRoot,
            ttsModelsDirectory: ttsRoot
        )
        try TestReporter.expect(locator.allModelsCached, "所有伪造模型文件均应被识别")
        try TestReporter.expect(locator.missingModels.isEmpty)
        try TestReporter.expectEqual(locator.statuses().filter(\.isCached).count, 4)

        let emptyRoot = root.appendingPathComponent("empty", isDirectory: true)
        let emptyLocator = VoiceModelLocator(
            fluidAudioDirectory: emptyRoot.appendingPathComponent("FluidAudio"),
            ttsModelsDirectory: emptyRoot.appendingPathComponent("tts")
        )
        try TestReporter.expectEqual(emptyLocator.missingModels.count, 4)
        try TestReporter.expect(!emptyLocator.allModelsCached)

        try FileManager.default.removeItem(
            at: ttsRoot.appendingPathComponent("kokoro-82m-coreml/ANE-zh/vocab.json")
        )
        try TestReporter.expect(locator.missingModels.contains(.kokoroMandarin))
    }

    await reporter.test("模型缓存 SHA256 摘要稳定并检测文件改动") {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("OpenDiveIntegrityTest-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("alpha".utf8).write(to: root.appendingPathComponent("a.txt"))
        try Data("beta".utf8).write(to: root.appendingPathComponent("b.bin"))

        let first = try VoiceModelIntegrity.digest(of: [root])
        let second = try VoiceModelIntegrity.digest(of: [root])
        try TestReporter.expectEqual(first, second)
        try TestReporter.expectEqual(first.count, 64)
        try TestReporter.expect(first.allSatisfy { $0.isHexDigit })

        try Data("alpha-changed".utf8).write(to: root.appendingPathComponent("a.txt"))
        let changed = try VoiceModelIntegrity.digest(of: [root])
        try TestReporter.expect(changed != first)

        try Data("gamma".utf8).write(to: root.appendingPathComponent("c.bin"))
        let added = try VoiceModelIntegrity.digest(of: [root])
        try TestReporter.expect(added != changed)
    }

    await reporter.test("BargeInGate 在持续 >80ms 时触发，未武装/冷却期/静音不触发") {
        var gate = BargeInGate(
            frameSamples: 256,
            sampleRate: 16_000,
            sustainedDuration: 0.08,
            minimumThreshold: 0.015
        )
        let loud = amplitudeFrame(0.08)
        let quiet = amplitudeFrame(0.001)

        try TestReporter.expect(!gate.process(loud, armed: false))
        try TestReporter.expect(!gate.process(loud, armed: true)) // 16 ms
        try TestReporter.expect(!gate.process(loud, armed: true)) // 32 ms
        try TestReporter.expect(!gate.process(loud, armed: true)) // 48 ms
        try TestReporter.expect(!gate.process(loud, armed: true)) // 64 ms
        try TestReporter.expect(gate.process(loud, armed: true))  // 80 ms → trigger
        try TestReporter.expect(!gate.process(loud, armed: true)) // cooldown

        try TestReporter.expect(!gate.process(quiet, armed: true))
        var secondGate = BargeInGate(
            frameSamples: 256,
            sampleRate: 16_000,
            sustainedDuration: 0.08,
            minimumThreshold: 0.015
        )
        for _ in 0..<20 {
            try TestReporter.expect(!secondGate.process(quiet, armed: true))
        }
        var thirdGate = BargeInGate(
            frameSamples: 256,
            sampleRate: 16_000,
            sustainedDuration: 0.08,
            minimumThreshold: 0.015
        )
        for _ in 0..<8 {
            try TestReporter.expect(!thirdGate.process(loud, armed: false))
        }
    }

    await reporter.test("ReferenceSampleQueue FIFO、静音补零与上限裁剪") {
        let queue = ReferenceSampleQueue(maxSamples: 4)
        try TestReporter.expectEqual(queue.dequeue(count: 3), [0, 0, 0])
        queue.enqueue([1, 2, 3])
        try TestReporter.expectEqual(queue.count, 3)
        try TestReporter.expectEqual(queue.dequeue(count: 5), [1, 2, 3, 0, 0])
        try TestReporter.expectEqual(queue.count, 0)
        queue.enqueue([1, 2, 3, 4, 5])
        try TestReporter.expectEqual(queue.count, 4)
        try TestReporter.expectEqual(queue.dequeue(count: 4), [2, 3, 4, 5])
        queue.enqueue([9, 8])
        queue.clear()
        try TestReporter.expectEqual(queue.count, 0)
        try TestReporter.expectEqual(queue.dequeue(count: 2), [0, 0])
    }

    await reporter.test("中文/英文状态文本本地化与 Hanzi 检测") {
        try TestReporter.expect(VoiceSpeechText.containsHanzi("好的"))
        try TestReporter.expect(VoiceSpeechText.containsHanzi("请确认删除"))
        try TestReporter.expect(!VoiceSpeechText.containsHanzi("Stopped"))
        try TestReporter.expectEqual(VoiceSpeechText.mandarinStatusText(for: "请确认删除"), "请确认删除")
        try TestReporter.expectEqual(VoiceSpeechText.mandarinStatusText(for: "Stopped"), "已停止")
        try TestReporter.expectEqual(VoiceSpeechText.mandarinStatusText(for: "confirm?"), "请确认")
        try TestReporter.expectEqual(VoiceSpeechText.mandarinStatusText(for: "OK"), "好的")
        try TestReporter.expectEqual(VoiceSpeechText.mandarinStatusText(for: ""), "好的")
    }

    await reporter.test("FluidAudio AudioConverter 48k→16k 重采样路径") {
        let converter = AudioConverter(sampleRate: 16_000)
        let input = [Float](repeating: 0.1, count: 4_800)
        let output = VoiceAudioMath.resampleTo16k(input, from: 48_000, converter: converter)
        try TestReporter.expect(abs(output.count - 1_600) <= 3, "输出样本数 \(output.count)")
        try TestReporter.expect(output.allSatisfy { $0.isFinite })
        let sameRate = VoiceAudioMath.resampleTo16k(input, from: 16_000, converter: converter)
        try TestReporter.expectEqual(sameRate.count, input.count)
    }

    await reporter.test("模型镜像切换与无效自定义源的拒绝") {
        let downloader = VoiceModelDownloader(locator: VoiceModelLocator(
            fluidAudioDirectory: FileManager.default.temporaryDirectory,
            ttsModelsDirectory: FileManager.default.temporaryDirectory
        ))
        defer { ModelRegistry.baseURL = "https://huggingface.co" }

        try await downloader.configureMirror(VoiceDownloadSources(mirror: .huggingFace))
        try TestReporter.expectEqual(ModelRegistry.baseURL, "https://huggingface.co")
        try await downloader.configureMirror(VoiceDownloadSources(mirror: .hfMirror))
        try TestReporter.expectEqual(ModelRegistry.baseURL, "https://hf-mirror.com")
        try await downloader.configureMirror(
            VoiceDownloadSources(mirror: .custom, customMirrorBaseURL: "https://mirror.example.com/")
        )
        try TestReporter.expectEqual(ModelRegistry.baseURL, "https://mirror.example.com")

        do {
            try await downloader.configureMirror(
                VoiceDownloadSources(mirror: .custom, customMirrorBaseURL: "ftp://mirror.example.com")
            )
            throw TestFailure(message: "应拒绝 ftp 镜像", file: #filePath, line: #line)
        } catch let error as VoiceModelDownloadError {
            guard case .unsupportedMirrorBaseURL = error else {
                throw TestFailure(message: "错误类型不符：\(error)", file: #filePath, line: #line)
            }
        }
    }

    await reporter.test("语音反射引擎可构造且默认未说话、事件流可用") {
        let locator = VoiceModelLocator(
            fluidAudioDirectory: FileManager.default.temporaryDirectory
                .appendingPathComponent("OpenDive-NoModels-\(UUID().uuidString)"),
            ttsModelsDirectory: FileManager.default.temporaryDirectory
                .appendingPathComponent("OpenDive-NoTTS-\(UUID().uuidString)")
        )
        let engine = FluidAudioReflexEngine(locator: locator)
        let speaking = await engine.isSpeaking()
        try TestReporter.expect(!speaking)
        await engine.setBargeInArmed(false)
        _ = engine.events
    }
}
