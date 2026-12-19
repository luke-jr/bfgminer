#!/bin/sh
set -eux

make_cmd=${BFG_MAKE:-make}
run_tests=${BFG_RUN_TESTS:-1}
run_install=${BFG_RUN_INSTALL:-1}
uname_s=$(uname -s)

if [ "$uname_s" = Linux ] && [ -n "${ASAN_CFLAGS:-}" ]; then
	ASAN_OPTIONS="${ASAN_OPTIONS:+$ASAN_OPTIONS:}detect_leaks=1:fast_unwind_on_malloc=0:allow_addr2line=1:external_symbolizer_path=/usr/bin/addr2line"
	LSAN_OPTIONS="suppressions=$PWD/.github/ci/lsan.supp:print_suppressions=1"
	export ASAN_OPTIONS LSAN_OPTIONS
fi

NOSUBMODULES=1 ./autogen.sh
./configure "$@"
"$make_cmd" -j32 CFLAGS="${BFG_CFLAGS:-}"
if [ "$run_tests" -eq 1 ]; then
	if [ "$uname_s" = Darwin ]; then
		# Bundled dylibs use the installation prefix as their install name, but
		# the test suite runs before they are installed.
		DYLD_LIBRARY_PATH="$PWD/libbase58/.libs:$PWD/libblkmaker/.libs${DYLD_LIBRARY_PATH:+:$DYLD_LIBRARY_PATH}"
		export DYLD_LIBRARY_PATH
	fi
	"$make_cmd" check VERBOSE=1 CFLAGS="${BFG_CFLAGS:-}"
fi
if [ "$run_install" -eq 1 ]; then
	if [ -n "${BFG_DESTDIR:-}" ]; then
		"$make_cmd" DESTDIR="$BFG_DESTDIR" CFLAGS="${BFG_CFLAGS:-}" install
	else
		"$make_cmd" CFLAGS="${BFG_CFLAGS:-}" install
	fi
fi
