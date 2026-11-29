import Surface
import Terminal

/// Elements as terminal drawings, styled by a `TerminalTheme`. Draws every
/// kind; with a session it marks the cursor, selection and focus, shows the
/// current option's preview beside the options when there is room (below them
/// when there is not), and records each item's region for pointer input.
public struct SurfaceTerminalProjection:
    SurfaceProjection
{
    public var columns: Int
    public var theme: TerminalTheme
    /// The narrowest width at which an option's preview sits beside the options.
    public var sideBySidePreviewColumns: Int

    public init(
        columns: Int,
        theme: TerminalTheme = .agentic,
        sideBySidePreviewColumns: Int = 72
    ) {
        self.columns = max(10, columns)
        self.theme = theme
        self.sideBySidePreviewColumns = sideBySidePreviewColumns
    }

    public var supportedKinds: Set<SurfaceElement.Kind> {
        Set(SurfaceElement.Kind.allCases)
    }

    public func draw(
        _ element: SurfaceElement,
        session: SurfaceSession?
    ) -> SurfaceTerminalDrawing {
        drawing(element, session: session, columns: columns, depth: 0)
    }

    /// Draws into a frame region and returns the hit map for the binding table.
    @discardableResult
    public func render(
        _ element: SurfaceElement,
        session: SurfaceSession?,
        into frame: inout TerminalFrame,
        in region: TerminalRegion,
        offset: Int = 0
    ) -> SurfaceHitMap {
        var projection = self
        projection.columns = region.columns
        return projection.project(element, session: session).render(into: &frame, in: region, offset: offset)
    }

    // MARK: Elements

    private func drawing(
        _ element: SurfaceElement,
        session: SurfaceSession?,
        columns: Int,
        depth: Int
    ) -> SurfaceTerminalDrawing {
        var drawing = SurfaceTerminalDrawing(columns: columns)
        let focused = element.identifier.map { $0 == session?.focused } ?? false

        switch element {
        case .content(let content):
            for line in lines(content, columns: columns) {
                drawing.append(line)
            }

        case .list(let list):
            heading(list.title, into: &drawing, depth: depth)
            let current = session?.lists[list.id]?.currentID
            for item in list.items {
                let text = item.title + (item.detail.map { "  " + theme.caption.apply($0) } ?? "")
                drawing.append(
                    row(text, isCurrent: item.id == current, focused: focused, tone: item.tone, isEnabled: item.isEnabled),
                    item: item.id
                )
            }

        case .tree(let tree):
            heading(tree.title, into: &drawing, depth: depth)
            drawTree(tree, session: session, focused: focused, into: &drawing)

        case .table(let table):
            heading(table.title, into: &drawing, depth: depth)
            drawTable(table, current: session?.tables[table.id]?.currentID, focused: focused, into: &drawing)

        case .progress(let progress):
            var line = styled(progress.title, tone: progress.tone)
            if let fraction = progress.fraction {
                let width = max(10, min(30, columns - TerminalDisplay.width(of: progress.summary) - 4))
                let filled = Int((fraction * Double(width)).rounded())
                line = progress.summary + "  "
                    + styled(String(repeating: "█", count: filled), tone: progress.tone)
                    + theme.caption.apply(String(repeating: "░", count: width - filled))
            }
            drawing.append(line)

        case .badge(let badge):
            drawing.append(styled("[" + badge.text + "]", tone: badge.tone))

        case .question(let question):
            drawQuestion(question, state: session?.questions[question.id], focused: focused, columns: columns, depth: depth, into: &drawing)

        case .actions(let group):
            let current = session?.actions[group.id]?.currentID ?? group.initial
            var line = ""
            var column = 0
            for action in group.actions {
                let label = " " + action.title + " "
                let text: String
                if !action.isEnabled {
                    text = theme.disabled.apply(label)
                } else if action.id == current, focused {
                    text = TerminalStyle(.inverse, .bold).apply(label)
                } else if action.role == .destructive {
                    text = theme.failure.apply(label)
                } else if action.role == .primary {
                    text = theme.title.apply(label)
                } else {
                    text = label
                }
                let width = TerminalDisplay.width(of: label) + 2
                line += "[" + text + "] "
                drawing = drawing.with(hit: action.id, column: column, columns: width)
                column += width + 1
            }
            drawing.append(line)
            if focused,
               let detail = group.actions.first(where: { $0.id == current })?.detail
            {
                for line in wrap(detail, columns: columns) {
                    drawing.append(theme.caption.apply(line))
                }
            }

        case .section(let section):
            heading(section.title, into: &drawing, depth: depth)
            stack(section.content, session: session, columns: columns, depth: depth + 1, into: &drawing)

        case .card(let card):
            let marker = toneMarker(card.tone)
            drawing.append(theme.heading.apply(marker + card.title))
            var body: [SurfaceElement] = card.summary.map { [.content(.prose($0))] } ?? []
            body += card.body
            if let actions = card.actions {
                body.append(.actions(actions))
            }
            var inner = SurfaceTerminalDrawing(columns: columns - 2)
            stack(body, session: session, columns: columns - 2, depth: depth + 1, into: &inner)
            drawing.append(inner, indent: 2)

        case .split(let split):
            drawSplit(split, session: session, columns: columns, depth: depth, into: &drawing)

        case .tabs(let tabs):
            let selected = session?.selectedTabs[tabs.id] ?? tabs.tabs.first?.id
            var header = ""
            var column = 0
            for tab in tabs.tabs {
                let label = " " + tab.title + " "
                header += tab.id == selected
                    ? (focused ? TerminalStyle(.inverse, .bold).apply(label) : theme.title.apply(label))
                    : theme.caption.apply(label)
                header += " "
                drawing = drawing.with(hit: tab.id, column: column, columns: TerminalDisplay.width(of: label))
                column += TerminalDisplay.width(of: label) + 1
            }
            drawing.append(header)
            drawing.append(theme.caption.apply(String(repeating: "─", count: columns)))
            let content = tabs.tabs.first { $0.id == selected }?.content ?? []
            stack(content, session: session, columns: columns, depth: depth + 1, into: &drawing)
        }
        return drawing
    }

    // MARK: Questions

    private func drawQuestion(
        _ element: SurfaceElement.Question,
        state: SurfaceQuestion.State?,
        focused: Bool,
        columns: Int,
        depth: Int,
        into drawing: inout SurfaceTerminalDrawing
    ) {
        // An empty prompt leaves the heading to the caller (a dialog with its own header).
        if !element.prompt.isEmpty {
            drawing.append(theme.heading.apply(element.prompt))
        }
        if let detail = element.detail {
            for line in wrap(detail, columns: columns) {
                drawing.append(theme.caption.apply(line))
            }
        }

        switch (element.question, state?.kind) {
        case (.choice(let choice), .choice(let choiceState)?):
            drawChoice(choice, state: choiceState, focused: focused, columns: columns, into: &drawing)

        case (.confirmation(let confirmation), .confirmation(let confirmationState)?):
            let confirm = " " + confirmation.confirmLabel + " "
            let cancel = " " + confirmation.cancelLabel + " "
            let current = TerminalStyle(.inverse, .bold)
            let confirmText = confirmationState.confirms
                ? current.apply(confirm)
                : (confirmation.isDestructive ? theme.failure.apply(confirm) : confirm)
            let cancelText = confirmationState.confirms ? cancel : current.apply(cancel)
            drawing.append("[" + confirmText + "]  [" + cancelText + "]")
            let row = drawing.lines.count - 1
            let confirmWidth = TerminalDisplay.width(of: confirm) + 2
            drawing = drawing.with(hit: SurfaceIdentifier(SurfaceConfirmation.Action.confirm.rawValue), row: row, column: 0, columns: confirmWidth)
            drawing = drawing.with(hit: SurfaceIdentifier(SurfaceConfirmation.Action.cancel.rawValue), row: row, column: confirmWidth + 2, columns: TerminalDisplay.width(of: cancel) + 2)

        case (.form(let form), .form(let formState)?):
            let labelWidth = min(24, (form.fields.map { TerminalDisplay.width(of: $0.label) }.max() ?? 0) + 1)
            for field in form.fields {
                let isFocused = formState.focusedField?.id == field.id
                let included = formState.included.contains(field.id)
                let label = TerminalDisplay.fitted(field.label + (field.requirement == .optional ? "?" : ""), columns: labelWidth)
                let value: String
                if !included {
                    value = theme.disabled.apply("(omitted)")
                } else if formState.text(of: field.id).isEmpty, let placeholder = field.placeholder {
                    value = theme.caption.apply(placeholder)
                } else {
                    value = formState.text(of: field.id) + (isFocused && focused ? theme.cursor.apply("▏") : "")
                }
                drawing.append(
                    cursor(isFocused, focused: focused) + theme.label.apply(label) + " " + value,
                    item: SurfaceIdentifier(field.id)
                )
            }

        case (.text, .text(let answering)?):
            let text = answering.state.text
            for (index, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                drawing.append((index == 0 ? theme.cursor.apply("> ") : "  ") + line)
            }
            if text.isEmpty {
                drawing.append(theme.cursor.apply("> ") + (focused ? theme.cursor.apply("▏") : ""))
            }

        default:
            for line in element.question.summary.split(separator: "\n") {
                drawing.append(String(line))
            }
        }

        if let refusal = state?.refusal {
            drawing.append(theme.failure.apply("! " + (refusal.errorDescription ?? "\(refusal)")))
        }
    }

    private func drawChoice(
        _ choice: SurfaceChoice,
        state: SurfaceChoice.State,
        focused: Bool,
        columns: Int,
        into drawing: inout SurfaceTerminalDrawing
    ) {
        let hasPreviews = choice.options.contains { $0.preview != nil }
        let besides = hasPreviews && columns >= sideBySidePreviewColumns
        let optionColumns = besides ? max(24, columns * 2 / 5) : columns

        var options = SurfaceTerminalDrawing(columns: optionColumns)
        for option in choice.options {
            let isCurrent = state.list.currentID == .option(option.id)
            let mark: String
            switch choice.rule {
            case .one: mark = isCurrent ? "● " : "○ "
            case .many: mark = state.selected.contains(option.id) ? "[x] " : "[ ] "
            }
            let label = option.isDestructive ? theme.failure.apply(option.label) : option.label
            options.append(
                row(mark + label, isCurrent: isCurrent, focused: focused, tone: .neutral, isEnabled: true),
                item: SurfaceIdentifier(option.id)
            )
            if let description = option.description {
                for line in wrap(description, columns: optionColumns - 6) {
                    options.append("      " + theme.caption.apply(line))
                }
            }
            if !besides, isCurrent, let preview = option.preview {
                var below = SurfaceTerminalDrawing(columns: optionColumns - 6)
                for line in lines(preview, columns: optionColumns - 6) {
                    below.append(line)
                }
                options.append(below, indent: 6)
            }
        }
        if choice.rule == .one, choice.allowsCustomValue {
            let isCurrent = state.list.currentID == .custom
            let typed = state.isEditingCustom ? ": " + state.custom.text + theme.cursor.apply("▏") : ""
            options.append(
                row((isCurrent ? "● " : "○ ") + "Another value" + typed, isCurrent: isCurrent, focused: focused, tone: .neutral, isEnabled: true)
            )
        }

        guard besides else {
            drawing.append(options)
            return
        }
        let previewColumns = columns - optionColumns - 3
        var preview = SurfaceTerminalDrawing(columns: previewColumns)
        if let content = state.preview {
            for line in lines(content, columns: previewColumns) {
                preview.append(line)
            }
        } else {
            preview.append(theme.caption.apply("no preview"))
        }
        drawing.append(.beside(options, preview, gap: theme.caption.apply(" │ ")))
    }

    // MARK: Trees, tables, splits

    private func drawTree(
        _ tree: SurfaceElement.Tree,
        session: SurfaceSession?,
        focused: Bool,
        into drawing: inout SurfaceTerminalDrawing
    ) {
        guard let state = session?.trees[tree.id] else {
            func flat(_ nodes: [SurfaceElement.Tree.Node], depth: Int) {
                for node in nodes {
                    drawing.append(
                        "  " + String(repeating: "  ", count: depth) + (node.children.isEmpty ? "  " : "▾ ") + node.item.title,
                        item: node.id
                    )
                    flat(node.children, depth: depth + 1)
                }
            }
            flat(tree.nodes, depth: 0)
            return
        }
        if state.isFiltering || state.isEditingQuery {
            drawing.append(
                theme.label.apply("/ ") + state.query.text
                    + (state.isEditingQuery ? theme.cursor.apply("▏") : "")
                    + theme.caption.apply("  \(state.matchCount) matches")
            )
        }
        if state.rows.isEmpty {
            drawing.append(theme.caption.apply("No entries"))
        }
        for row in state.rows {
            let disclosure = row.isBranch ? (row.isExpanded ? "▾ " : "▸ ") : "  "
            let text = String(repeating: "  ", count: row.depth) + disclosure + row.node.item.title
                + (row.node.item.detail.map { "  " + theme.caption.apply($0) } ?? "")
            drawing.append(
                self.row(text, isCurrent: row.isCurrent, focused: focused, tone: row.node.item.tone, isEnabled: true),
                item: row.id
            )
        }
    }

    private func drawTable(
        _ table: SurfaceElement.Table,
        current: SurfaceIdentifier?,
        focused: Bool,
        into drawing: inout SurfaceTerminalDrawing
    ) {
        let widths = table.columns.indices.map { column in
            ([table.columns[column].title] + table.rows.map { column < $0.cells.count ? $0.cells[column] : "" })
                .map { TerminalDisplay.width(of: $0) }
                .max() ?? 0
        }
        func line(_ cells: [String]) -> String {
            table.columns.indices.map { column in
                let cell = column < cells.count ? cells[column] : ""
                let padding = String(repeating: " ", count: max(0, widths[column] - TerminalDisplay.width(of: cell)))
                return table.columns[column].alignment == .trailing ? padding + cell : cell + padding
            }.joined(separator: "  ")
        }
        drawing.append("  " + theme.label.apply(line(table.columns.map(\.title))))
        for row in table.rows {
            drawing.append(
                self.row(line(row.cells), isCurrent: row.id == current, focused: focused, tone: row.tone, isEnabled: true),
                item: row.id
            )
        }
    }

    private func drawSplit(
        _ split: SurfaceElement.Split,
        session: SurfaceSession?,
        columns: Int,
        depth: Int,
        into drawing: inout SurfaceTerminalDrawing
    ) {
        guard split.axis == .horizontal, split.children.count > 1 else {
            stack(split.children, session: session, columns: columns, depth: depth, into: &drawing)
            return
        }
        let gap = theme.caption.apply(" │ ")
        let available = columns - 3 * (split.children.count - 1)
        let width = max(8, available / split.children.count)
        var combined = self.drawing(split.children[0], session: session, columns: width, depth: depth)
        for child in split.children.dropFirst() {
            combined = .beside(combined, self.drawing(child, session: session, columns: width, depth: depth), gap: gap)
        }
        drawing.append(combined)
    }

    private func stack(
        _ elements: [SurfaceElement],
        session: SurfaceSession?,
        columns: Int,
        depth: Int,
        into drawing: inout SurfaceTerminalDrawing
    ) {
        var first = true
        for element in elements {
            let block = self.drawing(element, session: session, columns: columns, depth: depth)
            guard !block.isEmpty else { continue }
            if !first {
                drawing.append("")
            }
            drawing.append(block)
            first = false
        }
    }

    // MARK: Lines

    private func lines(
        _ content: SurfaceContent,
        columns: Int
    ) -> [String] {
        switch content.format {
        case .prose:
            return content.lines.flatMap { wrap(String($0), columns: columns) }

        case .preformatted:
            return content.lines.map(String.init)

        case .code:
            return content.lines.map { theme.caption.apply("│ ") + $0 }

        case .diff:
            return content.lines.map { line in
                if line.hasPrefix("@@") { return theme.caption.apply(String(line)) }
                if line.hasPrefix("+") { return theme.success.apply(String(line)) }
                if line.hasPrefix("-") { return theme.failure.apply(String(line)) }
                return String(line)
            }
        }
    }

    private func heading(
        _ title: String?,
        into drawing: inout SurfaceTerminalDrawing,
        depth: Int
    ) {
        guard let title, !title.isEmpty else { return }
        drawing.append(depth == 0 ? theme.title.apply(title) : theme.heading.apply(title))
    }

    private func row(
        _ text: String,
        isCurrent: Bool,
        focused: Bool,
        tone: SurfaceTone,
        isEnabled: Bool
    ) -> String {
        let body = toneMarker(tone) + text
        guard isEnabled else {
            return "  " + theme.disabled.apply(body)
        }
        guard isCurrent else {
            return "  " + body
        }
        return cursor(true, focused: focused) + (focused ? theme.cursor.apply(body) : body)
    }

    private func cursor(
        _ isCurrent: Bool,
        focused: Bool
    ) -> String {
        guard isCurrent else { return "  " }
        return focused ? theme.cursor.apply("› ") : theme.caption.apply("› ")
    }

    private func toneMarker(
        _ tone: SurfaceTone
    ) -> String {
        switch tone {
        case .neutral: ""
        case .active: theme.title.apply("• ")
        case .success: theme.success.apply("✓ ")
        case .warning: theme.warning.apply("! ")
        case .failure: theme.failure.apply("✗ ")
        }
    }

    private func styled(
        _ text: String,
        tone: SurfaceTone
    ) -> String {
        switch tone {
        case .neutral: text
        case .active: theme.title.apply(text)
        case .success: theme.success.apply(text)
        case .warning: theme.warning.apply(text)
        case .failure: theme.failure.apply(text)
        }
    }

    private func wrap(
        _ text: String,
        columns: Int
    ) -> [String] {
        guard !text.isEmpty else { return [""] }
        var lines: [String] = []
        var line = ""
        for word in text.split(separator: " ", omittingEmptySubsequences: false) {
            let candidate = line.isEmpty ? String(word) : line + " " + word
            if line.isEmpty || TerminalDisplay.width(of: candidate) <= columns {
                line = candidate
            } else {
                lines.append(line)
                line = String(word)
            }
        }
        lines.append(line)
        return lines
    }
}

extension SurfaceTerminalDrawing {
    /// A hit region on the line about to be appended (or on `row`).
    func with(
        hit identifier: SurfaceIdentifier,
        row: Int? = nil,
        column: Int,
        columns width: Int
    ) -> SurfaceTerminalDrawing {
        var copy = self
        copy.recordHit(identifier, row: row ?? lines.count, column: column, columns: width)
        return copy
    }
}
