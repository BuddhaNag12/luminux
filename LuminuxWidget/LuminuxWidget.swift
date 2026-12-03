import AppIntents
import SwiftUI
import WidgetKit

@main
struct LuminuxWidgets: WidgetBundle {
    var body: some Widget {
        PhotosLiveTile()
    }
}

enum TileSourceOption: String, AppEnum {
    case recent, favorites, collection

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Photos"
    static let caseDisplayRepresentations: [TileSourceOption: DisplayRepresentation] = [
        .recent: "Recent",
        .favorites: "Favorites",
        .collection: "A collection",
    ]
}

/// How the tile changes its photos, after the live tiles on the hub and Windows Phone's Photos tile.
enum TileStyle: String, AppEnum {
    case shuffle, mosaic, peek

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Style"
    static let caseDisplayRepresentations: [TileStyle: DisplayRepresentation] = [
        .shuffle: "Shuffle",
        .mosaic: "Mosaic",
        .peek: "Peek",
    ]
}

/// The tile's shuffle button. WidgetKit asks for a new timeline once it has run, and every timeline starts from a
/// fresh shuffle, so there's nothing for it to do itself.
struct ShuffleTileIntent: AppIntent {
    static let title: LocalizedStringResource = "Shuffle photos"
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult { .result() }
}

/// An album or photo set made into a widget from the app ("make a widget" in its menu).
struct TileCollectionEntity: AppEntity {
    let id: String
    let title: String

    init(_ collection: LiveTileStore.Collection) {
        id = collection.id
        title = collection.title
    }

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Collection"
    static let defaultQuery = TileCollectionQuery()
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)") }
}

struct TileCollectionQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [TileCollectionEntity] {
        Self.choices.filter { identifiers.contains($0.id) }.map(TileCollectionEntity.init)
    }

    func suggestedEntities() async throws -> [TileCollectionEntity] {
        Self.choices.map(TileCollectionEntity.init)
    }

    /// Every album and photo set in Luminux, plus any already copied in that the list doesn't have yet.
    private static var choices: [LiveTileStore.Collection] {
        let catalog = LiveTileStore.catalog
        return catalog + LiveTileStore.collections.filter { stored in !catalog.contains { $0.id == stored.id } }
    }
}

struct TileConfigurationIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Photos tile"
    static let description = IntentDescription("Cycles through your recent photos, your favorites or a collection you made a widget from in Luminux.")

    @Parameter(title: "Show", default: .recent)
    var source: TileSourceOption

    @Parameter(title: "Collection")
    var collection: TileCollectionEntity?

    @Parameter(title: "Style", default: .shuffle)
    var style: TileStyle

    static var parameterSummary: some ParameterSummary {
        When(\.$source, .equalTo, .collection) {
            Summary { \.$source; \.$collection; \.$style }
        } otherwise: {
            Summary { \.$source; \.$style }
        }
    }

    /// The collection as the app last saved it, so a rename shows up without editing the widget.
    var storedCollection: LiveTileStore.Collection? {
        guard source == .collection, let id = collection?.id else { return nil }
        return LiveTileStore.collections.first { $0.id == id }
    }

    /// Picked here, but the app hasn't copied its photos in yet.
    var waitingCollection: LiveTileStore.Collection? {
        // Gone from the app's list: deleted since, so there's nothing to wait for.
        guard source == .collection, storedCollection == nil, let collection,
              LiveTileStore.catalog.contains(where: { $0.id == collection.id }) else { return nil }
        return LiveTileStore.Collection(id: collection.id, title: collection.title)
    }

    var imageURLs: [URL] {
        switch source {
        case .recent: LiveTileStore.imageURLs(for: .recent)
        case .favorites: LiveTileStore.imageURLs(for: .favorites)
        case .collection: storedCollection.map(LiveTileStore.imageURLs(for:)) ?? []
        }
    }

    var tileTitle: String {
        switch source {
        case .recent: "photos"
        case .favorites: "favorites"
        case .collection: (storedCollection?.title ?? collection?.title)?.lowercased() ?? "collection"
        }
    }

    /// Opens what the tile shows: the album or photo set, or the hub.
    var url: URL? {
        guard let id = (storedCollection ?? waitingCollection)?.id.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else {
            return URL(string: "luminux://hub")
        }
        return URL(string: "luminux://collection?id=\(id)")
    }
}

/// What a slot shows: a photo, or now and then today's date on the accent, like the date tile on the hub.
enum TilePiece: Hashable {
    case photo(URL), date

    var url: URL? {
        if case .photo(let url) = self { url } else { nil }
    }
}

/// How the changed slot of an entry changes: it slides, like the hub's slide. The hub's flip and zoom aren't here:
/// WidgetKit flattens 3D flips and drops zoom scale, while slides and the peek move cleanly via `.offset`.
struct TileChange: Hashable {
    /// The side the new piece slides in from; the old one leaves by the opposite side.
    var side = TileShuffle.Side.bottom
}

/// What the tile shows at one entry.
struct TileFrame: Hashable {
    /// What each slot shows, in slot order.
    var pieces: [TilePiece]
    /// The one piece the small Home Screen tile shows: the slot that changed last.
    var shown: TilePiece?
    var change = TileChange()
}

/// One slot at an entry: what it shows, how many times it has changed, and what it showed before its last change.
struct SlotState: Hashable {
    var piece: TilePiece
    var changes = 0
    var leaving: TilePiece?
    /// How its last change went, which is also where the leaving piece went.
    var changedBy = TileChange()
}

struct TileEntry: TimelineEntry {
    var date: Date
    var frame: TileFrame
    /// Each slot now and at the next entry. WidgetKit only animated views that are there in every entry (the peek
    /// worked; photos added and removed by identity just swapped), so each slot draws three fixed layers that take
    /// turns: the current piece, the one that just left at its end state, and the next one waiting at its start state.
    var slots: [SlotState] = []
    var nextSlots: [SlotState] = []
    /// The small Home Screen tile's one piece, now and at the next entry.
    var shown: SlotState?
    var nextShown: SlotState?
    let accentHex: UInt32
    let title: String
    let isPro: Bool
    var url: URL? = URL(string: "luminux://hub")
    /// "A collection" is picked but none is chosen yet, or it was removed in the app.
    var needsCollection = false
    /// The chosen collection's photos aren't copied in yet; opening the app does it.
    var isWaitingForApp = false
    /// Pro and switched on in settings; otherwise StandBy shows the plain one-photo tile.
    var showsStandBy = false
    var style: TileStyle = .shuffle
    /// A peek step: the photos slide up to show what the tile is.
    var isPeeking = false

    var imageURLs: [URL] { frame.pieces.compactMap(\.url) }
}

struct TileProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> TileEntry {
        TileEntry(date: .now, frame: TileFrame(pieces: []), accentHex: LiveTileStore.accentHex, title: "photos", isPro: true)
    }

    func snapshot(for configuration: TileConfigurationIntent, in context: Context) async -> TileEntry {
        entry(for: configuration, at: .now, order: Array(configuration.imageURLs.prefix(Self.slots(for: context.family, style: configuration.style))))
    }

    /// The slot under the tile's name, where a date would collide with it.
    static func titleSlot(for family: WidgetFamily) -> Int { family == .systemMedium ? 0 : 2 }

    /// Entries between dates, about once a minute.
    static let dateInterval = 12

    /// How many photos each size shows. The small tile keeps three for its StandBy face, which WidgetKit doesn't tell
    /// the timeline about; on the Home Screen it shows whichever changed last.
    static func slots(for family: WidgetFamily, style: TileStyle) -> Int {
        if family.isAccessory { return 1 }
        if style == .mosaic {
            let mosaic = mosaic(for: family)
            return mosaic.columns * mosaic.rows
        }
        return family == .systemSmall || family == .systemMedium ? 3 : 4
    }

    /// The mosaic's grid: small, roughly square cells, and no more of them than the photos the app exports.
    static func mosaic(for family: WidgetFamily) -> (columns: Int, rows: Int) {
        if #available(iOS 27, *), family == .systemExtraLargePortrait { return (3, 4) }
        return switch family {
        case .systemMedium: (4, 2)
        case .systemExtraLarge: (4, 3)
        default: (3, 3)
        }
    }

    /// Shuffles the photos every few seconds, like the hub's live tiles. WidgetKit draws each entry ahead of time and
    /// limits how often a widget can ask for a new timeline each day.
    /// shortcut: 5-second entries are an experiment; if iOS skips them, blanks the tile or stops after its daily
    /// reload budget, go back to minutes.
    func timeline(for configuration: TileConfigurationIntent, in context: Context) async -> Timeline<TileEntry> {
        if let waiting = configuration.waitingCollection { LiveTileStore.request(waiting) }
        let urls = configuration.imageURLs
        guard urls.count > 1 else {
            return Timeline(entries: [entry(for: configuration, at: .now, order: urls)], policy: .after(.now.addingTimeInterval(3600)))
        }
        let family = context.family
        let style = configuration.style
        let isPeek = style == .peek
        // A peek after every third change: three quarters of the entries change a photo.
        let count = isPeek ? Self.entriesPerTimeline * 3 / 4 : Self.entriesPerTimeline
        let steps = TileShuffle.steps(pool: urls, slots: Self.slots(for: family, style: style), count: count)
        let changed = steps.map(\.changed)
        var slots = steps.map { $0.slots.map(TilePiece.photo) }
        var shown = steps.map { [TilePiece.photo($0.slots[$0.changed ?? 0])] }
        // The date now and then on the Home Screen, not in a mosaic's small cells. The small tile's StandBy face has
        // its own date tile, so there only the one-piece Home Screen face gets it.
        if style != .mosaic && !family.isAccessory {
            if family == .systemSmall {
                shown = TileShuffle.withDates(shown, changed: changed.map { $0.map { _ in 0 } }, every: Self.dateInterval, avoiding: nil, date: .date)
            } else {
                slots = TileShuffle.withDates(slots, changed: changed, every: Self.dateInterval, avoiding: Self.titleSlot(for: family), date: .date)
            }
        }
        var entries = steps.indices.map { index in
            var entry = entry(for: configuration, at: .now, order: [])
            entry.frame = TileFrame(
                pieces: slots[index],
                shown: shown[index][0],
                change: TileChange(side: steps[index].side)
            )
            return entry
        }
        if isPeek { entries = TileShuffle.withPeeks(entries, every: 3) { $0.isPeeking = true } }
        let frames = entries.map(\.frame)
        let slotTracks = (frames.first?.pieces.indices ?? 0..<0).map { slot in Self.track(frames.map { $0.pieces[slot] }, frames: frames) }
        let shownTrack = Self.track(frames.map { $0.shown ?? $0.pieces[0] }, frames: frames)
        for index in entries.indices {
            entries[index].date = .now.addingTimeInterval(Double(index) * Self.shuffleInterval)
            entries[index].slots = slotTracks.map { $0[index] }
            entries[index].nextSlots = slotTracks.compactMap { $0[safe: index + 1] }
            entries[index].shown = shownTrack[index]
            entries[index].nextShown = shownTrack[safe: index + 1]
        }
        return Timeline(entries: entries, policy: .atEnd)
    }

    /// One slot through the timeline.
    private static func track(_ pieces: [TilePiece], frames: [TileFrame]) -> [SlotState] {
        zip(pieces, TileShuffle.history(pieces)).map { piece, history in
            SlotState(piece: piece, changes: history.changes, leaving: history.before, changedBy: history.changedAt.map { frames[$0].change } ?? TileChange())
        }
    }

    static let shuffleInterval: TimeInterval = 5
    /// Ten minutes of shuffling per timeline.
    static let entriesPerTimeline = 120

    private func entry(for configuration: TileConfigurationIntent, at date: Date, order: [URL]) -> TileEntry {
        TileEntry(
            date: date,
            frame: TileFrame(pieces: order.map(TilePiece.photo), shown: order.first.map(TilePiece.photo)),
            accentHex: LiveTileStore.accentHex,
            title: configuration.tileTitle,
            isPro: LiveTileStore.unlocksWideTiles,
            url: configuration.url,
            needsCollection: configuration.source == .collection && configuration.storedCollection == nil && configuration.waitingCollection == nil,
            isWaitingForApp: configuration.waitingCollection != nil,
            showsStandBy: LiveTileStore.showsStandBy && LiveTileStore.unlocksWideTiles,
            style: configuration.style
        )
    }
}

struct PhotosLiveTile: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "PhotosLiveTile", intent: TileConfigurationIntent.self, provider: TileProvider()) { entry in
            TileView(entry: entry)
        }
        .configurationDisplayName("Photos")
        .description("A live tile of your recent photos, favorites or a collection from Luminux.")
        .supportedFamilies(Self.families)
        .contentMarginsDisabled()
    }

    private static var families: [WidgetFamily] {
        var families: [WidgetFamily] = [.systemSmall, .systemMedium, .systemLarge, .accessoryCircular, .accessoryRectangular, .accessoryInline]
        // iPhone Duo's open screen.
        if #available(iOS 27, *) { families += [.systemExtraLarge, .systemExtraLargePortrait] }
        return families
    }
}

extension WidgetFamily {
    /// The Lock Screen's sizes.
    var isAccessory: Bool { [.accessoryCircular, .accessoryRectangular, .accessoryInline].contains(self) }
}

struct TileView: View {
    let entry: TileEntry
    @Environment(\.widgetFamily) private var family
    /// False in StandBy (the phone charging on its side), where the small tile becomes photo tiles and a date tile.
    @Environment(\.showsWidgetContainerBackground) private var showsBackground
    /// Accented on a tinted or clear Home Screen, vibrant on the Lock Screen.
    @Environment(\.widgetRenderingMode) private var renderingMode

    /// The medium and larger tiles come with Luminux Pro; the small one and the Lock Screen's are free.
    private var isLocked: Bool { family != .systemSmall && !family.isAccessory && !entry.isPro }

    /// Photos sit on near-black, so the gaps between them read as a dark frame rather than lines of accent colour;
    /// the accent stays behind the lock and empty faces.
    private var showsPhotos: Bool { !isLocked && !entry.needsCollection && !entry.isWaitingForApp && !entry.imageURLs.isEmpty }

    /// Text on the accent: black on the light accents, white on the rest.
    private var onAccent: Color { AccentContrast.needsDarkText(entry.accentHex) ? .black : .white }

    var body: some View {
        Group {
            if family.isAccessory {
                accessory.widgetURL(entry.url)
            } else if isLocked {
                lockedFace.widgetURL(URL(string: "luminux://hub"))
            } else {
                tile.widgetURL(entry.url)
            }
        }
        .containerBackground(for: .widget) {
            if family.isAccessory {
                Color.clear
            } else {
                showsPhotos ? Color(hex: 0x0B0B0B) : Color(hex: entry.accentHex)
            }
        }
    }

    @ViewBuilder
    private var accessory: some View {
        switch family {
        case .accessoryInline:
            Label(entry.title, systemImage: "photo.on.rectangle")
        case .accessoryCircular:
            if showsPhotos {
                slot(0).clipShape(Circle())
            } else {
                ZStack {
                    AccessoryWidgetBackground()
                    Image(systemName: "photo.on.rectangle")
                }
            }
        default:
            HStack(spacing: 8) {
                if showsPhotos {
                    slot(0)
                        .frame(width: 50, height: 50)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                VStack(alignment: .leading, spacing: 0) {
                    Text(entry.title)
                        .font(.custom("Selawik-Semilight", size: 17))
                        .widgetAccentable()
                    Text("luminux")
                        .font(.caption)
                        .opacity(0.7)
                }
                .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private static let gutter: CGFloat = 3

    private var lockedFace: some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: "lock")
                .font(.system(size: 22, weight: .light))
            Spacer()
            // A plain fact, no pitch or paywall link: App Review bars marketing inside widgets.
            Text("This size needs Luminux Pro.")
                .font(.custom("Selawik-Semilight", size: 15))
            Text("photos")
                .font(.custom("Selawik-Semilight", size: 15))
                .opacity(0.7)
        }
        .foregroundStyle(onAccent)
        .widgetAccentable()
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var isStandBy: Bool { family == .systemSmall && !showsBackground && showsPhotos && entry.showsStandBy }

    @ViewBuilder
    private var tile: some View {
        if isStandBy {
            standBy
        } else if entry.style == .peek && showsPhotos {
            peekingTile
        } else {
            homeTile
        }
    }

    /// Like a Windows Phone peek tile: now and then the photos slide up to show what the tile is, then drop back.
    private var peekingTile: some View {
        GeometryReader { geo in
            VStack(spacing: 0) {
                homeTile.frame(height: geo.size.height)
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.title)
                        .font(.custom("Selawik-Semilight", size: family == .systemSmall ? 22 : 28))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    Text(entry.date.formatted(.dateTime.weekday(.wide).day().month(.wide)).lowercased())
                        .font(.custom("Selawik-Semilight", size: 13))
                        .opacity(0.8)
                }
                .foregroundStyle(onAccent)
                .widgetAccentable()
                .padding(12)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .frame(height: geo.size.height)
                .background(Color(hex: entry.accentHex))
            }
            .offset(y: entry.isPeeking ? -geo.size.height * 0.55 : 0)
            .animation(.smooth(duration: 0.7), value: entry.isPeeking)
        }
        .clipped()
    }

    /// Like a corner of the hub: three photo tiles and today's date on an accent tile.
    private var standBy: some View {
        Grid(horizontalSpacing: Self.gutter * 2, verticalSpacing: Self.gutter * 2) {
            GridRow {
                slot(0)
                // Bottom-aligned, clear of the rounded corner StandBy and the Home Screen cut into this tile.
                dateFace(size: 44, atBottom: true)
            }
            GridRow {
                slot(1)
                slot(2)
            }
        }
    }

    private var homeTile: some View {
        ZStack(alignment: .bottomLeading) {
            if entry.needsCollection || entry.isWaitingForApp {
                Text(entry.isWaitingForApp ? "Open Luminux once to get these photos ready." : "Touch and hold, then Edit Widget to choose a collection.")
                    .font(.custom("Selawik-Semilight", size: 15))
                    .foregroundStyle(onAccent)
                    .padding(12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else if entry.imageURLs.isEmpty {
                Image(systemName: "photo.on.rectangle")
                    .font(.system(size: 40, weight: .ultraLight))
                    .foregroundStyle(onAccent)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                collage
            }
            Text(entry.title)
                .font(.custom("Selawik-Semilight", size: 15))
                .foregroundStyle(showsPhotos && !isShowingDate ? .white : onAccent)
                .widgetAccentable()
                .padding(12)
        }
        .overlay(alignment: .topTrailing) {
            // Not on the small tile: there a tap anywhere opens the app.
            if family != .systemSmall && showsPhotos {
                Button(intent: ShuffleTileIntent()) {
                    Image(systemName: "shuffle")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .background(.black.opacity(0.45), in: Circle())
                        .widgetAccentable()
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Shuffle photos")
                .padding(8)
            }
        }
    }

    @ViewBuilder
    private var collage: some View {
        if entry.style == .mosaic {
            let mosaic = TileProvider.mosaic(for: family)
            Grid(horizontalSpacing: Self.gutter, verticalSpacing: Self.gutter) {
                ForEach(0..<mosaic.rows, id: \.self) { row in
                    GridRow {
                        ForEach(0..<mosaic.columns, id: \.self) { column in
                            slot(row * mosaic.columns + column)
                        }
                    }
                }
            }
        } else {
            switch family {
            case .systemSmall:
                shownSlot
            case .systemMedium:
                HStack(spacing: Self.gutter) {
                    slot(0)
                    VStack(spacing: Self.gutter) {
                        slot(1)
                        slot(2)
                    }
                }
            default:
                Grid(horizontalSpacing: Self.gutter, verticalSpacing: Self.gutter) {
                    GridRow {
                        slot(0)
                        slot(1)
                    }
                    GridRow {
                        slot(2)
                        slot(3)
                    }
                }
            }
        }
    }

    /// The small Home Screen tile is showing the date rather than a photo.
    private var isShowingDate: Bool { family == .systemSmall && !isStandBy && entry.frame.shown == .date }

    private func slot(_ index: Int) -> some View {
        layers(entry.slots[safe: index] ?? SlotState(piece: entry.frame.pieces[safe: index] ?? entry.frame.pieces[0]), next: entry.nextSlots[safe: index])
    }

    /// The small Home Screen tile: one piece, the slot that changed last.
    private var shownSlot: some View {
        layers(entry.shown ?? SlotState(piece: entry.frame.shown ?? entry.frame.pieces[0]), next: entry.nextShown)
    }

    /// A slot as the hub's live tiles change, in three fixed layers that take turns by how many times the slot has
    /// changed: the current piece, the next one waiting unseen at its start state, and the last one at its end state.
    /// Moving to the next entry then only animates values on views that stay.
    private func layers(_ state: SlotState, next: SlotState?) -> some View {
        let incoming = next.flatMap { $0.changes == state.changes + 1 ? $0 : nil }
        func layer(_ index: Int) -> (piece: TilePiece?, phase: LayerPhase) {
            switch (index - state.changes % 3 + 3) % 3 {
            case 0: (state.piece, .shown(state.changedBy))
            case 1: (incoming?.piece, .waiting(incoming?.changedBy ?? state.changedBy))
            default: (state.leaving, .gone(state.changedBy))
            }
        }
        return GeometryReader { geo in
            ZStack {
                layerView(layer(0), size: geo.size)
                layerView(layer(1), size: geo.size)
                layerView(layer(2), size: geo.size)
            }
        }
        .clipped()
    }

    private func layerView(_ layer: (piece: TilePiece?, phase: LayerPhase), size: CGSize) -> some View {
        ZStack {
            if let content = layer.piece { piece(content, size: size) }
        }
        .frame(width: size.width, height: size.height)
        .modifier(LayerMotion(phase: layer.phase, size: size))
        .zIndex(layer.phase.depth)
    }

    @ViewBuilder
    private func piece(_ piece: TilePiece, size: CGSize) -> some View {
        switch piece {
        case .photo(let url):
            Color.clear
                .overlay {
                    if let image = UIImage(contentsOfFile: url.path) {
                        Image(uiImage: image).resizable()
                            // Without a mode, a tinted or clear Home Screen draws photos as flat white shapes; tinted
                            // like everything else there, they sit with the rest of the Home Screen.
                            .widgetAccentedRenderingMode(renderingMode == .accented ? .accentedDesaturated : .fullColor)
                            .scaledToFill()
                    }
                }
                .frame(width: size.width, height: size.height)
                .clipped()
        case .date:
            // At the top, clear of the tile's name in the bottom corner.
            dateFace(size: min(44, size.height * 0.42), atBottom: false)
                .frame(width: size.width, height: size.height)
        }
    }

    /// Today's date on the accent, like the hub's date tile.
    private func dateFace(size: CGFloat, atBottom: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if atBottom { Spacer(minLength: 0) }
            Text(entry.date.formatted(.dateTime.day()))
                .font(.custom("Selawik-Light", size: size))
            Text(entry.date.formatted(.dateTime.weekday(.wide).month(.abbreviated)).lowercased())
                .font(.custom("Selawik-Semilight", size: 13))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            if !atBottom { Spacer(minLength: 0) }
        }
        .foregroundStyle(onAccent)
        .padding(atBottom ? 8 : 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(Color(hex: entry.accentHex))
    }
}

/// Where a piece is in a change: waiting to come in, showing, or gone.
private enum LayerPhase: Hashable {
    case waiting(TileChange), shown(TileChange), gone(TileChange)

    var isWaiting: Bool {
        if case .waiting = self { true } else { false }
    }

    var depth: Double {
        switch self {
        case .waiting: 0
        case .shown: 1
        case .gone: 2
        }
    }
}

/// The hub's slide as plain `.offset` values for WidgetKit to animate: the new piece pushes the old one out the other side.
private struct LayerMotion: ViewModifier {
    let phase: LayerPhase
    let size: CGSize

    /// The hub's slide: comes in fast and settles slowly.
    private static let slide = Animation.timingCurve(0.2, 0.8, 0.1, 1, duration: 0.85)

    func body(content: Content) -> some View {
        content
            .offset(offset)
            // Nothing while a piece waits unseen, so it doesn't cross the tile on its way to the start.
            .animation(phase.isWaiting ? nil : Self.slide, value: phase)
    }

    private var offset: CGSize {
        switch phase {
        case .waiting(let change): shift(change.side, by: 1)
        case .gone(let change): shift(change.side, by: -1)
        case .shown: .zero
        }
    }

    private func shift(_ side: TileShuffle.Side, by amount: CGFloat) -> CGSize {
        switch side {
        case .top: CGSize(width: 0, height: -size.height * amount)
        case .bottom: CGSize(width: 0, height: size.height * amount)
        case .leading: CGSize(width: -size.width * amount, height: 0)
        case .trailing: CGSize(width: size.width * amount, height: 0)
        }
    }
}

extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}
