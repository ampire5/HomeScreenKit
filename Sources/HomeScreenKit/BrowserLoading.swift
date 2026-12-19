import AppKit
import HomeChrome
import HomeScreenModel

/// A thin accent line under the path bar while a folder loads: a glint runs along it (still, at half strength, with
/// Reduce motion, while the window is off screen, and once it has run `moveLimit`).
final class LoadingLine: NSView {
    private let glint = CAGradientLayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        paintGlint()
        glint.startPoint = CGPoint(x: 0, y: 0.5)
        glint.endPoint = CGPoint(x: 1, y: 0.5)
        layer?.addSublayer(glint)
        isHidden = true
        budget.onSpent = { [weak self] in self?.animate() }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    var isRunning: Bool { !isHidden }
    /// How long the glint runs in one load at most; then the line keeps still until the next. Basis: a local folder
    /// lists in well under a second, and past `HomeBrowserView.slowAfter` (3 s) the skeleton or the bar says what it
    /// waits for, so 8 s of glint (as long as a card's shimmer, `FolderCard.defaultShimmerLimit`) covers every load
    /// that is not stuck, while a share that does not answer stops costing the window server a redraw 60 times a
    /// second.
    static let defaultMoveLimit: Duration = .seconds(8)
    var moveLimit: Duration {
        get { budget.limit }
        set { budget.limit = newValue }
    }
    /// The browser's word: the window is on screen and the browser shown. False keeps the line still.
    var mayMove = true {
        didSet { if mayMove != oldValue, isRunning { animate() } }
    }
    private(set) var isMoving = false
    private var sweepWidth: CGFloat?
    var glintFrame: CGRect { glint.frame }
    private let budget = MotionBudget(limit: LoadingLine.defaultMoveLimit)

    /// The accent in the line's appearance: still and half strength with Reduce motion, else a glint fading at both ends.
    private func paintGlint() {
        let accent = NSColor(cgColor: Chrome.resolve(Chrome.Palette.window.accent, in: self)) ?? Chrome.Palette.window.accent
        if isRunning, !isMoving {
            glint.colors = [accent.withAlphaComponent(0.5).cgColor, accent.withAlphaComponent(0.5).cgColor]
        } else {
            glint.colors = [accent.withAlphaComponent(0).cgColor, accent.cgColor, accent.withAlphaComponent(0).cgColor]
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        paintGlint()
    }

    func run(_ on: Bool) {
        guard on != isRunning else { return }
        isHidden = !on
        budget.reset()
        animate()
    }

    /// The glint running or still, as the line runs, may move, Reduce Motion and the time left say.
    private func animate() {
        glint.removeAllAnimations()
        sweepWidth = nil
        isMoving = isRunning && budget.update(wanted: isRunning && mayMove && !Chrome.Motion.reduced)
        guard isRunning else { return }
        paintGlint()
        updateGlintGeometry()
    }

    override func layout() {
        super.layout()
        updateGlintGeometry()
    }

    private func updateGlintGeometry() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        glint.frame = isMoving ? CGRect(x: 0, y: 0, width: bounds.width * 0.4, height: bounds.height) : bounds
        CATransaction.commit()
        guard isMoving, bounds.width > 0, sweepWidth != bounds.width else { return }
        sweepWidth = bounds.width
        let sweep = CABasicAnimation(keyPath: "position.x")
        sweep.fromValue = -bounds.width * 0.2
        sweep.toValue = bounds.width * 1.2
        sweep.duration = 1.4
        sweep.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        sweep.repeatCount = .infinity
        glint.add(sweep, forKey: "sweep")
    }
}

/// Grey cards where a folder's cards will be, with a slow shine across them (still with Reduce motion, while the window
/// is off screen, and once it has run `moveLimit`), while nothing of the folder has come yet; and, once it is slow, a calm line in the middle saying what it waits for.
final class BrowserSkeleton: NSView {
    private let shapes = CALayer()
    private let shine = CAGradientLayer()
    private lazy var title = NSTextField(labelWithString: "")
    private lazy var detail = NSTextField(labelWithString: "")
    private var plate: NSView?
    /// How long the shine runs in one wait at most (the loading line's basis, `LoadingLine.defaultMoveLimit`); then
    /// the cards keep still until the next start.
    static let defaultMoveLimit: Duration = .seconds(8)
    var moveLimit: Duration {
        get { budget.limit }
        set { budget.limit = newValue }
    }
    /// The browser's word: the window is on screen and the browser shown. False keeps the cards still.
    var mayMove = true {
        didSet { if mayMove != oldValue, isActive { animate() } }
    }
    /// Started and not stopped: the browser shows the skeleton.
    private(set) var isActive = false
    private(set) var isMoving = false
    private let budget = MotionBudget(limit: BrowserSkeleton.defaultMoveLimit)
    /// The wanted slot width: the skeleton lays its slots out at its own width, as the grid will.
    var cardSize: CGFloat = 220 { didSet { if cardSize != oldValue { needsLayout = true } } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        paintShine()
        shine.locations = [0, 0.5, 1]
        shine.startPoint = CGPoint(x: 0, y: 0.3)
        shine.endPoint = CGPoint(x: 1, y: 0.7)
        shine.mask = shapes
        layer?.addSublayer(shine)
        budget.onSpent = { [weak self] in self?.animate() }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private func installCaption() {
        title.font = Chrome.Text.font(.heading, weight: .medium)
        title.textColor = Chrome.Palette.window.label
        detail.font = Chrome.Text.digits(.body, weight: .regular)
        detail.textColor = Chrome.Palette.window.secondaryLabel
        let stack = NSStackView(views: [title, detail])
        stack.orientation = .vertical
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        // A plate in the window's colour under the words: they sit over the grey cards.
        let plate = NSView()
        plate.wantsLayer = true
        plate.layer?.cornerRadius = Chrome.Radius.panel
        plate.layer?.cornerCurve = .continuous
        plate.translatesAutoresizingMaskIntoConstraints = false
        plate.addSubview(stack)
        self.plate = plate
        addSubview(plate)
        paintPlate()
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: plate.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: plate.trailingAnchor, constant: -24),
            stack.topAnchor.constraint(equalTo: plate.topAnchor, constant: 14),
            stack.bottomAnchor.constraint(equalTo: plate.bottomAnchor, constant: -14),
            plate.centerXAnchor.constraint(equalTo: centerXAnchor),
            plate.topAnchor.constraint(equalTo: topAnchor, constant: 120),
        ])
    }

    /// Cards in the window's fill with a brighter band running across them.
    private func paintShine() {
        let base = Chrome.resolve(Chrome.Palette.window.fill, in: self)
        let band = Chrome.resolve(Chrome.Palette.window.label.withAlphaComponent(0.14), in: self)
        shine.colors = [base, band, base]
    }

    private func paintPlate() {
        plate?.layer?.backgroundColor = Chrome.resolve(Chrome.Palette.window.background.withAlphaComponent(0.92), in: self)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        paintShine()
        paintPlate()
    }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(title text: String?, detail more: String?) {
        guard plate != nil || text != nil else { return }
        if plate == nil { installCaption() }
        title.stringValue = text ?? ""
        detail.stringValue = more ?? ""
        title.isHidden = text == nil
        detail.isHidden = more == nil
        plate?.isHidden = text == nil
    }

    var captionText: String? {
        plate == nil || title.isHidden ? nil : [title.stringValue, detail.stringValue].filter { !$0.isEmpty }.joined(separator: "\n")
    }

    func start() {
        isActive = true
        budget.reset()
        animate()
    }

    /// The shine moving or still, as the skeleton is shown, may move, Reduce Motion and the time left say.
    private func animate() {
        shine.removeAllAnimations()
        isMoving = isActive && budget.update(wanted: isActive && mayMove && !Chrome.Motion.reduced)
        guard isMoving else { return }
        let move = CABasicAnimation(keyPath: "locations")
        move.fromValue = [-1, -0.5, 0]
        move.toValue = [1, 1.5, 2]
        move.duration = 1.8
        move.repeatCount = .infinity
        shine.add(move, forKey: "shine")
    }

    func stop() {
        isActive = false
        budget.reset()
        animate()
    }

    /// The pictures' places, for tests.
    var pictureFrames: [CGRect] { (shapes.sublayers ?? []).filter { $0.name == "picture" }.map(\.frame) }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shine.frame = bounds
        shapes.frame = bounds
        shapes.sublayers = nil
        if bounds.width > 0 {
            // As many as fill the view: the real ones take their places as they come.
            let row = GridLayout(sections: [GridSection(kind: .photos, count: 1)], width: bounds.width, target: cardSize,
                                 names: .off)
            let columns = row.columns(inSection: 0), pitch = row.slotWidth(inSection: 0) + GridMetrics().photoGap
            let slots = columns * max(1, Int((bounds.height / pitch).rounded(.up)))
            let full = GridLayout(sections: [GridSection(kind: .photos, count: slots)], width: bounds.width,
                                  target: cardSize, names: .off)
            for i in 0..<slots {
                let picture = CALayer()
                picture.name = "picture"
                picture.backgroundColor = NSColor.black.cgColor
                picture.cornerRadius = 1
                picture.frame = full.pictureFrame(of: i)
                shapes.addSublayer(picture)
            }
        }
        CATransaction.commit()
    }
}
