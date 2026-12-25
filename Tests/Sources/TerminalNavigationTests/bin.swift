import Foundation
import Testing

@main
enum TerminalNavigationTestCLI {
    static func main() async {
        await TestCLI.run(NavigationCommandTests.suite)
    }
}
