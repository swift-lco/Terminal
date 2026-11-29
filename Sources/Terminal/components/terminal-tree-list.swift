import Foundation
import Primitives
import Surface

/// One entry of a `TerminalTreeList`; a branch when its node has children.
public struct TerminalTreeListItem<ID: Hashable & Sendable>: Sendable, Hashable {
    public var id: ID
    public var title: String
    /// Dim text after the title.
    public var detail: String
    /// A leading mark such as `●`, drawn before the title.
    public var mark: String
    public var style: TerminalStyle
    /// What a query matches against.
    public var searchText: String

    public init(
        id: ID,
        title: String,
        detail: String = "",
        mark: String = "",
        style: TerminalStyle = .none,
        searchText: String? = nil
    ) {
        self.id = id
        self.title = title
        self.detail = detail
        self.mark = mark
        self.style = style
        self.searchText = searchText ?? [title, detail].joined(separator: " ")
    }
}

/// A netrw-like tree listing: indented rows, collapsible branches, and a
/// `/` filter that keeps matches with their ancestors and ranks siblings.
/// A value the caller owns: update it with a new tree, feed it keys, and
/// render it into a region. Matching is supplied by the caller, so ranking
/// libraries stay outside Terminal. Behaviour is `SurfaceTree.State`'s; this
/// type keeps the keys, the events and the drawing.
public struct TerminalTreeList<ID: Hashable & Sendable>: Sendable {
    /// Scores each candidate for a query; absent means no match, higher
    /// ranks first.
    public typealias Matcher = @Sendable (
        _ query: String,
        _ candidates: [(id: ID, text: String)]
    ) -> [ID: Int]

    public enum Event: Sendable, Equatable {
        /// Enter on a leaf.
        case activated(ID)
        /// Space on a leaf, e.g. a second switch beside Enter's.
        case toggled(ID)
        case queryChanged(String)
    }

    public struct Row: Sendable {
        public let item: TerminalTreeListItem<ID>
        public let depth: Int
        public let isBranch: Bool
        public let isExpanded: Bool
    }

    public private(set) var tree: Tree<TerminalTreeListItem<ID>>
    /// Rows shown by the last render: one page for counted navigation.
    public private(set) var visibleRows = 1
    private var scroll = 0
    private var state: SurfaceTree.State<TerminalTreeListItem<ID>>
    private let registry: Registry

    public init(
        tree: Tree<TerminalTreeListItem<ID>> = .init(),
        collapsed: Set<ID> = [],
        matcher: @escaping Matcher = TerminalTreeList.subsequenceMatcher
    ) {
        let registry = Registry()
        self.registry = registry
        self.tree = tree
        let nodes = registry.nodes(tree.roots)
        let surfaceMatcher: SurfaceTree.Matcher = { query, candidates in
            let typed = candidates.compactMap { candidate in
                registry.id(for: candidate.id).map { (id: $0, text: candidate.text) }
            }
            var scores: [SurfaceIdentifier: Int] = [:]
            for (id, score) in matcher(query, typed) {
                scores[registry.identifier(for: id)] = score
            }
            return scores
        }
        self.state = (try? SurfaceTree.State(
            roots: nodes,
            collapsed: Set(collapsed.map(registry.identifier(for:))),
            matcher: surfaceMatcher
        )) ?? Self.emptyState(matcher: surfaceMatcher)
    }

    /// Replaces the tree, keeping the cursor on the same item when it is
    /// still shown. A tree that repeats an identifier is refused and the
    /// previous one stays.
    public mutating func update(
        _ tree: Tree<TerminalTreeListItem<ID>>
    ) {
        guard (try? state.update(roots: registry.nodes(tree.roots))) != nil else {
            return
        }
        self.tree = tree
    }

    public var cursor: ID? {
        state.cursor.flatMap(registry.id(for:))
    }

    public var collapsed: Set<ID> {
        Set(state.collapsed.compactMap(registry.id(for:)))
    }

    public var query: String {
        state.query.text
    }

    public var isEditingQuery: Bool {
        state.isEditingQuery
    }

    public var rows: [Row] {
        state.rows.map { row in
            Row(item: row.node.item, depth: row.depth, isBranch: row.isBranch, isExpanded: row.isExpanded)
        }
    }

    public var currentItem: TerminalTreeListItem<ID>? {
        state.currentRow?.node.item
    }

    /// While a query is typed every key belongs to the list.
    public var capturesInput: Bool {
        isEditingQuery
    }

    /// `/query` while typing, or the active filter and its match count.
    public var statusLine: String? {
        if isEditingQuery {
            return "/" + query + "▏"
        }
        guard !query.isEmpty else {
            return nil
        }
        let leaves = state.matchCount
        return "/\(query)  ·  \(leaves) \(leaves == 1 ? "match" : "matches")  ·  Esc clears"
    }

    /// The items above `id`, outermost first.
    public func ancestors(
        of id: ID
    ) -> [TerminalTreeListItem<ID>] {
        var nodes = tree.roots
        var result: [TerminalTreeListItem<ID>] = []
        for ancestor in state.ancestors(of: registry.identifier(for: id)) {
            guard let node = nodes.first(where: { registry.identifier(for: $0.value.id) == ancestor }) else { break }
            result.append(node.value)
            nodes = node.children
        }
        return result
    }

    /// Selects an item, expanding its ancestors.
    public mutating func select(
        _ id: ID
    ) {
        state.select(registry.identifier(for: id))
    }

    /// Sets the filter without typing, e.g. from a command line.
    public mutating func filter(
        _ query: String
    ) {
        if state.isEditingQuery {
            _ = state.apply(.activate, pageRows: visibleRows)
        }
        state.filter(query)
    }

    public mutating func handle(
        _ key: SurfaceInput.Key
    ) -> Event? {
        guard let intent = intent(for: key) else {
            return nil
        }
        let before = query
        let event = state.apply(intent, pageRows: visibleRows)
        if query != before {
            return .queryChanged(query)
        }
        switch event {
        case .activated(let identifier)?:
            return registry.id(for: identifier).map(Event.activated)
        case .toggled(let identifier)?:
            return registry.id(for: identifier).map(Event.toggled)
        default:
            return nil
        }
    }

    /// The list's keys as tree intents: `j k g G h l` and arrows move, Enter
    /// activates, Space toggles, `/` filters; while the filter is typed,
    /// characters edit it, Enter keeps it and Esc clears it.
    private func intent(
        for key: SurfaceInput.Key
    ) -> SurfaceIntent? {
        if isEditingQuery {
            switch key {
            case .enter: return .activate
            case .escape: return .cancel
            case .backspace: return .edit(.deleteBackward)
            case .space: return .edit(.insert(" "))
            case .char(let character): return .edit(.insert(character))
            default: return nil
            }
        }
        switch key {
        case .char("j"), .down: return .navigate(.vertical(1))
        case .char("k"), .up: return .navigate(.vertical(-1))
        case .char("g"), .home: return .navigate(.first)
        case .char("G"), .end: return .navigate(.last)
        case .char("h"), .left: return .collapse
        case .char("l"), .right: return .expand
        case .enter: return .activate
        case .space: return .toggle
        case .char("/"): return .find
        // Esc clears a filter; with none it is the caller's.
        case .escape where !query.isEmpty: return .cancel
        default: return nil
        }
    }

    /// Indented rows in `region`, scrolled to keep the cursor visible.
    public mutating func render(
        into frame: inout TerminalFrame,
        in region: TerminalRegion,
        zIndex: TerminalZIndex = .base
    ) {
        guard region.rows > 0, region.columns > 0 else {
            return
        }
        visibleRows = region.rows
        let rows = state.rows
        let index = state.currentIndex ?? 0
        if index < scroll {
            scroll = index
        } else if index >= scroll + region.rows {
            scroll = index - region.rows + 1
        }
        scroll = max(0, min(scroll, max(0, rows.count - region.rows)))

        let lines = rows.dropFirst(scroll).prefix(region.rows).map { row -> String in
            let item = row.node.item
            let marker = row.isBranch ? (row.isExpanded ? "▾ " : "▸ ") : "  "
            let mark = item.mark.isEmpty ? "" : item.mark + " "
            let plain = String(repeating: "  ", count: row.depth) + marker + mark + item.title
            let detail = item.detail.isEmpty ? "" : "  " + item.detail
            if row.isCurrent {
                return TerminalStyle(.inverse).apply(
                    TerminalDisplay.fitted(plain + detail, columns: region.columns)
                )
            }
            let title = row.isBranch && item.style.isEmpty
                ? TerminalStyle.bold.apply(plain)
                : item.style.apply(plain)
            return TerminalDisplay.clipped(title + TerminalStyle.dim.apply(detail), columns: region.columns)
        }
        frame.write(Array(lines), in: region, zIndex: zIndex)
    }

    /// Case-insensitive subsequence match; contiguous and earlier matches
    /// rank higher.
    public static func subsequenceMatcher(
        _ query: String,
        _ candidates: [(id: ID, text: String)]
    ) -> [ID: Int] {
        let needle = query.lowercased().filter { !$0.isWhitespace }
        guard !needle.isEmpty else {
            return [:]
        }
        var scores: [ID: Int] = [:]
        for candidate in candidates {
            let haystack = candidate.text.lowercased()
            if let range = haystack.range(of: needle) {
                scores[candidate.id] = 1_000 - haystack.distance(from: haystack.startIndex, to: range.lowerBound)
                continue
            }
            var remaining = needle[...]
            for character in haystack where character == remaining.first {
                remaining = remaining.dropFirst()
                if remaining.isEmpty { break }
            }
            if remaining.isEmpty {
                scores[candidate.id] = 1
            }
        }
        return scores
    }

    private static func emptyState(
        matcher: @escaping SurfaceTree.Matcher
    ) -> SurfaceTree.State<TerminalTreeListItem<ID>> {
        // An empty tree has no duplicates, so this cannot fail.
        (try? SurfaceTree.State(roots: [], matcher: matcher))!
    }
}

extension TerminalTreeList {
    /// Stable identifiers for the caller's IDs. Append-only, so copies of a
    /// list that share it (and the matcher that reads it) stay consistent.
    final class Registry: @unchecked Sendable {
        private let lock = NSLock()
        private var identifiers: [ID: SurfaceIdentifier] = [:]
        private var ids: [SurfaceIdentifier: ID] = [:]

        func identifier(
            for id: ID
        ) -> SurfaceIdentifier {
            lock.lock()
            defer { lock.unlock() }
            if let identifier = identifiers[id] {
                return identifier
            }
            let identifier = SurfaceIdentifier(String(identifiers.count))
            identifiers[id] = identifier
            ids[identifier] = id
            return identifier
        }

        func id(
            for identifier: SurfaceIdentifier
        ) -> ID? {
            lock.lock()
            defer { lock.unlock() }
            return ids[identifier]
        }

        func nodes(
            _ nodes: [Tree<TerminalTreeListItem<ID>>.Node]
        ) -> [SurfaceTree.Node<TerminalTreeListItem<ID>>] {
            nodes.map { node in
                SurfaceTree.Node(
                    id: identifier(for: node.value.id),
                    item: node.value,
                    searchText: node.value.searchText,
                    children: self.nodes(node.children)
                )
            }
        }
    }
}

extension TerminalTreeList {
    /// Moves the cursor over visible rows. Horizontal steps repeat the tree's
    /// collapse/parent and expand/child moves until nothing changes.
    @discardableResult
    public mutating func apply(
        _ command: SurfaceIntent.Navigation
    ) -> Event? {
        apply(
            command,
            pageRows: visibleRows
        )
    }

    @discardableResult
    public mutating func apply(
        _ command: SurfaceIntent.Navigation,
        pageRows: Int
    ) -> Event? {
        guard !isEditingQuery else {
            return nil
        }
        _ = state.apply(.navigate(command), pageRows: pageRows)
        return nil
    }
}
