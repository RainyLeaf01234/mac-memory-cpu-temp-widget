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
        if ProcessInfo.processInfo.environment["MEMTEMP_FLOAT"] == "1" {
            panel.level = .floating // 仅用于截屏验证
        } else {
            panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        }
        panel.delegate = self

        let background = CardBackgroundView(frame: NSRect(origin: .zero, size: size))
        let card = CardView(frame: NSRect(origin: .zero, size: size))
        card.autoresizingMask = [.width, .height]
        background.contentView = card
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
        tempSampler?.reset()
        sampleOnce()
        if timer == nil {
            startTimer()
        }
    }
}
