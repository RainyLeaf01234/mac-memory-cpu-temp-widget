import AppKit

final class CardPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var panel: CardPanel!
    private var cardView: CardView!
    private let store = MetricsStore(capacity: CardView.sparklineCapacity)
    private var tempSampler: TempSampler?
    private var timer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        tempSampler = TempSampler()
        setupPanel()
        observeSleepWake()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(pinToTopRight),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
        sampleOnce()
        startTimer()
    }

    private func setupPanel() {
        let size = CardView.cardSize
        let panel = CardPanel(
            contentRect: NSRect(origin: topRightOrigin(for: size), size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        if ProcessInfo.processInfo.environment["MEMTEMP_FLOAT"] == "1" {
            panel.level = .floating // 仅用于截屏验证
        } else {
            // 桌面图标层（Finder 桌面窗口）下面，有桌面图标时图标会压在卡片上
            panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) - 1)
        }

        let background = CardBackgroundView(frame: NSRect(origin: .zero, size: size))
        let card = CardView(frame: NSRect(origin: .zero, size: size))
        card.autoresizingMask = [.width, .height]
        background.contentView = card
        panel.contentView = background
        panel.orderFrontRegardless()

        self.panel = panel
        self.cardView = card
    }

    private func topRightOrigin(for size: NSSize) -> NSPoint {
        guard let main = NSScreen.main ?? NSScreen.screens.first else { return CGPoint(x: 100, y: 100) }
        return WindowPosition.defaultOrigin(size: size, visibleFrame: main.visibleFrame)
    }

    @objc private func pinToTopRight() {
        panel.setFrameOrigin(topRightOrigin(for: CardView.cardSize))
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
