import Foundation
import CoreGraphics

struct MemoryReading: Equatable {
    let used: UInt64
    let total: UInt64

    var fraction: Double { total > 0 ? Double(used) / Double(total) : 0 }
}

struct MetricsSample: Equatable {
    let memoryUsed: UInt64
    let memoryTotal: UInt64
    let temperatureC: Double?

    var memoryFraction: Double { memoryTotal > 0 ? Double(memoryUsed) / Double(memoryTotal) : 0 }
}

final class MetricsStore {
    let capacity: Int
    private(set) var samples: [MetricsSample] = []

    init(capacity: Int = 60) {
        self.capacity = capacity
    }

    func append(_ sample: MetricsSample) {
        samples.append(sample)
        if samples.count > capacity {
            samples.removeFirst(samples.count - capacity)
        }
    }

    func clear() {
        samples.removeAll(keepingCapacity: true)
    }
}

enum Thresholds {
    static func isMemoryHigh(_ fraction: Double) -> Bool { fraction > 0.85 }
    static func isTemperatureHigh(_ celsius: Double) -> Bool { celsius >= 80 }
}

func formatMemoryUsage(used: UInt64, total: UInt64) -> (value: String, percent: String) {
    let gib = 1_073_741_824.0
    let usedGB = Double(used) / gib
    let totalGB = Double(total) / gib
    let totalText = totalGB == totalGB.rounded()
        ? String(format: "%.0f", totalGB)
        : String(format: "%.1f", totalGB)
    let value = String(format: "%.1f / %@ GB", usedGB, totalText)
    let pct = total > 0 ? Int((Double(used) / Double(total) * 100).rounded()) : 0
    return (value, "\(pct)%")
}

func formatTemperature(_ celsius: Double?) -> String {
    guard let c = celsius else { return "--°C" }
    return "\(Int(c.rounded()))°C"
}

func temperatureFraction(_ celsius: Double) -> Double {
    min(max(celsius / 100.0, 0), 1)
}

enum Sparkline {
    static let defaultRange: ClosedRange<Double> = 30...40

    static func dynamicRange(for values: [Double], minimumSpan: Double = 10) -> ClosedRange<Double> {
        guard let lo = values.min(), let hi = values.max() else { return defaultRange }
        var lower = lo - 1
        var upper = hi + 1
        let span = upper - lower
        if span < minimumSpan {
            let pad = (minimumSpan - span) / 2
            lower -= pad
            upper += pad
        }
        return lower...upper
    }

    static func segments(values: [Double?], range: ClosedRange<Double>, in rect: CGRect) -> [[CGPoint]] {
        guard values.count > 1, rect.width > 0, rect.height > 0, range.upperBound > range.lowerBound else { return [] }
        let span = range.upperBound - range.lowerBound
        var result: [[CGPoint]] = []
        var current: [CGPoint] = []
        for (i, v) in values.enumerated() {
            guard let v = v else {
                if !current.isEmpty {
                    result.append(current)
                    current = []
                }
                continue
            }
            let x = rect.minX + rect.width * CGFloat(i) / CGFloat(values.count - 1)
            let t = min(max((v - range.lowerBound) / span, 0), 1)
            let y = rect.maxY - rect.height * CGFloat(t)
            current.append(CGPoint(x: x, y: y))
        }
        if !current.isEmpty { result.append(current) }
        return result
    }
}

enum WindowPosition {
    static func clampedOrigin(_ origin: CGPoint, size: CGSize, visibleFrames: [CGRect]) -> CGPoint {
        guard !visibleFrames.isEmpty else { return origin }
        let frame = CGRect(origin: origin, size: size)
        var best = visibleFrames[0]
        var bestArea: CGFloat = -1
        for vf in visibleFrames {
            let inter = vf.intersection(frame)
            let area = inter.isNull ? 0 : inter.width * inter.height
            if area > bestArea {
                bestArea = area
                best = vf
            }
        }
        let x = min(max(origin.x, best.minX), max(best.minX, best.maxX - size.width))
        let y = min(max(origin.y, best.minY), max(best.minY, best.maxY - size.height))
        return CGPoint(x: x, y: y)
    }

    static func defaultOrigin(size: CGSize, visibleFrame: CGRect) -> CGPoint {
        CGPoint(x: visibleFrame.maxX - size.width - 16, y: visibleFrame.maxY - size.height - 16)
    }
}
