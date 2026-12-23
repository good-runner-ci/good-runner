import Darwin
import Foundation

// Copy a stream without losing bytes on short writes or nonblocking readiness.
// EOF closes only the destination's write half; a real I/O failure closes both.
func grCopyStream(
    _ source: Int32, _ destination: Int32, label: String,
    onWait: ((Int16) -> Void)? = nil
) {
    let tracing = ProcessInfo.processInfo.environment["GOOD_RUNNER_VZ_TRACE"] == "1"
    let sourceFlags = fcntl(source, F_GETFL)
    let destinationFlags = fcntl(destination, F_GETFL)
    var transferred: Int64 = 0
    var reason = "eof"
    var failure: Int32 = 0
    defer {
        if tracing {
            fputs(
                "gr-vz stream \(label): bytes=\(transferred) reason=\(reason) errno=\(failure) source_flags=\(sourceFlags) destination_flags=\(destinationFlags)\n",
                stderr)
        }
    }
    func ready(_ fd: Int32, _ events: Int16) -> Bool {
        onWait?(events)
        var descriptor = pollfd(fd: fd, events: events, revents: 0)
        while true {
            let result = poll(&descriptor, 1, -1)
            if result > 0 {
                if descriptor.revents & Int16(POLLNVAL) != 0 {
                    failure = EBADF
                    return false
                }
                if events == Int16(POLLOUT) && descriptor.revents & Int16(POLLHUP) != 0 {
                    failure = EPIPE
                    return false
                }
                return true
            }
            if result < 0 && errno != EINTR {
                failure = errno
                return false
            }
        }
    }
    func fail(_ stage: String, _ code: Int32) {
        reason = stage
        failure = code
        _ = shutdown(source, SHUT_RDWR)
        _ = shutdown(destination, SHUT_RDWR)
    }
    var buffer = [UInt8](repeating: 0, count: 65536)
    while true {
        let count = read(source, &buffer, buffer.count)
        if count == 0 { break }
        if count < 0 {
            let code = errno
            if code == EINTR { continue }
            if code == EAGAIN || code == EWOULDBLOCK {
                if ready(source, Int16(POLLIN)) { continue }
                fail("read_poll", failure)
                return
            }
            fail("read", code)
            return
        }
        var offset = 0
        while offset < count {
            let written = buffer.withUnsafeBytes {
                write(destination, $0.baseAddress!.advanced(by: offset), count - offset)
            }
            if written < 0 {
                let code = errno
                if code == EINTR { continue }
                if code == EAGAIN || code == EWOULDBLOCK {
                    if ready(destination, Int16(POLLOUT)) { continue }
                    fail("write_poll", failure)
                    return
                }
                fail("write", code)
                return
            }
            if written == 0 {
                fail("write_zero", 0)
                return
            }
            offset += written
            transferred += Int64(written)
        }
    }
    _ = shutdown(destination, SHUT_WR)
}

func grSetBlocking(_ fd: Int32) -> Bool {
    let flags = fcntl(fd, F_GETFL)
    guard flags >= 0 else { return false }
    return flags & O_NONBLOCK == 0 || fcntl(fd, F_SETFL, flags & ~O_NONBLOCK) == 0
}
