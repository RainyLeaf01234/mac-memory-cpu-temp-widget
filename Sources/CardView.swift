import AppKit

final class CardBackgroundView: NSView {
    private let glass = NSGlassEffectView()
    private let whiteBackdrop = NSView()
    private(set) var isWhiteMode = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        // 学原生桌面小组件：清透玻璃 + 白字，不随系统明暗切换
        appearance = NSAppearance(named: .darkAqua)
        glass.frame = bounds
        glass.style = .clear
        glass.cornerRadius = 18
        glass.autoresizingMask = [.width, .height]
        addSubview(glass)

        whiteBackdrop.frame = bounds
        whiteBackdrop.wantsLayer = true
        whiteBackdrop.layer?.backgroundColor = NSColor.white.cgColor
        whiteBackdrop.layer?.cornerRadius = 18
        whiteBackdrop.layer?.masksToBounds = true
        whiteBackdrop.autoresizingMask = [.width, .height]
        whiteBackdrop.isHidden = true
        addSubview(whiteBackdrop)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setWhiteMode(_ on: Bool) {
        guard on != isWhiteMode else { return }
        isWhiteMode = on
        glass.isHidden = on
        whiteBackdrop.isHidden = !on
        appearance = NSAppearance(named: on ? .aqua : .darkAqua)
    }
}

final class CardView: NSView {
    static let cardSize = NSSize(width: 232, height: 112)
    static let sparklineCapacity = 60

    let language: UILanguage

    var samples: [MetricsSample] = [] {
        didSet { needsDisplay = true }
    }

    override var isFlipped: Bool { true }

    private let textPrimary = NSColor.labelColor
    private let textSecondary = NSColor.secondaryLabelColor
    private let trackColor = NSColor.labelColor.withAlphaComponent(0.10)
    private let accentMemory = NSColor.systemBlue
    private let accentTemp = NSColor.systemGreen
    private let accentHot = NSColor.systemRed

    private static let pad: CGFloat = 14
    private static let lineHeight: CGFloat = 20

    // SF Symbol 构建和静态文案都很贵（每帧重建约 2.7 ms），缓存一次即可；图标颜色随外观变化时重建
    private var memoryIcon: NSImage?
    private var temperatureIcon: NSImage?
    private lazy var labelMemory = NSAttributedString(string: language.memoryLabel, attributes: [
        .font: NSFont.systemFont(ofSize: 11, weight: .medium),
        .foregroundColor: textSecondary,
    ])
    private lazy var labelTemperature = NSAttributedString(string: language.temperatureLabel, attributes: [
        .font: NSFont.systemFont(ofSize: 11, weight: .medium),
        .foregroundColor: textSecondary,
    ])
    private lazy var labelMemorySize = labelMemory.size()
    private lazy var labelTemperatureSize = labelTemperature.size()
    private lazy var valueFont = NSFont.monospacedDigitSystemFont(ofSize: 15, weight: .semibold)
    private lazy var rightFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
    private lazy var valueTextHeight = NSAttributedString(string: "0", attributes: [.font: valueFont]).size().height
    private lazy var rightTextHeight = NSAttributedString(string: "0", attributes: [.font: rightFont]).size().height

    override init(frame frameRect: NSRect) {
        language = .current
        super.init(frame: frameRect)
        rebuildIcons()
    }

    init(frame frameRect: NSRect, language: UILanguage) {
        self.language = language
        super.init(frame: frameRect)
        rebuildIcons()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        rebuildIcons()
        needsDisplay = true
    }

    private func rebuildIcons() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            memoryIcon = symbol("memorychip", pointSize: 11, color: textSecondary)
            temperatureIcon = symbol("thermometer.medium", pointSize: 11, color: textSecondary)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let pad = Self.pad
        let contentW = bounds.width - pad * 2

        let latest = samples.last
        let memFraction = latest?.memoryFraction ?? 0
        let temp = latest?.temperatureC
        let memHigh = Thresholds.isMemoryHigh(memFraction)
        let tempHigh = temp.map(Thresholds.isTemperatureHigh) ?? false

        // 内存行
        let memUsage = latest.map { formatMemoryUsage(used: $0.memoryUsed, total: $0.memoryTotal) }
        drawRow(
            icon: memoryIcon,
            label: labelMemory,
            labelSize: labelMemorySize,
            value: memUsage?.value ?? "-- / -- GB",
            rightText: memUsage?.percent ?? "--%",
            rightColor: memHigh ? accentHot : textPrimary,
            lineY: 10
        )
        drawBar(rect: CGRect(x: pad, y: 33, width: contentW, height: 4), fraction: memFraction, color: memHigh ? accentHot : accentMemory)

        // 温度行
        drawRow(
            icon: temperatureIcon,
            label: labelTemperature,
            labelSize: labelTemperatureSize,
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

    private func drawRow(icon: NSImage?, label: NSAttributedString, labelSize: CGSize, value: String, rightText: String, rightColor: NSColor, lineY: CGFloat) {
        let pad = Self.pad
        let lineH = Self.lineHeight
        var x = pad

        if let image = icon {
            let size = image.size
            image.draw(in: CGRect(x: x, y: lineY + (lineH - size.height) / 2, width: size.width, height: size.height))
            x += size.width + 5
        }

        label.draw(at: CGPoint(x: x, y: lineY + (lineH - labelSize.height) / 2))
        x += labelSize.width + 10

        let valueAttr = NSAttributedString(string: value, attributes: [
            .font: valueFont,
            .foregroundColor: textPrimary,
        ])
        valueAttr.draw(at: CGPoint(x: x, y: lineY + (lineH - valueTextHeight) / 2))

        if !rightText.isEmpty {
            let rightAttr = NSAttributedString(string: rightText, attributes: [
                .font: rightFont,
                .foregroundColor: rightColor,
            ])
            let rightSize = rightAttr.size()
            rightAttr.draw(at: CGPoint(x: bounds.width - pad - rightSize.width, y: lineY + (lineH - rightTextHeight) / 2))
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
                gradient.draw(in: fill.bounds, angle: 90)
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
