# 内存 / 温度桌面挂件 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 一个贴在桌面上的 AppKit 小卡片，每秒显示内存占用（活动监视器同口径）、CPU 温度（私有 HID 传感器）和 60 秒趋势折线。

**Architecture:** 纯 Swift + AppKit 单可执行文件。Model（数据结构 + 纯函数）→ 两个采样器（内存 `host_statistics64`、温度 `IOHIDEventSystemClient`）→ `MetricsStore` 环形缓冲 → `CardView` 自绘 → 无边框非激活 `NSPanel` 贴在桌面层。无第三方依赖、无子进程、无特权。

**Tech Stack:** Swift 6.4 命令行编译器（`swiftc -swift-version 5`，只有 CLT，无完整 Xcode）、AppKit、CoreGraphics、Darwin。断言测试脚本（无 XCTest）。

**Spec:** `docs/superpowers/specs/2026-12-20-mac-memory-cpu-temp-widget-design.md`

## Global Constraints

- 机器：Apple M5 / 16 GB / macOS 26.7.3 / arm64；只有 Command Line Tools → 不能用 SwiftUI 宏、不能用 XCTest、不能用 SwiftPM 资源。全部用 `swiftc` 直接编译。
- 无第三方依赖、无网络、无子进程、无 root、无辅助功能权限。
- 资源红线：常驻物理内存（footprint）≤ 40 MB；CPU 均值 < 0.2%；无子进程。
- 不抢焦点；无 Dock / Cmd-Tab / 菜单栏图标。
- 温度读不到时显示 `--°C`，不崩溃，不影响内存显示。
- 并行执行时的文件所有权（不要碰别人的文件）：
  - Core 负责人：`Sources/Model.swift`、`Sources/MemorySampler.swift`、`Sources/TempSampler.swift`、`Tests/main.swift`、`test.sh`
  - UI 负责人：`Sources/CardView.swift`、`Sources/AppDelegate.swift`、`Sources/main.swift`、`Resources/Info.plist`、`build.sh`
  - 主控：集成、构建运行、截屏、实测、`README.md`、所有 git commit
- 并行执行时不要跑 `git` 命令（主控统一提交，避免 index.lock 冲突）。

## 对外接口（两个负责人必须严格一致）

```swift
// Sources/Model.swift
struct MemoryReading: Equatable { let used: UInt64; let total: UInt64; var fraction: Double }
struct MetricsSample: Equatable { let memoryUsed: UInt64; let memoryTotal: UInt64; let temperatureC: Double?; var memoryFraction: Double }
final class MetricsStore {
    let capacity: Int
    private(set) var samples: [MetricsSample]
    init(capacity: Int = 60)
    func append(_ sample: MetricsSample)
    func clear()
}
enum Thresholds {
    static func isMemoryHigh(_ fraction: Double) -> Bool   // fraction > 0.85
    static func isTemperatureHigh(_ celsius: Double) -> Bool // celsius >= 80
}
func formatMemoryUsage(used: UInt64, total: UInt64) -> (value: String, percent: String) // ("12.3 / 16 GB", "77%")
func formatTemperature(_ celsius: Double?) -> String  // "42°C" / "--°C"
func temperatureFraction(_ celsius: Double) -> Double // 0...1，按 100°C 满格
enum Sparkline {
    static let defaultRange: ClosedRange<Double> // 30...40
    static func dynamicRange(for values: [Double], minimumSpan: Double = 10) -> ClosedRange<Double>
    static func segments(values: [Double?], range: ClosedRange<Double>, in rect: CGRect) -> [[CGPoint]]
}
enum WindowPosition {
    static func clampedOrigin(_ origin: CGPoint, size: CGSize, visibleFrames: [CGRect]) -> CGPoint
    static func defaultOrigin(size: CGSize, visibleFrame: CGRect) -> CGPoint
}

// Sources/MemorySampler.swift
enum MemorySampler {
    static let totalMemory: UInt64
    static func sample() -> MemoryReading?
    static func memoryUsedBytes(active: UInt64, inactive: UInt64, speculative: UInt64, wire: UInt64, compressor: UInt64, purgeable: UInt64, external: UInt64, pageSize: UInt64) -> UInt64
}

// Sources/TempSampler.swift
enum TempFilter {
    static let validRange: ClosedRange<Double> // 10...120
    static func isDieName(_ name: String) -> Bool  // name.lowercased().contains("tdie")
    static func isValid(_ celsius: Double) -> Bool
    static func maxDieTemperature(_ readings: [(name: String, celsius: Double)]) -> Double?
    static func maxAnyTemperature(_ readings: [(name: String, celsius: Double)]) -> Double?
}
final class TempSampler {
    init?()
    func sample() -> Double?   // 最高核心温度；读不到返回 nil
}

// Sources/CardView.swift
final class CardBackgroundView: NSVisualEffectView  // 圆角毛玻璃底
final class CardView: NSView {
    static let cardSize = NSSize(width: 232, height: 112)
    static let sparklineCapacity = 60
    var samples: [MetricsSample] { get set }   // didSet 触发重绘
}
```

---

### Task 1: Model 纯逻辑 + 测试脚本骨架

**Files:**
- Create: `Sources/Model.swift`
- Create: `Tests/main.swift`
- Create: `test.sh`

**Interfaces:**
- Consumes: 无
- Produces: 上面「对外接口」里 `Sources/Model.swift` 的全部内容

- [ ] **Step 1: 写 test.sh 和第一版 Tests/main.swift（只有 Model 测试）**

`test.sh`：

```bash
#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")"

mkdir -p build
swiftc -swift-version 5 \
    Sources/Model.swift \
    Tests/main.swift \
    -o build/CoreTests
./build/CoreTests
```

`Tests/main.swift`：

```swift
import Foundation
import CoreGraphics

var checks = 0
var failures = 0

func check(_ cond: Bool, _ msg: String, line: UInt = #line) {
    checks += 1
    if !cond { failures += 1; print("FAIL: \(msg) (line \(line))") }
}

func checkEqual<T: Equatable>(_ a: T, _ b: T, _ msg: String = "", line: UInt = #line) {
    checks += 1
    if a != b { failures += 1; print("FAIL: \(msg) got \(a), want \(b) (line \(line))") }
}

func checkApprox(_ a: Double, _ b: Double, _ tol: Double = 0.001, _ msg: String = "", line: UInt = #line) {
    checks += 1
    if abs(a - b) > tol { failures += 1; print("FAIL: \(msg) got \(a), want \(b) ± \(tol) (line \(line))") }
}

// MARK: store

let store = MetricsStore(capacity: 3)
for i in 0..<5 {
    store.append(MetricsSample(memoryUsed: UInt64(i), memoryTotal: 10, temperatureC: nil))
}
checkEqual(store.samples.count, 3, "ring capacity")
checkEqual(store.samples.map(\.memoryUsed), [2, 3, 4], "ring keeps newest")
store.clear()
checkEqual(store.samples.count, 0, "clear")

// MARK: formatting

let usage = formatMemoryUsage(used: UInt64(12.3 * 1_073_741_824), total: 17_179_869_184)
checkEqual(usage.value, "12.3 / 16 GB", "memory value text")
checkEqual(usage.percent, "77%", "memory percent text")
checkEqual(formatTemperature(42.4), "42°C", "temp format")
checkEqual(formatTemperature(nil), "--°C", "temp nil format")
checkApprox(temperatureFraction(50), 0.5, "temp fraction")
checkApprox(temperatureFraction(150), 1.0, "temp fraction clamp")
check(!Thresholds.isMemoryHigh(0.85), "memory 85% not high")
check(Thresholds.isMemoryHigh(0.86), "memory 86% high")
check(!Thresholds.isTemperatureHigh(79.9), "temp 79.9 not high")
check(Thresholds.isTemperatureHigh(80.0), "temp 80 high")

// MARK: sparkline

let rect = CGRect(x: 0, y: 0, width: 100, height: 20)
let segs = Sparkline.segments(values: [nil, nil, 0.0, 1.0], range: 0...1, in: rect)
checkEqual(segs.count, 1, "one segment")
checkEqual(segs.first?.count ?? 0, 2, "two points")
if let p0 = segs.first?[0], let p1 = segs.first?[1] {
    checkApprox(Double(p0.x), 100.0 * 2 / 3, "x of third sample")
    checkApprox(Double(p0.y), 20, "zero at bottom")
    checkApprox(Double(p1.x), 100, "last sample at right edge")
    checkApprox(Double(p1.y), 0, "one at top")
}
let gapped = Sparkline.segments(values: [0.5, nil, 0.5, 0.5], range: 0...1, in: rect)
checkEqual(gapped.count, 2, "gap splits segments")
checkEqual(gapped.first?.count ?? 0, 1, "first segment single")
let clamped = Sparkline.segments(values: [-1.0, 2.0], range: 0...1, in: rect)
checkApprox(Double(clamped.first?[0].y ?? -1), 20, "clamp low")
checkApprox(Double(clamped.first?[1].y ?? -1), 0, "clamp high")
checkEqual(Sparkline.segments(values: [0.5], range: 0...1, in: rect).count, 0, "single sample → no segment")
let r1 = Sparkline.dynamicRange(for: [40, 42])
checkApprox(r1.lowerBound, 36, "dynamic range low")
checkApprox(r1.upperBound, 46, "dynamic range high")
let r2 = Sparkline.dynamicRange(for: [40, 60])
checkApprox(r2.lowerBound, 39, "wide range low")
checkApprox(r2.upperBound, 61, "wide range high")
check(Sparkline.dynamicRange(for: []).upperBound > Sparkline.dynamicRange(for: []).lowerBound, "empty default range")

// MARK: window position

let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
let cardSize = CGSize(width: 232, height: 112)
checkEqual(WindowPosition.clampedOrigin(CGPoint(x: 100, y: 100), size: cardSize, visibleFrames: [screen]), CGPoint(x: 100, y: 100), "inside unchanged")
checkEqual(WindowPosition.clampedOrigin(CGPoint(x: -50, y: -50), size: cardSize, visibleFrames: [screen]), CGPoint(x: 0, y: 0), "clamp low")
checkEqual(WindowPosition.clampedOrigin(CGPoint(x: 2000, y: 2000), size: cardSize, visibleFrames: [screen]), CGPoint(x: 1208, y: 788), "clamp high")
checkEqual(WindowPosition.defaultOrigin(size: cardSize, visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 875)), CGPoint(x: 1192, y: 747), "default origin")

if failures == 0 {
    print("OK: \(checks) checks passed")
} else {
    print("FAILED: \(failures) of \(checks) checks")
    exit(1)
}
```

- [ ] **Step 2: 跑 `chmod +x test.sh && ./test.sh`，确认失败**（编译报错找不到 `MetricsStore` 等，属预期）

- [ ] **Step 3: 写 `Sources/Model.swift`**

```swift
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
```

- [ ] **Step 4: 跑 `./test.sh`，确认全绿**（输出 `OK: N checks passed`）

---

### Task 2: MemorySampler 内存采样

**Files:**
- Create: `Sources/MemorySampler.swift`
- Modify: `Tests/main.swift`（在 `if failures == 0 {` 之前插入内存测试块）
- Modify: `test.sh`（编译列表加入 `Sources/MemorySampler.swift`）

**Interfaces:**
- Consumes: `MemoryReading`（Task 1）
- Produces: `MemorySampler.totalMemory`、`MemorySampler.sample() -> MemoryReading?`、`MemorySampler.memoryUsedBytes(...) -> UInt64`

公式（与活动监视器「已使用内存」同口径，已在本机实测）：

    used = (active + inactive + speculative + wire + compressor − purgeable − external) × page_size

- [ ] **Step 1: 在 Tests/main.swift 的 `if failures == 0 {` 之前插入：**

```swift
// MARK: memory formula

checkEqual(
    MemorySampler.memoryUsedBytes(active: 10, inactive: 5, speculative: 2, wire: 30, compressor: 3, purgeable: 4, external: 6, pageSize: 16384),
    40 * 16384,
    "memory formula"
)
checkEqual(
    MemorySampler.memoryUsedBytes(active: 1, inactive: 0, speculative: 0, wire: 0, compressor: 0, purgeable: 100, external: 100, pageSize: 16384),
    0,
    "memory formula clamps at zero"
)

if let reading = MemorySampler.sample() {
    check(reading.total > 0, "total > 0")
    check(reading.used > 0 && reading.used <= reading.total, "used within total")
    check(reading.fraction > 0 && reading.fraction <= 1, "fraction in 0...1")
    print(String(format: "live memory: %.2f / %.2f GiB (%.1f%%)", Double(reading.used) / 1_073_741_824, Double(reading.total) / 1_073_741_824, reading.fraction * 100))
} else {
    check(false, "live memory sample failed")
}
```

- [ ] **Step 2: 更新 test.sh 的 swiftc 列表**（加 `Sources/MemorySampler.swift`），跑 `./test.sh`，确认编译失败（找不到 `MemorySampler`）

- [ ] **Step 3: 写 `Sources/MemorySampler.swift`**

```swift
import Foundation
import Darwin

enum MemorySampler {
    static let totalMemory: UInt64 = {
        var size: UInt64 = 0
        var len = MemoryLayout<UInt64>.size
        sysctlbyname("hw.memsize", &size, &len, nil, 0)
        return size
    }()

    static func sample() -> MemoryReading? {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let kr = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return nil }
        var pageSize: vm_size_t = 0
        guard host_page_size(mach_host_self(), &pageSize) == KERN_SUCCESS, pageSize > 0 else { return nil }
        let used = memoryUsedBytes(
            active: UInt64(stats.active_count),
            inactive: UInt64(stats.inactive_count),
            speculative: UInt64(stats.speculative_count),
            wire: UInt64(stats.wire_count),
            compressor: UInt64(stats.compressor_page_count),
            purgeable: UInt64(stats.purgeable_count),
            external: UInt64(stats.external_page_count),
            pageSize: UInt64(pageSize)
        )
        return MemoryReading(used: used, total: totalMemory)
    }

    static func memoryUsedBytes(active: UInt64, inactive: UInt64, speculative: UInt64, wire: UInt64, compressor: UInt64, purgeable: UInt64, external: UInt64, pageSize: UInt64) -> UInt64 {
        let positive = active + inactive + speculative + wire + compressor
        let negative = purgeable + external
        let pages = positive > negative ? positive - negative : 0
        return pages * pageSize
    }
}
```

- [ ] **Step 4: 跑 `./test.sh`，确认全绿**，并记下 `live memory:` 输出值（后面和 vm_stat 对照）

---

### Task 3: TempSampler 温度采样

**Files:**
- Create: `Sources/TempSampler.swift`
- Modify: `Tests/main.swift`（在 `if failures == 0 {` 之前插入温度测试块）
- Modify: `test.sh`（编译列表加入 `Sources/TempSampler.swift`）

**Interfaces:**
- Consumes: 无
- Produces: `TempFilter`（`isDieName`、`isValid`、`maxDieTemperature`、`maxAnyTemperature`）、`TempSampler.init?()`、`TempSampler.sample() -> Double?`

机制（本机已验证可无 root 读取）：dlopen IOKit → dlsym 5 个私有符号 → `IOHIDEventSystemClientCreate` → `CopyServices` → 按 `PrimaryUsagePage == 0xff00 && PrimaryUsage == 5` 筛温度服务 → 名字（`Product`）含 `tdie` 的为核心温度传感器 → `IOHIDServiceClientCopyEvent(service, 15, nil, 0)` + `IOHIDEventGetFloatValue(event, 15 << 16)`。过滤 10–120°C（本机有个 −22°C 垃圾值），取最高。没有 tdie 传感器时退回所有温度传感器；任何一步失败 `init` 返回 nil，上层显示 `--°C`。

- [ ] **Step 1: 在 Tests/main.swift 的 `if failures == 0 {` 之前插入：**

```swift
// MARK: temp filter

check(TempFilter.isDieName("PMU tdie1"), "die name match")
check(!TempFilter.isDieName("gas gauge battery"), "die name reject")
checkEqual(
    TempFilter.maxDieTemperature([("PMU tdie1", 41.2), ("PMU tdie2", 43.8), ("gas gauge battery", 99)]),
    43.8,
    "max die temperature ignores non-die"
)
checkEqual(
    TempFilter.maxDieTemperature([("PMU tdie1", -22), ("PMU tdie2", 41)]),
    41.0,
    "max die temperature filters garbage"
)
check(TempFilter.maxDieTemperature([]) == nil, "empty die → nil")
checkEqual(TempFilter.maxAnyTemperature([("a", 200), ("b", 35)]), 35.0, "any filter")
check(TempFilter.maxAnyTemperature([("a", -5)]) == nil, "all invalid → nil")

if let sampler = TempSampler() {
    let value = sampler.sample()
    print("live temperature: \(value.map { String(format: "%.1f°C", $0) } ?? "unavailable")")
    if let value = value {
        check(value >= 10 && value <= 120, "live temperature in valid range")
    }
} else {
    print("TempSampler init unavailable (ok on non-Apple-Silicon)")
}
```

- [ ] **Step 2: 更新 test.sh 的 swiftc 列表**（加 `Sources/TempSampler.swift`），跑 `./test.sh`，确认编译失败

- [ ] **Step 3: 写 `Sources/TempSampler.swift`**

```swift
import Foundation
import Darwin

enum TempFilter {
    static let validRange: ClosedRange<Double> = 10...120

    static func isDieName(_ name: String) -> Bool {
        name.lowercased().contains("tdie")
    }

    static func isValid(_ celsius: Double) -> Bool {
        validRange.contains(celsius)
    }

    static func maxDieTemperature(_ readings: [(name: String, celsius: Double)]) -> Double? {
        readings.filter { isDieName($0.name) && isValid($0.celsius) }.map(\.celsius).max()
    }

    static func maxAnyTemperature(_ readings: [(name: String, celsius: Double)]) -> Double? {
        readings.filter { isValid($0.celsius) }.map(\.celsius).max()
    }
}

final class TempSampler {
    private typealias ClientCreateFn = @convention(c) (CFAllocator?) -> Unmanaged<CFTypeRef>?
    private typealias CopyServicesFn = @convention(c) (CFTypeRef) -> Unmanaged<CFArray>?
    private typealias CopyPropertyFn = @convention(c) (CFTypeRef, CFString) -> Unmanaged<CFTypeRef>?
    private typealias CopyEventFn = @convention(c) (CFTypeRef, Int64, CFDictionary?, Int32) -> Unmanaged<CFTypeRef>?
    private typealias GetFloatValueFn = @convention(c) (CFTypeRef, Int32) -> Double

    private static let serviceUsagePage = 0xff00
    private static let serviceUsage = 5
    private static let temperatureEventType: Int64 = 15
    private static let temperatureField: Int32 = 15 << 16

    private let client: CFTypeRef
    private let copyEvent: CopyEventFn
    private let getFloatValue: GetFloatValueFn
    private let dieServices: [(name: String, service: CFTypeRef)]
    private let fallbackServices: [(name: String, service: CFTypeRef)]

    init?() {
        guard let handle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW) else { return nil }
        guard let createPtr = dlsym(handle, "IOHIDEventSystemClientCreate"),
              let copyServicesPtr = dlsym(handle, "IOHIDEventSystemClientCopyServices"),
              let copyPropertyPtr = dlsym(handle, "IOHIDServiceClientCopyProperty"),
              let copyEventPtr = dlsym(handle, "IOHIDServiceClientCopyEvent"),
              let getFloatPtr = dlsym(handle, "IOHIDEventGetFloatValue") else { return nil }

        let create = unsafeBitCast(createPtr, to: ClientCreateFn.self)
        let copyServices = unsafeBitCast(copyServicesPtr, to: CopyServicesFn.self)
        let copyProperty = unsafeBitCast(copyPropertyPtr, to: CopyPropertyFn.self)
        self.copyEvent = unsafeBitCast(copyEventPtr, to: CopyEventFn.self)
        self.getFloatValue = unsafeBitCast(getFloatPtr, to: GetFloatValueFn.self)

        guard let client = create(nil)?.takeRetainedValue(),
              let services = copyServices(client)?.takeRetainedValue() else { return nil }
        self.client = client

        func intProperty(_ service: CFTypeRef, _ key: String) -> Int? {
            guard let value = copyProperty(service, key as CFString)?.takeRetainedValue() else { return nil }
            return (value as? NSNumber)?.intValue
        }
        func stringProperty(_ service: CFTypeRef, _ key: String) -> String? {
            guard let value = copyProperty(service, key as CFString)?.takeRetainedValue() else { return nil }
            return value as? String
        }

        var die: [(name: String, service: CFTypeRef)] = []
        var all: [(name: String, service: CFTypeRef)] = []
        let count = CFArrayGetCount(services)
        for i in 0..<count {
            guard let raw = CFArrayGetValueAtIndex(services, i) else { continue }
            let service = unsafeBitCast(raw, to: CFTypeRef.self)
            guard intProperty(service, "PrimaryUsagePage") == Self.serviceUsagePage,
                  intProperty(service, "PrimaryUsage") == Self.serviceUsage else { continue }
            let name = stringProperty(service, "Product") ?? stringProperty(service, "Name") ?? ""
            let entry = (name: name, service: service)
            all.append(entry)
            if TempFilter.isDieName(name) { die.append(entry) }
        }
        self.dieServices = die
        self.fallbackServices = all
    }

    func sample() -> Double? {
        let services = !dieServices.isEmpty ? dieServices : fallbackServices
        guard !services.isEmpty else { return nil }
        var readings: [(name: String, celsius: Double)] = []
        readings.reserveCapacity(services.count)
        for entry in services {
            guard let event = copyEvent(entry.service, Self.temperatureEventType, nil, 0)?.takeRetainedValue() else { continue }
            let value = getFloatValue(event, Self.temperatureField)
            readings.append((entry.name, value))
        }
        return dieServices.isEmpty ? TempFilter.maxAnyTemperature(readings) : TempFilter.maxDieTemperature(readings)
    }
}
```

- [ ] **Step 4: 跑 `./test.sh`，确认全绿**。`live temperature:` 应输出 30–60°C 之间的数（本机实测约 40°C 上下）；如果是 `unavailable`，先检查服务名 / 属性键（打印所有 `PrimaryUsagePage == 0xff00` 服务的 Product 名排查）

---

### Task 4: CardView 卡片绘制

**Files:**
- Create: `Sources/CardView.swift`

**Interfaces:**
- Consumes: `MetricsSample`、`formatMemoryUsage`、`formatTemperature`、`temperatureFraction`、`Thresholds`、`Sparkline`（Task 1）
- Produces: `CardBackgroundView`、`CardView`（`cardSize = 232×112`、`sparklineCapacity = 60`、`samples` 属性）

布局（isFlipped = true，y 向下；卡片 232×112，左右留白 14）：

- 内存行：行区 y=10..30；`memorychip` 图标(11pt 次级色) + 「内存」(11pt medium 次级色) + `12.3 / 16 GB`(15pt semibold 等宽数字 主色) + 右侧 `77%`(12pt semibold 等宽数字，右对齐到 x=218)；进度条 y=33..37（高 4，胶囊）
- 温度行：行区 y=44..64；`thermometer.medium` 图标 + 「CPU 温度」+ `42°C`；进度条 y=67..71（0–100°C 满格）
- 趋势区：y=78..100（高 22），左右两半各 97 宽，间隔 10：左内存折线（固定刻度 0...1），右温度折线（`Sparkline.dynamicRange`）；1.5pt 圆头细线 + 线下渐变填充（线上 22% alpha → 线下 0%）；少于 60 个样本时左侧补 nil 右对齐
- 颜色：主色 white 0.95，次级 white 0.55，轨道 white 0.10；内存正常 `NSColor(calibratedRed: 0.31, green: 0.64, blue: 1.0, alpha: 1)`，温度正常 `(0.27, 0.85, 0.52, 1)`，告警 `(1.0, 0.42, 0.28, 1)`；进度条、百分比、折线在超阈值时切告警色
- 右键菜单：一项「退出」，action `#selector(NSApplication.terminate(_:))`，target `NSApp`，`NSMenu.popUpContextMenu(menu, with: event, for: self)`
- 背景 `CardBackgroundView`：`NSVisualEffectView`，`material = .hudWindow`、`blendingMode = .behindWindow`、`state = .active`、`appearance = NSAppearance(named: .darkAqua)`、wantsLayer + cornerRadius 14 + `cornerCurve = .continuous` + `masksToBounds` + 1px `NSColor(white: 1, alpha: 0.08)` 描边

- [ ] **Step 1: 写 `Sources/CardView.swift`**

```swift
import AppKit

final class CardBackgroundView: NSVisualEffectView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        material = .hudWindow
        blendingMode = .behindWindow
        state = .active
        appearance = NSAppearance(named: .darkAqua)
        wantsLayer = true
        layer?.cornerRadius = 14
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = 1
        layer?.borderColor = NSColor(white: 1, alpha: 0.08).cgColor
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

final class CardView: NSView {
    static let cardSize = NSSize(width: 232, height: 112)
    static let sparklineCapacity = 60

    var samples: [MetricsSample] = [] {
        didSet { needsDisplay = true }
    }

    override var isFlipped: Bool { true }

    private let textPrimary = NSColor(white: 1, alpha: 0.95)
    private let textSecondary = NSColor(white: 1, alpha: 0.55)
    private let trackColor = NSColor(white: 1, alpha: 0.10)
    private let accentMemory = NSColor(calibratedRed: 0.31, green: 0.64, blue: 1.0, alpha: 1.0)
    private let accentTemp = NSColor(calibratedRed: 0.27, green: 0.85, blue: 0.52, alpha: 1.0)
    private let accentHot = NSColor(calibratedRed: 1.0, green: 0.42, blue: 0.28, alpha: 1.0)

    override func rightMouseDown(with event: NSEvent) {
        let menu = NSMenu()
        let item = NSMenuItem(title: "退出", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        item.target = NSApp
        menu.addItem(item)
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let pad: CGFloat = 14
        let contentW = bounds.width - pad * 2

        let latest = samples.last
        let memFraction = latest?.memoryFraction ?? 0
        let temp = latest?.temperatureC
        let memHigh = Thresholds.isMemoryHigh(memFraction)
        let tempHigh = temp.map(Thresholds.isTemperatureHigh) ?? false

        // 内存行
        let memUsage = latest.map { formatMemoryUsage(used: $0.memoryUsed, total: $0.memoryTotal) }
        drawRow(
            icon: "memorychip",
            label: "内存",
            value: memUsage?.value ?? "-- / -- GB",
            rightText: memUsage?.percent ?? "--%",
            rightColor: memHigh ? accentHot : textPrimary,
            lineY: 10
        )
        drawBar(rect: CGRect(x: pad, y: 33, width: contentW, height: 4), fraction: memFraction, color: memHigh ? accentHot : accentMemory)

        // 温度行
        drawRow(
            icon: "thermometer.medium",
            label: "CPU 温度",
            value: formatTemperature(temp),
            rightText: "",
            rightColor: textPrimary,
            lineY: 44
        )
        drawBar(rect: CGRect(x: pad, y: 67, width: contentW, height: 4), fraction: temp.map(temperatureFraction) ?? 0, color: tempHigh ? accentHot : accentTemp)

        // 趋势区
        let sparkY: CGFloat = 78
        let sparkH: CGFloat = 22
        let gap: CGFloat = 10
        let halfW = (contentW - gap) / 2
        let memRect = CGRect(x: pad, y: sparkY, width: halfW, height: sparkH)
        let tempRect = CGRect(x: pad + halfW + gap, y: sparkY, width: halfW, height: sparkH)

        let padCount = max(0, Self.sparklineCapacity - samples.count)
        let memValues: [Double?] = Array(repeating: nil, count: padCount) + samples.map { $0.memoryFraction }
        let tempValues: [Double?] = Array(repeating: nil, count: padCount) + samples.map { $0.temperatureC }
        let tempRange = Sparkline.dynamicRange(for: tempValues.compactMap { $0 })

        drawSparkline(values: memValues, range: 0...1, rect: memRect, color: memHigh ? accentHot : accentMemory)
        drawSparkline(values: tempValues, range: tempRange, rect: tempRect, color: tempHigh ? accentHot : accentTemp)
    }

    private func drawRow(icon: String, label: String, value: String, rightText: String, rightColor: NSColor, lineY: CGFloat) {
        let lineH: CGFloat = 20
        var x: CGFloat = 14

        if let image = symbol(icon, pointSize: 11, color: textSecondary) {
            let size = image.size
            image.draw(in: CGRect(x: x, y: lineY + (lineH - size.height) / 2, width: size.width, height: size.height))
            x += size.width + 5
        }

        let labelAttr = NSAttributedString(string: label, attributes: [
            .font: NSFont.systemFont(ofSize: 11, weight: .medium),
            .foregroundColor: textSecondary,
        ])
        let labelSize = labelAttr.size()
        labelAttr.draw(at: CGPoint(x: x, y: lineY + (lineH - labelSize.height) / 2))
        x += labelSize.width + 10

        let valueAttr = NSAttributedString(string: value, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 15, weight: .semibold),
            .foregroundColor: textPrimary,
        ])
        let valueSize = valueAttr.size()
        valueAttr.draw(at: CGPoint(x: x, y: lineY + (lineH - valueSize.height) / 2))

        if !rightText.isEmpty {
            let rightAttr = NSAttributedString(string: rightText, attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold),
                .foregroundColor: rightColor,
            ])
            let rightSize = rightAttr.size()
            rightAttr.draw(at: CGPoint(x: bounds.width - 14 - rightSize.width, y: lineY + (lineH - rightSize.height) / 2))
        }
    }

    private func drawBar(rect: CGRect, fraction: Double, color: NSColor) {
        let radius = rect.height / 2
        trackColor.setFill()
        NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()

        let f = CGFloat(min(max(fraction, 0), 1))
        let fillW = rect.width * f
        guard fillW > 0.5 else { return }
        color.setFill()
        let fillRect = CGRect(x: rect.minX, y: rect.minY, width: max(fillW, rect.height), height: rect.height)
        NSBezierPath(roundedRect: fillRect, xRadius: radius, yRadius: radius).fill()
    }

    private func drawSparkline(values: [Double?], range: ClosedRange<Double>, rect: CGRect, color: NSColor) {
        for seg in Sparkline.segments(values: values, range: range, in: rect) where seg.count >= 2 {
            let fill = NSBezierPath()
            fill.move(to: CGPoint(x: seg[0].x, y: rect.maxY))
            for p in seg { fill.line(to: p) }
            fill.line(to: CGPoint(x: seg[seg.count - 1].x, y: rect.maxY))
            fill.close()
            NSGraphicsContext.saveGraphicsState()
            fill.addClip()
            if let gradient = NSGradient(starting: color.withAlphaComponent(0.22), ending: color.withAlphaComponent(0.0)) {
                gradient.draw(in: fill.bounds, angle: 90) // 翻转视图里方向反了就把 90 改成 -90
            }
            NSGraphicsContext.restoreGraphicsState()

            let line = NSBezierPath()
            line.move(to: seg[0])
            for p in seg.dropFirst() { line.line(to: p) }
            line.lineWidth = 1.5
            line.lineCapStyle = .round
            line.lineJoinStyle = .round
            color.setStroke()
            line.stroke()
        }
    }

    private func symbol(_ name: String, pointSize: CGFloat, color: NSColor) -> NSImage? {
        guard let base = NSImage(systemSymbolName: name, accessibilityDescription: nil) else { return nil }
        let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .medium)
            .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
        return base.withSymbolConfiguration(config)
    }
}
```

- [ ] **Step 2: 语法检查**：`swiftc -parse -swift-version 5 Sources/CardView.swift`
- [ ] **Step 3: 如果 Core 三个文件已就绪，做类型检查**：`swiftc -typecheck -swift-version 5 Sources/Model.swift Sources/MemorySampler.swift Sources/TempSampler.swift Sources/CardView.swift`（没就绪就跳过，留给主控集成时查）

---

### Task 5: 窗口 / 定时器 / 入口 / 构建脚本

**Files:**
- Create: `Sources/AppDelegate.swift`
- Create: `Sources/main.swift`
- Create: `Resources/Info.plist`
- Create: `build.sh`

**Interfaces:**
- Consumes: Task 1–4 全部
- Produces: `AppDelegate`、`CardPanel`、`main.swift` 入口（支持 `--dump`）、`build.sh` → `build/MacMemoryCPUTempWidget.app`

- [ ] **Step 1: 写 `Sources/AppDelegate.swift`**

```swift
import AppKit

final class CardPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var panel: CardPanel!
    private var cardView: CardView!
    private let store = MetricsStore(capacity: CardView.sparklineCapacity)
    private var tempSampler: TempSampler?
    private var timer: Timer?

    private static let originXKey = "cardOriginX"
    private static let originYKey = "cardOriginY"

    func applicationDidFinishLaunching(_ notification: Notification) {
        tempSampler = TempSampler()
        setupPanel()
        observeSleepWake()
        sampleOnce()
        startTimer()
    }

    private func setupPanel() {
        let size = CardView.cardSize
        let screens = NSScreen.screens
        let visibleFrames = screens.map { $0.visibleFrame }
        let defaults = UserDefaults.standard
        let origin: NSPoint
        if defaults.object(forKey: Self.originXKey) != nil, defaults.object(forKey: Self.originYKey) != nil {
            let saved = CGPoint(x: defaults.double(forKey: Self.originXKey), y: defaults.double(forKey: Self.originYKey))
            origin = WindowPosition.clampedOrigin(saved, size: size, visibleFrames: visibleFrames)
        } else if let main = NSScreen.main ?? screens.first {
            origin = WindowPosition.defaultOrigin(size: size, visibleFrame: main.visibleFrame)
        } else {
            origin = CGPoint(x: 100, y: 100)
        }

        let panel = CardPanel(
            contentRect: NSRect(origin: origin, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        if ProcessInfo.processInfo.environment["MACMEMCPUTEMP_FLOAT"] == "1" {
            panel.level = .floating // 仅用于截屏验证
        } else {
            panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        }
        panel.delegate = self

        let background = CardBackgroundView(frame: NSRect(origin: .zero, size: size))
        let card = CardView(frame: NSRect(origin: .zero, size: size))
        card.autoresizingMask = [.width, .height]
        background.addSubview(card)
        panel.contentView = background
        panel.orderFrontRegardless()

        self.panel = panel
        self.cardView = card
    }

    func windowDidMove(_ notification: Notification) {
        let origin = panel.frame.origin
        let defaults = UserDefaults.standard
        defaults.set(Double(origin.x), forKey: Self.originXKey)
        defaults.set(Double(origin.y), forKey: Self.originYKey)
    }

    private func sampleOnce() {
        guard let reading = MemorySampler.sample() else { return }
        let sample = MetricsSample(memoryUsed: reading.used, memoryTotal: reading.total, temperatureC: tempSampler?.sample())
        store.append(sample)
        cardView.samples = store.samples
    }

    private func startTimer() {
        timer?.invalidate()
        let t = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.sampleOnce()
        }
        t.tolerance = 0.2
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    private func observeSleepWake() {
        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(self, selector: #selector(pause), name: NSWorkspace.screensDidSleepNotification, object: nil)
        ws.addObserver(self, selector: #selector(pause), name: NSWorkspace.willSleepNotification, object: nil)
        ws.addObserver(self, selector: #selector(resume), name: NSWorkspace.screensDidWakeNotification, object: nil)
        ws.addObserver(self, selector: #selector(resume), name: NSWorkspace.didWakeNotification, object: nil)

        let dnc = DistributedNotificationCenter.default()
        dnc.addObserver(self, selector: #selector(pause), name: NSNotification.Name("com.apple.screenIsLocked"), object: nil)
        dnc.addObserver(self, selector: #selector(resume), name: NSNotification.Name("com.apple.screenIsUnlocked"), object: nil)
    }

    @objc private func pause() {
        stopTimer()
    }

    @objc private func resume() {
        store.clear()
        cardView.samples = []
        sampleOnce()
        if timer == nil {
            startTimer()
        }
    }
}
```

- [ ] **Step 2: 写 `Sources/main.swift`**

```swift
import AppKit

if CommandLine.arguments.contains("--dump") {
    if let r = MemorySampler.sample() {
        print(String(format: "memory: %.2f / %.2f GiB (%.1f%%)", Double(r.used) / 1_073_741_824, Double(r.total) / 1_073_741_824, r.fraction * 100))
    } else {
        print("memory: unavailable")
    }
    if let sampler = TempSampler(), let t = sampler.sample() {
        print(String(format: "temperature: %.1f°C", t))
    } else {
        print("temperature: unavailable")
    }
    exit(0)
}

let app = NSApplication.shared
_ = app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
```

- [ ] **Step 3: 写 `Resources/Info.plist`**

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key>
    <string>local.macmemorycputempwidget</string>
    <key>CFBundleName</key>
    <string>MacMemoryCPUTempWidget</string>
    <key>CFBundleExecutable</key>
    <string>MacMemoryCPUTempWidget</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
```

- [ ] **Step 4: 写 `build.sh`**

```bash
#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")"

mkdir -p build
swiftc -O -swift-version 5 \
    Sources/Model.swift \
    Sources/MemorySampler.swift \
    Sources/TempSampler.swift \
    Sources/CardView.swift \
    Sources/AppDelegate.swift \
    Sources/main.swift \
    -o build/MacMemoryCPUTempWidget

APP=build/MacMemoryCPUTempWidget.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp build/MacMemoryCPUTempWidget "$APP/Contents/MacOS/MacMemoryCPUTempWidget"
cp Resources/Info.plist "$APP/Contents/Info.plist"
codesign --force --sign - "$APP"
echo "built $APP"
```

- [ ] **Step 5: `chmod +x build.sh`；如果 Core 就绪，跑 `./build.sh` 并跑 `./build/MacMemoryCPUTempWidget.app/Contents/MacOS/MacMemoryCPUTempWidget --dump`，应打印 `memory: ... GiB (...)` 和 `temperature: ...°C`**

---

### Task 6: 集成、运行、截屏与资源实测（主控执行）

**Files:** 可能微调 `Sources/CardView.swift`（视觉）、`Sources/AppDelegate.swift`（行为 bug）

- [ ] **Step 1:** `./test.sh` 全绿；`./build.sh` 成功
- [ ] **Step 2:** `--dump` 输出内存与同一时刻 `vm_stat` 公式算出的值吻合（差 < 0.3 GiB，采样时间差导致），温度在 20–100°C
- [ ] **Step 3:** 启动 `open build/MacMemoryCPUTempWidget.app`，或 `MACMEMCPUTEMP_FLOAT=1 ./build/MacMemoryCPUTempWidget.app/Contents/MacOS/MacMemoryCPUTempWidget &`（临时置顶用于截屏）
- [ ] **Step 4:** 截屏目检 `screencapture -x /tmp/macmemcputemp.png`，看卡片是否清晰好看、折线在动（隔 2 秒再截一张对比）、渐变方向是否正确；不满足就改 `CardView.swift` 再截，直到满意
- [ ] **Step 5:** 资源实测（正常桌面层级下，运行 ≥ 30 秒后）：
  - `ps -axo pid,rss,comm | grep MacMemoryCPUTempWidget` 找 PID
  - `footprint -p <pid> | grep -i "physical footprint"` 或 `vmmap --summary <pid> | grep -i phys` → 物理内存 ≤ 40 MB
  - `top -l 30 -s 1 -pid <pid> -stats pid,cpu | tail -20 | awk '{s+=$2; n++} END {print s/n}'` → 均值 < 0.2
  - `pgrep -P <pid>` 为空（无子进程）
- [ ] **Step 6:** 行为检查：`defaults read local.macmemorycputempwidget` 无位置键 → 首次出现在主屏右上角；拖动后 `defaults read` 出现 `cardOriginX/Y`；重启后位置恢复；右键出现「退出」菜单（可截图或手动确认）；`lsappinfo` 确认是 UIElement（无 Dock 图标）
- [ ] **Step 7:** 主控把所有源码提交（按范围分 commit）

---

### Task 7: README 与收尾（主控执行）

**Files:**
- Create: `README.md`

- [ ] **Step 1: 写 README.md**（中文，简短直白、像手写的，不要 AI 味，约 25 行）：

```markdown
# MacMemoryCPUTempWidget

贴在桌面上的内存 / 温度小卡片。显示内存占用、CPU 温度、进度条和 60 秒趋势线。

## 用法

    ./build.sh
    open build/MacMemoryCPUTempWidget.app

卡片出现在桌面右上角，按住拖动，右键退出，位置会记住。
开机自启：系统设置 → 通用 → 登录项，把 build/MacMemoryCPUTempWidget.app 加进去。

    ./test.sh    # 跑测试
    ./build/MacMemoryCPUTempWidget.app/Contents/MacOS/MacMemoryCPUTempWidget --dump    # 打一行当前读数

## 说明

- 纯 AppKit，无依赖，swiftc 直接编译，不需要 Xcode。
- 内存口径和活动监视器「已使用内存」一致（App + 联动 + 压缩）。
- 温度走 Apple Silicon 的私有 HID 传感器接口（PMU tdie），不用 root；系统升级后如果读不到会显示 --°C，内存照常。
- 贴在桌面（普通窗口下面），不抢焦点，没 Dock 图标，不联网，无子进程。
```

- [ ] **Step 2:** 最终 `./test.sh` + `./build.sh` 再跑一遍；`git status` 干净；提交 README
