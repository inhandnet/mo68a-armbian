#!/bin/bash
# rename-image.sh — rename Mo68A Armbian output images to the distribution
# naming convention. Run AFTER ./compile.sh mo68a.
#
#   Mo68A_26.02.0-trunk_Mo68a_trixie_vendor_generic_xfce_desktop.img.xz
#   ->  mo68a-trixie-xfce-V1.0.0.img.xz
#
# Variant (xfce / server / minimal) and release (trixie/...) are derived from
# the actual built filename, so the result follows the real build. Version and
# model come from the single source of truth, userpatches/overlay/product-info.conf.
#
# Companion files (.img.txt, .img.xz.sha, ...) are renamed too, and their
# internal filename references rewritten so checksum verification still matches.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# single source of truth for MODEL_NAME / FIRMWARE_VERSION
# shellcheck source=/dev/null
source "${SCRIPT_DIR}/userpatches/overlay/product-info.conf"

IMAGES_DIR="${SCRIPT_DIR}/output/images"
if [[ ! -d "${IMAGES_DIR}" ]]; then
	echo "ERROR: ${IMAGES_DIR} not found" >&2
	exit 1
fi

shopt -s nullglob
matches=("${IMAGES_DIR}/${MODEL_NAME}"_*.img.xz)
if [[ ${#matches[@]} -eq 0 ]]; then
	echo "No ${MODEL_NAME}_*.img.xz found in ${IMAGES_DIR}. Nothing to rename."
	exit 0
fi

for img in "${matches[@]}"; do
	oldbase="$(basename "${img}" .img.xz)"

	# derive variant from the actual filename (no hardcoding)
	case "${oldbase}" in
		*_desktop)
			stripped="${oldbase%_desktop}"
			variant="${stripped##*_}"   # desktop environment, e.g. xfce
			;;
		*_minimal)
			variant="minimal"
			;;
		*)
			variant="server"            # CLI standard
			;;
	esac

	# release is the 4th underscore field: VENDOR_REVISION_BOARD_RELEASE_...
	# (VENDOR / REVISION / BOARD contain no underscores, so this is stable)
	release="$(cut -d_ -f4 <<< "${oldbase}")"

	newbase="${MODEL_NAME,,}-${release}-${variant}-V${FIRMWARE_VERSION}"

	echo "Renaming ${oldbase}.*  ->  ${newbase}.*"
	for f in "${IMAGES_DIR}/${oldbase}".*; do
		ext="${f#"${IMAGES_DIR}/${oldbase}"}"
		mv -v "${f}" "${IMAGES_DIR}/${newbase}${ext}"
	done

	# rewrite internal filename references in checksum / info files
	for f in "${IMAGES_DIR}/${newbase}".*; do
		case "${f}" in
			*.sha | *.txt) sed -i "s|${oldbase}|${newbase}|g" "${f}" ;;
		esac
	done

	echo "Done. Output: ${IMAGES_DIR}/${newbase}.img.xz"
done
