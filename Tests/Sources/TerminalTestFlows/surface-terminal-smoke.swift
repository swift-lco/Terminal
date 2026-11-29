import Surface
import SurfaceTerminal
import Terminal

/// The terminal projection: previews beside or below options, pointer presses
/// resolving through the recorded regions, and every element drawing.
enum SurfaceTerminalSmoke {
    enum Failure: Error {
        case previewNotBeside(String)
        case previewNotBelow(String)
        case pointerMissed(String)
        case confirmation(String)
        case form(String)
        case empty(SurfaceElement.Kind)
    }

    static let layout = SurfaceElement.question(
        .init(
            id: "layout",
            prompt: "Which layout?",
            question: .choice(
                .init(options: [
                    .init(id: "split", label: "Split", value: "split", preview: .preformatted("+---+---+\n| a | b |\n+---+---+")),
                    .init(id: "stack", label: "Stack", value: "stack", preview: .preformatted("+---+\n| a |\n| b |\n+---+")),
                ])
            )
        )
    )

    static func run() throws {
        var session = try SurfaceSession(layout)

        let wide = text(SurfaceTerminalProjection(columns: 100, theme: .plain).project(layout, session: session))
        guard wide.contains(where: { $0.contains("Split") && $0.contains("+---+---+") }) else {
            throw Failure.previewNotBeside(wide.joined(separator: "\n"))
        }

        let narrow = text(SurfaceTerminalProjection(columns: 40, theme: .plain).project(layout, session: session))
        guard let split = narrow.firstIndex(where: { $0.contains("Split") }),
              narrow.dropFirst(split + 1).first?.contains("+---+---+") == true
        else {
            throw Failure.previewNotBelow(narrow.joined(separator: "\n"))
        }

        // Draw into a frame, hand the regions to the table, press the second option.
        var frame = TerminalFrame(rows: 12, columns: 100)
        var table = SurfaceBinding.Table.standard
        table.hits = SurfaceTerminalProjection(columns: 100, theme: .plain)
            .render(layout, session: session, into: &frame, in: TerminalRegion(top: 2, leading: 0, rows: 10, columns: 100))
        guard case .intents(let intents) = table.interpret(.pointer(.init(kind: .press, row: 4, column: 4)), in: session.context, at: 0),
              intents == [.pick("stack")],
              let event = session.apply(intents[0]),
              event == .init(element: "layout", event: .changed)
        else {
            throw Failure.pointerMissed(String(describing: table.hits.entries))
        }
        let moved = text(SurfaceTerminalProjection(columns: 100, theme: .plain).project(layout, session: session))
        guard moved.contains(where: { $0.contains("● Stack") && $0.contains("| a |") }) else {
            throw Failure.pointerMissed(moved.joined(separator: "\n"))
        }

        let confirm = SurfaceElement.question(.init(
            id: "delete",
            prompt: "Delete the branch?",
            question: .confirmation(.init(defaultValue: true, confirmLabel: "Delete", cancelLabel: "Keep", isDestructive: true))
        ))
        let confirmSession = try SurfaceSession(confirm)
        let confirmText = text(SurfaceTerminalProjection(columns: 60, theme: .plain).project(confirm, session: confirmSession))
        guard confirmText.contains("[ Delete ]  [ Keep ]") else {
            throw Failure.confirmation(confirmText.joined(separator: "\n"))
        }

        let form = SurfaceElement.question(.init(
            id: "details",
            prompt: "Details",
            question: .form(.init(fields: [
                .init(id: "name", label: "Name", placeholder: "who"),
                .init(id: "note", label: "Note", requirement: .optional),
            ]))
        ))
        let formText = text(SurfaceTerminalProjection(columns: 60, theme: .plain).project(form, session: try SurfaceSession(form)))
        guard formText.contains(where: { $0.contains("Name") && $0.contains("who") }),
              formText.contains(where: { $0.contains("Note?") && $0.contains("(omitted)") })
        else {
            throw Failure.form(formText.joined(separator: "\n"))
        }

        let everything: [SurfaceElement] = [
            .content(.diff("@@ -1 +1 @@\n-old\n+new")),
            .list(.init(id: "list", items: [.init(id: "a", title: "a")])),
            .tree(.init(id: "tree", nodes: [.init(id: "root", title: "root", children: [.init(id: "leaf", title: "leaf")])])),
            .table(.init(id: "table", columns: [.init(id: "c", title: "C")], rows: [.init(id: "r", cells: ["1"])])),
            .progress(.init(title: "Indexing", completed: 3, total: 10)),
            .badge(.init("staged", tone: .warning)),
            .actions(.init(id: "actions", actions: [.init(id: "ok", title: "OK", role: .primary)])),
            .card(.init(title: "Card", summary: "summary")),
            .split(.init(axis: .horizontal, children: [.content(.prose("left")), .content(.prose("right"))])),
            .tabs(.init(id: "tabs", tabs: [.init(id: "one", title: "One", content: [.content(.prose("one"))])])),
        ]
        let projection = SurfaceTerminalProjection(columns: 80)
        let all = try SurfaceSession(.section(.init(content: everything)))
        for element in everything where projection.project(element, session: all).isEmpty {
            throw Failure.empty(element.kind)
        }

        print("surface terminal smoke passed")
    }

    private static func text(
        _ drawing: SurfaceTerminalDrawing
    ) -> [String] {
        drawing.lines.map(stripANSI)
    }
}
