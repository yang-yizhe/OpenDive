import Foundation

public struct TokenUsage: Codable, Sendable, Equatable {
    public var promptTokens: Int
    public var cacheHitTokens: Int
    public var completionTokens: Int

    public init(promptTokens: Int = 0, cacheHitTokens: Int = 0, completionTokens: Int = 0) {
        self.promptTokens = promptTokens
        self.cacheHitTokens = cacheHitTokens
        self.completionTokens = completionTokens
    }

    public var cacheMissTokens: Int {
        max(promptTokens - cacheHitTokens, 0)
    }

    public var cacheHitRate: Double {
        guard promptTokens > 0 else { return 0 }
        return Double(min(cacheHitTokens, promptTokens)) / Double(promptTokens)
    }
}

/// Prices are in USD per million tokens and can be edited in Settings.
public struct PricingConfig: Codable, Sendable, Equatable {
    public var inputPerMillionUSD: Double
    public var cachedInputPerMillionUSD: Double
    public var outputPerMillionUSD: Double

    public init(
        inputPerMillionUSD: Double = 0.27,
        cachedInputPerMillionUSD: Double = 0.07,
        outputPerMillionUSD: Double = 1.10
    ) {
        self.inputPerMillionUSD = inputPerMillionUSD
        self.cachedInputPerMillionUSD = cachedInputPerMillionUSD
        self.outputPerMillionUSD = outputPerMillionUSD
    }

    public static let `default` = PricingConfig()

    public func cost(for usage: TokenUsage) -> Double {
        let miss = Double(usage.cacheMissTokens) * inputPerMillionUSD
        let hit = Double(min(usage.cacheHitTokens, usage.promptTokens)) * cachedInputPerMillionUSD
        let output = Double(usage.completionTokens) * outputPerMillionUSD
        return (miss + hit + output) / 1_000_000
    }
}

public struct TelemetryRecord: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public var intent: String
    public var model: String
    public var provider: String
    public var startedAt: Date
    public var completedAt: Date?
    /// T1: speech ready (VAD end / speculative trigger) → ASR text ready.
    public var t1ms: Double?
    /// T2: AX tree capture + diff.
    public var t2ms: Double?
    /// T3: time to first token from the cloud brain.
    public var t3ms: Double?
    /// T4: first action parsed → executed.
    public var t4ms: Double?
    /// Fine-grained perception breakdown (latest step).
    public var axMs: Double?
    public var captureMs: Double?
    public var ocrMs: Double?
    public var somMs: Double?
    public var sleepMs: Double?
    public var streamCacheHit: Bool?
    public var usage: TokenUsage?
    public var costUSD: Double?
    public var actionCount: Int
    public var outcome: String
    public var error: String?

    public init(
        id: UUID = UUID(),
        intent: String,
        model: String,
        provider: String,
        startedAt: Date = Date()
    ) {
        self.id = id
        self.intent = intent
        self.model = model
        self.provider = provider
        self.startedAt = startedAt
        self.actionCount = 0
        self.outcome = "进行中"
    }
}

public struct TelemetrySnapshot: Sendable, Equatable {
    public let records: [TelemetryRecord]
    public let totalPromptTokens: Int
    public let totalCacheHitTokens: Int
    public let totalCompletionTokens: Int
    public let totalCostUSD: Double
    public let averageT2ms: Double?
    public let averageTTFTms: Double?
    public let averageT4ms: Double?
    public let actionCount: Int

    public init(records: [TelemetryRecord]) {
        self.records = records
        totalPromptTokens = records.reduce(0) { $0 + ($1.usage?.promptTokens ?? 0) }
        totalCacheHitTokens = records.reduce(0) { $0 + ($1.usage?.cacheHitTokens ?? 0) }
        totalCompletionTokens = records.reduce(0) { $0 + ($1.usage?.completionTokens ?? 0) }
        totalCostUSD = records.reduce(0) { $0 + ($1.costUSD ?? 0) }
        let t2s = records.compactMap(\.t2ms)
        let t3s = records.compactMap(\.t3ms)
        let t4s = records.compactMap(\.t4ms)
        averageT2ms = t2s.isEmpty ? nil : t2s.reduce(0, +) / Double(t2s.count)
        averageTTFTms = t3s.isEmpty ? nil : t3s.reduce(0, +) / Double(t3s.count)
        averageT4ms = t4s.isEmpty ? nil : t4s.reduce(0, +) / Double(t4s.count)
        actionCount = records.reduce(0) { $0 + $1.actionCount }
    }

    public var cacheHitRate: Double {
        guard totalPromptTokens > 0 else { return 0 }
        return Double(min(totalCacheHitTokens, totalPromptTokens)) / Double(totalPromptTokens)
    }

    public var averageTotalLatencyMs: Double? {
        let pairs = records.compactMap { record -> Double? in
            guard let t1 = record.t1ms, let t2 = record.t2ms, let t3 = record.t3ms, let t4 = record.t4ms else {
                return nil
            }
            return t1 + t2 + t3 + t4
        }
        guard !pairs.isEmpty else { return nil }
        return pairs.reduce(0, +) / Double(pairs.count)
    }
}
