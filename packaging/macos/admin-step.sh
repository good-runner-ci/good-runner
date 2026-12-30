#!/bin/sh
# admin-step.sh <donor uid> <donor's good-runner> [--manage-container]
#
# The one admin step on macOS. The app hands this whole text to a root shell from
# its password prompt, so root never reads a script the donor could have changed.
# It copies the donor's program to where only root can write, checks that the
# copy is our agent, and only then runs it.
set -eu
PATH=/usr/bin:/bin:/usr/sbin:/sbin
export PATH
# The donor's agent reads what the install creates.
umask 022

[ "$(id -u)" = 0 ] || { echo 'Run this as an administrator.' >&2; exit 1; }
[ $# -ge 2 ] || { echo 'usage: admin-step.sh <donor uid> <good-runner> [--manage-container]' >&2; exit 2; }
donor=$1 agent=$2
shift 2

work=$(mktemp -d /private/tmp/good-runner-admin.XXXXXX)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
# A link is copied as a link and no attributes come along, so what is checked
# below is what runs.
cp -R -P -X "$agent" "$work/good-runner"
if [ -L "$work/good-runner" ] || [ ! -f "$work/good-runner" ]; then
  echo "$agent is not a program; nothing was installed." >&2
  exit 1
fi
codesign --verify --strict -R='identifier "good-runner-macos-arm64" and anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] and certificate leaf[field.1.2.840.113635.100.6.1.13] and certificate leaf[subject.OU] = "8H7HVPHS87"' "$work/good-runner" || {
  echo "$agent is not the Good Runner agent signed by its publisher; nothing was installed." >&2
  exit 1
}
chmod 700 "$work/good-runner"
"$work/good-runner" updater install --donor "$donor" "$@"
