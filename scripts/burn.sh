#!/usr/bin/env bash

set -ue

die() {
	echo "!!! ${*}"
	exit 1
}

dirname_n() {
	local n="${1}"
	local p="${2}"
	if [[ "${n}" -eq "0" ]]; then
		echo "${p}"
	else
		dirname_n "$((n - 1))" "$(dirname "${p}")"
	fi
}

IGLU_ID="$(hostname)"
EPREFIX="$(dirname_n 3 "$(command -v emerge || echo /)")"
YES=false
SWITCH=false
ONLY=false
DRY_RUN=false
positional=()
while (( $# )); do
	case "$1" in
	--help)
		cat <<EOF
Usage: $0 [options] [IGLU_ID] [EPREFIX] [-- command ...]
  --yes          skip emerge confirmation
  --switch       stage kernel and Portage inputs, burn, then install configuration
  --switch-only  install without a burn; does not rebuild existing UKIs
  --dry-run      build and preview the switch; no burn or target changes
Defaults: IGLU_ID=$IGLU_ID EPREFIX=$EPREFIX.
Mount the target root and its /efi ESP for the UKI profile.
Switching sets boot enablement with systemctl --root, without starting or reloading services.
Conflicting updates are left as ._cfgNNNN_* for dispatch-conf in the target.
EOF
		exit 0
		;;
	--yes) YES=true ;;
	--switch) SWITCH=true ;;
	--switch-only) SWITCH=true; ONLY=true ;;
	--dry-run) SWITCH=true; ONLY=true; DRY_RUN=true ;;
	--) shift; break ;;
	-*) die "Unsupported argument $1" ;;
	*) positional+=("$1") ;;
	esac
	shift
done
case ${#positional[@]} in
0) ;;
1)
	if [[ ${positional[0]} == */* || ${positional[0]} == . ]]; then
		EPREFIX=${positional[0]}
	else
		IGLU_ID=${positional[0]}
	fi
	;;
2) IGLU_ID=${positional[0]}; EPREFIX=${positional[1]} ;;
*) die "Expected [IGLU_ID] [EPREFIX]" ;;
esac
if "$ONLY" && (( $# )); then die "Cannot run a command with --switch-only or --dry-run"; fi
EPREFIX="$(realpath "${EPREFIX}")"
if [[ ! -d $EPREFIX ]]; then die "Missing target directory: $EPREFIX"; fi

# bring in guse or other stuffs:
cd "$(dirname "${BASH_SOURCE[0]}")"
# shellcheck disable=SC2034
EAPI="8"
EXPORT_FUNCTIONS() {
	:
}
# shellcheck disable=SC1091
source ../eclass/dirty-deeds.eclass

# check if is a prefix or gentoo install
if [[ ! $IGLU_ID =~ ^[a-zA-Z0-9][a-zA-Z0-9_.-]*$ || ! -f "../profiles/iglu/${IGLU_ID}/parent" ]]; then
	die "Invalid IGLU_ID: ${IGLU_ID}"
fi
USE="${USE:-} "
if grep -q prefix "../profiles/iglu/${IGLU_ID}/parent"; then
	USE+="prefix "
fi
case "$(awk '$2 == "'"iglu/${IGLU_ID}"'" {print $1}' ../profiles/profiles.desc)" in
"arm64-macos") USE+="prefix-guest " ;;
esac

# An empty EPREFIX means the live root to erun.
if [[ "${EPREFIX}" == "/" ]]; then
	if guse prefix; then
		die "Invalid EPREFIX: / for prefix"
	else
		EPREFIX=
	fi
fi

build_system() {
	local store=local store_root=$EPREFIX output
	local toplevel="..#gentooConfigurations.\"$IGLU_ID\".config.system.build.toplevel"
	if guse prefix || [[ ! -f ../profiles/iglu/$IGLU_ID/default.nix ]]; then
		die "No native Nix switch for $IGLU_ID"
	fi
	if "$DRY_RUN"; then
		# Preview from a user-owned store, never the destination store.
		store_root="${XDG_CACHE_HOME:-$HOME/.cache}/aptenodytes/nix"
		store=$store_root
	elif [[ -n $EPREFIX ]]; then
		# The installed service units contain absolute /nix/store references.
		[[ ! -L $EPREFIX/nix ]] || die "Refusing a symlinked target Nix store"
		store=$EPREFIX
	elif (( EUID != 0 )); then
		die "Installing on / requires root; use --dry-run to preview"
	fi

	# Keep a temporary GC root while Portage runs. The switch pins installed
	# generations in the target store before writing any configuration.
	SWITCH_TMP=$(mktemp -d)
	trap 'rm -f "$SWITCH_TMP/result"; rmdir "$SWITCH_TMP"' EXIT
	echo ">>> Building Gentoo system for $IGLU_ID..."
	output=$(nix --extra-experimental-features 'nix-command flakes' build "$toplevel" \
		--store "$store" --out-link "$SWITCH_TMP/result" --print-out-paths --no-write-lock-file \
		--option sandbox true --option sandbox-fallback false \
		--option sandbox-paths '/usr /bin=/usr/bin /sbin=/usr/bin /lib=/usr/lib /lib64=/usr/lib64')
	[[ $output =~ ^/nix/store/[a-z0-9][a-zA-Z0-9._+-]*$ ]] || die "Expected one Nix store output"
	SWITCH_CMD=("$store_root$output/bin/switch-to-configuration" --root "${EPREFIX:-/}")
	[[ -x ${SWITCH_CMD[0]} ]] || die "Missing switch-to-configuration in $output"
}

if "$SWITCH"; then
	build_system
	if "$DRY_RUN"; then
		"${SWITCH_CMD[@]}" dry-activate
		exit 0
	elif "$ONLY"; then
		"${SWITCH_CMD[@]}" switch
		exit 0
	fi
	# Validate before the burn and stage only what a kernel build consumes.
	"${SWITCH_CMD[@]}" prepare-boot
elif [[ -f ../profiles/iglu/$IGLU_ID/default.nix ]]; then
	echo "!!! Portage alone does not install $IGLU_ID boot, sudo or service configuration. Use --switch or run --switch-only before building a UKI." >&2
fi

# for many users:
while read -r user; do
	USE+="iglu_lives_${user} "
done < <(awk '-F[:/]' '$(NF-1) == "superego" {print $NF}' "../profiles/iglu/${IGLU_ID}/parent")

erun() {
	local args=("${1}")
	if ! "${YES}"; then
		case "${args[0]}" in
		"emerge") args+=("-va") ;;
		esac
	fi
	args+=("${@:2}")

	if guse prefix; then
		# shellcheck disable=SC2016
		"${EPREFIX}/usr/bin/bash" -c "source '${EPREFIX}/etc/profile';"'exec "${@}"' \
			-- env "${args[@]}"
	elif [[ "${EPREFIX}" == "" ]]; then
		"${args[@]}"
	else
		arch-chroot "${EPREFIX}" "${args[@]}"
	fi
}

# Prefix and plain burns have no Nix generation. Seed missing files only;
# native chroots must never embed their mount point in Portage paths.
seed_portage() (
	local dest="${EPREFIX}/etc/portage/$1" prefix='' contents
	[[ ! -e $dest && ! -L $dest ]] || return 0
	if guse prefix; then prefix=$EPREFIX; fi
	contents=$(<"../profiles/triplet/portage/$2")
	contents=${contents//"\${EPREFIX}"/"$prefix"}
	contents=${contents//"\${GENTOO_BINHOST}"/"${3:-}"}
	mkdir -p "${dest%/*}"
	set -C
	printf '%s\n' "$contents" >"$dest"
)

# Seed a fresh tree before selecting Git sync: emerge-webrsync refuses Git.
REPOS_GENTOO=gentoo
if guse prefix-guest; then REPOS_GENTOO=gentoo_prefix; fi
PORTAGE_DIR="${EPREFIX}/etc/portage"
if [[ ! -e "${EPREFIX}/var/db/repos/${REPOS_GENTOO}/sys-apps/portage/Manifest" ]]; then
	echo ">>> Initializing repositories..."
	if [[ -f $PORTAGE_DIR/repos.conf/$REPOS_GENTOO.conf ]] &&
		grep -Eq '^[[:space:]]*sync-type[[:space:]]*=[[:space:]]*git[[:space:]]*$' "$PORTAGE_DIR/repos.conf/$REPOS_GENTOO.conf"; then
		erun emaint sync -r "$REPOS_GENTOO"
	else
		erun emerge-webrsync -q
	fi
fi

# make me the latest shiny cool boy, @see man 1 rsync
mkdir -p "${EPREFIX}/var/db/repos/aptenodytes"
rsync -aC --exclude ".*" --delete .. "${EPREFIX}/var/db/repos/aptenodytes"

# Leave an existing make.conf file or Prefix bootstrap fragments intact.
if [[ ! -e $PORTAGE_DIR/make.conf && ! -L $PORTAGE_DIR/make.conf ]]; then
	mkdir -p "$PORTAGE_DIR/make.conf"
fi
if "$SWITCH"; then
	"${SWITCH_CMD[@]}" prepare-portage
else
	seed_portage "repos.conf/$REPOS_GENTOO.conf" "$REPOS_GENTOO.conf"
	seed_portage repos.conf/aptenodytes.conf aptenodytes.conf
fi

if [[ "$(readlink "${EPREFIX}/etc/portage/make.profile")" != *"aptenodytes/profiles/iglu/${IGLU_ID}" ]]; then
	echo ">>> Selecting profile for ${IGLU_ID}..."
	erun eselect profile set "aptenodytes:iglu/${IGLU_ID}"
fi
if ! "$SWITCH" && ! guse prefix; then
	binhost=$(erun portageq envvar GENTOO_BINHOST)
	if [[ -n $binhost ]]; then
		seed_portage binrepos.conf/gentoo.conf gentoobinhost.conf "$binhost"
	fi
fi

if guse prefix && [[ ! -e "${EPREFIX}/home" ]]; then
	# for prefix we're using the acutal home:
	# TODO: make a prefix-isolation to store everything elsewhere than home?
	username="$(whoami)"
	if hash getent 2>/dev/null; then
		homedest="$(getent passwd "${username}" | cut -d: -f6)"
	elif hash finger 2>/dev/null; then
		homedest="$(finger "${username}" | awk '/^Directory/ {print $2}')"
	else
		die "unable to get home for prefix user ${username}"
	fi
	echo ">>> Symlinking home to ${username}..."
	ln -s "$(realpath "${homedest}")" "${EPREFIX}/home"
fi

if guse prefix && ! guse prefix-guest && [[ ! -L "${EPREFIX}/usr/sbin" ]]; then
	echo ">>> Fixing merge-usr layout for prefix..."
	erun emerge -1 sys-apps/merge-usr
	erun merge-usr --prefix "${EPREFIX}"
fi

# [[ -e ]] doesn't support glob, so test here:
if ! test -e "${EPREFIX}/var/db/pkg/sci-misc/aptenodytes-"*"/repository"; then
	echo ">>> Merging sci-misc/aptenodytes..."
	erun emerge -1 sci-misc/aptenodytes
fi

# update-the-world if !shell-instead
if [[ "${*}" != "" ]]; then
	echo ">>> Spawning ${*}..."
	erun "${@}"
else
	echo ">>> Burning for ${IGLU_ID} in ${EPREFIX:-here}..."
	erun emerge -uND @world
fi

# Install the loader and remaining files only after a successful burn.
if "$SWITCH"; then
	"${SWITCH_CMD[@]}" switch
fi

# setting password if needed:
if ! guse prefix; then
	for flag in $USE; do
		if [[ "${flag}" != "iglu_lives_"* ]]; then
			continue
		fi
		username="${flag#iglu_lives_}"
		if [[ "$(erun passwd -S "${username}" | awk '{print $2}')" != "P" ]]; then
			echo ">>> Resetting password for user ${username}..."
			erun passwd "${username}"
		fi
	done
fi
