import CryptoKit
import Darwin
import Foundation
import Virtualization

private struct Recipe: Decodable {
    let base_key: String
    let restore_url: URL
    let restore_sha256: String
    let restore_build: String
    let xcode_build: String
    let disk_bytes: UInt64
    let tools_sha256: String
    let helper_sha256: String
}

private struct BuildError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

private func require(_ condition: Bool, _ message: String) throws {
    if !condition { throw BuildError(message: message) }
}

private func sha256(_ url: URL) throws -> String {
    let file = try FileHandle(forReadingFrom: url)
    defer { try? file.close() }
    var digest = SHA256()
    while let data = try file.read(upToCount: 1024 * 1024), !data.isEmpty {
        digest.update(data: data)
    }
    return digest.finalize().map { String(format: "%02x", $0) }.joined()
}

private func command(_ executable: String, _ args: [String], environment: [String: String] = [:])
    async throws -> String
{
    try await Task.detached {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = args
        process.environment = ProcessInfo.processInfo.environment.merging(environment) { _, new in
            new
        }
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.standardError
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationReason == .exit, process.terminationStatus == 0 else {
            throw BuildError(message: "\(executable) failed (\(process.terminationStatus))")
        }
        return String(decoding: data, as: UTF8.self)
    }.value
}

private let guestLauncher = #"""
    #!/bin/sh
    set -eu
    for attempt in $(jot 120); do
      if [ -x /Volumes/GRTOOLS/gr-engine ] && [ -x /Volumes/GRTOOLS/gr-vsock-bridge ]; then
        export PATH="/Volumes/GRTOOLS/node/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        /Volumes/GRTOOLS/gr-engine guest --listen unix:/var/run/gr-guest.sock --run-as runner &
        engine=$!
        trap 'kill "$engine" 2>/dev/null || :; wait "$engine" 2>/dev/null || :' EXIT HUP INT TERM
        /Volumes/GRTOOLS/gr-vsock-bridge
        exit $?
      fi
      sleep 1
    done
    exit 1
    """#

private let guestPlist = #"""
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
    <plist version="1.0"><dict>
    <key>Label</key><string>com.good-runner.tools</string>
    <key>ProgramArguments</key><array><string>/usr/local/libexec/gr-tools-start</string></array>
    <key>RunAtLoad</key><true/><key>KeepAlive</key><true/>
    <key>StandardOutPath</key><string>/var/log/gr-tools.log</string>
    <key>StandardErrorPath</key><string>/var/log/gr-tools.log</string>
    </dict></plist>
    """#

// This file is local and private. Passwords are sent by expect, never as argv.
private let expectScript = #"""
    set timeout 7200
    log_user 0
    set password $env(GR_PASSWORD)
    set host $env(GR_HOST)
    set known $env(GR_KNOWN_HOSTS)
    set root $env(GR_STAGING)
    set remote runner@$host
    set sshopts [list -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile=$known -o ConnectTimeout=10 -o PreferredAuthentications=password -o PubkeyAuthentication=no]
    proc run {args} {
        global password
        spawn {*}$args
        expect {
            -re {(?i)password:} { send -- "$password\r"; exp_continue }
            -re {GR_SUDO:} { send -- "$password\r"; exp_continue }
            timeout { puts stderr "provisioning command timed out"; exit 1 }
            eof {}
        }
        set result [wait]
        if {[lindex $result 2] != 0 || [lindex $result 3] != 0} {
            puts stderr "provisioning command failed"; exit 1
        }
    }
    set ssh [list /usr/bin/ssh {*}$sshopts]
    set transport "/usr/bin/ssh -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile=$known -o ConnectTimeout=10 -o PreferredAuthentications=password -o PubkeyAuthentication=no"
    run {*}$ssh $remote {mkdir -p /Users/runner/gr-base}
    run /usr/bin/rsync -a -e $transport $env(GR_XCODE) $remote:/Users/runner/gr-base/
    run /usr/bin/rsync -a -e $transport $env(GR_CLT) $remote:/Users/runner/gr-base/
    run /usr/bin/scp {*}$sshopts $root/gr-tools-start $root/com.good-runner.tools.plist $root/provision.sh $remote:/Users/runner/gr-base/
    run {*}$ssh -tt $remote {sudo -p GR_SUDO: /bin/sh /Users/runner/gr-base/provision.sh}
    puts "guest provisioning finished"
    """#

private let provisionScript = #"""
    #!/bin/sh
    set -eu
    install -d -m 755 /usr/local/libexec
    install -o root -g wheel -m 755 /Users/runner/gr-base/gr-tools-start /usr/local/libexec/gr-tools-start
    install -o root -g wheel -m 644 /Users/runner/gr-base/com.good-runner.tools.plist /Library/LaunchDaemons/com.good-runner.tools.plist
    mv /Users/runner/gr-base/Xcode.app /Applications/Xcode.app
    mkdir -p /Library/Developer
    mv /Users/runner/gr-base/CommandLineTools /Library/Developer/CommandLineTools
    xcode-select --switch /Applications/Xcode.app/Contents/Developer
    xcodebuild -license accept
    xcodebuild -version | tee /var/log/gr-xcode-version
    grep -Fx 'Build version __GR_XCODE_BUILD__' /var/log/gr-xcode-version
    rm -rf /Users/runner/gr-base /Users/runner/.ssh
    # Disable the launchd socket persistently before closing this SSH session.
    # systemsetup -setremotelogin requires Full Disk Access on current macOS;
    # the launchd override is the effective control and can be set by root.
    launchctl disable system/com.openssh.sshd
    launchctl print-disabled system | grep -q '"com.openssh.sshd" => disabled'
    # Boot the active socket out only after SSH has returned, then shut down.
    (sleep 5; launchctl bootout system/com.openssh.sshd; /sbin/shutdown -h now) >/var/log/gr-base-shutdown.log 2>&1 </dev/null &
    """#

@MainActor
struct BuildBase {
    static func run(arguments args: [String]) async throws {
        try require(
            args.count == 6 && args[0] == "--recipe" && args[2] == "--tools" && args[4] == "--out",
            "usage: gr-vz build-base --recipe F --tools F --out DIR")
        let recipeURL = URL(fileURLWithPath: args[1])
        let toolsURL = URL(fileURLWithPath: args[3])
        let output = URL(fileURLWithPath: args[5], isDirectory: true)
        let recipe = try JSONDecoder().decode(Recipe.self, from: Data(contentsOf: recipeURL))
        try require(
            !recipe.base_key.isEmpty && !recipe.base_key.contains("/") && recipe.disk_bytes > 0
                && !recipe.xcode_build.isEmpty
                && recipe.xcode_build.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }),
            "invalid recipe")
        var filesystem = statfs()
        let parent = output.deletingLastPathComponent().path
        try require(statfs(parent, &filesystem) == 0, "cannot determine free disk space")
        let available = UInt64(filesystem.f_bavail) * UInt64(filesystem.f_bsize)
        let (minimum, overflow) = recipe.disk_bytes.addingReportingOverflow(16 * 1024 * 1024 * 1024)
        try require(
            !overflow && available >= minimum, "insufficient disk space for restore and base")
        try require(
            try sha256(toolsURL) == recipe.tools_sha256.lowercased(), "tools disk digest mismatch")
        let helper = URL(fileURLWithPath: CommandLine.arguments[0])
        try require(
            try sha256(helper) == recipe.helper_sha256.lowercased(), "gr-vz digest mismatch")
        let fm = FileManager.default
        try require(!fm.fileExists(atPath: output.path), "output already exists")
        let xcode = "/Applications/Xcode.app"
        let clt = "/Library/Developer/CommandLineTools"
        try require(
            fm.fileExists(atPath: xcode) && fm.fileExists(atPath: clt),
            "installed Xcode and Command Line Tools are required")
        try fm.createDirectory(
            at: output, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        var complete = false
        defer { if !complete { try? fm.removeItem(at: output) } }
        let staging = output.appendingPathComponent(".build", isDirectory: true)
        try fm.createDirectory(
            at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let restore = staging.appendingPathComponent("restore.ipsw")
        if recipe.restore_url.isFileURL {
            try fm.copyItem(at: recipe.restore_url, to: restore)
        } else {
            try require(recipe.restore_url.scheme == "https", "restore URL must use HTTPS")
            // Straight into the staging folder, which may be on another drive:
            // URLSession collects a download on this Mac's own disk first.
            let status = try await command(
                "/usr/bin/curl",
                [
                    "-q", "--fail", "--location", "--silent", "--show-error", "--globoff",
                    "--proto", "=https", "--proto-redir", "=https",
                    "--output", restore.path, "--write-out", "%{http_code}",
                    recipe.restore_url.absoluteString,
                ])
            try require(status == "200", "restore download failed")
        }
        try require(
            try sha256(restore) == recipe.restore_sha256.lowercased(), "restore digest mismatch")
        let image = try await VZMacOSRestoreImage.image(from: restore)
        try require(image.buildVersion == recipe.restore_build, "restore build mismatch")
        guard let requirements = image.mostFeaturefulSupportedConfiguration else {
            throw BuildError(message: "unsupported restore image")
        }
        let model = requirements.hardwareModel
        try model.dataRepresentation.write(
            to: output.appendingPathComponent("hardware-model.bin"), options: .atomic)
        let platform = VZMacPlatformConfiguration()
        platform.hardwareModel = model
        platform.machineIdentifier = VZMacMachineIdentifier()
        platform.auxiliaryStorage = try VZMacAuxiliaryStorage(
            creatingStorageAt: output.appendingPathComponent("aux.img"), hardwareModel: model,
            options: [])
        let disk = output.appendingPathComponent("disk.img")
        try require(
            fm.createFile(atPath: disk.path, contents: nil, attributes: [.posixPermissions: 0o600]),
            "cannot create disk")
        let handle = try FileHandle(forWritingTo: disk)
        try handle.truncate(atOffset: recipe.disk_bytes)
        try handle.close()
        let config = VZVirtualMachineConfiguration()
        config.platform = platform
        config.bootLoader = VZMacOSBootLoader()
        config.cpuCount = max(4, requirements.minimumSupportedCPUCount)
        config.memorySize = max(8 * 1024 * 1024 * 1024, requirements.minimumSupportedMemorySize)
        config.storageDevices = [
            VZVirtioBlockDeviceConfiguration(
                attachment: try VZDiskImageStorageDeviceAttachment(url: disk, readOnly: false))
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
        let network = VZVirtioNetworkDeviceConfiguration()
        network.attachment = VZNATNetworkDeviceAttachment()
        config.networkDevices = [network]
        try config.validate()
        let vm = VZVirtualMachine(configuration: config)
        let installer = VZMacOSInstaller(virtualMachine: vm, restoringFromImageAt: restore)
        try await installer.install()
        try fm.removeItem(at: restore)
        let password = UUID().uuidString + UUID().uuidString
        let provisioning = VZMacGuestProvisioningOptions()
        provisioning.fullName = "Good Runner"
        provisioning.username = "runner"
        provisioning.password = password
        provisioning.logsInAutomatically = true
        provisioning.enablesRemoteLogin = true
        let start = VZMacOSVirtualMachineStartOptions()
        try start.setGuestProvisioning(provisioning)
        try await vm.start(options: start)
        do {
            // ARP entries have the leading zero removed from each MAC octet.
            let mac = network.macAddress.string.split(separator: ":").map {
                String(Int($0, radix: 16)!, radix: 16)
            }.joined(separator: ":")
            var ip: String?
            for _ in 0..<300 {
                let arp = try await command("/usr/sbin/arp", ["-an"])
                if let line = arp.split(separator: "\n").first(where: {
                    $0.lowercased().contains(" at \(mac) ")
                }),
                    let left = line.firstIndex(of: "("), let right = line.firstIndex(of: ")")
                {
                    ip = String(line[line.index(after: left)..<right])
                    break
                }
                try await Task.sleep(nanoseconds: 1_000_000_000)
            }
            guard let ip else { throw BuildError(message: "guest did not acquire an address") }
            var sshReady = false
            for _ in 0..<300 {
                if (try? await command("/usr/bin/nc", ["-z", "-G", "2", ip, "22"])) != nil {
                    sshReady = true
                    break
                }
                try await Task.sleep(nanoseconds: 1_000_000_000)
            }
            try require(sshReady, "guest SSH did not become ready")
            try Data(guestLauncher.utf8).write(to: staging.appendingPathComponent("gr-tools-start"))
            try Data(guestPlist.utf8).write(
                to: staging.appendingPathComponent("com.good-runner.tools.plist"))
            let configuredProvision = provisionScript.replacingOccurrences(
                of: "__GR_XCODE_BUILD__", with: recipe.xcode_build)
            try Data(configuredProvision.utf8).write(
                to: staging.appendingPathComponent("provision.sh"))
            try Data(expectScript.utf8).write(to: staging.appendingPathComponent("provision.exp"))
            let env = [
                "GR_PASSWORD": password, "GR_HOST": ip,
                "GR_KNOWN_HOSTS": staging.appendingPathComponent("known_hosts").path,
                "GR_STAGING": staging.path, "GR_XCODE": xcode, "GR_CLT": clt,
            ]
            _ = try await command(
                "/usr/bin/expect", [staging.appendingPathComponent("provision.exp").path],
                environment: env)
            for _ in 0..<180 {
                if vm.state == .stopped { break }
                try await Task.sleep(nanoseconds: 1_000_000_000)
            }
            try require(vm.state == .stopped, "guest did not shut down cleanly")
        } catch {
            try? await vm.stop()
            throw error
        }
        try fm.removeItem(at: staging)
        let metadata: [String: Any] = [
            "base_key": recipe.base_key, "disk_bytes": recipe.disk_bytes,
            "restore_build": recipe.restore_build, "xcode_build": recipe.xcode_build,
        ]
        try JSONSerialization.data(withJSONObject: metadata, options: [.sortedKeys]).write(
            to: output.appendingPathComponent("base.json"), options: .atomic)
        complete = true
    }
}
