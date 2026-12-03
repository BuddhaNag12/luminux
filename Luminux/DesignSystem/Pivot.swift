import SwiftUI

extension ContainerValues {
    @Entry var pivotTitle: String = ""
}

extension View {
    func pivotTitle(_ title: String) -> some View {
        containerValue(\.pivotTitle, title)
    }
}

/// Paged content under a row of headers that slide with the swipe; the active header sits at the left.
struct Pivot<Content: View>: View {
    var overline: String?
    @Binding var selection: Int
    @ViewBuilder var content: Content

    @State private var progress: CGFloat = 0
    @State private var scrolledSlot: Int?
    @State private var scrollPhase: ScrollPhase = .idle
    @State private var pageCount = 0
    @State private var headerWidths: [Int: CGFloat] = [:]
    /// What the app bar and home indicator cover, measured before the pages extend under them.
    @State private var bottomInset: CGFloat = 0
    /// The pages beside the first one stay hidden until the pivot is swiped or a header tapped; the push animates
    /// the jump to the opening page, which would drag its neighbour across the screen while the tiles turn in.
    @State private var showsNeighbours = false
    /// A photo grid on a page is being pinched; its two fingers mustn't page the pivot too.
    @State private var isPinching = false
    @Environment(\.metro) private var metro

    private static var headerSpacing: CGFloat { 24 }

    init(overline: String? = nil, selection: Binding<Int>, @ViewBuilder content: () -> Content) {
        self.overline = overline
        _selection = selection
        self.content = content()
        // Starting on the requested page at first layout (not jumping there on appear) builds that page in time
        // for the feather, so its tiles turn in instead of popping up flat.
        _scrolledSlot = State(initialValue: selection.wrappedValue + 1)
    }

    var body: some View {
        Group(subviews: content) { pages in
            let count = pages.count
            let wraps = count > 1
            let slots = wraps ? count + 2 : count

            VStack(alignment: .leading, spacing: 0) {
                if let overline {
                    Text(overline)
                        .font(.metroOverline).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .tracking(1.5)
                        .padding(.leading, MetroMetrics.margin + 4)
                        .metroFeather(row: 0)
                }

                headerStrip(titles: pages.map(\.containerValues.pivotTitle))
                    .metroFeather(row: 0)
                    .padding(.bottom, 8)

                GeometryReader { geo in
                    ScrollView(.horizontal) {
                        LazyHStack(spacing: 0) {
                            ForEach(0..<slots, id: \.self) { slot in
                                let realIndex = Self.realPage(for: slot, count: count)
                                let pageOffset = wraps ? slot - 1 : slot
                                // Built only while on screen: a tab's grid or map costs nothing until it's swiped to.
                                Group {
                                    if realIndex == selection || abs(CGFloat(pageOffset) - progress) < 1.05 {
                                        pages[realIndex]
                                    } else {
                                        Color.clear
                                    }
                                }
                                    // Only the page on screen feathers. The others sit off screen, and turning on the
                                    // screen-edge hinge would swing their tiles into view.
                                    .transformEnvironment(\.feather) { context in
                                        if slot != (scrolledSlot ?? Self.slot(for: selection, count: count)) {
                                            context = FeatherContext()
                                        }
                                    }
                                    .opacity(showsNeighbours || realIndex == selection ? 1 : 0)
                                    // Pages run under the app bar; their last row can still scroll clear of it.
                                    .contentMargins(.bottom, bottomInset, for: .scrollContent)
                                    .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
                                    .id(slot)
                            }
                        }
                        .scrollTargetLayout()
                    }
                    .scrollTargetBehavior(.paging)
                    // The initial id in the scroll position is ignored at first layout on some screens (iPhone Duo
                    // open), and a resize (opening or closing it) keeps the old offset; anchoring on the selected
                    // page as a fraction of the scroll range covers both.
                    .defaultScrollAnchor(UnitPoint(x: slots > 1 ? CGFloat(Self.slot(for: selection, count: count)) / CGFloat(slots - 1) : 0, y: 0))
                    .scrollDisabled(isPinching)
                    .onPreferenceChange(GridPinchingKey.self) { isPinching = $0 }
                    .scrollPosition(id: $scrolledSlot)
                    .onScrollPhaseChange { _, phase in
                        scrollPhase = phase
                        if phase != .idle { showsNeighbours = true }
                        if phase == .idle { snapIfAtClone(count: count) }
                    }
                    .scrollIndicators(.hidden)
                    .onScrollGeometryChange(for: CGFloat.self) { geometry in
                        let page = geometry.contentOffset.x / max(geometry.containerSize.width, 1)
                        return wraps ? page - 1 : page
                    } action: { _, newValue in
                        progress = newValue
                    }
                }
                .ignoresSafeArea(.container, edges: .bottom)
            }
            .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom.rounded() } action: { bottomInset = $0 }
            .onChange(of: count, initial: true) { _, newCount in
                pageCount = newCount
                if !wraps { scrolledSlot = 0 }
            }
        }
        .foregroundStyle(metro.foreground)
        .background(metro.background)
        .onChange(of: scrolledSlot) { _, slot in
            guard let slot else { return }
            let page = Self.realPage(for: slot, count: pageCount)
            if page != selection { selection = page }
            if scrollPhase == .idle { snapIfAtClone(count: pageCount) }
        }
        .onChange(of: selection) { _, page in
            let current = scrolledSlot.map { Self.realPage(for: $0, count: pageCount) }
            guard current != page else { return }
            showsNeighbours = true
            withAnimation(MetroMotion.standard) {
                scrolledSlot = Self.slot(for: page, count: pageCount)
            }
        }
    }

    static func slot(for page: Int, count: Int) -> Int {
        count > 1 ? page + 1 : page
    }

    static func realPage(for slot: Int, count: Int) -> Int {
        guard count > 1 else { return 0 }
        return ((slot - 1) % count + count) % count
    }

    private func snapIfAtClone(count: Int) {
        guard count > 1, let slot = scrolledSlot else { return }
        if slot == 0 {
            var instant = Transaction()
            instant.disablesAnimations = true
            withTransaction(instant) { scrolledSlot = count }
        } else if slot == count + 1 {
            var instant = Transaction()
            instant.disablesAnimations = true
            withTransaction(instant) { scrolledSlot = 1 }
        }
    }

    private func headerStrip(titles: [String]) -> some View {
        // Three copies so wrapping past either end has the next/previous titles ready on both sides.
        let count = titles.count
        let looped = count > 1 ? titles + titles + titles : titles
        let virtualProgress = count > 1 ? progress + CGFloat(count) : progress
        // The row is far wider than the screen; drawing it in an overlay keeps it from widening the layout.
        return Text(" ")
            .font(.metroPivot)
            .hidden()
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .leading) {
                HStack(alignment: .firstTextBaseline, spacing: Self.headerSpacing) {
                    ForEach(looped.indices, id: \.self) { index in
                        let page = index % max(count, 1)
                        Button {
                            if count > 1 && index == count * 2 && selection == count - 1 {
                                showsNeighbours = true
                                withAnimation(MetroMotion.standard) { scrolledSlot = count + 1 }
                            } else {
                                selection = page
                            }
                        } label: {
                            Text(looped[index])
                                .font(.metroPivot)
                                .lineLimit(1)
                                .fixedSize()
                                .opacity(headerOpacity(index, virtualProgress: virtualProgress))
                        }
                        .buttonStyle(.plain)
                        .accessibilityHidden(count > 1 && (index < count || index >= count * 2))
                        .accessibilityAddTraits(page == selection ? .isSelected : [])
                        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                            if index < count { headerWidths[index] = width }
                        }
                    }
                }
                .fixedSize()
                .padding(.leading, MetroMetrics.margin + 4)
                .offset(x: -headerOffset(count: count, virtualProgress: virtualProgress))
            }
            .clipped()
            .fadesBeforeTrailingInset()
    }

    private func headerOpacity(_ index: Int, virtualProgress: CGFloat) -> Double {
        let distance = abs(CGFloat(index) - virtualProgress)
        return 1 - 0.6 * min(distance, 1)
    }

    private func headerOffset(count: Int, virtualProgress: CGFloat) -> CGFloat {
        guard count > 0 else { return 0 }
        let maxIndex = count > 1 ? count * 3 - 1 : count - 1
        let clamped = min(max(virtualProgress, 0), CGFloat(maxIndex))
        let lower = Int(clamped.rounded(.down))
        let upper = min(lower + 1, maxIndex)
        let fraction = clamped - CGFloat(lower)
        return leadingEdge(of: lower, count: count) + (leadingEdge(of: upper, count: count) - leadingEdge(of: lower, count: count)) * fraction
    }

    private func leadingEdge(of index: Int, count: Int) -> CGFloat {
        guard count > 0 else { return 0 }
        return (0..<index).reduce(0) { $0 + (headerWidths[$1 % count] ?? 0) + Self.headerSpacing }
    }
}
