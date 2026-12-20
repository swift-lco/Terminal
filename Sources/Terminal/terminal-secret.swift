import Foundation

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

// Read by the signal handler, so plain storage: set before the handler is installed, and only
// one secret is on a terminal at a time.
nonisolated(unsafe) private var interruptedAttributes = termios()
nonisolated(unsafe) private var interruptedInput: Int32 = STDIN_FILENO
nonisolated(unsafe) private var interruptedOutput: Int32 = STDOUT_FILENO
nonisolated(unsafe) private var interruptedOnScreen = false

/// The system call; inside `Terminal`, `write` is the library's own.
private func writeBytes(_ descriptor: Int32, _ bytes: UnsafeRawPointer?, _ count: Int) -> Int {
    write(descriptor, bytes, count)
}

private let clearAndLeave: StaticString = "\u{001B}[H\u{001B}[2J\u{001B}[?1049l"

public extension Terminal {
    /// Shows and asks for something that shouldn't stay behind on the terminal.
    ///
    ///     Terminal.Secret.show("the key\n\nPress Return once it is saved.")
    ///     let password = Terminal.Secret.line()
    ///
    /// The terminal is put back afterwards, also when the process is interrupted. It can't stop
    /// what records the terminal itself (`script`, a terminal's own log); check ``isAvailable``,
    /// which is false when input or output is redirected.
    struct Secret: Sendable {
        public static let standard = Secret(input: STDIN_FILENO, output: STDOUT_FILENO)

        private let input: Int32
        private let output: Int32

        public init(input: Int32, output: Int32) {
            self.input = input
            self.output = output
        }

        public static var isAvailable: Bool { standard.isAvailable }

        /// Shows `text` on the alternate screen, which isn't part of the scrollback, until
        /// Return is pressed.
        public static func show(_ text: String) {
            standard.show(text)
        }

        /// One line, typed or pasted without being shown; nil when input ends.
        public static func line() -> String? {
            standard.line()
        }

        /// Lines without being shown, until `isComplete` is true for all of them together; nil
        /// when input ends first. What comes after that is thrown away.
        public static func lines(until isComplete: (String) -> Bool) -> String? {
            standard.lines(until: isComplete)
        }

        public var isAvailable: Bool { isatty(input) == 1 && isatty(output) == 1 }

        public func show(_ text: String) {
            guarded(echo: true, screen: true) {
                send("\u{001B}[?1049h\u{001B}[H\u{001B}[2J" + text + "\n")
                _ = next()
                send("\(clearAndLeave)")
            }
        }

        public func line() -> String? {
            guarded(echo: false, screen: false) {
                next().map { $0.hasSuffix("\n") ? String($0.dropLast()) : $0 }
            }
        }

        public func lines(until isComplete: (String) -> Bool) -> String? {
            guarded(echo: false, screen: false) {
                var text = ""
                while !isComplete(text) {
                    guard let line = next() else { return nil }
                    text += line
                }
                tcflush(input, TCIFLUSH)
                return text
            }
        }

        /// One line with its newline. A terminal hands out at most a line per read, so nothing
        /// of the next one is taken along.
        private func next() -> String? {
            var bytes: [UInt8] = []
            var buffer = [UInt8](repeating: 0, count: 1024)
            while bytes.last != 0x0A {
                let count = read(input, &buffer, buffer.count)
                if count < 0, errno == EINTR { continue }
                guard count > 0 else { break }
                bytes += buffer[..<count]
            }
            return bytes.isEmpty ? nil : String(decoding: bytes, as: UTF8.self)
        }

        private func send(_ text: String) {
            var bytes = Array(text.utf8)[...]
            while !bytes.isEmpty {
                let count = bytes.withUnsafeBytes { writeBytes(output, $0.baseAddress, $0.count) }
                if count < 0, errno == EINTR { continue }
                guard count > 0 else { return }
                bytes = bytes.dropFirst(count)
            }
        }

        private func guarded<Result>(
            echo: Bool,
            screen: Bool,
            _ body: () -> Result
        ) -> Result {
            var attributes = termios()
            guard tcgetattr(input, &attributes) == 0 else {
                return body()
            }
            interruptedAttributes = attributes
            interruptedInput = input
            interruptedOutput = output
            interruptedOnScreen = screen

            let numbers = [SIGINT, SIGTERM, SIGHUP, SIGQUIT]
            let previous = numbers.map { number in
                signal(number) { number in
                    // only calls that are allowed inside a signal handler
                    if interruptedOnScreen {
                        _ = writeBytes(interruptedOutput, clearAndLeave.utf8Start, clearAndLeave.utf8CodeUnitCount)
                    }
                    tcsetattr(interruptedInput, TCSANOW, &interruptedAttributes)
                    _exit(128 + number)
                }
            }
            defer {
                var restored = attributes
                tcsetattr(input, TCSANOW, &restored)
                for (number, handler) in zip(numbers, previous) { signal(number, handler) }
            }

            if !echo {
                var hidden = attributes
                hidden.c_lflag &= ~tcflag_t(ECHO)
                tcsetattr(input, TCSANOW, &hidden)
            }
            return body()
        }
    }
}
