import Foundation

public enum ExecutionMode: String, Codable, Sendable, CaseIterable, Identifiable {
    case dryRun = "dry_run"
    case background
    case drive

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .dryRun: return "Dry-run"
        case .background: return "Background"
        case .drive: return "Drive"
        }
    }

    public var chineseTitle: String {
        switch self {
        case .dryRun: return "仅标注"
        case .background: return "后台静默"
        case .drive: return "全权接管"
        }
    }

    public var summary: String {
        switch self {
        case .dryRun: return "只在桌面画圈与标注，不执行真实操作"
        case .background: return "优先 AX 静默执行，必要时降级为鼠标事件"
        case .drive: return "完整接管鼠标键盘，可被物理鼠标与语音打断"
        }
    }

    public var symbolName: String {
        switch self {
        case .dryRun: return "eye"
        case .background: return "square.stack.3d.up"
        case .drive: return "cursorarrow.rays"
        }
    }

    public var compactTitle: String {
        switch self {
        case .dryRun: return "Dry"
        case .background: return "BG"
        case .drive: return "Drive"
        }
    }
}
