#!/bin/sh
# Job data on another drive, on a real Mac. A case-sensitive APFS image mounted
# without ownership stands in for the donor's drive, and an exFAT one for a
# drive that is refused. Everything else is in a scratch folder.
#
#   sh packaging/test-storage-macos.sh
set -eu

[ "$(uname -s)" = Darwin ] || { echo "macOS only" >&2; exit 2; }
cd "$(dirname "$0")/.."
iyi=${IYI:-iyi}
drive="/Volumes/GR Store 2"
fat="/Volumes/GRFAT"
# Short: a Unix socket path holds about 100 bytes.
tmp=$(mktemp -d /tmp/gr-storage.XXXXXX)
attached_drive=
attached_fat=
sleeper=
# The helper cleans up a VM that never was, below.
id=gr-0123456789abcdef0123456789abcdef

# An image's disk is taken away even while it is in use.
eject_now() {
  disk=$(diskutil info "$1" 2>/dev/null | awk '/Part of Whole:/ { print $4 }')
  [ -z "$disk" ] || { diskutil unmountDisk force "$disk" && diskutil eject "$disk"; } >/dev/null 2>&1 || true
}

cleanup() {
  # What the last step said, when the run stopped there.
  [ "$1" = 0 ] || cat "$tmp/out" >&2 2>/dev/null || true
  [ -z "$sleeper" ] || kill "$sleeper" 2>/dev/null || true
  [ -z "$attached_drive" ] || eject_now "$drive"
  [ -z "$attached_fat" ] || eject_now "$fat"
  rm -rf "$tmp"
}
trap 'status=$?; cleanup "$status"' EXIT
trap 'exit 1' HUP INT TERM

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

# *expected* must be in the file *1*, which is shown when it is not.
has() {
  grep -qF -- "$2" "$1" || { echo "--- $1" >&2; cat "$1" >&2; fail "expected: $2"; }
}

[ ! -e "$drive" ] && [ ! -e "$fat" ] || fail "$drive or $fat is already there"

attach_drive() {
  diskutil image attach --mountOptions noowners --nobrowse "$tmp/store.dmg" >/dev/null
  attached_drive=1
  [ -d "$drive" ] || fail "the image did not mount at $drive"
}

# A plain eject, never forced: it shows nothing of ours holds the drive. macOS's
# own indexer may look at a new volume for a moment, so it is asked again.
cat >"$tmp/eject" <<'EOF'
#!/bin/sh
for attempt in $(jot 30); do
  diskutil eject "$1" >/dev/null 2>&1 && exit 0
  # An eject can report failure after the volume has already gone.
  [ -e "$1" ] || exit 0
  sleep 1
done
lsof +f -- "$1" >&2
exit 1
EOF
chmod +x "$tmp/eject"

# --- build -----------------------------------------------------------------

bundle="$tmp/bundle"
sh vz/build.sh "$bundle"
"$iyi" build cmd/gr_engine/main.iyi -o "$bundle/gr-engine"
"$iyi" build vz/tests/drive.iyi -o "$tmp/drive"
cat >"$tmp/responsible.c" <<'EOF'
#include <stdio.h>
#include <stdlib.h>
#include <sys/types.h>
pid_t responsibility_get_pid_responsible_for_pid(pid_t);
int main(int argc, char **argv) {
  if (argc != 2) return 2;
  printf("%d\n", responsibility_get_pid_responsible_for_pid(atoi(argv[1])));
  return 0;
}
EOF
xcrun clang -Wall -Werror "$tmp/responsible.c" -o "$tmp/responsible"
gr_vz="$bundle/gr-vz"
state="$tmp/state"
storage() { "$tmp/drive" "$state" "$bundle" "$@"; }

# --- a stand-in macOS image ------------------------------------------------

disk_bytes=2147483648
base="$state/vz/base/k1"
mkdir -p "$base"
printf 'tools' >"$bundle/macos-tools.img"
printf '{"base_key":"k1","restore_build":"26C91","xcode_build":"27C47","disk_bytes":%s,"tools_sha256":"%s","helper_sha256":"%s"}\n' \
  "$disk_bytes" \
  "$(shasum -a 256 "$bundle/macos-tools.img" | cut -d' ' -f1)" \
  "$(shasum -a 256 "$gr_vz" | cut -d' ' -f1)" >"$bundle/macos-recipe.json"
printf '{"base_key":"k1","restore_build":"26C91","xcode_build":"27C47","disk_bytes":%s}\n' "$disk_bytes" >"$base/base.json"
# Sparse, with data at the start, the middle and the end.
mkfile -n "$disk_bytes" "$base/disk.img"
for at in 0 1000 2047; do
  dd if=/dev/urandom of="$base/disk.img" bs=1048576 seek="$at" count=1 conv=notrunc 2>/dev/null
done
dd if=/dev/urandom of="$base/aux.img" bs=1024 count=64 2>/dev/null
dd if=/dev/urandom of="$base/hardware-model.bin" bs=1024 count=1 2>/dev/null

contents() { (cd "$1" && shasum -a 256 base.json disk.img aux.img hardware-model.bin); }
blocks() { stat -f %b "$1/disk.img"; }
original=$(contents "$base")
original_blocks=$(blocks "$base")
[ "$original_blocks" -lt 65536 ] || fail "the stand-in image is not sparse: $original_blocks blocks"
# A copy may differ by filesystem rounding, never by the holes being written.
sparse_like_original() {
  [ "$(blocks "$1")" -le $((original_blocks + 2048)) ] ||
    fail "$1 takes $(blocks "$1") blocks, the original took $original_blocks"
}

# --- the drives ------------------------------------------------------------

# A blank raw image is sparse. diskutil has no case-sensitive choice of its own
# when it makes an image, so the volume is formatted after.
diskutil image create blank --fs None --size 100g "$tmp/store.dmg" >/dev/null
device=$(diskutil image attach --noMount "$tmp/store.dmg" | awk 'NR == 1 { print $1 }')
diskutil eraseDisk "Case-sensitive APFS" "GR Store 2" GPT "$device" >/dev/null
diskutil eject "$device" >/dev/null
diskutil image create blank --fs ExFAT --volumeName GRFAT --size 200m "$tmp/fat.dmg" >/dev/null
attach_drive
printf 'the donor keeps this\n' >"$drive/neighbour.txt"
diskutil image attach --nobrowse "$tmp/fat.dmg" >/dev/null
attached_fat=1

"$gr_vz" volume --path "$drive" >"$tmp/volume"
for fact in '"filesystem":"apfs"' '"local":true' '"read_only":false' '"owners":false' '"encrypted":false' '"clones":true' '"free":'; do
  has "$tmp/volume" "$fact"
done
mkdir "$tmp/shut"
chmod 000 "$tmp/shut"
if "$gr_vz" volume --path "$tmp/shut" 2>"$tmp/refused"; then fail "a folder nobody may read was accepted"; fi
has "$tmp/refused" "denied"
chmod 700 "$tmp/shut"

# --- a drive that is refused -----------------------------------------------

storage set "$fat" >"$tmp/out"
has "$tmp/out" "state=refused"
has "$tmp/out" "formatted as exfat"
[ ! -e "$fat/good-runner" ] || fail "something was made on the refused drive"
[ ! -e "$state/storage.json" ] || fail "the refused drive was recorded"

# --- there -----------------------------------------------------------------

storage set "$drive" >"$tmp/out"
has "$tmp/out" "restart=true"
# The restart: the new copy is verified by gr-vz and only then is the old one deleted.
storage open >"$tmp/out"
has "$tmp/out" "state=ready"
has "$tmp/out" "ignores file ownership"
moved="$drive/good-runner/vz/base/k1"
[ "$(contents "$moved")" = "$original" ] || fail "the image on the drive differs"
sparse_like_original "$moved"
[ ! -e "$state/vz/base" ] || fail "the internal copy was kept"

# --- the drive is taken away -----------------------------------------------

listing() { (cd "$1" && find . | LC_ALL=C sort); }
before_state=$(listing "$state")
storage lose "$tmp/eject" "$drive" >"$tmp/out"
attached_drive=
has "$tmp/out" "state=ready"
has "$tmp/out" "state=waiting waiting=macOS"
has "$tmp/out" "offers=0"
has "$tmp/out" "reaped=0"
# A fresh start, as after a reboot with the drive unplugged.
storage open >"$tmp/out"
has "$tmp/out" "state=waiting waiting=macOS"
has "$tmp/out" "GR Store 2"
[ ! -e "$drive" ] || fail "$drive was made again"
[ "$(listing "$state")" = "$before_state" ] || fail "something was written to the state directory: $(listing "$state")"
if "$gr_vz" volume --path "$drive/good-runner" 2>"$tmp/refused"; then fail "a drive that is gone answered"; fi
has "$tmp/refused" "No such file"
# The helper must still clean up a VM whose run folder went with the drive.
"$gr_vz" cleanup --run "$drive/good-runner/vz/run/$id" --sock "/tmp/gr-vz-$id" --lock "$state/vz-admission.lock" ||
  fail "cleanup needs the drive"
[ ! -e "$drive" ] || fail "cleanup made $drive"

# --- and back --------------------------------------------------------------

attach_drive
storage open >"$tmp/out"
has "$tmp/out" "state=ready"
storage builtin >"$tmp/out"
has "$tmp/out" "restart=true"
storage open >"$tmp/out"
has "$tmp/out" "state=builtin"
[ "$(contents "$base")" = "$original" ] || fail "the image moved back differs"
sparse_like_original "$base"
[ ! -e "$drive/good-runner" ] || fail "the drive still holds job data"
[ "$(cat "$drive/neighbour.txt")" = "the donor keeps this" ] || fail "the donor's file was touched"
"$tmp/eject" "$drive" || fail "the drive would not eject"
attached_drive=

# --- bare metal ------------------------------------------------------------

# Control: an ordinary child inherits its parent's responsible process.
sleep 60 &
sleeper=$!
[ "$("$tmp/responsible" "$sleeper")" != "$sleeper" ] ||
  fail "every process here is its own responsible process, so the next check proves nothing"
storage host "$bundle/gr-engine" "$tmp/responsible" >"$tmp/out"
has "$tmp/out" "listening=true"
engine=$(sed -n 's/^engine=\([0-9]*\) .*/\1/p' "$tmp/out")
[ -n "$engine" ] || fail "no engine"
has "$tmp/out" "engine=$engine responsible=$engine"
has "$tmp/out" "reaped=1"

echo "storage on another drive: passed"
