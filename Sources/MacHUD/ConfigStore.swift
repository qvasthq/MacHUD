import Foundation
import CTelemetry

enum HUDMetricID: String, CaseIterable, Codable, Hashable {
    case cpu
    case gpu
    case memory
    case swap
    case power
    case temperatures
    case thermalState = "thermal_state"
    case fans
    case network
    case cpuClusters = "cpu_clusters"

    var displayName: String {
        switch self {
        case .cpu:          return "CPU"
        case .gpu:          return "GPU"
        case .memory:       return "Memory"
        case .swap:         return "Swap"
        case .power:        return "Power"
        case .temperatures: return "Temperatures"
        case .thermalState: return "Thermal State"
        case .fans:         return "Fans"
        case .network:      return "Network"
        case .cpuClusters:  return "CPU Clusters"
        }
    }

    var isPrimaryBarRow: Bool {
        switch self {
        case .cpu, .gpu, .memory: return true
        default: return false
        }
    }

    var hasSparkline: Bool {
        self == .cpu || self == .gpu
    }

    var pollMask: UInt32 {
        switch self {
        case .cpu, .cpuClusters: return UInt32(MACHUD_POLL_CPU.rawValue)
        case .gpu:               return UInt32(MACHUD_POLL_GPU.rawValue)
        case .memory, .swap:     return UInt32(MACHUD_POLL_MEMORY.rawValue)
        case .temperatures:      return UInt32(MACHUD_POLL_TEMP.rawValue)
        case .fans:              return UInt32(MACHUD_POLL_FAN.rawValue)
        case .network:           return UInt32(MACHUD_POLL_NETWORK.rawValue)
        case .power:             return UInt32(MACHUD_POLL_POWER.rawValue)
        case .thermalState:      return 0
        }
    }
}

enum HUDWindowMode: String, Codable {
    case floating
    case desktop
}

struct MacHUDConfig: Codable, Equatable {
    static let defaultMetricOrder: [HUDMetricID] = [
        .cpu, .gpu, .memory,
        .temperatures, .fans, .network,
        .swap, .power, .thermalState, .cpuClusters
    ]

    var isExpanded: Bool = false
    var windowMode: HUDWindowMode = .floating
    var clickThrough: Bool = false
    var intervalSeconds: Int = 2
    var opacity: Double = 0.88

    var collapsedOrder: [HUDMetricID] = MacHUDConfig.defaultMetricOrder
    var collapsedEnabled: Set<HUDMetricID> = [
        .cpu, .gpu, .memory, .temperatures, .fans, .network
    ]

    var expandedOrder: [HUDMetricID] = MacHUDConfig.defaultMetricOrder
    var expandedEnabled: Set<HUDMetricID> = Set(MacHUDConfig.defaultMetricOrder)

    var originX: Double? = nil
    var originTopY: Double? = nil

    var activeMetrics: [HUDMetricID] {
        let order = isExpanded ? expandedOrder : collapsedOrder
        let enabled = isExpanded ? expandedEnabled : collapsedEnabled
        let filtered = order.filter { enabled.contains($0) }
        return filtered.isEmpty ? [.cpu] : filtered
    }

    var activePollMask: UInt32 {
        var mask: UInt32 = 0
        for m in activeMetrics {
            mask |= m.pollMask
        }
        return mask
    }

    mutating func normalize() {
        let all = HUDMetricID.allCases
        for m in all {
            if !collapsedOrder.contains(m) { collapsedOrder.append(m) }
            if !expandedOrder.contains(m)  { expandedOrder.append(m) }
        }
        if ![1, 2, 5].contains(intervalSeconds) {
            intervalSeconds = 2
        }
        opacity = min(max(opacity, 0.55), 0.98)
    }
}

final class ConfigStore {
    static let shared = ConfigStore()

    private let fileURL: URL

    private init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let dir = appSupport.appendingPathComponent("MacHUD", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.fileURL = dir.appendingPathComponent("config.json")
    }

    func load() -> MacHUDConfig {
        guard let data = try? Data(contentsOf: fileURL),
              var cfg = try? JSONDecoder().decode(MacHUDConfig.self, from: data) else {
            return MacHUDConfig()
        }
        cfg.normalize()
        return cfg
    }

    func save(_ config: MacHUDConfig) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(config) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
