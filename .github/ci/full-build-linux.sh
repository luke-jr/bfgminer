#!/bin/sh
set -eux

compiler=$1
. /etc/os-release

case "$ID" in
	debian|ubuntu)
		if [ "${VERSION_CODENAME:-}" = bullseye ]; then
			for apt_source in /etc/apt/sources.list /etc/apt/sources.list.d/*.list /etc/apt/sources.list.d/*.sources; do
				[ ! -f "$apt_source" ] || sed -i \
					-e 's|https\{0,1\}://[^ /]*debian\.org/debian-security|http://archive.debian.org/debian-security|g' \
					-e 's|oldoldstable-security|bullseye-security|g' \
					"$apt_source"
			done
		fi
		apt-get update
		apt-get install -y --no-install-recommends \
			git build-essential autoconf automake libtool ca-certificates \
			libcurl4-gnutls-dev libjansson-dev uthash-dev pkg-config \
			libncurses-dev libudev-dev libusb-1.0-0-dev libevent-dev \
			libmicrohttpd-dev libhidapi-dev libi2c-dev yasm libsensors-dev \
			linux-libc-dev xxd "$compiler"
		if [ "$compiler" = clang ]; then
			if ! printf 'int main(void) { return 0; }\n' | clang -x c - -fsanitize=address -fsanitize=undefined -o /tmp/bfg-sanitizer-test; then
				clang_major=$(clang -dumpversion | cut -d. -f1)
				apt-get install -y --no-install-recommends "libclang-rt-$clang_major-dev"
				printf 'int main(void) { return 0; }\n' | clang -x c - -fsanitize=address -fsanitize=undefined -o /tmp/bfg-sanitizer-test
			fi
			rm -f /tmp/bfg-sanitizer-test
		fi
		;;
	almalinux|amzn|fedora|ol)
		case "$ID" in
			almalinux)
				dnf install -y dnf-plugins-core
				dnf config-manager --set-enabled crb
				dnf install -y epel-release
				;;
			ol)
				dnf install -y dnf-plugins-core
				dnf config-manager --set-enabled ol9_codeready_builder
				dnf install -y oracle-epel-release-el9
				;;
		esac
		packages="git gcc make autoconf automake libtool ca-certificates
			libcurl-devel jansson-devel uthash-devel pkgconf-pkg-config
			kernel-headers ncurses-devel systemd-devel libevent-devel
			libmicrohttpd-devel hidapi-devel yasm lm_sensors-devel
			vim-common $compiler"
		if [ "$ID" = amzn ]; then
			packages="$packages libusbx-devel"
		else
			packages="$packages libusb1-devel libi2c-devel"
		fi
		if [ "$compiler" = clang ]; then
			packages="$packages compiler-rt"
		else
			packages="$packages libasan libubsan"
		fi
		dnf install -y --allowerasing $packages
		;;
	alpine)
		apk add --no-cache \
			git build-base autoconf automake libtool ca-certificates \
			curl-dev jansson-dev uthash-dev pkgconf linux-headers \
			ncurses-dev eudev-dev libusb-dev libevent-dev \
			libmicrohttpd-dev hidapi-dev i2c-tools-dev yasm \
			lm-sensors-dev compiler-rt xxd "$compiler"
		;;
	arch)
		sanitizer_packages=
		if [ "$compiler" = clang ]; then
			sanitizer_packages=compiler-rt
		fi
		pacman -Syu --noconfirm \
			git base-devel autoconf automake libtool ca-certificates \
			curl jansson uthash pkgconf linux-api-headers ncurses \
			systemd-libs libusb libevent libmicrohttpd hidapi i2c-tools \
			yasm lm_sensors tinyxxd "$compiler" $sanitizer_packages
		;;
	gentoo)
		cat <<'EOF' >>/etc/portage/make.conf
EMERGE_DEFAULT_OPTS="$EMERGE_DEFAULT_OPTS --quiet-build y --tree --autounmask-continue y --autounmask-keep-keywords y --autounmask-keep-masks y --autounmask-license n"
FETCHCOMMAND="$FETCHCOMMAND --progress=dot:giga"
EOF
		cache_cksum()
		{
			find /var/db/repos/gentoo /var/cache/binpkgs -type f -print0 |
				sort -z |
				xargs -0 sha256sum
		}
		if [ -e /var/cache/binpkgs/gentoo-repo.txz ]; then
			rm -rf /var/db/repos/gentoo
			tar -C /var/db/repos -xpf /var/cache/binpkgs/gentoo-repo.txz
			rm /var/cache/binpkgs/gentoo-repo.txz
			cache_cksum >/tmp/initial-pkg-cache.cksum
			emerge --sync --quiet || true
		else
			emerge --sync --quiet
		fi
		emerge --oneshot --noreplace --usepkg --buildpkg sec-keys/openpgp-keys-gentoo-release
		getuto
		cat /etc/portage/make.conf
		emerge -vuDkg1 @world
		packages="dev-vcs/git dev-build/autoconf dev-build/automake
			dev-build/libtool net-misc/curl dev-libs/jansson
			dev-libs/uthash virtual/pkgconfig sys-kernel/linux-headers
			sys-libs/ncurses virtual/libudev virtual/libusb
			dev-libs/libevent net-libs/libmicrohttpd dev-libs/hidapi
			sys-apps/i2c-tools dev-lang/yasm sys-apps/lm-sensors
			dev-util/xxd app-portage/gentoolkit"
		if [ "$compiler" = clang ]; then
			packages="$packages llvm-core/clang"
		fi
		if [ "$compiler" = clang ]; then
			USE="compiler-rt sanitize" emerge -vuDkg1 --noreplace --jobs="$(nproc)" --buildpkg $packages
		else
			emerge -vuDkg1 --noreplace --jobs="$(nproc)" --buildpkg $packages
		fi
		set +eux
		. /etc/profile
		set -eux
		save_cache=1
		if [ -e /tmp/initial-pkg-cache.cksum ]; then
			cache_cksum >/tmp/final-pkg-cache.cksum
			if cmp -s /tmp/initial-pkg-cache.cksum /tmp/final-pkg-cache.cksum; then
				save_cache=0
			fi
		fi
		if [ "$save_cache" -eq 1 ]; then
			(
				cd /var/db/repos
				tar --sort=name -cpJf /var/cache/binpkgs/gentoo-repo.txz gentoo
			)
			touch /output/SAVE_CACHE
			eclean -t 2w packages --changed-deps
		fi
		;;
	*)
		echo "Unsupported Linux distribution: $ID" >&2
		exit 1
		;;
esac

if [ "$compiler" != clang ] && ls /lib/ld-musl-*.so.1 >/dev/null 2>&1; then
	ASAN_CFLAGS=
fi
export ASAN_CFLAGS ASAN_OPTIONS UBSAN_CFLAGS UBSAN_OPTIONS

exec sh .github/ci/full-build.sh "$compiler"
