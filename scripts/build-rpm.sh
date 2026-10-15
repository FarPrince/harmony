#!/usr/bin/env bash
# Builds the release bundle and packages it as an RPM: build/rpm/RPMS/x86_64/harmony-<version>-1.<dist>.x86_64.rpm
# Needs rpm-build. Usage: scripts/build-rpm.sh [--no-flutter-build]   (skip the Flutter build to reuse the existing bundle)
set -euo pipefail
HERE="$(cd "$(dirname "$0")/.." && pwd)"
cd "$HERE"
VERSION="$(sed -n 's/^version: *\([0-9][0-9.]*\).*/\1/p' pubspec.yaml | head -1)"
BUNDLE="$HERE/build/linux/x64/release/bundle"
if [ "${1:-}" != "--no-flutter-build" ]; then flutter build linux --release; fi
[ -x "$BUNDLE/harmony" ] || { echo "No release bundle: run flutter build linux --release" >&2; exit 1; }
TOP="$HERE/build/rpm"
rm -rf "$TOP"; mkdir -p "$TOP"/{BUILD,RPMS,SOURCES,SPECS,SRPMS}
STAGE="$(mktemp -d)"; trap 'rm -rf "$STAGE"' EXIT
mkdir -p "$STAGE/harmony-$VERSION"
cp -a "$BUNDLE" "$STAGE/harmony-$VERSION/bundle"
# The media_kit plugin is linked with a RUNPATH into this build tree (a path that exists nowhere else, and rpm rejects it).
# Make it "$ORIGIN" instead: the bundled libraries sit next to each other.
python3 - "$STAGE/harmony-$VERSION/bundle/lib" "$HERE" <<'PY'
import glob, sys
lib, here = sys.argv[1], sys.argv[2]
bad = (here + '/linux/flutter/ephemeral').encode()
good = b'$ORIGIN' + b'\0' * (len(bad) - len('$ORIGIN'))
for f in glob.glob(lib + '/*.so'):
    data = open(f, 'rb').read()
    if bad in data:
        open(f, 'wb').write(data.replace(bad, good))
        print('runpath fixed in', f)
PY
cp assets/icon/harmony.svg scripts/com.example.harmony.desktop "$STAGE/harmony-$VERSION/"
tar -C "$STAGE" -czf "$TOP/SOURCES/harmony-$VERSION-linux-x64.tar.gz" "harmony-$VERSION"
rpmbuild -bb --define "_topdir $TOP" --define "harmony_version $VERSION" packaging/harmony.spec
find "$TOP/RPMS" -name '*.rpm'
