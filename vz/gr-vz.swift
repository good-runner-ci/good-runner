import CryptoKit
import Darwin
import Dispatch
import Foundation
import Virtualization

@_silgen_name("gr_private_bytes") private func privateBytes(
    _ path: UnsafePointer<CChar>, _ bytes: UnsafeMutablePointer<UInt64>
) -> Int32
@_silgen_name("gr_process_started") private func processStarted(
    _ pid: Int32, _ sec: UnsafeMutablePointer<UInt64>, _ usec: UnsafeMutablePointer<UInt64>
) -> Int32

private struct Failure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}
private func fail(_ message: String) -> Failure { Failure(message: message) }
private func digest(_ path: URL) throws -> String {
    let file = try FileHandle(forReadingFrom: path)
    defer { try? file.close() }
    var hash = SHA256()
    while let chunk = try file.read(upToCount: 1024 * 1024), !chunk.isEmpty {
        hash.update(data: chunk)
    }
    return hash.finalize().map { String(format: "%02x", $0) }.joined()
}
private func listenUnix(_ path: String) throws -> Int32 {
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { throw fail("socket: \(errno)") }
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
    let bytes = Array(path.utf8CString)
    guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else {
        close(fd)
        throw fail("socket path too long")
    }
    withUnsafeMutableBytes(of: &address.sun_path) { dest in
        for index in bytes.indices { dest[index] = UInt8(bitPattern: bytes[index]) }
    }
    let rc = withUnsafePointer(to: &address) { ptr in
        ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
        }
    }
    guard rc == 0, listen(fd, 128) == 0 else {
        let code = errno
        close(fd)
        throw fail("bind/listen: \(code)")
    }
    return fd
}
private func event(_ fd: Int32, _ name: String, _ detail: String = "") {
    if name == "error" { fputs("gr-vz: \(detail)\n", stderr) }
    guard let data = try? JSONSerialization.data(withJSONObject: ["ev": name, "detail": detail]),
        var line = String(data: data, encoding: .utf8)
    else { return }
    line += "\n"
    _ = line.withCString { write(fd, $0, strlen($0)) }
}
private final class Connection: @unchecked Sendable {
    let value: VZVirtioSocketConnection
    init(_ value: VZVirtioSocketConnection) { self.value = value }
}
private func relay(_ client: Int32, _ connection: Connection) {
    let remote = connection.value.fileDescriptor
    let group = DispatchGroup()
    group.enter()
    Thread.detachNewThread {
        grCopyStream(client, remote, label: "host-to-vsock")
        group.leave()
    }
    grCopyStream(remote, client, label: "vsock-to-host")
    group.wait()
    close(client)
    connection.value.close()
}
private func options(_ arguments: [String]) throws -> [String: String] {
    guard arguments.count % 2 == 0 else { throw fail("options require values") }
    var result: [String: String] = [:]
    for index in stride(from: 0, to: arguments.count, by: 2) {
        let key = arguments[index]
        guard key.hasPrefix("--"), result[key] == nil else {
            throw fail("invalid or duplicate option \(key)")
        }
        result[key] = arguments[index + 1]
    }
    return result
}
private func require(_ options: [String: String], _ key: String) throws -> String {
    guard let value = options[key], !value.isEmpty else { throw fail("missing \(key)") }
    return value
}
private func freeBytes(_ path: String) throws -> UInt64 {
    var info = statfs()
    guard statfs(path, &info) == 0 else { throw fail("statfs failed: \(errno)") }
    return UInt64(info.f_bavail) * UInt64(info.f_bsize)
}
private func privateSize(_ path: String) throws -> UInt64 {
    var bytes: UInt64 = 0
    guard path.withCString({ privateBytes($0, &bytes) }) == 0 else {
        throw fail("APFS private-size query failed: \(errno)")
    }
    return bytes
}

@main @MainActor
struct GoodRunnerVZ {
    static func main() async {
        signal(SIGPIPE, SIG_IGN)
        do {
            let args = Array(CommandLine.arguments.dropFirst())
            guard let command = args.first else { throw fail("expected probe, build-base, or run") }
            if command == "probe" {
                guard #available(macOS 27, *) else { throw fail("macOS 27 or later required") }
                var console = stat()
                guard stat("/dev/console", &console) == 0, getuid() != 0, console.st_uid == getuid()
                else {
                    throw fail("an active console login for this user is required")
                }
                print("macos-arm64")
                return
            }
            if command == "build-base" {
                try await BuildBase.run(arguments: Array(args.dropFirst()))
                return
            }
            if command == "verify" {
                try verify(try options(Array(args.dropFirst())))
                return
            }
            if command == "alive" {
                try alive(try options(Array(args.dropFirst())))
                return
            }
            if command == "cleanup" {
                try cleanup(try options(Array(args.dropFirst())))
                return
            }
            if command == "volume" {
                try volume(try options(Array(args.dropFirst())))
                return
            }
            guard command == "run" else { throw fail("unknown command") }
            guard #available(macOS 27, *) else { throw fail("macOS 27 or later required") }
            try await run(try options(Array(args.dropFirst())))
        } catch {
            fputs("gr-vz: \(error.localizedDescription)\n", stderr)
            exit(1)
        }
    }

    /// Facts about the drive a folder is on, as one line of JSON.
    static func volume(_ opts: [String: String]) throws {
        let path = try require(opts, "--path")
        // Listing is what macOS gates, not statfs: a drive the user has not
        // allowed fails here, which is also what raises the prompt.
        guard let directory = opendir(path) else { throw fail(String(cString: strerror(errno))) }
        errno = 0
        let entry = readdir(directory)
        let code = errno
        closedir(directory)
        if entry == nil && code != 0 { throw fail(String(cString: strerror(code))) }
        var info = statfs()
        guard statfs(path, &info) == 0 else { throw fail(String(cString: strerror(errno))) }
        let values = try URL(fileURLWithPath: path, isDirectory: true).resourceValues(forKeys: [
            .volumeIsEncryptedKey, .volumeSupportsFileCloningKey,
        ])
        let filesystem = withUnsafeBytes(of: info.f_fstypename) {
            String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self)
        }
        let facts: [String: Any] = [
            "filesystem": filesystem,
            "local": info.f_flags & UInt32(MNT_LOCAL) != 0,
            "read_only": info.f_flags & UInt32(MNT_RDONLY) != 0,
            "owners": info.f_flags & UInt32(MNT_IGNORE_OWNERSHIP) == 0,
            "encrypted": values.volumeIsEncrypted ?? false,
            "clones": values.volumeSupportsFileCloning ?? false,
            "free": UInt64(info.f_bavail) * UInt64(info.f_bsize),
        ]
        print(
            String(decoding: try JSONSerialization.data(withJSONObject: facts), as: UTF8.self))
    }

    static func verify(_ opts: [String: String]) throws {
        let recipe = URL(fileURLWithPath: try require(opts, "--recipe"))
        let tools = URL(fileURLWithPath: try require(opts, "--tools"))
        let base = URL(fileURLWithPath: try require(opts, "--base"), isDirectory: true)
        let image = try require(opts, "--image")
        let recipeBytes = try Data(contentsOf: recipe)
        let recipeDigest = SHA256.hash(data: recipeBytes).map { String(format: "%02x", $0) }
            .joined()
        guard image == "goodrunner.dev/macos-arm64@sha256:\(recipeDigest)" else {
            throw fail("lease recipe digest mismatch")
        }
        guard
            let data = try JSONSerialization.jsonObject(with: recipeBytes) as? [String: Any],
            let baseKey = data["base_key"] as? String, !baseKey.isEmpty,
            base.lastPathComponent == baseKey,
            let expectedTools = data["tools_sha256"] as? String,
            let expectedHelper = data["helper_sha256"] as? String,
            let restoreBuild = data["restore_build"] as? String, !restoreBuild.isEmpty,
            let xcodeBuild = data["xcode_build"] as? String, !xcodeBuild.isEmpty,
            let diskBytes = (data["disk_bytes"] as? NSNumber)?.uint64Value,
            diskBytes > 0
        else { throw fail("invalid recipe") }
        guard try digest(tools) == expectedTools,
            try digest(URL(fileURLWithPath: CommandLine.arguments[0])) == expectedHelper
        else { throw fail("tools or helper digest mismatch") }
        guard
            let baseData = try JSONSerialization.jsonObject(
                with: Data(contentsOf: base.appendingPathComponent("base.json"))) as? [String: Any],
            let baseDisk = (baseData["disk_bytes"] as? NSNumber)?.uint64Value,
            baseDisk == diskBytes, baseData["base_key"] as? String == baseKey,
            baseData["restore_build"] as? String == restoreBuild,
            baseData["xcode_build"] as? String == xcodeBuild
        else { throw fail("base metadata does not match recipe") }
        let attributes = try FileManager.default.attributesOfItem(
            atPath: base.appendingPathComponent("disk.img").path)
        guard (attributes[.size] as? NSNumber)?.uint64Value == diskBytes,
            FileManager.default.fileExists(atPath: base.appendingPathComponent("aux.img").path),
            FileManager.default.fileExists(
                atPath: base.appendingPathComponent("hardware-model.bin").path)
        else { throw fail("base files missing or wrong disk size") }
    }

    static func alive(_ opts: [String: String]) throws {
        let run = URL(fileURLWithPath: try require(opts, "--run"), isDirectory: true)
        guard
            let record = try JSONSerialization.jsonObject(
                with: Data(contentsOf: run.appendingPathComponent("lease.json"))) as? [String: Any],
            let pid = (record["pid"] as? NSNumber)?.int32Value,
            let expectedSeconds = (record["start_seconds"] as? NSNumber)?.uint64Value,
            let expectedMicros = (record["start_microseconds"] as? NSNumber)?.uint64Value
        else { throw fail("invalid lease record") }
        var seconds: UInt64 = 0
        var micros: UInt64 = 0
        guard processStarted(pid, &seconds, &micros) == 0,
            seconds == expectedSeconds, micros == expectedMicros
        else { throw fail("helper is not running") }
    }

    static func cleanup(_ opts: [String: String]) throws {
        let fm = FileManager.default
        let run = URL(fileURLWithPath: try require(opts, "--run"), isDirectory: true)
        let sockets = URL(fileURLWithPath: try require(opts, "--sock"), isDirectory: true)
        let id = run.lastPathComponent
        guard id.hasPrefix("gr-"), id.count == 35,
            id.dropFirst(3).allSatisfy({ $0.isHexDigit && !$0.isUppercase }),
            sockets.path == "/tmp/gr-vz-\(id)"
        else { throw fail("invalid cleanup paths") }
        // The lock is not beside the run folders: their drive may be gone.
        let lock = open(try require(opts, "--lock"), O_CREAT | O_RDWR, 0o600)
        guard lock >= 0 else { throw fail("cannot open admission lock") }
        defer { close(lock) }
        guard flock(lock, LOCK_EX) == 0 else { throw fail("cannot lock admission") }
        defer { _ = flock(lock, LOCK_UN) }
        let path = run.appendingPathComponent("lease.json")
        if !fm.fileExists(atPath: path.path) {
            if fm.fileExists(atPath: sockets.path) { try fm.removeItem(at: sockets) }
            if fm.fileExists(atPath: run.path) { try fm.removeItem(at: run) }
            return
        }
        guard
            let record = try JSONSerialization.jsonObject(with: Data(contentsOf: path))
                as? [String: Any],
            let pid = (record["pid"] as? NSNumber)?.int32Value, pid > 1,
            let expectedSeconds = (record["start_seconds"] as? NSNumber)?.uint64Value,
            let expectedMicros = (record["start_microseconds"] as? NSNumber)?.uint64Value,
            let recordedSocket = record["socket_dir"] as? String, recordedSocket == sockets.path
        else { throw fail("invalid lease record") }
        var seconds: UInt64 = 0
        var micros: UInt64 = 0
        // The driver requests stop over its authenticated control connection.
        // Never signal a PID: it can be reassigned after an identity check.
        for attempt in 0...100 {
            if processStarted(pid, &seconds, &micros) == 0 {
                if seconds != expectedSeconds || micros != expectedMicros { break }
                if attempt == 100 { throw fail("helper is still running") }
                usleep(50_000)
                continue
            }
            guard errno == ESRCH else { throw fail("cannot verify helper process identity") }
            break
        }
        if fm.fileExists(atPath: sockets.path) { try fm.removeItem(at: sockets) }
        if fm.fileExists(atPath: run.path) { try fm.removeItem(at: run) }
    }

    static func run(_ opts: [String: String]) async throws {
        try verify(opts)
        let fm = FileManager.default
        let base = URL(fileURLWithPath: try require(opts, "--base"), isDirectory: true)
        let tools = URL(fileURLWithPath: try require(opts, "--tools"))
        let run = URL(fileURLWithPath: try require(opts, "--run"), isDirectory: true)
        let sockets = URL(fileURLWithPath: try require(opts, "--sock"), isDirectory: true)
        guard let cpus = Int(try require(opts, "--cpus")), cpus > 0,
            let memory = UInt64(try require(opts, "--memory-mb")), memory > 0,
            memory <= UInt64.max / 1_048_576
        else { throw fail("invalid VM limits") }
        let budget = UInt64(opts["--growth-mb"] ?? "20480").flatMap { $0 > 0 ? $0 : nil }
        guard let budget, budget <= UInt64.max / 1_048_576 else {
            throw fail("invalid growth budget")
        }
        let budgetBytes = budget * 1_048_576
        let metadata = try JSONSerialization.jsonObject(
            with: Data(contentsOf: base.appendingPathComponent("base.json")))
        guard let object = metadata as? [String: Any],
            let diskBytes = (object["disk_bytes"] as? NSNumber)?.uint64Value, diskBytes > 0
        else { throw fail("incomplete base metadata") }
        guard let requested = opts["--disk-mb"], let mb = UInt64(requested),
            mb >= (diskBytes + 1_048_575) / 1_048_576
        else { throw fail("lease disk limit smaller than base disk") }
        guard
            let model = VZMacHardwareModel(
                dataRepresentation: try Data(
                    contentsOf: base.appendingPathComponent("hardware-model.bin")))
        else { throw fail("invalid hardware model") }
        let parent = run.deletingLastPathComponent()
        let lock = open(try require(opts, "--lock"), O_CREAT | O_RDWR, 0o600)
        guard lock >= 0 else { throw fail("cannot open admission lock: \(errno)") }
        defer { close(lock) }
        guard flock(lock, LOCK_EX) == 0 else { throw fail("cannot lock VM admission: \(errno)") }
        var locked = true
        defer { if locked { _ = flock(lock, LOCK_UN) } }
        let entries = try fm.contentsOfDirectory(at: parent, includingPropertiesForKeys: nil)
        let activeCount = entries.filter {
            fm.fileExists(atPath: $0.appendingPathComponent("lease.json").path)
        }.count
        guard activeCount < 2 else { throw fail("macOS VM limit reached") }
        var reserved = budgetBytes
        for entry in entries {
            let marker = entry.appendingPathComponent("lease.json")
            guard fm.fileExists(atPath: marker.path) else { continue }
            guard
                let lease = try JSONSerialization.jsonObject(with: Data(contentsOf: marker))
                    as? [String: Any],
                let existingBudget = (lease["growth_budget_bytes"] as? NSNumber)?.uint64Value,
                let existingInitial = (lease["initial_private_bytes"] as? NSNumber)?.uint64Value
            else { throw fail("cannot account for active VM reservation") }
            let diskSize = try privateSize(entry.appendingPathComponent("disk.img").path)
            let auxSize = try privateSize(entry.appendingPathComponent("aux.img").path)
            let (current, sizeOverflow) = diskSize.addingReportingOverflow(auxSize)
            guard !sizeOverflow else { throw fail("active VM size overflow") }
            let used = current > existingInitial ? current - existingInitial : 0
            let remaining = existingBudget > used ? existingBudget - used : 0
            let (sum, reservationOverflow) = reserved.addingReportingOverflow(remaining)
            guard !reservationOverflow else { throw fail("VM reservation overflow") }
            reserved = sum
        }
        guard try grAdmitDisk(free: freeBytes(parent.path), budget: reserved) else {
            throw fail("insufficient free disk for active VM reservations and reserve")
        }
        guard !fm.fileExists(atPath: run.path), !fm.fileExists(atPath: sockets.path) else {
            throw fail("run or socket directory exists")
        }
        try fm.createDirectory(
            at: run, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: run) }
        var seconds: UInt64 = 0
        var micros: UInt64 = 0
        guard processStarted(getpid(), &seconds, &micros) == 0 else {
            throw fail("cannot identify helper process")
        }
        try fm.createDirectory(
            at: sockets, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: sockets) }
        for name in ["disk.img", "aux.img"] {
            let source = base.appendingPathComponent(name).path
            let destination = run.appendingPathComponent(name).path
            guard clonefile(source, destination, 0) == 0 else {
                throw fail("APFS clone \(name): \(errno)")
            }
        }
        let (initial, initialOverflow) = try privateSize(
            run.appendingPathComponent("disk.img").path
        )
        .addingReportingOverflow(privateSize(run.appendingPathComponent("aux.img").path))
        guard !initialOverflow else { throw fail("initial VM size overflow") }
        let record: [String: Any] = [
            "pid": getpid(), "start_seconds": seconds, "start_microseconds": micros,
            "lease_id": opts["--lease-id"] ?? run.lastPathComponent, "socket_dir": sockets.path,
            "growth_budget_bytes": budgetBytes, "initial_private_bytes": initial,
        ]
        try JSONSerialization.data(withJSONObject: record).write(
            to: run.appendingPathComponent("lease.json"), options: .atomic)
        _ = flock(lock, LOCK_UN)
        locked = false
        let controlListener = try listenUnix(sockets.appendingPathComponent("control.sock").path)
        defer { close(controlListener) }
        let guestListener = try listenUnix(sockets.appendingPathComponent("guest.sock").path)
        defer { close(guestListener) }
        var poller = pollfd(fd: controlListener, events: Int16(POLLIN), revents: 0)
        guard poll(&poller, 1, 15_000) > 0 else {
            throw fail("driver did not connect within 15 seconds")
        }
        let control = accept(controlListener, nil, nil)
        guard control >= 0 else { throw fail("control accept failed") }
        defer { close(control) }
        let platform = VZMacPlatformConfiguration()
        platform.hardwareModel = model
        platform.machineIdentifier = VZMacMachineIdentifier()
        platform.auxiliaryStorage = VZMacAuxiliaryStorage(
            url: run.appendingPathComponent("aux.img"))
        let config = VZVirtualMachineConfiguration()
        config.platform = platform
        // Network.framework requires a live interface for URLSession. This
        // datagram peer is never read or forwarded: it has no connection to
        // the host network, another VM, NAT, a bridge or vmnet.
        var isolatedPair = [Int32](repeating: -1, count: 2)
        guard socketpair(AF_UNIX, SOCK_DGRAM, 0, &isolatedPair) == 0 else {
            throw fail("cannot create isolated network socketpair")
        }
        let isolatedAttachment = FileHandle(fileDescriptor: isolatedPair[0], closeOnDealloc: true)
        let isolatedPeer = FileHandle(fileDescriptor: isolatedPair[1], closeOnDealloc: true)
        defer { try? isolatedPeer.close() }
        let isolatedNetwork = VZVirtioNetworkDeviceConfiguration()
        guard let isolatedMAC = VZMACAddress(string: "02:47:52:00:00:01") else {
            throw fail("invalid isolated network address")
        }
        isolatedNetwork.macAddress = isolatedMAC
        let attachment = VZFileHandleNetworkDeviceAttachment(fileHandle: isolatedAttachment)
        isolatedNetwork.attachment = attachment
        config.networkDevices = [isolatedNetwork]
        config.bootLoader = VZMacOSBootLoader()
        config.cpuCount = cpus
        config.memorySize = memory * 1_048_576
        config.storageDevices = [
            VZVirtioBlockDeviceConfiguration(
                attachment: try VZDiskImageStorageDeviceAttachment(
                    url: run.appendingPathComponent("disk.img"), readOnly: false)),
            VZVirtioBlockDeviceConfiguration(
                attachment: try VZDiskImageStorageDeviceAttachment(url: tools, readOnly: true)),
        ]
        let graphics = VZMacGraphicsDeviceConfiguration()
        graphics.displays = [
            VZMacGraphicsDisplayConfiguration(
                widthInPixels: 1280, heightInPixels: 800, pixelsPerInch: 80)
        ]
        config.graphicsDevices = [graphics]
        config.keyboards = [VZUSBKeyboardConfiguration()]
        config.pointingDevices = [VZUSBScreenCoordinatePointingDeviceConfiguration()]
        config.socketDevices = [VZVirtioSocketDeviceConfiguration()]
        guard config.networkDevices.count == 1,
            config.networkDevices[0] === isolatedNetwork,
            isolatedNetwork.attachment === attachment,
            config.directorySharingDevices.isEmpty, config.audioDevices.isEmpty,
            config.consoleDevices.isEmpty, config.serialPorts.isEmpty,
            config.usbControllers.isEmpty, config.entropyDevices.isEmpty,
            config.memoryBalloonDevices.isEmpty
        else { throw fail("unsafe VM device configuration") }
        try config.validate()
        let vm = VZVirtualMachine(configuration: config)
        do { try await vm.start() } catch {
            event(control, "error", error.localizedDescription)
            throw error
        }
        event(control, "running")
        let socket = vm.socketDevices[0] as! VZVirtioSocketDevice
        let listenerSource = DispatchSource.makeReadSource(
            fileDescriptor: guestListener, queue: .main)
        listenerSource.setEventHandler {
            let client = accept(guestListener, nil, nil)
            guard client >= 0 else { return }
            Task { @MainActor in
                while vm.state == .running {
                    do {
                        let connection = Connection(try await socket.connect(toPort: 1024))
                        guard grSetBlocking(connection.value.fileDescriptor) else {
                            fputs("gr-vz: cannot set vsock blocking mode: \(errno)\n", stderr)
                            connection.value.close()
                            close(client)
                            return
                        }
                        Thread.detachNewThread { relay(client, connection) }
                        return
                    } catch { try? await Task.sleep(nanoseconds: 250_000_000) }
                }
                close(client)
            }
        }
        listenerSource.resume()
        defer { listenerSource.cancel() }
        while vm.state == .running {
            var p = pollfd(fd: control, events: Int16(POLLIN | POLLHUP), revents: 0)
            let ready = poll(&p, 1, 0)
            if ready < 0 && errno != EINTR { break }
            if ready > 0 {
                var buffer = [UInt8](repeating: 0, count: 1024)
                let n = read(control, &buffer, buffer.count)
                if n <= 0 { break }
                if let message = try? JSONSerialization.jsonObject(with: Data(buffer.prefix(n)))
                    as? [String: String], message["op"] == "stop"
                {
                    break
                }
                event(control, "error", "invalid control message")
                break
            }
            do {
                let used =
                    try privateSize(run.appendingPathComponent("disk.img").path)
                    + privateSize(run.appendingPathComponent("aux.img").path)
                if let reason = try grDiskFailure(
                    free: freeBytes(run.path), current: used, initial: initial, budget: budgetBytes)
                {
                    event(control, "error", reason)
                    break
                }
            } catch {
                event(control, "error", error.localizedDescription)
                break
            }
            try await Task.sleep(nanoseconds: 250_000_000)
        }
        if vm.canStop { try await vm.stop() }
        event(control, "stopped")
    }
}
