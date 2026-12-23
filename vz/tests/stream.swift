import Darwin
import Dispatch
import Foundation

@main
struct StreamTest {
    static func main() {
        signal(SIGPIPE, SIG_IGN)
        var input = [Int32](repeating: -1, count: 2)
        var output = [Int32](repeating: -1, count: 2)
        precondition(socketpair(AF_UNIX, SOCK_STREAM, 0, &input) == 0)
        precondition(socketpair(AF_UNIX, SOCK_STREAM, 0, &output) == 0)
        defer { for fd in input + output { close(fd) } }
        for fd in [input[0], output[0]] {
            let flags = fcntl(fd, F_GETFL)
            precondition(flags >= 0 && fcntl(fd, F_SETFL, flags | O_NONBLOCK) == 0)
        }
        // Fill the destination before the copier starts, forcing EAGAIN on its write.
        let block = [UInt8](repeating: 0x5a, count: 4096)
        var prefix = 0
        while true {
            let n = block.withUnsafeBytes { write(output[0], $0.baseAddress, $0.count) }
            if n < 0 {
                precondition(errno == EAGAIN || errno == EWOULDBLOCK)
                break
            }
            precondition(n > 0)
            prefix += n
        }
        let readWait = DispatchSemaphore(value: 0)
        let writeWait = DispatchSemaphore(value: 0)
        let done = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            grCopyStream(input[0], output[0], label: "test") { events in
                if events == Int16(POLLIN) { readWait.signal() }
                if events == Int16(POLLOUT) { writeWait.signal() }
            }
            done.signal()
        }
        precondition(readWait.wait(timeout: .now() + 5) == .success, "read EAGAIN not reached")
        let payload = Array("relay-tail".utf8)
        precondition(
            payload.withUnsafeBytes { write(input[1], $0.baseAddress, $0.count) } == payload.count)
        precondition(shutdown(input[1], SHUT_WR) == 0)
        precondition(writeWait.wait(timeout: .now() + 5) == .success, "write EAGAIN not reached")
        var received = [UInt8]()
        var buffer = [UInt8](repeating: 0, count: 16384)
        while true {
            let n = read(output[1], &buffer, buffer.count)
            if n == 0 { break }
            precondition(n > 0)
            received.append(contentsOf: buffer.prefix(n))
        }
        precondition(done.wait(timeout: .now() + 5) == .success)
        precondition(received.count == prefix + payload.count)
        precondition(received.prefix(prefix).allSatisfy { $0 == 0x5a })
        precondition(Array(received.suffix(payload.count)) == payload)
        // EOF on one direction must leave the reverse direction usable.
        let back: [UInt8] = [0x72]
        precondition(back.withUnsafeBytes { write(input[0], $0.baseAddress, $0.count) } == 1)
        var byte: UInt8 = 0
        precondition(read(input[1], &byte, 1) == 1 && byte == 0x72)
        precondition(grSetBlocking(input[0]))
        precondition(fcntl(input[0], F_GETFL) & O_NONBLOCK == 0)
        print("nonblocking read/write and half-close passed")
    }
}
