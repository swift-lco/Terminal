import Surface
import Terminal

/// Styled lines with the items drawn on them: what the terminal projection
/// makes of an element before it lands in a frame. Drawings stack and sit side
/// by side; their hit regions move with them, so a pointer press resolves to
/// the item drawn under it.
public struct SurfaceTerminalDrawing:
    Sendable,
    Hashable
{
    /// An item's region, relative to the drawing.
    public struct Hit:
        Sendable,
        Hashable
    {
        public var row: Int
        public var column: Int
        public var columns: Int
        public var identifier: SurfaceIdentifier
    }

    /// Lines with ANSI styling, each at most `columns` wide.
    public private(set) var lines: [String]
    public private(set) var hits: [Hit]
    public let columns: Int

    public init(
        columns: Int
    ) {
        self.lines = []
        self.hits = []
        self.columns = max(1, columns)
    }

    public var isEmpty: Bool {
        lines.isEmpty
    }

    /// Adds a line, clipped to the drawing; with `item`, the line is that
    /// item's region.
    public mutating func append(
        _ line: String,
        item: SurfaceIdentifier? = nil
    ) {
        if let item {
            hits.append(
                Hit(row: lines.count, column: 0, columns: columns, identifier: item)
            )
        }
        lines.append(
            TerminalDisplay.clipped(line, columns: columns)
        )
    }

    /// Adds another drawing below, indented.
    public mutating func append(
        _ other: SurfaceTerminalDrawing,
        indent: Int = 0
    ) {
        let pad = String(repeating: " ", count: max(0, indent))
        for hit in other.hits {
            hits.append(
                Hit(
                    row: lines.count + hit.row,
                    column: hit.column + indent,
                    columns: min(hit.columns, columns - indent),
                    identifier: hit.identifier
                )
            )
        }
        for line in other.lines {
            lines.append(
                TerminalDisplay.clipped(pad + line, columns: columns)
            )
        }
    }

    /// Two drawings side by side, `left` padded to its width, then `gap`.
    public static func beside(
        _ left: SurfaceTerminalDrawing,
        _ right: SurfaceTerminalDrawing,
        gap: String
    ) -> SurfaceTerminalDrawing {
        let gapWidth = TerminalDisplay.width(of: gap)
        var drawing = SurfaceTerminalDrawing(
            columns: left.columns + gapWidth + right.columns
        )
        let rows = max(left.lines.count, right.lines.count)
        for row in 0..<rows {
            let leftLine = row < left.lines.count ? left.lines[row] : ""
            let rightLine = row < right.lines.count ? right.lines[row] : ""
            drawing.lines.append(
                TerminalDisplay.fitted(leftLine, columns: left.columns) + gap + rightLine
            )
        }
        drawing.hits = left.hits + right.hits.map { hit in
            Hit(
                row: hit.row,
                column: hit.column + left.columns + gapWidth,
                columns: hit.columns,
                identifier: hit.identifier
            )
        }
        return drawing
    }

    /// Writes the visible rows into a frame region, from `offset` down, and
    /// returns where each item landed in frame coordinates.
    @discardableResult
    public func render(
        into frame: inout TerminalFrame,
        in region: TerminalRegion,
        offset: Int = 0
    ) -> SurfaceHitMap {
        let offset = min(max(0, offset), max(0, lines.count - 1))
        let visible = Array(lines.dropFirst(offset).prefix(region.rows))
        frame.write(visible, in: region)

        var map = SurfaceHitMap()
        for hit in hits where hit.row >= offset && hit.row < offset + region.rows {
            map.record(
                hit.identifier,
                at: .init(
                    row: region.top + hit.row - offset,
                    column: region.leading + hit.column,
                    columns: min(hit.columns, region.columns - hit.column)
                )
            )
        }
        return map
    }

    /// Records an item drawn on part of a row, such as one button of several.
    mutating func recordHit(
        _ identifier: SurfaceIdentifier,
        row: Int,
        column: Int,
        columns width: Int
    ) {
        hits.append(
            Hit(row: row, column: column, columns: width, identifier: identifier)
        )
    }

    /// The first row drawn for an item, to scroll it into view.
    public func row(
        of identifier: SurfaceIdentifier
    ) -> Int? {
        hits.first { $0.identifier == identifier }?.row
    }
}
