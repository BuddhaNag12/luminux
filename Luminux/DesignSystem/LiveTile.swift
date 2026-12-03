import SwiftUI

/// How a live tile changes its picture. `zoom`: the current picture zooms out and dissolves while the next zooms into
/// place behind it.
enum LiveTileStyle: CaseIterable { case flip, slide, zoom }

/// Tile content that changes with a flip, a slide or a zoom when the scheduler gives it a turn. Only one tile on
/// screen changes at a time, like the original start screen.
struct LiveTile<Item: Identifiable, Face: View>: View {
    typealias Style = LiveTileStyle

    let items: [Item]
    /// One way of changing every time; nil picks one at random for each change.
    var style: Style?
    @ViewBuilder var face: (Item) -> Face

    @State private var slotIndices = (0, 1)
    @State private var activeSlot = 0
    @State private var leavingSlot: Int?
    /// How far the current slide or zoom has gone, 0 to 1; both pictures follow it, so they always move together.
    @State private var progress: CGFloat = 0
    /// Where a slide's next picture comes in from: a different side each time, like the widget.
    @State private var slideEdge = Edge.bottom
    @State private var turnStyle = Style.flip
    @State private var flipAngle: Double = 0
    @State private var isTransitioning = false
    @State private var id = UUID()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var scheduler: LiveTileScheduler { .shared }

    private var activeItemIndex: Int {
        activeSlot == 0 ? slotIndices.0 : slotIndices.1
    }

    var body: some View {
        ZStack {
            slotView(slot: 0, itemIndex: slotIndices.0)
                .id(0)
                .zIndex(leavingSlot == 0 ? 2 : (activeSlot == 0 ? 1 : 0))
            if items.count > 1 {
                slotView(slot: 1, itemIndex: slotIndices.1)
                    .id(1)
                    .zIndex(leavingSlot == 1 ? 2 : (activeSlot == 1 ? 1 : 0))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .perspectiveRotation(flipAngle, axis: (x: 1, y: 0, z: 0), perspective: 0.5)
        .onAppear { scheduler.register(id, canChange: items.count > 1 && !reduceMotion) }
        .onChange(of: items.count > 1 && !reduceMotion) { _, canChange in scheduler.register(id, canChange: canChange) }
        .onDisappear {
            scheduler.unregister(id)
            leavingSlot = nil
            progress = 0
            flipAngle = 0
            isTransitioning = false
        }
        .onChange(of: scheduler.turn) { _, turn in
            if turn?.tile == id { advance() }
        }
        .onChange(of: items.map(\.id)) { _, _ in
            guard !items.isEmpty else { return }
            var instant = Transaction()
            instant.disablesAnimations = true
            withTransaction(instant) {
                let current = activeItemIndex % items.count
                let next = items.count > 1 ? (current + 1) % items.count : 0
                slotIndices = activeSlot == 0 ? (current, next) : (next, current)
                leavingSlot = nil
                progress = 0
                flipAngle = 0
                isTransitioning = false
            }
        }
        // With live tiles off, each tile shows one picture and moves to the next whenever the hub comes back.
        .onChange(of: scheduler.returns) {
            if !scheduler.isAnimated, items.count > 1 {
                let next = (activeItemIndex + 1) % items.count
                let preload = (next + 1) % items.count
                if activeSlot == 0 {
                    slotIndices = (next, preload)
                } else {
                    slotIndices = (preload, next)
                }
            }
        }
    }

    @ViewBuilder
    private func slotView(slot: Int, itemIndex: Int) -> some View {
        if items.indices.contains(itemIndex) {
            let phase: TileChange.Phase = if let leavingSlot {
                slot == leavingSlot ? .leaving : .incoming
            } else {
                slot == activeSlot ? .resting : .waiting
            }
            face(items[itemIndex])
                .modifier(TileChange(style: turnStyle, edge: slideEdge, phase: phase, progress: progress))
        }
    }

    private func advance() {
        guard items.count > 1, !isTransitioning else { return }
        isTransitioning = true
        let nextSlot = 1 - activeSlot
        let nextItem = nextSlot == 0 ? slotIndices.0 : slotIndices.1
        let preloadAfter = (nextItem + 1) % items.count
        turnStyle = style ?? Style.allCases.randomElement()!
        switch turnStyle {
        case .flip:
            withAnimation(.easeIn(duration: 0.18)) {
                flipAngle = 90
            } completion: {
                var instant = Transaction()
                instant.disablesAnimations = true
                withTransaction(instant) {
                    activeSlot = nextSlot
                    if nextSlot == 0 {
                        slotIndices.1 = preloadAfter
                    } else {
                        slotIndices.0 = preloadAfter
                    }
                    flipAngle = -90
                }
                withAnimation(.easeOut(duration: 0.24)) {
                    flipAngle = 0
                } completion: {
                    isTransitioning = false
                }
            }
        case .slide, .zoom:
            slideEdge = [Edge.top, .bottom, .leading, .trailing].filter { $0 != slideEdge }.randomElement()!
            let animation: Animation = .timingCurve(0.2, 0.8, 0.1, 1, duration: 0.85)
            withAnimation(animation) {
                leavingSlot = activeSlot
                activeSlot = nextSlot
                progress = 1
            } completion: {
                var instant = Transaction()
                instant.disablesAnimations = true
                withTransaction(instant) {
                    leavingSlot = nil
                    progress = 0
                    if nextSlot == 0 {
                        slotIndices.1 = preloadAfter
                    } else {
                        slotIndices.0 = preloadAfter
                    }
                    isTransitioning = false
                }
            }
        }
    }
}

/// One picture of a slide or zoom at `progress`.
/// - Slide: the incoming picture pushes in from `edge` and the leaving one goes out the opposite side, both solid.
/// - Zoom: the leaving picture zooms out and dissolves on top while the incoming picture zooms into place behind it.
struct TileChange: ViewModifier, Animatable {
    enum Phase { case resting, waiting, incoming, leaving }

    let style: LiveTileStyle
    let edge: Edge
    let phase: Phase
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    static func zoomValues(progress: CGFloat, isLeaving: Bool) -> (scale: CGFloat, opacity: Double) {
        let p = min(max(progress, 0), 1)
        if isLeaving {
            let opacity = p < 0.12 ? 1.0 : max(0.0, 1.0 - (p - 0.12) / 0.72)
            return (scale: 1 - 0.16 * p, opacity: Double(opacity))
        } else {
            let opacity = min(1.0, p / 0.28)
            return (scale: 1 + 0.16 * (1 - p), opacity: Double(opacity))
        }
    }

    func body(content: Content) -> some View {
        switch phase {
        case .resting:
            content
        case .waiting:
            content
                .opacity(0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        case .incoming, .leaving:
            let isLeaving = phase == .leaving
            switch style {
            case .flip:
                content
            case .slide:
                let shift = isLeaving ? -progress : 1 - progress
                content.visualEffect { [edge] content, proxy in
                    let size = proxy.size
                    let direction: CGSize = switch edge {
                    case .top: CGSize(width: 0, height: -size.height)
                    case .bottom: CGSize(width: 0, height: size.height)
                    case .leading: CGSize(width: -size.width, height: 0)
                    case .trailing: CGSize(width: size.width, height: 0)
                    }
                    return content.offset(x: direction.width * shift, y: direction.height * shift)
                }
            case .zoom:
                let values = Self.zoomValues(progress: progress, isLeaving: isLeaving)
                content
                    .scaleEffect(values.scale)
                    .opacity(values.opacity)
            }
        }
    }
}

/// Hands out turns to the live tiles on screen, one tile every few seconds and never the same tile twice in a row.
/// Pauses while the hub is covered, so hidden tiles don't animate.
@Observable
final class LiveTileScheduler {
    static let shared = LiveTileScheduler()

    struct Turn: Equatable {
        let tile: UUID
        /// Changes every turn, so the same tile can be told twice (with others in between).
        let count: Int
    }

    private(set) var turn: Turn?
    /// Set while something covers the tiles (another page, the viewer, the app in the background).
    var isPaused = false {
        didSet {
            guard isPaused != oldValue else { return }
            if !isPaused { returns += 1 }
            restart()
        }
    }
    /// Off in settings: no turns at all.
    var isAnimated = true {
        didSet { if isAnimated != oldValue { restart() } }
    }
    /// Counts each time the tiles come back into view.
    private(set) var returns = 0

    @ObservationIgnored private var tiles: Set<UUID> = []
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var count = 0

    /// Seconds between turns; with several tiles on screen each still changes every 10 to 20 seconds.
    static let interval: ClosedRange<Double> = 2.5...4

    func register(_ tile: UUID, canChange: Bool) {
        if canChange { tiles.insert(tile) } else { tiles.remove(tile) }
        if loop == nil { restart() }
    }

    func unregister(_ tile: UUID) {
        tiles.remove(tile)
    }

    private func restart() {
        loop?.cancel()
        loop = nil
        guard !isPaused, isAnimated else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(Double.random(in: Self.interval)))
                guard let self, !Task.isCancelled else { return }
                self.giveTurn()
            }
        }
    }

    private func giveTurn() {
        let candidates = tiles.filter { $0 != turn?.tile }
        guard let next = candidates.randomElement() ?? tiles.first else { return }
        count += 1
        turn = Turn(tile: next, count: count)
    }
}
