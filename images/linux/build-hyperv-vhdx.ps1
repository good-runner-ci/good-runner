# Builds the Gen 2 boot disk Windows donors run Linux jobs from: an EFI system
# partition holding the EFI-stub kernel, then the ext4 root filesystem (/dev/sda2).
# Needs elevation and Hyper-V's disk cmdlets; releases and CI run it.
param(
    [Parameter(Mandatory)][string]$Kernel,
    [Parameter(Mandatory)][string]$RootfsGz,
    [Parameter(Mandatory)][string]$Output
)
$ErrorActionPreference = 'Stop'
$work = Join-Path ([IO.Path]::GetTempPath()) ([IO.Path]::GetRandomFileName())
New-Item -ItemType Directory -Force $work | Out-Null
$raw = Join-Path $work 'root.ext4'
$in = [IO.File]::OpenRead((Resolve-Path $RootfsGz))
$gz = [IO.Compression.GZipStream]::new($in, [IO.Compression.CompressionMode]::Decompress)
$unpacked = [IO.File]::Create($raw)
$gz.CopyTo($unpacked, 4MB)
$unpacked.Close(); $gz.Close(); $in.Close()

# Zero runs are skipped, so the dynamic disk only allocates real data.
Add-Type @"
using System.IO;
public static class GrSparse {
    public static void Copy(Stream from, Stream to, long offset) {
        var buf = new byte[1 << 20]; long at = offset;
        while (true) {
            int n = 0, r;
            while (n < buf.Length && (r = from.Read(buf, n, buf.Length - n)) > 0) n += r;
            if (n == 0) break;
            bool zero = true;
            for (int i = 0; i < n; i++) if (buf[i] != 0) { zero = false; break; }
            if (!zero) { to.Position = at; to.Write(buf, 0, n); }
            at += n;
            if (n < buf.Length) break;
        }
    }
}
"@

$full = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Output)
New-VHD -Path $full -Dynamic -SizeBytes 12GB | Out-Null
$disk = Mount-VHD -Path $full -Passthru | Get-Disk
try {
    Initialize-Disk -Number $disk.Number -PartitionStyle GPT
    # Windows adds a reserved partition; the kernel command line names partition 2.
    Get-Partition -DiskNumber $disk.Number -ErrorAction SilentlyContinue | Remove-Partition -Confirm:$false
    $esp = New-Partition -DiskNumber $disk.Number -Size 256MB -GptType '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}' -AssignDriveLetter:$false
    $root = New-Partition -DiskNumber $disk.Number -UseMaximumSize -GptType '{0fc63daf-8483-4772-8e79-3d69d8477de4}'
    if ($root.PartitionNumber -ne 2) { throw "the root filesystem is partition $($root.PartitionNumber), not 2" }
    $esp | Format-Volume -FileSystem FAT32 -Confirm:$false | Out-Null
    $mount = Join-Path $work 'esp'
    New-Item -ItemType Directory -Force $mount | Out-Null
    $esp | Add-PartitionAccessPath -AccessPath $mount
    New-Item -ItemType Directory -Force (Join-Path $mount 'EFI\BOOT') | Out-Null
    Copy-Item -LiteralPath $Kernel -Destination (Join-Path $mount 'EFI\BOOT\BOOTX64.EFI')
    $esp | Remove-PartitionAccessPath -AccessPath $mount
    $out = [IO.FileStream]::new("\\.\PhysicalDrive$($disk.Number)", [IO.FileMode]::Open, [IO.FileAccess]::ReadWrite, [IO.FileShare]::ReadWrite)
    $src = [IO.File]::OpenRead($raw)
    [GrSparse]::Copy($src, $out, $root.Offset)
    $out.Flush(); $out.Close(); $src.Close()
} finally {
    Dismount-VHD -Path $full
    Remove-Item -LiteralPath $work -Recurse -Force
}
"vhdx bytes=$((Get-Item -LiteralPath $full).Length)"
