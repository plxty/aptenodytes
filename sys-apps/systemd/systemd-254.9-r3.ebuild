EAPI="8"

inherit dirty-deeds systemd

# the systemd (and other packages) has been blocked by some deps, so a non-zero
# version here... maybe better way?
eval "$(pkg_profile)"

# TODO: virtual/resolver?
KEYWORDS="amd64"
IUSE="+resolved"
BDEPEND="resolved? ( sys-devel/gettext )"
RDEPEND+=" !sys-apps/systemd-p"
S="${T}"

pkg_pretend() {
	if [[ "${IGLU_ID}" != *"."* ]]; then
		echo "profile should contain domain in IGLU_ID for DNS searching"
		die "set IGLU_ID=${IGLU_ID}.mshome.net if you're not sure, systemd does it"
	fi
}

src_prepare() {
	default

	if use resolved; then
		IGLU_DOMAIN="${IGLU_ID#*.}" envsubst <"${FILESDIR}/resolv.conf" >resolv.conf || die
	else
		echo "disable systemd-resolved.service" >91-systemd-resolved.preset
	fi
}

src_install() {
	# without /etc/machine-id bootctl will generate a "temporary" kernel,
	# prefixed by `gentoo-` (insteadof `<machine-id>-`), so the loader has a
	# wierd machine-id match to against the "gentoo", which isn't hex.
	insinto /efi/loader
	doins "${FILESDIR}/loader.conf"

	if use resolved; then
		insinto /etc
		doins resolv.conf
	else
		insinto "$(systemd_get_systempresetdir)"
		doins 91-systemd-resolved.preset
	fi
}

pkg_postinst() {
	if ! bootctl is-installed --esp-path=/efi >/dev/null; then
		bootctl install --esp-path=/efi
	fi

	# we're following /efi hierarchy:
	if [[ -d /boot ]]; then
		rmdir /boot
	fi

	if ! use resolved && systemctl is-enabled systemd-resolved.service 2>/dev/null; then
		eqawarn '!resolved, you may need to do "systemctl disable --now systemd-resolved.service" manually'
	fi
}
