import Darwin
import Dispatch
import Foundation

// Each virtio connection represents one connection to the guest engine. Keep
// both directions blocking and propagate EOF independently so request protocols
// that half-close their write side continue to receive their response.
private func copyStream(_ source: Int32, _ destination: Int32) {
    var buffer = [UInt8](repeating: 0, count: 64 * 1024)
    while true {
        let count = read(source, &buffer, buffer.count)
        if count == 0 { break }
        if count < 0 {
            if errno == EINTR { continue }
            _ = shutdown(source, SHUT_RDWR)
            _ = shutdown(destination, SHUT_RDWR)
            return
        }
        var offset = 0
        while offset < count {
            let written = buffer.withUnsafeBytes { bytes in
                write(destination, bytes.baseAddress!.advanced(by: offset), count - offset)
            }
            if written < 0 {
                if errno == EINTR { continue }
                _ = shutdown(source, SHUT_RDWR)
                _ = shutdown(destination, SHUT_RDWR)
                return
            }
            if written == 0 {
                _ = shutdown(source, SHUT_RDWR)
                _ = shutdown(destination, SHUT_RDWR)
                return
            }
            offset += written
        }
    }
    _ = shutdown(destination, SHUT_WR)
}

private func connectEngine() -> Int32 {
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { return -1 }
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    let path = Array("/var/run/gr-guest.sock".utf8CString)
    withUnsafeMutableBytes(of: &address.sun_path) { bytes in
        for index in path.indices { bytes[index] = UInt8(bitPattern: path[index]) }
    }
    address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
    let result = withUnsafePointer(to: &address) { pointer in
        pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
        }
    }
    guard result == 0 else {
        close(fd)
        return -1
    }
    return fd
}

signal(SIGPIPE, SIG_IGN)
let listener = socket(AF_VSOCK, SOCK_STREAM, 0)
guard listener >= 0 else {
    perror("vsock socket")
    exit(1)
}
var address = sockaddr_vm(
    svm_len: UInt8(MemoryLayout<sockaddr_vm>.size),
    svm_family: sa_family_t(AF_VSOCK), svm_reserved1: 0,
    svm_port: 1024, svm_cid: UInt32.max)
let bound = withUnsafePointer(to: &address) { pointer in
    pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        bind(listener, $0, socklen_t(MemoryLayout<sockaddr_vm>.size))
    }
}
guard bound == 0, listen(listener, 128) == 0 else {
    perror("vsock bind/listen")
    exit(1)
}
while true {
    let client = accept(listener, nil, nil)
    if client < 0 {
        if errno == EINTR { continue }
        perror("vsock accept")
        exit(1)
    }
    DispatchQueue.global(qos: .utility).async {
        let engine = connectEngine()
        guard engine >= 0 else {
            close(client)
            return
        }
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global(qos: .utility).async {
            copyStream(client, engine)
            group.leave()
        }
        copyStream(engine, client)
        group.wait()
        close(engine)
        close(client)
    }
}
