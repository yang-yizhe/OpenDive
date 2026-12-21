import Foundation

/// Thread-safe session telemetry collector: T1–T4 stage timings, token usage,
/// cache-hit accounting and per-model USD cost.
public actor TelemetryTracker {
    private var pricing: PricingConfig
    private var records: [UUID: TelemetryRecord] = [:]
    private var order: [UUID] = []

    public init(pricing: PricingConfig = .default) {
        self.pricing = pricing
    }

    public func updatePricing(_ pricing: PricingConfig) {
        self.pricing = pricing
        for id in records.keys {
            if let usage = records[id]?.usage {
                records[id]?.costUSD = pricing.cost(for: usage)
            }
        }
    }

    @discardableResult
    public func begin(intent: String, model: String, provider: String) -> UUID {
        let record = TelemetryRecord(intent: intent, model: model, provider: provider)
        records[record.id] = record
        order.insert(record.id, at: 0)
        return record.id
    }

    public func markT1(_ milliseconds: Double, for id: UUID) {
        records[id]?.t1ms = milliseconds
    }

    public func markT2(_ milliseconds: Double, for id: UUID) {
        records[id]?.t2ms = milliseconds
    }

    public func markTTFT(_ milliseconds: Double, for id: UUID) {
        records[id]?.t3ms = milliseconds
    }

    public func markT3(_ milliseconds: Double, for id: UUID) {
        records[id]?.t3ms = milliseconds
    }

    public func markT4(_ milliseconds: Double, for id: UUID) {
        records[id]?.t4ms = milliseconds
    }

    public func markPerceptionBreakdown(_ timings: PerceptionTimings, for id: UUID) {
        guard var record = records[id] else { return }
        record.axMs = timings.axMs
        record.captureMs = timings.captureMs
        record.ocrMs = timings.ocrMs
        record.somMs = timings.somMs
        record.streamCacheHit = timings.fromStreamCache
        records[id] = record
    }

    public func addSleepTime(_ milliseconds: Double, for id: UUID) {
        guard var record = records[id] else { return }
        record.sleepMs = (record.sleepMs ?? 0) + milliseconds
        records[id] = record
    }

    public func recordUsage(_ usage: TokenUsage, for id: UUID) {
        records[id]?.usage = usage
        records[id]?.costUSD = pricing.cost(for: usage)
    }

    public func incrementAction(for id: UUID) {
        records[id]?.actionCount += 1
    }

    public func complete(id: UUID, outcome: String, error: String? = nil) {
        records[id]?.outcome = outcome
        records[id]?.error = error
        records[id]?.completedAt = Date()
    }

    public func append(_ record: TelemetryRecord) {
        var copy = record
        if let usage = copy.usage {
            copy.costUSD = pricing.cost(for: usage)
        }
        records[copy.id] = copy
        if !order.contains(copy.id) {
            order.insert(copy.id, at: 0)
        }
    }

    public func snapshot() -> TelemetrySnapshot {
        TelemetrySnapshot(records: order.compactMap { records[$0] })
    }

    public func record(for id: UUID) -> TelemetryRecord? {
        records[id]
    }

    public func reset() {
        records.removeAll()
        order.removeAll()
    }
}
