#!/bin/sh
set -eux

compiler=$1
make_cmd=make
platform_args=
uname_s=$(uname -s)

case "$uname_s" in
	Darwin)
		if [ "$compiler" = gcc ]; then
			for candidate in "$(brew --prefix gcc)"/bin/gcc-[0-9]*; do
				[ -x "$candidate" ] && CC=$candidate
			done
		else
			CC=$(command -v clang)
		fi
		if ! printf 'int main(void) { return 0; }\n' | "$CC" -x c - -fsanitize=address -o /tmp/bfg-asan-test; then
			echo "$CC does not support the required AddressSanitizer runtime" >&2
			exit 1
		fi
		if ! printf 'int main(void) { return 0; }\n' | "$CC" -x c - -fsanitize=undefined -o /tmp/bfg-ubsan-test; then
			echo "$CC does not support the required UndefinedBehaviorSanitizer runtime" >&2
			exit 1
		fi
		rm -f /tmp/bfg-asan-test /tmp/bfg-ubsan-test
		export LIBTOOLIZE=glibtoolize
		platform_args="--disable-knc --disable-kncasic --disable-titan --disable-bfsb --disable-jingtian --disable-metabank --disable-minion"
		;;
	FreeBSD)
		if [ "$compiler" = gcc ]; then
			for candidate in /usr/local/bin/gcc[0-9]*; do
				case "$(basename "$candidate")" in
					gcc[0-9]|gcc[0-9][0-9])
						[ -x "$candidate" ] && CC=$candidate
						;;
				esac
			done
		else
			CC=$(command -v clang)
		fi
		export CPPFLAGS="-isystem /usr/local/include ${CPPFLAGS:-}"
		make_cmd=gmake
		platform_args="--disable-knc --disable-kncasic --disable-titan --disable-bfsb --disable-jingtian --disable-metabank --disable-minion"
		;;
	*)
		CC=$(command -v "$compiler")
		if [ ! -r /usr/include/linux/spi/spidev.h ]; then
			platform_args="$platform_args --disable-knc --disable-kncasic --disable-titan --disable-bfsb --disable-jingtian --disable-minion"
		fi
		if [ ! -r /usr/include/linux/i2c-dev.h ]; then
			platform_args="$platform_args --disable-knc --disable-metabank"
		elif [ -r /usr/include/i2c/smbus.h ]; then
			cat >/tmp/bfg-i2c-test.c <<'EOF'
#include <i2c/smbus.h>
int main(void)
{
	return i2c_smbus_read_word_data(-1, 0);
}
EOF
			if ! "$CC" /tmp/bfg-i2c-test.c -li2c -o /tmp/bfg-i2c-test; then
				platform_args="$platform_args --disable-knc"
			fi
		elif ! grep -q i2c_smbus_read_word_data /usr/include/linux/i2c-dev.h; then
			platform_args="$platform_args --disable-knc"
		fi
		;;
esac

if [ "$uname_s" != Linux ]; then
	platform_args="$platform_args --disable-minergate"
fi

export CC
cc_version=$("$CC" --version)
printf '%s\n' "$cc_version"

cflags="-O2 -Wall -fcommon -Werror -Wno-error=cpp"
if [ "$uname_s" = Darwin ]; then
	cflags="$cflags -Wno-error=deprecated-declarations"
fi
case "$compiler" in
	gcc)
		cflags="$cflags -Wno-error=address-of-packed-member -Wno-error=format-overflow -Wno-error=format-truncation -Wno-error=maybe-uninitialized -Wno-error=stringop-truncation -Wno-error=tautological-compare"
		if [ "$uname_s" = FreeBSD ]; then
			cflags="$cflags -Wno-error=array-bounds"
		fi
		if [ "$uname_s" = Darwin ] && [ -n "${ASAN_CFLAGS:-}" ]; then
			# GCC adds redzones to ASan-instrumented globals, but __DATA,__cfstring
			# is a fixed-record section that must remain contiguous. Keep stack and
			# heap instrumentation while disabling only global redzones.
			cflags="$cflags --param asan-globals=0"
		fi
		gcc_major=$("$CC" -dumpversion | cut -d. -f1)
		if [ "$uname_s" = Darwin ] && [ "$gcc_major" -ge 11 ]; then
			cflags="$cflags -Wno-error=stringop-overread"
		fi
		if [ "$gcc_major" -ge 12 ]; then
			cflags="$cflags -Wno-error=array-compare"
		fi
		;;
	clang)
		cflags="$cflags -Wno-error=constant-conversion -Wno-error=implicit-const-int-float-conversion -Wno-error=tautological-compare"
		clang_major=$(printf '%s\n' "$cc_version" | sed -n 's/.*clang version \([0-9][0-9]*\).*/\1/p' | head -n 1)
		if [ -n "$clang_major" ] && [ "$clang_major" -ge 12 ]; then
			cflags="$cflags -Wno-error=tautological-overlap-compare"
		fi
		if [ -n "$clang_major" ] && [ "$clang_major" -ge 13 ]; then
			cflags="$cflags -Wno-error=unused-but-set-variable"
		fi
		if [ "$uname_s" = Darwin ] && [ -n "$clang_major" ] && [ "$clang_major" -ge 21 ]; then
			# Apple Clang folds valid C VLAs with const bounds, then diagnoses its own GNU extension.
			cflags="$cflags -Wno-error=gnu-folding-constant"
		fi
		;;
esac
cflags="$cflags ${ASAN_CFLAGS:-} ${UBSAN_CFLAGS:-}"
if [ "$compiler" = clang ]; then
	# CCAN's typesafe callbacks intentionally erase callback types.
	cflags="$cflags -fno-sanitize=function"
fi

git config --global --add safe.directory "$PWD"
export BFG_CFLAGS="$cflags"
export BFG_MAKE="$make_cmd"
export BFG_DESTDIR=/tmp/bfgminer-destdir
exec sh .github/ci/build.sh --prefix=/tmp/bfgminer-install --enable-other-drivers --enable-keccak --enable-scrypt --without-system-libbase58 --enable-tool $platform_args
