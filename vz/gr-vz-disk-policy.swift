import Foundation

let grDiskReserve: UInt64 = 10 * 1024 * 1024 * 1024

func grAdmitDisk(free: UInt64, budget: UInt64) -> Bool {
    budget <= UInt64.max - grDiskReserve && free >= budget + grDiskReserve
}

func grDiskFailure(free: UInt64, current: UInt64, initial: UInt64, budget: UInt64) -> String? {
    if current > initial && current - initial > budget { return "clone growth budget exceeded" }
    if free < grDiskReserve { return "host free space below 10 GiB reserve" }
    return nil
}
