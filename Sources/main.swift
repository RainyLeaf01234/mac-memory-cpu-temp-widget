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
