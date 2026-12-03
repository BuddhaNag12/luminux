import SwiftUI

/// Horizontally scrolling hub with a wide title and background that move slower than the panels.
///
/// It opens on `startPanel`; panels before it sit to the left under their own `leadingTitle`. Swiping into them pushes
/// the main title off the right edge, brings the leading title in from the left, and moves the background the other
/// way.
struct Panorama<Background: View, Content: View>: View {
    let title: String
    var leadingTitle: String?
    var startPanel = 0
    var onPanelChange: ((Int) -> Void)?
    var background: Background?
    var content: Content

    init(
        _ title: String,
        leadingTitle: String? = nil,
        startPanel: Int = 0,
        onPanelChange: ((Int) -> Void)? = nil,
        @ViewBuilder content: () -> Content,
        @ViewBuilder background: () -> Background
    ) {
        self.title = title
        self.leadingTitle = leadingTitle
        self.startPanel = startPanel
        self.onPanelChange = onPanelChange
        self.content = content()
        self.background = background()
    }

    /// How much of the next panel shows at the right edge.
    static var peek: CGFloat { 44 }
    /// A panel's header line, from the top of the panels.
    private static var headerHeight: CGFloat { 48 }

    @State private var scrollOffset: CGFloat = 0
    @State private var scrollRange: CGFloat = 0
    @State private var position = ScrollPosition(idType: Int.self)
    @State private var scrollPhase: ScrollPhase = .idle
    @State private var panelCount = 0
    @State private var lastReportedPanel: Int?
    @State private var panelWidth: CGFloat = 0
    @State private var titleWidth: CGFloat = 0
    /// What the app bar and home indicator cover, measured before the panels extend under them.
    @State private var bottomInset: CGFloat = 0
    /// The status bar's column down the side of iPhone Duo's screens; zero on other iPhones.
    @State private var trailingInset: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.foldX) private var foldX
    @Environment(\.feather) private var feather
    @Environment(\.featherStyle) private var featherStyle
    @Environment(\.featherFromBack) private var featherFromBack
    @Environment(\.metro) private var metro

    private var leadingClones: Int { panelCount > 1 ? 1 : 0 }
    private var leadingWidth: CGFloat { CGFloat(startPanel + leadingClones) * panelWidth }
    /// Measured from the start panel, so it's negative in the panels to its left.
    private var offset: CGFloat { scrollOffset - leadingWidth }
    private var realMaxOffset: CGFloat { CGFloat(max(panelCount - 1 - startPanel, 0)) * panelWidth }
    private var scrolledSlot: Int? { position.viewID(type: Int.self) }
    private var currentRealPanel: Int {
        guard let scrolledSlot else { return startPanel }
        return Self.realPanel(for: scrolledSlot, count: panelCount)
    }
    private var isOnLeadingPanel: Bool { currentRealPanel < startPanel }

    private var parallax: (titleOffset: CGFloat, leadingProgress: CGFloat, backgroundOffset: CGFloat) {
        Self.wrappedParallax(offset: offset, panelCount: panelCount, startPanel: startPanel, panelWidth: panelWidth)
    }

    /// How far into the panels left of the start: 0 on the start panel, 1 on the first leading panel.
    private var leadingProgress: CGFloat { parallax.leadingProgress }

    /// The title slides off the left edge a little more on every panel ("photos", "otos", "tos"), so it keeps moving
    /// to the last panel instead of stopping early.
    private var titleShift: CGFloat {
        guard !reduceMotion, realMaxOffset > 0 else { return 0 }
        let progress = min(max(parallax.titleOffset / realMaxOffset, 0), 1)
        return progress * (MetroMetrics.margin + 4 + titleWidth * MetroMotion.titleTravel)
    }

    var body: some View {
        GeometryReader { geo in
            let panelWidth = panelWidth(geo)

            VStack(alignment: .leading, spacing: 0) {
                panoramaTitle(title)
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { titleWidth = $0 }
                    .accessibilityHidden(isOnLeadingPanel)
                    // A screen to the left of the main title, so each sits fully off screen while the other shows.
                    .overlay(alignment: .leading) {
                        if let leadingTitle {
                            panoramaTitle(leadingTitle)
                                .offset(x: -geo.size.width)
                                .accessibilityHidden(!isOnLeadingPanel)
                        }
                    }
                    // Follows the panels into the leading ones, so it isn't parallax and moves with Reduce Motion too.
                    .offset(x: leadingProgress * geo.size.width - titleShift)
                    .frame(width: geo.size.width, alignment: .leading)
                    .clipped()
                    .metroFeather(row: 0)

                Group(subviews: content) { panels in
                    let count = panels.count
                    let wraps = count > 1
                    let lead = wraps ? 1 : 0
                    let trail = wraps ? min(2, count) : 0
                    let totalSlots = lead + count + trail

                    ScrollView(.horizontal) {
                        LazyHStack(alignment: .top, spacing: 0) {
                            ForEach(0..<totalSlots, id: \.self) { slot in
                                let realIndex = Self.realPanel(for: slot, count: count)
                                panels[realIndex]
                                    // Panels to the left of the one on screen don't feather: they hinge on the screen
                                    // edge, so their tiles would swing into view.
                                    .transformEnvironment(\.feather) { context in
                                        if slot < (scrolledSlot ?? (startPanel + lead)) { context = FeatherContext() }
                                    }
                                    .contentMargins(.bottom, bottomInset, for: .scrollContent)
                                    .frame(width: panelWidth, alignment: .topLeading)
                                    .id(slot)
                            }
                        }
                        .scrollTargetLayout()
                    }
                    .scrollTargetBehavior(.viewAligned)
                    // An initial id in the scroll position is ignored at first layout here, so the start panel is set
                    // as a fraction of the scroll range, which is known from the panel count.
                    .defaultScrollAnchor(
                        startAnchor(slots: totalSlots, startSlot: startPanel + lead, panelWidth: panelWidth, screenWidth: geo.size.width),
                        for: .initialOffset
                    )
                    .scrollPosition($position, anchor: .leading)
                    .onScrollPhaseChange { _, phase in
                        scrollPhase = phase
                        if phase == .idle { snapIfAtClone(count: count) }
                    }
                    .scrollIndicators(.hidden)
                    .onScrollGeometryChange(for: CGFloat.self) { geometry in
                        geometry.contentOffset.x + geometry.contentInsets.leading
                    } action: { _, newValue in
                        scrollOffset = newValue
                    }
                    .onScrollGeometryChange(for: CGFloat.self) { geometry in
                        geometry.contentSize.width - geometry.containerSize.width
                    } action: { _, newValue in
                        scrollRange = newValue
                    }
                    // The next panel's header peeks in under the status bar's column; it fades out before the
                    // column, like the pivot's headers. Below the headers the panels still show through.
                    .mask {
                        Color.black
                            .ignoresSafeArea()
                            .overlay(alignment: .topTrailing) {
                                if trailingInset > 0 {
                                    HStack(spacing: 0) {
                                        LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
                                            .frame(width: MetroMetrics.statusBarFade)
                                        Color.black.frame(width: trailingInset)
                                    }
                                    .frame(height: Self.headerHeight)
                                    .blendMode(.destinationOut)
                                    .ignoresSafeArea(edges: .trailing)
                                }
                            }
                            .compositingGroup()
                    }
                    .onChange(of: count, initial: true) { _, newCount in
                        panelCount = newCount
                    }
                }
                // Panels run under the app bar; their content can still scroll clear of it.
                .ignoresSafeArea(.container, edges: .bottom)
            }
            .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom.rounded() } action: { bottomInset = $0 }
            .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.trailing.rounded() } action: { trailingInset = $0 }
            .onChange(of: panelWidth, initial: true) { old, width in
                self.panelWidth = width
                // Opening or closing iPhone Duo resizes the panels; stay on the one that was showing.
                if old > 0, old != width { position.scrollTo(id: scrolledSlot ?? (startPanel + leadingClones), anchor: .leading) }
            }
        }
        .onChange(of: scrolledSlot) { _, slot in
            guard let slot, panelCount > 0 else { return }
            let real = Self.realPanel(for: slot, count: panelCount)
            if real != lastReportedPanel {
                lastReportedPanel = real
                onPanelChange?(real)
            }
            if scrollPhase == .idle { snapIfAtClone(count: panelCount) }
        }
        .onChange(of: startPanel) { old, new in
            // A panel added or removed on the left shifts every index; stay on the same panel.
            let real = scrolledSlot.map { Self.realPanel(for: $0, count: panelCount) } ?? old
            let target = max(real + new - old, 0) + leadingClones
            position.scrollTo(id: target, anchor: .leading)
        }
        .foregroundStyle(metro.foreground)
        .background {
            // Separate reader so the background runs under the status bar and app bar too.
            GeometryReader { geo in
                if let background {
                    backgroundLayer(background, size: geo.size, panelWidth: panelWidth)
                }
            }
            .ignoresSafeArea()
        }
        .background(metro.background)
    }

    static func realPanel(for slot: Int, count: Int) -> Int {
        guard count > 1 else { return 0 }
        return ((slot - 1) % count + count) % count
    }

    static func wrappedParallax(
        offset: CGFloat,
        panelCount: Int,
        startPanel: Int,
        panelWidth: CGFloat
    ) -> (titleOffset: CGFloat, leadingProgress: CGFloat, backgroundOffset: CGFloat) {
        guard panelCount > 1, panelWidth > 0 else { return (0, 0, 0) }
        let leadingCount = max(startPanel, 0)
        let leftEdge = -CGFloat(leadingCount) * panelWidth
        let rightEdge = CGFloat(max(panelCount - 1 - startPanel, 0)) * panelWidth

        if offset < leftEdge {
            let t = min(max((leftEdge - offset) / panelWidth, 0), 1)
            return (
                titleOffset: rightEdge * t,
                leadingProgress: leadingCount > 0 ? 1 - t : 0,
                backgroundOffset: leftEdge + (rightEdge - leftEdge) * t
            )
        }
        if offset > rightEdge {
            let t = min(max((offset - rightEdge) / panelWidth, 0), 1)
            return (
                titleOffset: rightEdge * (1 - t),
                leadingProgress: leadingCount > 0 ? t : 0,
                backgroundOffset: rightEdge + (leftEdge - rightEdge) * t
            )
        }
        let leadingProgress: CGFloat = leadingCount > 0
            ? min(max(-offset / (CGFloat(leadingCount) * panelWidth), 0), 1)
            : 0
        return (titleOffset: max(offset, 0), leadingProgress: leadingProgress, backgroundOffset: offset)
    }

    private func snapIfAtClone(count: Int) {
        guard count > 1, let slot = scrolledSlot else { return }
        if slot == 0 {
            position.scrollTo(id: count, anchor: .leading)
        } else if slot >= count + 1 {
            position.scrollTo(id: slot - count, anchor: .leading)
        }
    }

    /// Two panels side by side on a wide screen. On iPhone Duo the first ends at the fold, so the fold runs between
    /// them and the next panel fills the other half as its peek.
    private func panelWidth(_ geo: GeometryProxy) -> CGFloat {
        guard sizeClass == .regular else { return geo.size.width - Self.peek }
        let toFold = foldX.map { $0 - geo.frame(in: .global).minX } ?? 0
        return toFold > geo.size.width / 3 ? toFold : (geo.size.width - Self.peek) / 2
    }

    private func panoramaTitle(_ text: String) -> some View {
        Text(text)
            .font(sizeClass == .regular ? .metroPanoramaWide : .metroPanorama)
            .lineLimit(1)
            .fixedSize()
            .padding(.leading, MetroMetrics.margin + 4)
            .accessibilityAddTraits(.isHeader)
    }

    private func startAnchor(slots: Int, startSlot: Int, panelWidth: CGFloat, screenWidth: CGFloat) -> UnitPoint {
        let range = CGFloat(slots) * panelWidth - screenWidth
        guard startSlot > 0, range > 0 else { return .topLeading }
        return UnitPoint(x: min(CGFloat(startSlot) * panelWidth / range, 1), y: 0)
    }

    private var isArriving: Bool {
        featherStyle == .zoom && featherFromBack && feather.state == .below && !reduceMotion
    }

    private func backgroundLayer(_ background: Background, size: CGSize, panelWidth: CGFloat) -> some View {
        // Wide enough to cover the screen through all the panels' parallax (about four until they're measured), plus
        // the panels left of the start.
        let leading = CGFloat(startPanel) * panelWidth * MetroMotion.backgroundParallax
        let width = size.width + max(realMaxOffset, panelWidth * 4) * MetroMotion.backgroundParallax + leading
        let bgOffset = reduceMotion ? 0 : parallax.backgroundOffset
        return background
            .frame(width: width, height: size.height)
            .clipped()
            .overlay(metro.background.opacity(metro.theme == .dark ? 0.45 : 0.55))
            .offset(x: -leading - bgOffset * MetroMotion.backgroundParallax)
            // Opening the app, the photo drifts in from the right more slowly than the title, for depth; grown a
            // little so its left edge stays covered.
            .scaleEffect(isArriving ? 1.2 : 1)
            .offset(x: isArriving ? size.width * 0.1 : 0)
            .animation(.timingCurve(Feather.decelerate, duration: 0.8), value: isArriving)
            .frame(width: size.width, height: size.height, alignment: .leading)
            .clipped()
            .accessibilityHidden(true)
    }
}

extension Panorama where Background == EmptyView {
    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
        self.background = nil
    }
}

/// One panel of a `Panorama`: a section header over vertically scrolling content.
struct PanoramaSection<Content: View>: View {
    let header: String
    @ViewBuilder var content: Content

    init(_ header: String, @ViewBuilder content: () -> Content) {
        self.header = header
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(header)
                .font(.metroSection)
                // A panel header across a panel's width: past this it pushed the next one off the screen.
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .padding(.leading, MetroMetrics.margin)
                .metroFeather(row: 1)
                .accessibilityAddTraits(.isHeader)

            ScrollView(.vertical) {
                content
                    .padding(.leading, MetroMetrics.margin)
                    .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
        }
    }
}
