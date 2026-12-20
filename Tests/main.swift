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

func checkApprox(_ a: Double, _ b: Double, _ msg: String = "", _ tol: Double = 0.001, line: UInt = #line) {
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

let cardSize = CGSize(width: 232, height: 112)
checkEqual(WindowPosition.defaultOrigin(size: cardSize, visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 875)), CGPoint(x: 1192, y: 747), "default origin")

// MARK: language

checkEqual(UILanguage.resolve(preferred: "zh-Hans-CN"), .zhHans, "zh-Hans-CN → zh")
checkEqual(UILanguage.resolve(preferred: "zh-Hans"), .zhHans, "zh-Hans → zh")
checkEqual(UILanguage.resolve(preferred: "zh-CN"), .zhHans, "zh-CN → zh")
checkEqual(UILanguage.resolve(preferred: "zh-SG"), .zhHans, "zh-SG → zh")
checkEqual(UILanguage.resolve(preferred: "zh"), .zhHans, "zh → zh")
checkEqual(UILanguage.resolve(preferred: "zh-Hant-TW"), .en, "zh-Hant-TW → en")
checkEqual(UILanguage.resolve(preferred: "zh-TW"), .en, "zh-TW → en")
checkEqual(UILanguage.resolve(preferred: "zh-HK"), .en, "zh-HK → en")
checkEqual(UILanguage.resolve(preferred: "en-US"), .en, "en-US → en")
checkEqual(UILanguage.resolve(preferred: "ja-JP"), .en, "ja-JP → en")
checkEqual(UILanguage.resolve(preferred: nil), .en, "nil → en")
checkEqual(UILanguage.resolve(preferred: ""), .en, "empty → en")
checkEqual(UILanguage.zhHans.memoryLabel, "内存", "zh memory label")
checkEqual(UILanguage.zhHans.temperatureLabel, "CPU 温度", "zh temp label")
checkEqual(UILanguage.en.memoryLabel, "Memory", "en memory label")
checkEqual(UILanguage.en.temperatureLabel, "CPU Temp", "en temp label")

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

// MARK: SMC codec / CPU keys

checkEqual(SMCCodec.fourCC("Tp00"), 0x54703030, "fourcc encode")
checkEqual(SMCCodec.fourCCString(0x54703030), "Tp00", "fourcc decode")
check(SMCCodec.fourCC("Tp0") == nil, "fourcc rejects short string")
check(SMCCodec.fourCC("Tp000") == nil, "fourcc rejects long string")
checkEqual(SMCCodec.floatType, SMCCodec.fourCC("flt ") ?? 0, "flt type matches fourcc")
checkEqual(SMCCodec.sp78Type, SMCCodec.fourCC("sp78") ?? 0, "sp78 type matches fourcc")
check(SMCCodec.isTemperatureType(SMCCodec.floatType), "flt is temperature type")
check(SMCCodec.isTemperatureType(SMCCodec.sp78Type), "sp78 is temperature type")
check(!SMCCodec.isTemperatureType(SMCCodec.fourCC("ui8 ") ?? 0), "ui8 is not temperature type")
check(TempFilter.isCPUKey("Tp00"), "cpu key Tp")
check(TempFilter.isCPUKey("Te04"), "cpu key Te")
check(!TempFilter.isCPUKey("TpD0"), "power delivery key rejected")
check(!TempFilter.isCPUKey("TeD0"), "TeD power delivery key rejected")
check(!TempFilter.isCPUKey("tp00"), "lowercase cpu key rejected")
check(!TempFilter.isCPUKey("TP00"), "uppercase cpu key rejected")
check(!TempFilter.isCPUKey("Tp0"), "short cpu key rejected")
check(!TempFilter.isCPUKey("Tp000"), "long cpu key rejected")
check(!TempFilter.isCPUKey("Tg0U"), "gpu key rejected")
check(!TempFilter.isCPUKey("TCMb"), "aggregate key not core key")
checkEqual(
    TempFilter.maxCPUTemperature([("Tp00", 44.2), ("Te04", 46.8), ("Tg0U", 80), ("TpD0", 99)]),
    46.8,
    "max cpu temperature ignores non-cpu keys"
)
checkEqual(
    TempFilter.maxCPUTemperature([("Tp00", -5), ("Te04", 200)]),
    nil,
    "max cpu temperature filters garbage"
)
check(TempFilter.maxCPUTemperature([]) == nil, "empty cpu readings → nil")
check(TempFilter.isValid(10), "valid range low boundary")
check(TempFilter.isValid(120), "valid range high boundary")
check(!TempFilter.isValid(9.9), "valid range below")
check(!TempFilter.isValid(120.1), "valid range above")

var floatBytes = [UInt8](repeating: 0, count: 4)
withUnsafeBytes(of: Float(42.5)) { floatBytes = Array($0) }
checkApprox(SMCCodec.decodeTemperature(type: SMCCodec.floatType, bytes: floatBytes, size: 4) ?? -1, 42.5, "decode flt")
check(SMCCodec.decodeTemperature(type: SMCCodec.floatType, bytes: [0x00, 0x00, 0xc0, 0x7f], size: 4) == nil, "decode flt NaN → nil")
check(SMCCodec.decodeTemperature(type: SMCCodec.floatType, bytes: [0x00, 0x00, 0x80, 0x7f], size: 4) == nil, "decode flt inf → nil")
check(SMCCodec.decodeTemperature(type: SMCCodec.floatType, bytes: [0x00, 0x00], size: 2) == nil, "decode flt short → nil")
checkApprox(SMCCodec.decodeTemperature(type: SMCCodec.sp78Type, bytes: [0x29, 0x80], size: 2) ?? -1, 41.5, "decode sp78")
checkApprox(SMCCodec.decodeTemperature(type: SMCCodec.sp78Type, bytes: [0xff, 0x80], size: 2) ?? 1, -0.5, "decode sp78 negative")
check(SMCCodec.decodeTemperature(type: SMCCodec.sp78Type, bytes: [0x29], size: 1) == nil, "decode sp78 short → nil")
let ui8Type = SMCCodec.fourCC("ui8 ") ?? 0
check(SMCCodec.decodeTemperature(type: ui8Type, bytes: [0x20], size: 1) == nil, "decode non-temperature type → nil")

if let smcSampler = SMCTempSampler() {
    let value = smcSampler.sample()
    print("live SMC temperature: \(value.map { String(format: "%.1f°C", $0) } ?? "unavailable")")
    if let value = value {
        check(TempFilter.isValid(value), "live SMC temperature in valid range")
    }
} else {
    print("SMCTempSampler unavailable (ok on non-Apple-Silicon / VM)")
}

if let sampler = TempSampler() {
    let value = sampler.sample()
    print("live temperature: \(value.map { String(format: "%.1f°C", $0) } ?? "unavailable")")
    if let value = value {
        check(value >= 10 && value <= 120, "live temperature in valid range")
    }
} else {
    print("TempSampler init unavailable (ok on non-Apple-Silicon)")
}

if failures == 0 {
    print("OK: \(checks) checks passed")
} else {
    print("FAILED: \(failures) of \(checks) checks")
    exit(1)
}
