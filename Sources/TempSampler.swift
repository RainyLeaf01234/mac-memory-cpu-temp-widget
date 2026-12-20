import Foundation
import Darwin
import IOKit

enum TempFilter {
    static let validRange: ClosedRange<Double> = 10...120

    static func isDieName(_ name: String) -> Bool {
        name.lowercased().contains("tdie")
    }

    static func isCPUKey(_ key: String) -> Bool {
        let chars = Array(key)
        guard chars.count == 4, chars[0] == "T" else { return false }
        // M1 的 TpD* 是供电芯片温度，不是 CPU
        return (chars[1] == "p" || chars[1] == "e") && chars[2] != "D"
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

    static func maxCPUTemperature(_ readings: [(key: String, celsius: Double)]) -> Double? {
        readings.filter { isCPUKey($0.key) && isValid($0.celsius) }.map(\.celsius).max()
    }
}

enum SMCCodec {
    static let floatType: UInt32 = 0x666c_7420 // "flt "
    static let sp78Type: UInt32 = 0x7370_3738 // "sp78"

    static func fourCC(_ string: String) -> UInt32? {
        let bytes = Array(string.utf8)
        guard bytes.count == 4 else { return nil }
        return UInt32(bytes[0]) << 24 | UInt32(bytes[1]) << 16 | UInt32(bytes[2]) << 8 | UInt32(bytes[3])
    }

    static func fourCCString(_ value: UInt32) -> String {
        String(bytes: [
            UInt8((value >> 24) & 0xff),
            UInt8((value >> 16) & 0xff),
            UInt8((value >> 8) & 0xff),
            UInt8(value & 0xff),
        ], encoding: .ascii) ?? ""
    }

    static func isTemperatureType(_ type: UInt32) -> Bool {
        type == floatType || type == sp78Type
    }

    static func decodeTemperature(type: UInt32, bytes: [UInt8], size: Int) -> Double? {
        switch type {
        case floatType:
            guard size >= 4, bytes.count >= 4 else { return nil }
            let bits = UInt32(bytes[0]) | UInt32(bytes[1]) << 8 | UInt32(bytes[2]) << 16 | UInt32(bytes[3]) << 24
            let value = Double(Float(bitPattern: bits))
            return value.isFinite ? value : nil
        case sp78Type:
            guard size >= 2, bytes.count >= 2 else { return nil }
            let raw = Int16(bitPattern: UInt16(bytes[0]) << 8 | UInt16(bytes[1]))
            return Double(raw) / 256.0
        default:
            return nil
        }
    }
}

final class SMCTempSampler {
    private struct Key {
        let code: UInt32
        let name: String
        let type: UInt32
        let size: Int
    }

    private static let selector: UInt32 = 2
    private static let cmdReadBytes: UInt8 = 5
    private static let cmdReadIndex: UInt8 = 8
    private static let cmdReadKeyInfo: UInt8 = 9
    private static let structSize = 80

    private var connection: io_connect_t
    private let keys: [Key]

    init?() {
        guard let connection = Self.openConnection() else { return nil }
        guard let keys = Self.discoverCPUKeys(connection: connection), !keys.isEmpty else {
            IOServiceClose(connection)
            return nil
        }
        self.connection = connection
        self.keys = keys
    }

    deinit {
        IOServiceClose(connection)
    }

    func sample() -> Double? {
        var readings: [(key: String, celsius: Double)] = []
        readings.reserveCapacity(keys.count)
        for key in keys {
            guard let bytes = Self.readBytes(connection, key: key.code, size: key.size),
                  let value = SMCCodec.decodeTemperature(type: key.type, bytes: bytes, size: key.size),
                  TempFilter.isValid(value) else { continue }
            readings.append((key.name, value))
        }
        return TempFilter.maxCPUTemperature(readings)
    }

    func reset() {
        guard let fresh = Self.openConnection() else { return }
        IOServiceClose(connection)
        connection = fresh
    }

    private static func openConnection() -> io_connect_t? {
        guard let matching = IOServiceMatching("AppleSMC") else { return nil }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        var connection: io_connect_t = 0
        let result = IOServiceOpen(service, mach_task_self_, 0, &connection)
        guard result == KERN_SUCCESS, connection != 0 else {
            if connection != 0 { IOServiceClose(connection) }
            return nil
        }
        return connection
    }

    private static func discoverCPUKeys(connection: io_connect_t) -> [Key]? {
        guard let count = keyCount(connection), count > 0, count < 100_000 else { return nil }
        var keys: [Key] = []
        for index in 0..<count {
            guard let name = keyName(connection, at: UInt32(index)), TempFilter.isCPUKey(name) else { continue }
            guard let code = SMCCodec.fourCC(name), let info = keyInfo(connection, key: code),
                  SMCCodec.isTemperatureType(info.type) else { continue }
            let size = Int(info.size)
            guard size >= 2, size <= 32 else { continue }
            keys.append(Key(code: code, name: name, type: info.type, size: size))
        }
        return keys
    }

    private static func keyCount(_ connection: io_connect_t) -> Int? {
        guard let key = SMCCodec.fourCC("#KEY"), let info = keyInfo(connection, key: key),
              let bytes = readBytes(connection, key: key, size: min(Int(info.size), 4)),
              bytes.count >= 4 else { return nil }
        let count = UInt32(bytes[0]) << 24 | UInt32(bytes[1]) << 16 | UInt32(bytes[2]) << 8 | UInt32(bytes[3])
        return Int(count)
    }

    private static func keyName(_ connection: io_connect_t, at index: UInt32) -> String? {
        var input = [UInt8](repeating: 0, count: structSize)
        putU32(index, into: &input, at: 44)
        input[42] = cmdReadIndex
        guard let output = exchange(connection, input: input, minOutput: 4) else { return nil }
        let name = SMCCodec.fourCCString(u32(in: output, at: 0))
        return name.count == 4 ? name : nil
    }

    private static func keyInfo(_ connection: io_connect_t, key: UInt32) -> (size: UInt32, type: UInt32)? {
        var input = [UInt8](repeating: 0, count: structSize)
        putU32(key, into: &input, at: 0)
        input[42] = cmdReadKeyInfo
        guard let output = exchange(connection, input: input, minOutput: 36) else { return nil }
        return (u32(in: output, at: 28), u32(in: output, at: 32))
    }

    private static func readBytes(_ connection: io_connect_t, key: UInt32, size: Int) -> [UInt8]? {
        guard size > 0, size <= 32 else { return nil }
        var input = [UInt8](repeating: 0, count: structSize)
        putU32(key, into: &input, at: 0)
        putU32(UInt32(size), into: &input, at: 28)
        input[42] = cmdReadBytes
        guard let output = exchange(connection, input: input, minOutput: 48 + size) else { return nil }
        return Array(output[48..<(48 + size)])
    }

    private static func exchange(_ connection: io_connect_t, input: [UInt8], minOutput: Int) -> [UInt8]? {
        var output = [UInt8](repeating: 0, count: structSize)
        var outputSize = structSize
        let kr = input.withUnsafeBytes { inputRaw in
            output.withUnsafeMutableBytes { outputRaw in
                IOConnectCallStructMethod(
                    connection,
                    selector,
                    inputRaw.baseAddress,
                    structSize,
                    outputRaw.baseAddress,
                    &outputSize
                )
            }
        }
        guard kr == KERN_SUCCESS, outputSize >= max(minOutput, 41), output[40] == 0 else { return nil }
        return output
    }

    private static func putU32(_ value: UInt32, into buffer: inout [UInt8], at offset: Int) {
        buffer[offset] = UInt8(truncatingIfNeeded: value)
        buffer[offset + 1] = UInt8(truncatingIfNeeded: value >> 8)
        buffer[offset + 2] = UInt8(truncatingIfNeeded: value >> 16)
        buffer[offset + 3] = UInt8(truncatingIfNeeded: value >> 24)
    }

    private static func u32(in buffer: [UInt8], at offset: Int) -> UInt32 {
        UInt32(buffer[offset])
            | UInt32(buffer[offset + 1]) << 8
            | UInt32(buffer[offset + 2]) << 16
            | UInt32(buffer[offset + 3]) << 24
    }
}

final class HIDTempSampler {
    private typealias ClientCreateFn = @convention(c) (CFAllocator?) -> Unmanaged<CFTypeRef>?
    private typealias CopyServicesFn = @convention(c) (CFTypeRef) -> Unmanaged<CFArray>?
    private typealias CopyPropertyFn = @convention(c) (CFTypeRef, CFString) -> Unmanaged<CFTypeRef>?
    private typealias CopyEventFn = @convention(c) (CFTypeRef, Int64, CFDictionary?, Int32) -> Unmanaged<CFTypeRef>?
    private typealias GetFloatValueFn = @convention(c) (CFTypeRef, Int32) -> Double

    private static let serviceUsagePage = 0xff00
    private static let serviceUsage = 5
    private static let temperatureEventType: Int64 = 15
    private static let temperatureField: Int32 = 15 << 16

    // 需保活，services 归属于它
    private let client: CFTypeRef
    private let copyEvent: CopyEventFn
    private let getFloatValue: GetFloatValueFn
    private let activeServices: [(name: String, service: CFTypeRef)]
    private let retainedServices: CFArray // 保活，避免 activeServices 里的引用悬垂
    private var cached: [Double?]
    private var cursor = 0
    private var didInitialSweep = false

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
        self.retainedServices = services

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
        let active = die.isEmpty ? all : die
        self.activeServices = active
        self.cached = Array(repeating: nil, count: active.count)
    }

    // 每个传感器的 CopyEvent 是一次 ~0.8 ms 的同步 IPC，24 个全读每秒要 ~20 ms；
    // 首次全量，之后每 tick 只读 1 个（约 24 s 转完一轮），返回各传感器最近一次有效读数的最大值。
    func sample() -> Double? {
        let services = activeServices
        guard !services.isEmpty else { return nil }
        if didInitialSweep {
            let i = cursor
            cursor = (i + 1) % services.count
            cached[i] = read(services[i].service)
        } else {
            didInitialSweep = true
            for i in services.indices { cached[i] = read(services[i].service) }
        }
        return cached.compactMap { $0 }.max()
    }

    // 唤醒后清掉休眠前的旧读数，下一次 sample() 重新全量扫描
    func reset() {
        cached = Array(repeating: nil, count: activeServices.count)
        cursor = 0
        didInitialSweep = false
    }

    private func read(_ service: CFTypeRef) -> Double? {
        guard let event = copyEvent(service, Self.temperatureEventType, nil, 0)?.takeRetainedValue() else { return nil }
        let value = getFloatValue(event, Self.temperatureField)
        return TempFilter.isValid(value) ? value : nil
    }
}

final class TempSampler {
    private let smc: SMCTempSampler?
    private var hid: HIDTempSampler?
    private var triedHIDFallback = false

    init?() {
        if let smc = SMCTempSampler() {
            self.smc = smc
        } else if let hid = HIDTempSampler() {
            self.smc = nil
            self.hid = hid
            self.triedHIDFallback = true
        } else {
            return nil
        }
    }

    func sample() -> Double? {
        if let value = smc?.sample() { return value }
        if !triedHIDFallback {
            triedHIDFallback = true
            hid = HIDTempSampler()
        }
        return hid?.sample()
    }

    func reset() {
        smc?.reset()
        hid?.reset()
    }
}
