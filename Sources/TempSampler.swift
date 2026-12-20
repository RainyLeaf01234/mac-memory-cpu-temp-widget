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
