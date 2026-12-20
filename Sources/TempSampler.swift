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
    private let retainedServices: CFArray // 保活，避免 dieServices/fallbackServices 里的引用悬垂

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
