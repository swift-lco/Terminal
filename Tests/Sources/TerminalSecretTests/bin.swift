import Foundation
import Testing

@main
enum TerminalSecretTestCLI {
    static func main() async {
        await TestCLI.run(SecretTests.suite)
    }
}
