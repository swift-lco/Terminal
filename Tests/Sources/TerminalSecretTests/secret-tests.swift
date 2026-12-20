import Darwin
import Dispatch
import Foundation
import Terminal
import Testing

/// A pseudo-terminal: `far` is the program's side, `near` the person's.
private final class PseudoTerminal: @unchecked Sendable {
    let near: Int32
    let far: Int32

    init() throws {
        var near: Int32 = -1
        var far: Int32 = -1
        try Expect.equal(openpty(&near, &far, nil, nil, nil), 0, "openpty")
        self.near = near
        self.far = far
        _ = fcntl(near, F_SETFL, O_NONBLOCK)
    }

    deinit {
        close(near)
        close(far)
    }

    var secret: Terminal.Secret { .init(input: far, output: far) }

    var echoes: Bool {
        var attributes = termios()
        tcgetattr(far, &attributes)
        return attributes.c_lflag & tcflag_t(ECHO) != 0
    }

    func type(_ text: String) {
        var bytes = Array(text.utf8)[...]
        while !bytes.isEmpty {
            let count = bytes.withUnsafeBytes { write(near, $0.baseAddress, $0.count) }
            // full: the program hasn't read it yet
            if count < 0, errno == EAGAIN { usleep(1000); continue }
            guard count > 0 else { return }
            bytes = bytes.dropFirst(count)
        }
    }

    /// Everything on the person's screen so far.
    func screen() -> String {
        var bytes: [UInt8] = []
        var buffer = [UInt8](repeating: 0, count: 4096)
        while case let count = read(near, &buffer, buffer.count), count > 0 { bytes += buffer[..<count] }
        return String(decoding: bytes, as: UTF8.self)
    }

    /// Waits until `condition` holds, at most 5 seconds.
    func wait(_ what: String, _ condition: () -> Bool) async throws {
        for _ in 0..<500 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        try Expect.true(false, "waited for: \(what)")
    }

    /// Runs `body` on its own thread, since it blocks on the terminal.
    func start<Value: Sendable>(_ body: @escaping @Sendable (Terminal.Secret) -> Value) -> Task<Value, Never> {
        let secret = secret
        return Task {
            await withCheckedContinuation { continuation in
                DispatchQueue.global().async { continuation.resume(returning: body(secret)) }
            }
        }
    }
}

enum SecretTests {
    static let suite = TestSuite("terminal secret") {
        Test("a line is read without being shown, and echo comes back") { _ in
            let terminal = try PseudoTerminal()
            try Expect.true(terminal.secret.isAvailable, "a terminal")
            try Expect.true(terminal.echoes, "echoes before")
            let answer = terminal.start { $0.line() }
            try await terminal.wait("hidden") { !terminal.echoes }
            terminal.type("hunter2 é\n")
            try Expect.equal(await answer.value, "hunter2 é", "the line")
            try Expect.true(!terminal.screen().contains("hunter2"), "not on the screen")
            try Expect.true(terminal.echoes, "echoes again")
        }

        Test("a long paste arrives whole; the rest of it is thrown away") { _ in
            let terminal = try PseudoTerminal()
            let pasted = (0..<40).map { "line \($0) " + String(repeating: "x", count: 64) }.joined(separator: "\n") + "\nEND\n"
            let answer = terminal.start { $0.text { $0.hasSuffix("END\n") } }
            try await terminal.wait("hidden") { !terminal.echoes }
            terminal.type(pasted)
            try Expect.equal(await answer.value, pasted, "all of it")
            try Expect.true(!terminal.screen().contains("line 1"), "not on the screen")
        }

        Test("a single line of any length needs no Return, with or without paste marks") { _ in
            for (before, after) in [("", ""), ("\u{1B}[200~", "\u{1B}[201~")] {
                let terminal = try PseudoTerminal()
                let pasted = String(repeating: "x", count: 5000) + "END"
                let answer = terminal.start { $0.text { $0.hasSuffix("END") } }
                try await terminal.wait("hidden") { !terminal.echoes }
                terminal.type(before + pasted + after)
                try Expect.equal(await answer.value, pasted, "all of it, without the marks")
                try Expect.true(terminal.echoes, "echoes again")
            }
        }

        Test("Ctrl-D gives up") { _ in
            let terminal = try PseudoTerminal()
            let answer = terminal.start { $0.text { _ in false } }
            try await terminal.wait("hidden") { !terminal.echoes }
            terminal.type("something\u{04}")
            try Expect.true(await answer.value == nil, "nothing")
        }

        Test("what is shown stays off the scrollback, until Return") { _ in
            let terminal = try PseudoTerminal()
            let shown = terminal.start { secret in
                secret.show("the key")
                return true
            }
            var screen = ""
            try await terminal.wait("shown") {
                screen += terminal.screen()
                return screen.contains("the key")
            }
            let enter = try Expect.notNil(screen.range(of: "\u{1B}[?1049h"), "on the alternate screen")
            try Expect.true(enter.upperBound <= screen.range(of: "the key")!.lowerBound, "entered before it is shown")
            try Expect.true(!screen.contains("\u{1B}[?1049l"), "and stays there")
            terminal.type("\n")
            _ = await shown.value
            try Expect.true(terminal.screen().hasSuffix("\u{1B}[2J\u{1B}[?1049l"), "cleared, then left")
        }

        Test("a file or a pipe is not a terminal") { _ in
            let none = open("/dev/null", O_RDWR)
            defer { close(none) }
            let secret = Terminal.Secret(input: none, output: none)
            try Expect.true(!secret.isAvailable, "not available")
            try Expect.true(secret.line() == nil, "nothing to read")
        }
    }
}
