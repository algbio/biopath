#!/usr/bin/env bash
# Check a release build of biopath and pack it for a GitHub release (used by
# .github/workflows/release.yml).
#
#   scripts/package-release.sh BIN OUT_DIR [TAG]
#
# BIN is the binary (target/release/biopath), TAG the release tag (v0.4.0; default: the binary's
# own version). The script checks that the binary reports TAG's version and answers the README
# example correctly (with the whole-graph Dijkstra cross-check), then writes to OUT_DIR:
#
#   biopath-TAG-x86_64-linux.tar.gz          the binary, README, CHANGELOG and the licenses
#   biopath-TAG-x86_64-linux.tar.gz.sha256   its checksum
#   notes.md                                 the release notes: TAG's section of CHANGELOG.md
set -euo pipefail

BIN=$(realpath "${1:?usage: package-release.sh BIN OUT_DIR [TAG]}")
OUT=${2:?usage: package-release.sh BIN OUT_DIR [TAG]}
ROOT=$(cd "$(dirname "$0")/.." && pwd)

version=$("$BIN" --version | awk '{print $2}')
TAG=${3:-v$version}
if [[ $TAG != "v$version" ]]; then
    echo "error: tag $TAG, but the binary is version $version (update Cargo.toml)" >&2
    exit 1
fi

# 1. The README example, checked against whole-graph Dijkstra and against the README's output.
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
gfa=$ROOT/tests/golden/graphs/cactus-BRCA2.gfa
"$BIN" index --log-level warn --graph-gfa-in "$gfa" --index-out "$work/brca2.bpi"
printf '1\t+\t0\t100\t+\t5\n1\t+\t0\t1000\t+\t0\n500\t-\t3\t1\t-\t0\n1\t-\t0\t1\t+\t0\n' > "$work/q.tsv"
"$BIN" query --index-in "$work/brca2.bpi" --query-in "$work/q.tsv" --query-out "$work/out.tsv" \
    --graph-gfa-in "$gfa" --compare-whole-graph-dijkstra 2> "$work/query.log"
grep -q 'All query results match whole-graph Dijkstra' "$work/query.log"
printf '1\t+\t0\t100\t+\t5\t7276\n1\t+\t0\t1000\t+\t0\t74649\n500\t-\t3\t1\t-\t0\t39006\n1\t-\t0\t1\t+\t0\tNone\n' \
    > "$work/expected.tsv"
cmp "$work/expected.tsv" "$work/out.tsv"
echo "checked: biopath $version answers the README example correctly"

# 2. The newest glibc the binary needs (it was built against the system's glibc).
glibc=$(objdump -T "$BIN" | grep -o 'GLIBC_[0-9.]*' | sort -uV | tail -1 | cut -d_ -f2)
echo "the binary needs glibc $glibc or newer"

# 3. The package: modes and owner set explicitly, so they do not depend on the builder's umask
# or user.
name=biopath-$TAG-x86_64-linux
dir=$work/$name
mkdir -p "$OUT" "$dir"
install -m 755 "$BIN" "$dir/biopath"
install -m 644 "$ROOT/README.md" "$ROOT/CHANGELOG.md" "$ROOT/LICENSE" "$dir/"
install -m 644 "$ROOT/vendor/spqr-tree/LICENSE" "$dir/LICENSE-spqr-tree"
chmod 755 "$dir"
tar -czf "$OUT/$name.tar.gz" --owner=0 --group=0 --numeric-owner -C "$work" "$name"
(cd "$OUT" && sha256sum "$name.tar.gz" > "$name.tar.gz.sha256")

# 4. The release notes.
changes=$(awk -v heading="## $version" '$0 == heading { found = 1; next } /^## / { found = 0 } found' \
    "$ROOT/CHANGELOG.md")
if [[ -z ${changes//[[:space:]]/} ]]; then
    echo "error: CHANGELOG.md has no section \"## $version\"" >&2
    exit 1
fi
cat > "$OUT/notes.md" <<EOF
**Linux x86_64 binary:** download \`$name.tar.gz\`, unpack it and run \`./biopath --help\`.
It needs glibc $glibc or newer (\`ldd --version\` shows yours). On other systems, build from
source as the README describes.
$changes
EOF
echo "wrote $OUT/$name.tar.gz, its .sha256 and notes.md"
