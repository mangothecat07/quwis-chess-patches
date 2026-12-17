#!/usr/bin/env bash
#
# Build an installable chess.com APK from a split bundle (.apkm/.apks/.xapk)
# or a universal APK, using Quwi's Chess Patches (this fork, no Stockfish
# analysis).
#
#   ./build-patched-apk.sh Chess_4.10.33-googleplay.apkm
#   ./build-patched-apk.sh bundle.apkm -o Chess-patched.apk
#   ./build-patched-apk.sh bundle.apkm --universal-only
#
# The script merges the base APK with the ABI and density splits using
# APKEditor, then patches the result with Morphe Desktop and the bundle from
# this repository's latest release. Tools and the bundle are cached in
# ~/.cache/quwis-chess (override with QUWIS_CACHE).
#
# Requires: bash, curl, unzip, java 17+.

set -euo pipefail

VERSION="1.17.0"
REPO="mangothecat07/quwis-chess-patches"
BUNDLE_URL="https://github.com/${REPO}/releases/download/v${VERSION}/patches-${VERSION}.mpp"
APKEDITOR_URL="https://github.com/REAndroid/APKEditor/releases/download/V1.4.9/APKEditor-1.4.9.jar"
MORPHE_URL="https://github.com/MorpheApp/morphe-desktop/releases/download/v2.7.0/morphe-desktop-2.7.0-all.jar"

CACHE="${QUWIS_CACHE:-$HOME/.cache/quwis-chess}"
ABI="arm64-v8a"
DENSITY="xxhdpi"
DO_PATCH=1
FORCE=0
OUT=""
MPP=""
INPUT=""

usage() {
    cat <<EOF
Usage: $(basename "$0") <bundle.apkm|bundle.apks|bundle.xapk|app.apk|splits-dir> [options]

Builds a universal APK from a split bundle and (by default) patches it with
Quwi's Chess Patches ${VERSION} (Stockfish analysis removed).

Options:
  -o, --output FILE     Output APK (default: <input>-patched.apk next to input)
  -a, --abi ABI         ABI split to merge (default: arm64-v8a)
  -d, --density DPI     Density split to merge (default: xxhdpi)
  -m, --mpp FILE        Patch bundle to use (default: cached release ${VERSION})
      --universal-only  Merge the splits but do not patch
  -f, --force           Force patches on an unsupported app version
  -h, --help            Show this help

Environment:
  QUWIS_CACHE           Tool/cache directory (default: ~/.cache/quwis-chess)
EOF
}

die() { echo "error: $*" >&2; exit 1; }

while [ "$#" -gt 0 ]; do
    case "$1" in
        -o|--output)   [ "$#" -ge 2 ] || die "$1 needs a value"; OUT="$2"; shift 2 ;;
        -a|--abi)      [ "$#" -ge 2 ] || die "$1 needs a value"; ABI="$2"; shift 2 ;;
        -d|--density)  [ "$#" -ge 2 ] || die "$1 needs a value"; DENSITY="$2"; shift 2 ;;
        -m|--mpp)      [ "$#" -ge 2 ] || die "$1 needs a value"; MPP="$2"; shift 2 ;;
        --universal-only) DO_PATCH=0; shift ;;
        -f|--force)    FORCE=1; shift ;;
        -h|--help)     usage; exit 0 ;;
        --)            shift; break ;;
        -*)            die "unknown option: $1 (see --help)" ;;
        *)             [ -z "$INPUT" ] || die "only one input file is supported"; INPUT="$1"; shift ;;
    esac
done
[ -n "$INPUT" ] || { usage; exit 2; }
[ -e "$INPUT" ] || die "input not found: $INPUT"
command -v java >/dev/null || die "java is required (17+)"
command -v curl >/dev/null || die "curl is required"
command -v unzip >/dev/null || die "unzip is required"

mkdir -p "$CACHE"
fetch() { # url dest
    if [ ! -s "$2" ]; then
        echo "Downloading $(basename "$2")..."
        curl -fL --retry 3 --connect-timeout 20 -o "$2.part" "$1" || { rm -f "$2.part"; die "download failed: $1"; }
        mv "$2.part" "$2"
    fi
}

APKEDITOR="$CACHE/APKEditor-1.4.9.jar"
MORPHE="$CACHE/morphe-desktop-2.7.0-all.jar"
fetch "$APKEDITOR_URL" "$APKEDITOR"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/chess-apk.XXXXXX")"
cleanup() { rm -rf "$WORK"; }
trap cleanup EXIT

is_zip() { unzip -l "$1" >/dev/null 2>&1; }

SPLITS=""
if [ -d "$INPUT" ]; then
    SPLITS="$INPUT"
elif is_zip "$INPUT"; then
    if unzip -l "$INPUT" | grep -qE '[[:space:]](resources\.arsc|AndroidManifest\.xml)$' &&
       ! unzip -l "$INPUT" | grep -qE 'split_config\.|splits/base-'; then
        # A universal APK, or the base of a split install. The base's manifest
        # names the split types it needs, which a standalone install cannot meet.
        if unzip -p "$INPUT" AndroidManifest.xml 2>/dev/null | strings | grep -q 'requiredSplitTypes'; then
            die "$(basename "$INPUT") is the base APK of a split install, not a universal APK; pass the .apkm/.apks bundle instead"
        fi
        UNIVERSAL="$INPUT"
    else
        echo "Extracting splits from $(basename "$INPUT")..."
        unzip -q -o "$INPUT" -d "$WORK/bundle"
        SPLITS="$WORK/bundle"
    fi
else
    die "unsupported input: $INPUT (expected .apk, .apkm, .apks, .xapk or a directory)"
fi

if [ -z "${UNIVERSAL:-}" ]; then
    BASE="$(find "$SPLITS" -maxdepth 2 -type f \( -name 'base.apk' -o -name 'base-master.apk' \) | head -n1)"
    [ -n "$BASE" ] || die "no base APK found in $INPUT"
    ABI_UNDERSCORE="${ABI//-/_}"
    ABI_SPLIT="$(find "$SPLITS" -maxdepth 2 -type f -name "split_config.${ABI_UNDERSCORE}.apk" | head -n1)"
    [ -n "$ABI_SPLIT" ] || ABI_SPLIT="$(find "$SPLITS" -maxdepth 2 -type f -name "*${ABI_UNDERSCORE}*.apk" ! -name 'base-master.apk' | head -n1)"
    DENSITY_SPLIT="$(find "$SPLITS" -maxdepth 2 -type f -name "split_config.${DENSITY}.apk" | head -n1)"
    [ -n "$DENSITY_SPLIT" ] || DENSITY_SPLIT="$(find "$SPLITS" -maxdepth 2 -type f -name "*${DENSITY}*.apk" ! -name 'base-master.apk' | head -n1)"
    [ -n "$ABI_SPLIT" ] || echo "warning: no ${ABI} split found; merging without native libraries" >&2
    [ -n "$DENSITY_SPLIT" ] || echo "warning: no ${DENSITY} density split found" >&2

    MERGE_DIR="$WORK/merge"
    mkdir -p "$MERGE_DIR"
    cp "$BASE" "$MERGE_DIR/"
    [ -n "$ABI_SPLIT" ] && cp "$ABI_SPLIT" "$MERGE_DIR/"
    [ -n "$DENSITY_SPLIT" ] && cp "$DENSITY_SPLIT" "$MERGE_DIR/"

    UNIVERSAL="$WORK/universal.apk"
    echo "Merging $(ls "$MERGE_DIR" | tr '\n' ' ')..."
    java -Xmx4g -jar "$APKEDITOR" m -i "$MERGE_DIR" -o "$UNIVERSAL" -f > "$WORK/merge.log" 2>&1 \
        || { tail -20 "$WORK/merge.log" >&2; die "APKEditor merge failed"; }
    echo "Universal APK: $UNIVERSAL"
fi

if [ -z "$OUT" ]; then
    case "$INPUT" in
        *.apkm|*.apks|*.xapk|*.apk) OUT="${INPUT%.*}-patched.apk" ;;
        *) OUT="$PWD/chess-patched.apk" ;;
    esac
fi
[ "$DO_PATCH" -eq 1 ] || OUT="${OUT%-patched.apk}-universal.apk"

if [ "$DO_PATCH" -eq 0 ]; then
    cp "$UNIVERSAL" "$OUT"
else
    fetch "$MORPHE_URL" "$MORPHE"
    if [ -z "$MPP" ]; then
        MPP="$CACHE/patches-${VERSION}.mpp"
        fetch "$BUNDLE_URL" "$MPP"
    fi
    [ -s "$MPP" ] || die "patch bundle not found: $MPP"

    echo "Patching with $(basename "$MPP")..."
    ARGS=(patch --patches="$MPP" --out="$OUT")
    [ "$FORCE" -eq 1 ] && ARGS+=(-f --continue-on-error)
    java -jar "$MORPHE" "${ARGS[@]}" "$UNIVERSAL" > "$WORK/patch.log" 2>&1 || {
        tail -40 "$WORK/patch.log" >&2
        die "patching failed (see above)"
    }
    APPLYING="$(grep -E 'Applying [0-9]+ patches' "$WORK/patch.log" | tail -n1 || true)"
    echo "${APPLYING:-Patched.}"
    if grep -q 'Applying 0 patches' "$WORK/patch.log"; then
        tail -25 "$WORK/patch.log" >&2
        die "this app version is not supported by the bundle; nothing was patched (use -f only to experiment)"
    fi
    if grep -qE 'ERROR: Failed:' "$WORK/patch.log"; then
        grep -E 'ERROR: Failed:' "$WORK/patch.log" >&2
        die "some patches failed (run with -f to see the full log or use a supported app version)"
    fi
fi

[ -s "$OUT" ] || die "output was not created"
echo
echo "Done: $OUT"
echo "Size: $(du -h "$OUT" | cut -f1)"
command -v sha256sum >/dev/null && echo "SHA-256: $(sha256sum "$OUT" | cut -d' ' -f1)"
