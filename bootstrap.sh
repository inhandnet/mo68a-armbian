#!/usr/bin/env bash
# bootstrap.sh — set up the Mo 68A Armbian build environment
#
# Every run restores build/ to a deterministic state: pinned commit with patches
# applied. build/ is a derived worktree; do not edit it by hand.

set -euo pipefail

REPO="$(cd "$(dirname "$0")" && pwd)"
BUILD="$REPO/build"
UPSTREAM_URL="https://github.com/armbian/build"

command -v git >/dev/null || { echo "git not installed" >&2; exit 1; }

PINNED=$(grep -Ev '^\s*(#|$)' "$REPO/upstream/armbian/pinned-commit.txt" \
         | head -1 | tr -d '[:space:]')
[ -n "$PINNED" ] || { echo "pinned-commit.txt holds no SHA" >&2; exit 1; }
echo "[bootstrap] pinned: $PINNED"

# 1. clone (first run only)
[ -d "$BUILD/.git" ] || {
    echo "[bootstrap] clone $UPSTREAM_URL (~1-2 GB, 5-10 min on first run)"
    git clone "$UPSTREAM_URL" "$BUILD"
}

# 2. fetch (only when the pinned commit is missing locally)
git -C "$BUILD" cat-file -e "$PINNED^{commit}" 2>/dev/null || {
    echo "[bootstrap] fetch upstream"
    git -C "$BUILD" fetch origin
}

# 3. checkout the pinned commit (--force drops tracked edits, clean drops untracked)
git -C "$BUILD" -c advice.detachedHead=false checkout --force "$PINNED"
git -C "$BUILD" clean -fd >/dev/null

# 4. symlink userpatches and the top-level scripts into build/
ln -srfn "$REPO/userpatches" "$BUILD/userpatches"
for s in "$REPO"/scripts/*.sh; do
    ln -srfn "$s" "$BUILD/$(basename "$s")"
done

# 5. copy inhand-tools/ into overlay/ (customize-image.sh integrates it inside the chroot)
rm -rf "$REPO/userpatches/overlay/inhand-tools"
cp -a "$REPO/inhand-tools" "$REPO/userpatches/overlay/inhand-tools"

# 6. unpack the pinned artifact from ti-sdk-artifacts/ into overlay/
TI_SDK_PIN="$REPO/upstream/ti-sdk/pinned-release.sha256"
if [ -f "$TI_SDK_PIN" ] && grep -qE '^[a-f0-9]{64}\s+\S+' "$TI_SDK_PIN"; then
    TI_FILE=$(grep -E '^[a-f0-9]{64}\s+\S+' "$TI_SDK_PIN" | head -1 | awk '{print $2}')
    TI_ARTIFACT="$REPO/ti-sdk-artifacts/$TI_FILE"
    [ -f "$TI_ARTIFACT" ] || { echo "[bootstrap] x artifact missing: $TI_ARTIFACT" >&2; exit 1; }
    echo "[bootstrap] TI SDK artifact: verify + unpack $TI_FILE"
    (cd "$REPO/ti-sdk-artifacts" && sha256sum -c "$TI_SDK_PIN" >/dev/null)
    # drop stale content: boot-files/ (except uEnv.txt), lib/, tidl/, model_zoo/
    # other subtrees are InHand-tracked and left alone
    find "$REPO/userpatches/overlay/boot-files" -mindepth 1 -maxdepth 1 ! -name uEnv.txt -exec rm -rf {} +
    rm -rf "$REPO/userpatches/overlay/lib" "$REPO/userpatches/overlay/tidl" \
           "$REPO/userpatches/overlay/model_zoo"
    tar -xf "$TI_ARTIFACT" -C "$REPO/userpatches/overlay/"
else
    echo "[bootstrap] skipping TI SDK artifact (pinned-release.sha256 not set)"
fi

# 7. provision ti_linux_sdk/<version>/ — cross toolchains, prebuilt ATF/OP-TEE,
#    OOT driver sources. Installed, never copied: the installer rewrites absolute
#    paths across the toolchain, including each binary's ELF interpreter.
SDK_PIN="$REPO/upstream/ti-sdk/linux_sdk.pin"
if [ ! -f "$SDK_PIN" ]; then
    echo "[bootstrap] skipping TI SDK (linux_sdk.pin not set)"
else
    pin() { grep -E "^$1[[:space:]]" "$SDK_PIN" | head -1 | awk '{print $2}'; }
    DK_VER=$(pin version); DK_FILE=$(pin file)
    DK_SHA=$(pin sha256); DK_URL=$(pin url); DK_PAGE=$(pin page)
    SDK_DIR="$REPO/ti_linux_sdk/$DK_VER"

    # reject a hand-copied tree: it keeps absolute paths pointing at its origin
    for stray in linux-devkit k3r5-devkit board-support; do
        [ -e "$REPO/ti_linux_sdk/$stray" ] && {
            echo "[bootstrap] x $REPO/ti_linux_sdk/$stray predates the versioned layout" >&2
            echo "[bootstrap]   it was copied, not installed, so its paths point elsewhere" >&2
            echo "[bootstrap]   remove ti_linux_sdk/ and re-run" >&2
            exit 1
        }
    done
fi

if [ -n "${DK_VER:-}" ] && [ -d "$SDK_DIR/linux-devkit" ] && [ -d "$SDK_DIR/k3r5-devkit" ] \
   && [ -d "$SDK_DIR/board-support/extra-drivers" ]; then
    echo "[bootstrap] TI SDK $DK_VER: already provisioned"
elif [ -n "${DK_VER:-}" ]; then
    # a local mirror is used in place; anything fetched is cached under .cache/
    if [ -n "${TI_SDK_MIRROR:-}" ] && [ -f "${TI_SDK_MIRROR%/}/$DK_FILE" ]; then
        INSTALLER="${TI_SDK_MIRROR%/}/$DK_FILE"
        echo "[bootstrap] TI SDK $DK_VER: using $INSTALLER"
    else
        CACHE="$REPO/.cache/ti-sdk"
        INSTALLER="$CACHE/$DK_FILE"
        mkdir -p "$CACHE"

        # a cached installer is reused only when it verifies
        if [ -f "$INSTALLER" ] && ! echo "$DK_SHA  $INSTALLER" | sha256sum -c --status -; then
            echo "[bootstrap] cached installer failed checksum, discarding"
            rm -f "$INSTALLER"
        fi

        if [ ! -f "$INSTALLER" ]; then
            SRC_URL="${TI_SDK_MIRROR:+${TI_SDK_MIRROR%/}/$DK_FILE}"
            SRC_URL="${SRC_URL:-$DK_URL}"
            echo "[bootstrap] TI SDK $DK_VER: downloading 2.3 GB from $SRC_URL"
            echo "[bootstrap] (point TI_SDK_MIRROR at a local copy to skip this)"
            # aria2c splits the 2.3 GB transfer across connections; curl is the fallback.
            # README lists aria2 as a prerequisite, so this only covers a stale setup.
            if ! command -v aria2c >/dev/null; then
                echo "[bootstrap] aria2 not installed, trying to install it"
                sudo apt-get install -y aria2 || true
            fi
            if command -v aria2c >/dev/null; then
                # aria2 matches a no_proxy entry against subdomains only with a leading
                # dot, so "ti.com" on its own does not cover dr-download.ti.com and the
                # transfer silently goes through the proxy at a fraction of the speed.
                ARIA_NO_PROXY="${no_proxy:+${no_proxy},.${no_proxy//,/,.}}"
                aria2c -x 16 -s 16 -k 1M --continue=true --auto-file-renaming=false \
                       ${ARIA_NO_PROXY:+--no-proxy="$ARIA_NO_PROXY"} \
                       --dir "$CACHE" --out "$DK_FILE.part" "$SRC_URL"
            else
                curl -fL --progress-bar -C - -o "$INSTALLER.part" "$SRC_URL"
            fi
            mv "$INSTALLER.part" "$INSTALLER"
        fi
    fi

    echo "[bootstrap] TI SDK $DK_VER: verifying $DK_FILE"
    echo "$DK_SHA  $INSTALLER" | sha256sum -c --status - || {
        echo "[bootstrap] x checksum mismatch for $INSTALLER" >&2
        echo "[bootstrap]   expected $DK_SHA" >&2
        echo "[bootstrap]   obtain it from $DK_PAGE" >&2
        exit 1
    }

    STAGE=$(mktemp -d "${TMPDIR:-/tmp}/ti-sdk-install.XXXXXX")
    trap 'rm -rf "$STAGE"' EXIT

    # TI documents "chmod +x" then run, but the installer may live in a read-only
    # mirror; invoking the ELF loader runs it without touching the file.
    echo "[bootstrap] TI SDK $DK_VER: running installer into $STAGE/sdk"
    if [ -x "$INSTALLER" ]; then
        "$INSTALLER" --mode unattended --prefix "$STAGE/sdk"
    else
        /lib64/ld-linux-x86-64.so.2 "$INSTALLER" --mode unattended --prefix "$STAGE/sdk"
    fi

    SDK_ROOT=$(find "$STAGE/sdk" -maxdepth 2 -name linux-devkit.sh -printf '%h\n' | head -1)
    [ -n "$SDK_ROOT" ] || { echo "[bootstrap] x linux-devkit.sh not found under $STAGE/sdk" >&2; exit 1; }

    echo "[bootstrap] TI SDK $DK_VER: installing toolchains into $SDK_DIR"
    mkdir -p "$SDK_DIR/board-support"
    "$SDK_ROOT/linux-devkit.sh" -y -d "$SDK_DIR/linux-devkit"
    "$SDK_ROOT/k3r5-devkit.sh"  -y -d "$SDK_DIR/k3r5-devkit"
    cp -a "$SDK_ROOT/board-support/prebuilt-images" "$SDK_DIR/board-support/"
    cp -a "$SDK_ROOT/board-support/extra-drivers"   "$SDK_DIR/board-support/"

    # relocation must have rewritten every path; checked before the staging dir goes away
    if grep -rlq -- "$STAGE" "$SDK_DIR/linux-devkit" 2>/dev/null; then
        echo "[bootstrap] x relocation failed: $SDK_DIR still references $STAGE" >&2
        exit 1
    fi

    rm -rf "$STAGE"; trap - EXIT
fi

# 8. record the source revisions the image is built from. customize-image.sh runs
# in the chroot and cannot reach the host git, so the values are captured here and
# appended to /etc/inhand-release from the overlay. Generated, hence gitignored;
# product-info.conf stays the hand-maintained one.
git_rev() {
    local sha
    sha=$(git -C "$1" rev-parse HEAD 2>/dev/null) || { echo unknown; return; }
    git -C "$1" diff --quiet HEAD 2>/dev/null || sha+="-dirty"
    echo "$sha"
}
{
    echo "# DO NOT EDIT — generated by bootstrap.sh"
    echo "ARMBIAN_UPSTREAM_COMMIT=$(git_rev "$BUILD")"
    echo "MO68A_ARMBIAN_COMMIT=$(git_rev "$REPO")"
    echo "TI_SDK_ARTIFACT_SHA256=$(awk 'NR==1{print $1}' "$REPO/upstream/ti-sdk/pinned-release.sha256" 2>/dev/null)"
} > "$REPO/userpatches/overlay/build-info.conf"
echo "[bootstrap] recorded source revisions in overlay/build-info.conf"

echo "[bootstrap] done — cd build && ./compile.sh mo68a"
