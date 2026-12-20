import AppKit

final class CardPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var panel: CardPanel!
    private var backgroundView: CardBackgroundView!
    private var cardView: CardView!
    private let store = MetricsStore(capacity: CardView.sparklineCapacity)
    private var tempSampler: TempSampler?
    private var timer: Timer?
    private var clickMonitor: Any?
    private var whiteModeTimer: Timer?
    private static let whiteModeDuration: TimeInterval = 3.0

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 枚举 SMC key 约 0.4 秒，放到后台，别拖着卡片晚出来
        Thread.detachNewThread { [weak self] in
            let sampler = TempSampler()
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.tempSampler = sampler
                self.sampleOnce()
            }
        }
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
        installClickMonitor()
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
        if ProcessInfo.processInfo.environment["MACMEMCPUTEMP_FLOAT"] == "1" {
            panel.level = .floating // 仅用于截屏验证
        } else {
            // 桌面图标层（Finder 桌面窗口）下面，有桌面图标时图标会压在卡片上
            panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) - 1)
        }

        let background = CardBackgroundView(frame: NSRect(origin: .zero, size: size))
        let card = CardView(frame: NSRect(origin: .zero, size: size))
        card.autoresizingMask = [.width, .height]
        background.addSubview(card)
        panel.contentView = background
        panel.orderFrontRegardless()

        self.panel = panel
        self.backgroundView = background
        self.cardView = card
    }

    // 卡片在 Finder 桌面窗口下面收不到鼠标事件，用全局监听感知点击（鼠标事件不需要辅助功能权限）
    private func installClickMonitor() {
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] event in
            // 只认单击的第一下：双击 / 连点的后几下也会作为 leftMouseDown 进来，连切两次白底只闪一下，看着像没反应
            guard event.clickCount == 1 else { return }
            self?.handleGlobalClick()
        }
    }

    private func handleGlobalClick() {
        guard timer != nil, panel.frame.contains(NSEvent.mouseLocation) else { return }
        setWhiteMode(!backgroundView.isWhiteMode)
    }

    // 白底只是临时亮一下，几秒后自动切回玻璃
    private func setWhiteMode(_ on: Bool) {
        whiteModeTimer?.invalidate()
        whiteModeTimer = nil
        backgroundView.setWhiteMode(on)
        cardView.needsDisplay = true
        guard on else { return }
        let t = Timer(timeInterval: Self.whiteModeDuration, repeats: false) { [weak self] _ in
            self?.setWhiteMode(false)
        }
        t.tolerance = 0.1
        RunLoop.main.add(t, forMode: .common)
        whiteModeTimer = t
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
        setWhiteMode(false)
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
