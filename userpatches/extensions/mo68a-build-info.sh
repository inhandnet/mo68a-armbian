#!/usr/bin/env bash
# Records the source revisions each image is built from.
#
# customize-image.sh runs in the chroot and cannot reach the host git, so the
# values are written to the overlay here and appended to /etc/inhand-release
# from there. The hook runs per build, before the overlay is mounted.

function pre_customize_image__mo68a_record_build_info() {
	declare repo_root build_info
	repo_root="$(cd "${SRC}/.." && pwd)"
	build_info="${USERPATCHES_PATH}/overlay/build-info.conf"

	git_rev() {
		declare sha
		sha="$(git -C "$1" rev-parse HEAD 2>/dev/null)" || { echo "unknown"; return; }
		git -C "$1" diff --quiet HEAD 2>/dev/null || sha+="-dirty"
		echo "${sha}"
	}

	{
		echo "# DO NOT EDIT — generated per build by userpatches/extensions/mo68a-build-info.sh"
		echo "ARMBIAN_UPSTREAM_COMMIT=$(git_rev "${SRC}")"
		echo "MO68A_ARMBIAN_COMMIT=$(git_rev "${repo_root}")"
		echo "TI_SDK_ARTIFACT_SHA256=$(awk 'NR==1{print $1}' "${repo_root}/upstream/ti-sdk/pinned-release.sha256" 2> /dev/null)"
	} > "${build_info}"

	display_alert "Mo68A build info" "$(grep -c . "${build_info}") lines -> overlay/build-info.conf" "info"
	run_host_command_logged cat "${build_info}"
}
