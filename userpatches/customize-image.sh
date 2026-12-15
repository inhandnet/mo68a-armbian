#!/bin/bash

# === Mo68A image version metadata (single source: overlay/product-info.conf) ===
source /tmp/overlay/product-info.conf

RELEASE="$1"
LINUXFAMILY="$2"
BOARD="$3"
BUILD_DESKTOP="$4"
ARCH="$5"

echo "[CUSTOM] Check VARS"
echo "[DEBUG] RELEASE = '$RELEASE'"
echo "[DEBUG] LINUXFAMILY = '$LINUXFAMILY'"
echo "[DEBUG] BOARD = '$BOARD'"
echo "[DEBUG] BUILD_DESKTOP = '$BUILD_DESKTOP'"
echo "[DEBUG] ARCH = '$ARCH'"
echo "[DEBUG] SRC = '$SRC'"
echo "[DEBUG] DEST = '$DEST'"
echo "[DEBUG] SDCARD = '$SDCARD'"
echo "[DEBUG] USERPATCHES_PATH = '$USERPATCHES_PATH'"
echo "[DEBUG] PWD = '$PWD'"


if [[ "$BOARD" != "mo68a" ]]; then
    echo "[CUSTOM] unexpected BOARD '$BOARD', refusing to customize" >&2
    exit 1
fi

echo "[CUSTOM] Deploying TI SDK runtime and Mo 68A board config"

# /tmp/overlay is Armbian's automatic mount point for userpatches/overlay
BOOT_SRC="/tmp/overlay/boot-files"
BOOT_DST="/boot"   # Armbian has already mounted the boot partition here

FIRMWARE_SRC="/tmp/overlay/lib/firmware"
FIRMWARE_DST="/lib/firmware"

echo "[DEBUG] FIRMWARE_SRC = '$FIRMWARE_SRC'"
echo "[DEBUG] FIRMWARE_DST = '$FIRMWARE_DST'"

echo "[DEBUG] Listing $FIRMWARE_DST before cp:"
ls -la "$FIRMWARE_DST"

if [[ -d "${FIRMWARE_SRC}" && -n "$(ls -A "${FIRMWARE_SRC}" 2>/dev/null)" ]]; then
echo "[customize-image.sh] Syncing TI firmware from /tmp/overlay to /lib/firmware..."

mkdir -p "${FIRMWARE_DST}"

cp -a --no-preserve=ownership "${FIRMWARE_SRC}/". "${FIRMWARE_DST}/"

echo "[DEBUG] Listing $FIRMWARE_DST after cp:"
ls -la "$FIRMWARE_DST"

# firmware blobs ship with odd modes; normalise them
find "${FIRMWARE_DST}" -type f \( -name "*.out" -o -name "*.bin" -o -name "*.elf" \) -exec chmod 644 {} \;

else
    echo "[FATAL] TI firmware missing: ${FIRMWARE_SRC}"
    exit 1
fi


# ── TI TIDL runtime libraries (.so) from EVM ─────────────────────────────
TIDL_LIB_SRC="/tmp/overlay/tidl/lib"
TIDL_LIB_DST="/usr/lib"
if [[ -d "${TIDL_LIB_SRC}" && -n "$(ls -A "${TIDL_LIB_SRC}" 2>/dev/null)" ]]; then
    echo "[customize-image.sh] Syncing TIDL .so libs (from EVM) → ${TIDL_LIB_DST}..."
    cp -a --no-preserve=ownership "${TIDL_LIB_SRC}"/*.so* "${TIDL_LIB_DST}/"

    # unversioned dev symlinks (ldconfig only creates SONAME links;
    # tflite.load_delegate("libtidl_tfl_delegate.so") needs the .so symlink).
    # Match EVM /usr/lib/ exactly.
    cd "${TIDL_LIB_DST}"
    ln -sf libtidl_onnxrt_EP.so.1.0      libtidl_onnxrt_EP.so
    ln -sf libtidl_tfl_delegate.so.1.0   libtidl_tfl_delegate.so
    ln -sf libtivision_apps.so.11.1.0    libtivision_apps.so
    ln -sf libvx_tidl_rt.so.1.0          libvx_tidl_rt.so
    ln -sf libti_rpmsg_char.so.0.6.9     libti_rpmsg_char.so
    ln -sf libglapi.so.0                 libglapi.so
    cd -
else
    echo "[FATAL] TIDL runtime libs missing: ${TIDL_LIB_SRC}"
    exit 1
fi

# ── Compiled model bundles → /opt/model_zoo ──────────────────────────────
# A bundle loads on the TIDL release that built it, so these follow the runtime.
MODEL_ZOO_SRC="/tmp/overlay/model_zoo"
MODEL_ZOO_DST="/opt/model_zoo"
if [[ -d "${MODEL_ZOO_SRC}" && -n "$(ls -A "${MODEL_ZOO_SRC}" 2>/dev/null)" ]]; then
    echo "[customize-image.sh] Deploying model bundles → ${MODEL_ZOO_DST}..."
    mkdir -p "${MODEL_ZOO_DST}"
    cp -a --no-preserve=ownership "${MODEL_ZOO_SRC}"/. "${MODEL_ZOO_DST}/"
    for d in "${MODEL_ZOO_DST}"/*/; do
        if [[ ! -d "${d}artifacts" || ! -f "${d}source.json" ]]; then
            echo "[FATAL] incomplete model bundle: ${d}"
            exit 1
        fi
    done
    echo "[customize-image.sh] model_zoo: $(find "${MODEL_ZOO_DST}" -mindepth 1 -maxdepth 1 -type d | wc -l) bundle(s)"
else
    echo "[FATAL] model bundles missing: ${MODEL_ZOO_SRC}"
    exit 1
fi

# ── C++ OSRT runtime + headers from EVM (for osrt_cpp examples) ──────────
# Adds libonnxruntime / libopencv_*.so.409 / libdlr / libtensorflow-lite.a +
# tflite_2.12/ to /usr/lib; opencv4/ tensorflow/ onnxruntime/ itidl_rt.h
# headers to /usr/include. Codec libs (jpeg/png/tiff/webp/sharpyuv) and
# yaml-cpp come from Debian -dev packages installed below — same SONAME,
# no shadowing of system libs.
CPP_LIB_SRC="/tmp/overlay/tidl/cpp/lib"
CPP_INC_SRC="/tmp/overlay/tidl/cpp/include"
if [[ -d "${CPP_LIB_SRC}" && -n "$(ls -A "${CPP_LIB_SRC}" 2>/dev/null)" ]]; then
    echo "[customize-image.sh] Syncing C++ TIDL libs (EVM aarch64) → /usr/lib..."
    cp -a --no-preserve=ownership "${CPP_LIB_SRC}"/. /usr/lib/
else
    echo "[FATAL] TIDL C++ libs missing: ${CPP_LIB_SRC}"
    exit 1
fi
if [[ -d "${CPP_INC_SRC}" && -n "$(ls -A "${CPP_INC_SRC}" 2>/dev/null)" ]]; then
    echo "[customize-image.sh] Syncing C++ TIDL headers (EVM) → /usr/include..."
    cp -a --no-preserve=ownership "${CPP_INC_SRC}"/. /usr/include/
else
    echo "[FATAL] TIDL C++ headers missing: ${CPP_INC_SRC}"
    exit 1
fi
ldconfig


echo "[DEBUG] BOOT_SRC = '$BOOT_SRC'"
echo "[DEBUG] BOOT_DST = '$BOOT_DST'"

echo "[DEBUG] Listing /tmp/overlay:"
ls -la /tmp/overlay/
echo "[DEBUG] Listing $BOOT_SRC:"
ls -la "$BOOT_SRC"

# Armbian builds the boot chain (write_uboot_platform) and installs the kernel
# and DTBs from the linux-image / linux-dtb debs, whose postinst lands them as
# Image and dtb/ directly on a FAT boot partition. Only uEnv.txt is ours.
if [[ ! -f "$BOOT_SRC/uEnv.txt" ]]; then
    echo "[FATAL] boot file missing: $BOOT_SRC/uEnv.txt"
    exit 1
fi

echo "[DEBUG] /boot before copy:"
ls -la /boot

cp -v "$BOOT_SRC/uEnv.txt"   "$BOOT_DST/" || { echo "[FATAL] Failed to copy uEnv.txt";   exit 1; }


echo "[DEBUG] /boot after copy:"
ls -la /boot

echo "[CUSTOM] uEnv.txt installed."

# Mo 68A RTC fix — remove fake-hwclock + pin it out.
# Board has a real battery-backed PCF85363 RTC and kernel HCTOSYS reads
# it at ~1.3s to set the system clock. Armbian default installs
# fake-hwclock, whose fake-hwclock-load service at ~4.3s overwrites the
# HCTOSYS-set time with stale saved data — regardless of which is newer.
# Purge the package (removes service units + saved-time file), then pin
# priority -1 to prevent any later apt install stage from reinstalling
# it. See memory project_mo68a_rtc_v1.0.2 for the 5-layer root cause.
apt-get remove --purge --auto-remove -y fake-hwclock || true
cat > /etc/apt/preferences.d/no-fake-hwclock <<'APT_PREF_EOF'
Package: fake-hwclock
Pin: release *
Pin-Priority: -1
APT_PREF_EOF

# Default x-terminal-emulator: prefer the lighter xfce4-terminal over
# terminator (terminator has higher Debian alternatives priority by default).
# Affects Thunar's right-click "Open Terminal Here" and any tool calling
# x-terminal-emulator.
update-alternatives --set x-terminal-emulator /usr/bin/xfce4-terminal.wrapper

# ── TI GStreamer 1.22.12 stack (from EVM yocto) ──────────────────────────
# Debian Trixie ships gst 1.26.2, which enforces strict GstVideoMeta.format
# == caps.format checks that break v4l2h264dec → kmssink direct connection
# on Wave5 hw decoder. EVM Edge AI pipelines (gst 1.22.12 from upstream OE)
# work without this regression. We deploy TI's full stack to /opt to keep
# it isolated from Debian's gstreamer, then expose it via wrappers in
# /usr/local/bin/ so users invoke the exact EVM commands (gst-launch-1.0,
# gst-inspect-1.0, etc.) with no learning curve.
GST_SRC="/tmp/overlay/gst"
if [[ -f "${GST_SRC}/ti-gst-1.22-stack.tar" ]]; then
    echo "[customize-image.sh] Deploying TI GStreamer 1.22.12 → /opt/ti-gst-1.22..."
    mkdir -p /opt/ti-gst-1.22
    tar -xf "${GST_SRC}/ti-gst-1.22-stack.tar" -C /opt/ti-gst-1.22/

    # libgstlibcamera.so (in stack) depends on libcamera.so.0.4, which
    # Debian Trixie does not package at this version. Install the matching
    # libcamera 0.4.0 runtime + IPA modules from TI yocto (same ABI as
    # gst plugin). Includes IMX219 rkisp1 yaml — mo68a CSI cameras can use it.
    if [[ -f "${GST_SRC}/ti-libcamera.tar" ]]; then
        echo "[customize-image.sh] Deploying TI libcamera 0.4.0 runtime → / ..."
        tar -xf "${GST_SRC}/ti-libcamera.tar" -C /
    else
        echo "[FATAL] TI libcamera tarball missing: ${GST_SRC}/ti-libcamera.tar"
        exit 1
    fi

    # libgstlibav.so (in stack) needs FFmpeg 6.x libs (libavcodec.so.60
    # etc.); Debian Trixie ships FFmpeg 7.x (libavcodec.so.61), ABI mismatch.
    # Deploy the 6.x set into /opt/ti-gst-1.22/usr/lib so the wrapper's
    # LD_LIBRARY_PATH picks it up — keeps Debian's system FFmpeg 7.x
    # untouched. Required for avdec_aac and most other software decoders
    # (mp4/AAC playback fails without it).
    if [[ -f "${GST_SRC}/ti-ffmpeg6.tar" ]]; then
        echo "[customize-image.sh] Deploying TI FFmpeg 6.x → /opt/ti-gst-1.22/usr/lib ..."
        tar -xf "${GST_SRC}/ti-ffmpeg6.tar" -C /opt/ti-gst-1.22/usr/
    else
        echo "[FATAL] TI FFmpeg 6 tarball missing: ${GST_SRC}/ti-ffmpeg6.tar"
        exit 1
    fi

    # libgstflac.so needs libFLAC.so.12; Debian Trixie has .14 (API major
    # bump). 330 KB single lib — drop it next to the FFmpeg set.
    if [[ -f "${GST_SRC}/ti-libflac.tar" ]]; then
        echo "[customize-image.sh] Deploying libFLAC.so.12 → /opt/ti-gst-1.22/usr/lib ..."
        tar -xf "${GST_SRC}/ti-libflac.tar" -C /opt/ti-gst-1.22/usr/
    else
        echo "[FATAL] TI libflac tarball missing: ${GST_SRC}/ti-libflac.tar"
        exit 1
    fi

    # libgstqml6.so needs the Qt6 stack (75+ MB), used for QML pipelines
    # embedding gst. Mo68A does not target Qt6 GUI; cheaper to drop the
    # plugin than ship Qt6 just to silence the scanner warning.
    rm -f /opt/ti-gst-1.22/usr/lib/gstreamer-1.0/libgstqml6.so

    # /opt/imaging/ — VPAC ISP DCC calibration binaries for 5 sensors
    # (ar0233, ar0820, imx219, imx390, imx728). The `tiovxisp` element in
    # TI camera pipelines reads `/opt/imaging/<sensor>/<mode>/dcc_*.bin` to
    # configure the hardware ISP. Without these, tiovxisp fails to init.
    # 1.4 MB total — install all five so any HAT sensor swap "just works".
    if [[ -f "${GST_SRC}/ti-imaging.tar" ]]; then
        echo "[customize-image.sh] Deploying TI ISP DCC binaries → /opt/imaging ..."
        tar -xf "${GST_SRC}/ti-imaging.tar" -C /
    else
        echo "[FATAL] TI imaging tarball missing: ${GST_SRC}/ti-imaging.tar"
        exit 1
    fi

    echo "[customize-image.sh] Deploying TI gst plugins (tiovx/ti) → /opt/ti-gst-plugins..."
    mkdir -p /opt/ti-gst-plugins/lib
    tmpdir=$(mktemp -d)
    tar -xf "${GST_SRC}/ti-gst-plugins.tar" -C "${tmpdir}/"
    # plugins → /opt/ti-gst-plugins/lib (kept isolated; not under /usr/lib
    # to avoid Debian's aarch64 multiarch path conflict)
    if [[ -d "${tmpdir}/usr/lib/gstreamer-1.0" ]]; then
        cp -a "${tmpdir}/usr/lib/gstreamer-1.0/." /opt/ti-gst-plugins/lib/
    else
        echo "[FATAL] gstreamer-1.0/ subdir missing after extract: ${tmpdir}/usr/lib/gstreamer-1.0"
        exit 1
    fi
    # helper libs (libedgeai-*, libgsttiovx-1.0.so.*) → /usr/lib
    # (these are EVM-yocto built; SONAMEs don't collide with Debian)
    find "${tmpdir}/usr/lib" -maxdepth 1 -name "lib*.so*" -exec cp -a {} /usr/lib/ \;
    rm -rf "${tmpdir}"

    # dev symlink for libedgeai-tiovx-modules (some plugins dlopen it
    # by unversioned name; ldconfig only creates SONAME links)
    if [[ -e /usr/lib/libedgeai-tiovx-modules.so.0.1.0 ]]; then
        ln -sf libedgeai-tiovx-modules.so.0.1.0 /usr/lib/libedgeai-tiovx-modules.so
    fi
    ldconfig

    # Wrappers: same command names as EVM (gst-launch-1.0 etc.). Routed
    # through TI's gst-1.22 binaries + plugin path. /usr/local/bin is
    # ahead of /usr/bin in PATH, so unqualified `gst-launch-1.0` resolves
    # here. To bypass the wrapper and hit Debian's 1.26, call /usr/bin/
    # by absolute path.
    echo "[customize-image.sh] Generating gst-* wrappers → /usr/local/bin..."
    for bin in gst-launch-1.0 gst-inspect-1.0 gst-discoverer-1.0 \
               gst-typefind-1.0 gst-play-1.0 gst-device-monitor-1.0; do
        cat > /usr/local/bin/${bin} <<EOF
#!/bin/bash
# TI GStreamer 1.22.12 wrapper (Edge AI hw-accelerated pipelines).
# To use the Debian 1.26 stack instead, invoke /usr/bin/${bin} directly.
export LD_LIBRARY_PATH=/opt/ti-gst-1.22/usr/lib:/opt/ti-gst-plugins/lib:\${LD_LIBRARY_PATH}
export GST_PLUGIN_PATH=/opt/ti-gst-1.22/usr/lib/gstreamer-1.0:/opt/ti-gst-plugins/lib
export GST_PLUGIN_SCANNER=/opt/ti-gst-1.22/usr/libexec/gstreamer-1.0/gst-plugin-scanner
exec /opt/ti-gst-1.22/usr/bin/${bin} "\$@"
EOF
        chmod +x /usr/local/bin/${bin}
    done
    echo "[customize-image.sh] TI GStreamer 1.22.12 deployment done."
else
    echo "[FATAL] TI GStreamer stack tarball missing: ${GST_SRC}/ti-gst-1.22-stack.tar"
    exit 1
fi

# ── Python 3.12.11 (source build → /usr) + TIDL OSRT runtime ─────────────
# Source-build CPython to --prefix=/usr to match EVM (Yocto) layout exactly.
# OSRT site-packages then land at /usr/lib/python3.12/site-packages/, which
# is the default search path in TI edgeai-tidl-tools common.cmake:712
# (/usr/lib/${TARGET_DEVICE_PYTHON}/site-packages/dlr/include). This makes
# the cpp build find dlr.h with zero source patches.
#
# `make altinstall` installs only the versioned binary python3.12 and does
# NOT touch /usr/bin/python3, which stays bound to Debian's 3.13 (apt/system
# tools depend on it). Use `python3.12` explicitly for TIDL work.

# download + configure + build + altinstall (~20-30 min in chroot)
cd /tmp
curl -fsSLO https://www.python.org/ftp/python/3.12.11/Python-3.12.11.tgz
tar xf Python-3.12.11.tgz
cd Python-3.12.11
./configure --prefix=/usr --enable-shared
make -j"$(nproc)"
make altinstall
cd / && rm -rf /tmp/Python-3.12.11*
ldconfig

# 3. Shadow `python3` at /usr/local/bin so user shells resolve to 3.12
#    (where OSRT + TIDL deps live), while /usr/bin/python3 stays bound to
#    Debian's 3.13 for apt and system #!/usr/bin/python3 scripts.
#    Default Debian PATH puts /usr/local/bin before /usr/bin.
mkdir -p /usr/local/bin
ln -sf /usr/bin/python3.12 /usr/local/bin/python3
ln -sf /usr/bin/pip3.12    /usr/local/bin/pip3

# 4. extract OSRT (TI onnxruntime_tidl / tflite_runtime / dlr) into site-packages.
#    Path matches EVM exactly so TI's cmake finds dlr.h natively.
OSRT_TARBALL="/tmp/overlay/tidl/osrt/osrt-site-packages-11.01.tar.gz"
if [[ -f "${OSRT_TARBALL}" ]]; then
    echo "[customize-image.sh] Extracting OSRT → /usr/lib/python3.12/site-packages..."
    tar -xpf "${OSRT_TARBALL}" -C /usr/lib/python3.12/site-packages/
else
    echo "[FATAL] TIDL OSRT tarball missing: ${OSRT_TARBALL}"
    exit 1
fi

# 5. PyPI deps required by TIDL (python3.12 == /usr/local/bin/python3 in user shells)
python3.12 -m pip install --no-cache-dir \
    "numpy<2" pyyaml protobuf onnx pillow \
    "flatbuffers>=2" requests opencv-python \
    distro coloredlogs sympy
# ── END Python + OSRT ────────────────────────────────────────────────────

# ── TIDL runtime update to 11_02_17_00 (TI's documented procedure) ───────
# Runs last of the TIDL steps so the C7x firmware, the .so libraries and the
# Python wheels are all replaced as one set. Keeping any of them on 11_01
# breaks inference: a bundle compiled for 11_02 will not load.
# Only *c7*.out* is matched, so our mcu2_0/mcu2_1 firmware stays.
UPDATE_DIR="/tmp/overlay/tidl"
UPDATE_SRC="${UPDATE_DIR}/update_target.sh"
if [[ ! -f "${UPDATE_SRC}" ]]; then
    echo "[FATAL] update_target.sh missing: ${UPDATE_SRC}"
    exit 1
fi

# The script hardcodes the release it fetches. If that ever drifts from the tag
# we advertise in /etc/inhand-release, the image would claim a version it does
# not have.
SCRIPT_REL=$(sed -n 's/^REL="\(.*\)"/\1/p' "${UPDATE_SRC}")
if [[ "${SCRIPT_REL}" != "${TIDL_TAG}" ]]; then
    echo "[FATAL] update_target.sh is ${SCRIPT_REL}, product-info.conf says ${TIDL_TAG}"
    exit 1
fi

echo "[customize-image.sh] Updating TIDL runtime to ${TIDL_TAG}..."
# PIP_TIMEOUT: pip's 15 s socket default let a stalled dependency download roll
# the tflite wheel install back on 2026-12-04, after the uninstall had run.
( cd "${UPDATE_DIR}" && \
  SOC=J721S2 \
  SDK_VERSION=11_1 \
  PIP_TIMEOUT=60 \
  UPDATE_OSRT_COMPONENTS=1 \
  UPDATE_FIRMWARE_AND_LIB=1 \
  bash ./update_target.sh ) || { echo "[FATAL] TIDL runtime update failed"; exit 1; }

# The script renames what it replaces to *.bkp. Those stay for now: they make the
# first builds auditable, and they are about 70 MB to reclaim once this is proven.

# update_target.sh prints [WARN] and still returns 0 when a clone fails, so its
# exit code proves nothing. Assert the four component classes TI's
# scripts/setup/README.md says it installs. Compare against /tmp/overlay rather
# than hardcoded sizes, so rebuilding our firmware or bumping TIDL stays clean.

# 1. arm-tidl headers. The script backs the old header up before overwriting, so
#    the .bkp is the only evidence the clone ran. Only itidl_rt.h has a
#    predecessor here, so itidl_io.h.bkp and itvm_rt.h.bkp rightly do not exist.
[[ -f /usr/include/itidl_rt.h.bkp ]] \
    || { echo "[FATAL] arm-tidl headers not replaced; the clone failed"; exit 1; }

# 2. cnpy. The only one of the four TI gives no flag to skip.
[[ -f /usr/lib/libcnpy.so ]] \
    || { echo "[FATAL] libcnpy.so missing; the cnpy clone failed"; exit 1; }

# 3. The wheels are part of the version set: 11_02_17_00 pairs with ORT 1.23.0.
ls -d /usr/lib/python3.12/site-packages/onnxruntime_tidl-1.23.0.dist-info > /dev/null 2>&1 \
    || { echo "[FATAL] onnxruntime_tidl is not 1.23.0"; exit 1; }

# 4. Our mcu2_0 carries the one RTOS source change this board needs; losing it
#    brings back the R5F data abort. It must be byte-identical to the overlay.
for f in mcu2_0 mcu2_1; do
    cmp -s "/lib/firmware/vision_apps_evm/vx_app_rtos_linux_${f}.out" \
           "/tmp/overlay/lib/firmware/vision_apps_evm/vx_app_rtos_linux_${f}.out" \
        || { echo "[FATAL] ${f} firmware changed during the TIDL update"; exit 1; }
done

# 5. The TIDL libraries must have moved off 11_01, or artifacts will not load.
for l in libtidl_onnxrt_EP.so.1.0 libvx_tidl_rt.so.1.0; do
    cmp -s "/usr/lib/${l}" "/tmp/overlay/tidl/lib/${l}" \
        && { echo "[FATAL] /usr/lib/${l} is still the 11_01 build"; exit 1; }
done

# 6. So must the C7x firmware: the libraries above and these run as one set, and
#    11_02 libraries over 11_01 firmware is the mismatch this whole step exists
#    to avoid. On 2026-11-12 one DNS failure cost firmware.tar.gz; the script
#    printed "Downloading firmware failed", returned 0, and the image went out
#    with 11_02 libraries beside 11_01 firmware. Checks 4 and 5 both passed.
for f in c7x_1 c7x_2; do
    cmp -s "/lib/firmware/vision_apps_evm/vx_app_rtos_linux_${f}.out" \
           "/tmp/overlay/lib/firmware/vision_apps_evm/vx_app_rtos_linux_${f}.out" \
        && { echo "[FATAL] ${f} firmware is still the 11_01 build"; exit 1; }
done

# 7. One image serves both the 4 GB and the 8 GB variant. update_target.sh just
#    replaced the C7x firmware with TI's own, built for a shared carveout at
#    0x900000000, which only an 8 GB board has and the kernel no longer
#    reserves. TI ships no source, so patch the binary to 0x8E0000000, where
#    gen_linker_mem_map.py and the dtsi put it.
python3 -I /tmp/overlay/build-tools/patch-c7x-shared-carveout.py \
    /lib/firmware/vision_apps_evm/vx_app_rtos_linux_c7x_1.out \
    /lib/firmware/vision_apps_evm/vx_app_rtos_linux_c7x_2.out \
    || { echo "[FATAL] C7x shared carveout not moved to 0x8E0000000"; exit 1; }

# Two cp's inside the script always fail: they target
# /usr/include/processor_sdk/tidl_j7/..., a TI SDK rootfs layout an Armbian
# rootfs does not have. The headers that matter go to /usr/include/ above it.
# Several "mv: cannot stat" lines are the same story -- nothing to back up on a
# first install. Both are harmless; do not chase them.
# ── END TIDL runtime update ──────────────────────────────────────────────

# ── ml_dtypes must match numpy 1.x ───────────────────────────────────────
# update_target.sh installs TI's tvm wheel with `--upgrade`, which pulls an
# ml_dtypes built for numpy>=2. onnxruntime_tidl only loads under numpy 1.x, so
# that build leaves ml_dtypes, onnx and tvm all unable to import. 0.5.4 is the
# newest that works with numpy 1.26 and still satisfies onnx. Must run after
# update_target.sh, which would otherwise upgrade it again.
python3.12 -m pip install --no-cache-dir "ml_dtypes==0.5.4"
# ── END ml_dtypes pin ────────────────────────────────────────────────────

# ── The Python runtime stack must import ─────────────────────────────────
for m in numpy ml_dtypes onnx onnxruntime tvm tflite_runtime dlr cv2; do
    python3.12 -c "import ${m}" \
        || { echo "[FATAL] ${m} does not import; the Python runtime stack is incomplete"; exit 1; }
done
# ── END Python runtime stack ─────────────────────────────────────────────

# ── Slim down (apt cache only; KEEP all installed packages) ──────────────
# Policy: all apt-installed packages are kept on the image.
#   - build-essential / cmake / pkg-config: cpp build on running image
#   - codec / yaml-cpp / glib -dev: cpp build linker resolves -ljpeg etc.
#   - Python build deps (libssl-dev libbz2-dev libffi-dev libreadline-dev
#     libsqlite3-dev libncurses-dev liblzma-dev zlib1g-dev tk-dev libgdbm-dev
#     libxml2-dev libxmlsec1-dev uuid-dev): kept so users can pip install
#     C-extension packages (cryptography, lxml, ...) without first running
#     apt install. Costs ~500-800 MB; SD card has the headroom.
apt-get clean
rm -rf /var/lib/apt/lists/*
# ── END Slim down ─────────────────────────────────────────────────────────

cat > /etc/inhand-release <<EOF
# PLEASE DO NOT EDIT THIS FILE
MODEL_NAME=${MODEL_NAME}
FIRMWARE_VERSION=${FIRMWARE_VERSION}
BUILD_TIMESTAMP=$(date -u +%Y-%m-%dT%H:%M:%SZ)
TI_SDK_VERSION=${TI_SDK_VERSION}
TIDL_TAG=${TIDL_TAG}
EOF

# The source revisions let this image be rebuilt from scratch. The
# mo68a-build-info extension writes them per build; the factory image appends
# its own. An image without them must not ship.
BUILD_INFO="/tmp/overlay/build-info.conf"
if [[ ! -f "${BUILD_INFO}" ]]; then
    echo "[FATAL] ${BUILD_INFO} missing — is the mo68a-build-info extension enabled?"
    exit 1
fi
for key in ARMBIAN_UPSTREAM_COMMIT MO68A_ARMBIAN_COMMIT TI_SDK_ARTIFACT_SHA256; do
    value=$(sed -n "s/^${key}=//p" "${BUILD_INFO}")
    if [[ -z "${value}" || "${value}" == unknown* ]]; then
        echo "[FATAL] ${key} is '${value:-empty}' in ${BUILD_INFO}"
        exit 1
    fi
    [[ "${value}" == *-dirty ]] && echo "[WARN] ${key} is ${value}; this image is not reproducible from a commit"
done
grep -vE '^\s*(#|$)' "${BUILD_INFO}" >> /etc/inhand-release
chmod 444 /etc/inhand-release

# ── LED control ──────────────────────────────────────────────────────────
# 1. Mask armbian-led-state: it saves/restores LED state across reboots,
#    which conflicts with our deterministic boot-state (red=booting,
#    green=ready). systemctl disable is overridden by Armbian presets, so
#    we must mask (symlink to /dev/null).
# 2. Install system-ready-led.service: switches red→off, green→on when
#    multi-user.target completes (login prompt appears), and reverts on
#    graceful shutdown/reboot.
ln -sf /dev/null /etc/systemd/system/armbian-led-state.service
LED_SVC_SRC="/tmp/overlay/etc/systemd/system/system-ready-led.service"
LED_SVC_DST="/etc/systemd/system/system-ready-led.service"
if [[ -f "${LED_SVC_SRC}" ]]; then
    cp "${LED_SVC_SRC}" "${LED_SVC_DST}"
    mkdir -p /etc/systemd/system/multi-user.target.wants
    ln -sf ../system-ready-led.service \
           /etc/systemd/system/multi-user.target.wants/system-ready-led.service
    echo "[CUSTOM] Installed system-ready-led.service and masked armbian-led-state"
else
    echo "[FATAL] LED service missing: ${LED_SVC_SRC}"
    exit 1
fi
# ── END LED control ───────────────────────────────────────────────────────

# Disable X11 screen blanking and DPMS to prevent tidss driver recovery failure on Mo 68A
# Root cause: X11 default 600s blank/DPMS timeout triggers DRM blank → tidss driver cannot recover
# xorg.conf disables blanking at X server level (BlankTime=0, DPMS=false)
XORG_CONF_SRC="/tmp/overlay/etc/X11/xorg.conf.d/10-no-blank.conf"
XORG_CONF_DST="/etc/X11/xorg.conf.d/10-no-blank.conf"
if [[ -f "${XORG_CONF_SRC}" ]]; then
    mkdir -p "$(dirname "${XORG_CONF_DST}")"
    cp "${XORG_CONF_SRC}" "${XORG_CONF_DST}"
    echo "[CUSTOM] Installed ${XORG_CONF_DST} to disable X11 screen blanking for Mo 68A"
else
    echo "[FATAL] X11 no-blank config missing: ${XORG_CONF_SRC} (tidss will crash on default 600s blank)"
    exit 1
fi

# Fix skel xfce4-power-manager config: disable DPMS so xfce4-power-manager does not
# override the X server's DPMS=false setting at runtime via xset dpms
PM_SKEL_SRC="/tmp/overlay/etc/skel/.config/xfce4/xfconf/xfce-perchannel-xml/xfce4-power-manager.xml"
PM_SKEL_DST="/etc/skel/.config/xfce4/xfconf/xfce-perchannel-xml/xfce4-power-manager.xml"
if [[ -f "${PM_SKEL_SRC}" ]]; then
    mkdir -p "$(dirname "${PM_SKEL_DST}")"
    cp "${PM_SKEL_SRC}" "${PM_SKEL_DST}"
    echo "[CUSTOM] Installed ${PM_SKEL_DST} with dpms-enabled=false for Mo 68A"
else
    echo "[FATAL] xfce4-power-manager config missing: ${PM_SKEL_SRC} (DPMS re-enable will crash tidss)"
    exit 1
fi

# ── onie-tlv-read + inhand-provision ─────────────────────────────────────
# gcc and libc6-dev came in with build-essential during the Python build above.
INHAND_TOOLS=/tmp/overlay/inhand-tools
[[ -d "${INHAND_TOOLS}" ]] || { echo "[FATAL] InHand src missing"; exit 1; }

echo "[CUSTOM] Compiling onie-tlv-read..."
# overlay/ is a read-only bind mount, so write the binary to /tmp
set -x
gcc -Wall -static -O2 "${INHAND_TOOLS}/onie-tools/onie-tlv-read.c" -o /tmp/onie-tlv-read
set +x

echo "[CUSTOM] Installing onie-tlv-read + inhand-provision..."
install -D -m 0755 /tmp/onie-tlv-read /usr/local/sbin/onie-tlv-read
rm -f /tmp/onie-tlv-read

install -D -m 0755 ${INHAND_TOOLS}/scripts/inhand-provision.sh \
                   /usr/local/sbin/inhand-provision.sh
install -D -m 0644 /tmp/overlay/etc/systemd/system/inhand-provision.service \
                   /etc/systemd/system/inhand-provision.service

# systemctl enable is unreliable inside the chroot; link the wants dir by hand
mkdir -p /etc/systemd/system/multi-user.target.wants
ln -sf /etc/systemd/system/inhand-provision.service \
       /etc/systemd/system/multi-user.target.wants/inhand-provision.service

echo "[CUSTOM] Installed onie-tlv-read + inhand-provision"

# ── PMIC watchdog: feed it from systemd at runtime ──────────────────────
# The driver leaves WD_LONGWIN_CFG alone at probe; the window only drops from
# the NVM default of 772 s to 120 s once something opens /dev/watchdog0.
# RebootWatchdogSec only covers the second reboot phase, after PID 1 is replaced
# by systemd-shutdown; systemd defaults to 10 min. That phase measures 0.28 s
# here, so a hung reboot would otherwise wait out the full 10 min.
mkdir -p /etc/systemd/system.conf.d
cat > /etc/systemd/system.conf.d/10-mo68a-watchdog.conf <<'WDOG_EOF'
[Manager]
RuntimeWatchdogSec=120
RebootWatchdogSec=120
WDOG_EOF
chmod 0644 /etc/systemd/system.conf.d/10-mo68a-watchdog.conf
echo "[CUSTOM] Installed 10-mo68a-watchdog.conf — Runtime/Reboot WatchdogSec=120"
