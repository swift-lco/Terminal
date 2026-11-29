import Foundation
import Difference
import Terminal

enum TerminalTestCommand: String {
    case foundation
    case keys
    case list
    case menu
    case menuColor = "menu-color"
    case menuChain = "menu-chain"
    case listReview = "list-review"
    case navigation
    case scrolling
    case settings
    case tuiFoundation = "tui-foundation"
    case frame
    case shell
    case card
    case structuredContent = "structured-content"
    case stdinTerminal = "stdin-terminal"
    case styleLines = "style-lines"
    case choice
    case choiceState = "choice-state"
    case graph
    case diffPipeProbe = "diff-pipe-probe"
    case help
}

@main
struct TerminalTest {
    static func main() async {
        let arguments = Array(
            CommandLine.arguments.dropFirst()
        )

        let command =
            arguments.first(where: {
                !$0.hasPrefix("-")
            })
            .flatMap(TerminalTestCommand.init(rawValue:))
            ?? .foundation

        do {
            switch command {
            case .foundation:
                try await TerminalProgressSmoke.run()
                try TerminalMultiSelectControlSmoke.run()

                try TerminalDifferenceSmoke.run()
                try TerminalStructuredDifferenceSmoke.run()
                try TerminalGraphDifferenceSmoke.run()
                try TerminalTreeListSmoke.run()
                try TerminalSettingsTreeSmoke.run()
                try SurfaceTerminalSmoke.run()
            case .keys:
                try TerminalInteractiveSmoke.runKeyProbe()

            case .list:
                try TerminalInteractiveSmoke.runListProbe()

            case .menu:
                try TerminalInteractiveSmoke.runMenuProbe()

            case .menuColor:
                try TerminalInteractiveSmoke.runColorMenuProbe()

            case .menuChain:
                try TerminalInteractiveSmoke.runChainedMenuProbe()

            case .listReview:
                try TerminalInteractiveSmoke.runReviewListProbe()

            case .stdinTerminal:
                let connected = Terminal.io.stdin.reconnect(
                    to: .terminal
                )

                guard connected else {
                    throw TerminalStandardInputSmoke.Failure
                        .terminalUnavailable
                }

                print(
                    "standard input reconnected to terminal"
                )

            case .navigation:
                try TerminalNavigationSmoke.run()

            case .scrolling:
                try TerminalScrollableDocumentNavigationSmoke.run()
                try TerminalInputFoundationSmoke.run()
                try TerminalSessionOptionsFoundationSmoke.run()
                print("scrolling and input smoke passed")

            case .settings:
                try TerminalSettingsMenuSmoke.run()

            case .tuiFoundation:
                try TerminalTUIFoundationSmoke.run()

            case .frame:
                try TerminalFrameSmoke.run()

            case .shell:
                try TerminalShellSmoke.run()

            case .card:
                try TerminalInteractiveBlockSmoke.run()

            case .structuredContent:
                try TerminalStructuredContentSmoke.run()

            case .styleLines:
                try TerminalStyleLinesSmoke.run()

            case .choice:
                try TerminalChoiceSmoke.run()

            case .choiceState:
                try TerminalChoiceSmoke.runStateful()

            case .graph:
                try TerminalRelationshipGraphSmoke.run()

            case .diffPipeProbe:
                let difference = TextDiffer.diff(
                    old: "let timeout = 30\n",
                    new: "let timeout = 45\n"
                )
                TerminalDifferenceRenderer.print(difference)

            case .help:
                printUsage()
            }
        } catch {
            Terminal.write(
                """
                termtest failed
                  type       \(String(reflecting: type(of: error)))
                  failure    \(error)

                """,
                to: .standardError
            )
            exit(1)
        }
    }

    private static func printUsage() {
        Terminal.write(
            """
            termtest

            Usage:
                swift run termtest
                swift run termtest foundation
                swift run termtest keys
                swift run termtest list
                swift run termtest menu
                swift run termtest menu-color
                swift run termtest menu-chain
                swift run termtest list-review
                swift run termtest navigation
                swift run termtest scrolling
                swift run termtest settings
                swift run termtest tui-foundation
                swift run termtest frame
                swift run termtest shell
                swift run termtest structured-content
                swift run termtest stdin-terminal
                swift run termtest style-lines
                swift run termtest choice
                swift run termtest graph
                swift run termtest help

            Commands:
                foundation    Run non-interactive reusable-control smoke tests.
                keys          Show decoded keys until Esc, Ctrl-C, or Ctrl-D.
                list          Open a tiny interactive multi-selection list probe.
                menu          Open a tiny interactive single-pick menu probe.
                menu-color    Open a styled menu with colored final callback output.
                menu-chain    Pick an action, then optionally pick a follow-up.
                list-review   Multi-select review list with colored collapsed summary.
                navigation     Verify shared navigation defaults.
                scrolling      Verify mouse input, row scrolling, selection, and copy text.
                settings       Verify reusable settings-menu navigation and rendering.
                tui-foundation Verify reusable TUI state, display, frame, and layout primitives.
                frame          Inspect persistent dirty-row frame composition interactively.
                shell          Run the persistent interactive shell composition laboratory.
                card           Inspect the generic interactive attached-block primitive.
                structured-content Render recursive DSL content with nested formatting.
                stdin-terminal Reconnect standard input to the controlling terminal.
                style-lines    Verify independently styled/reset terminal rows.
                choice        Probe the high-level default-aware choice interface.
                choice-state  Probe semantic cursor retention on pick/cancel.
                graph         Render an input/output relationship graph probe.
                help          Show this help text.

            Notes:
                Interactive commands use raw terminal mode.
                If something goes wrong, Ctrl-C should restore the terminal.

            """
        )
    }
}
