#!/usr/bin/env bash
# Builds the Qt port and packages it as an RPM: kde/target/rpm/RPMS/x86_64/harmony-<version>-1.<dist>.x86_64.rpm
# Needs rpm-build, and what cargo build needs (see kde/README.md). Usage: kde/scripts/build-rpm.sh [--no-build]
set -euo pipefail
HERE="$(cd "$(dirname "$0")/.." && pwd)"
cd "$HERE"
VERSION="$(sed -n 's/^version = "\([0-9.]*\)"/\1/p' Cargo.toml | head -1)"
if [ "${1:-}" != "--no-build" ]; then
  QMAKE="${QMAKE:-$(command -v qmake6 || echo /usr/lib64/qt6/bin/qmake)}" cargo build --release
fi
BIN="$HERE/target/release/harmony-kde"
[ -x "$BIN" ] || { echo "No release binary: run cargo build --release" >&2; exit 1; }
TOP="$HERE/target/rpm"
rm -rf "$TOP"; mkdir -p "$TOP"/{BUILD,RPMS,SOURCES,SPECS,SRPMS}
STAGE="$(mktemp -d)"; trap 'rm -rf "$STAGE"' EXIT
mkdir -p "$STAGE/harmony-$VERSION"
cp "$BIN" packaging/harmony.rust.desktop "$HERE/../assets/icon/harmony.svg" "$STAGE/harmony-$VERSION/"
tar -C "$STAGE" -czf "$TOP/SOURCES/harmony-$VERSION-linux-x64.tar.gz" "harmony-$VERSION"
rpmbuild -bb --define "_topdir $TOP" --define "harmony_version $VERSION" packaging/harmony.spec
find "$TOP/RPMS" -name '*.rpm'
