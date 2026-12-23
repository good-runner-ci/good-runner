import Foundation

@main
struct DiskPolicyTests {
    static func main() {
        let gib: UInt64 = 1024 * 1024 * 1024
        let budget = 20 * gib
        precondition(!grAdmitDisk(free: 30 * gib - 1, budget: budget))
        precondition(grAdmitDisk(free: 30 * gib, budget: budget))
        precondition(!grAdmitDisk(free: UInt64.max, budget: UInt64.max))
        precondition(
            grDiskFailure(free: 10 * gib, current: 22 * gib, initial: 2 * gib, budget: budget)
                == nil)
        precondition(
            grDiskFailure(free: 10 * gib - 1, current: 2 * gib, initial: 2 * gib, budget: budget)
                == "host free space below 10 GiB reserve")
        precondition(
            grDiskFailure(free: 30 * gib, current: 22 * gib + 1, initial: 2 * gib, budget: budget)
                == "clone growth budget exceeded")
    }
}
