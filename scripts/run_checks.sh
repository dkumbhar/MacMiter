#!/bin/bash
# Runs the same checks as the hosted CI job, on this Mac.
#
#   ./scripts/run_checks.sh           everything CI runs
#   ./scripts/run_checks.sh --quick   skip xcodebuild test and the packaging smoke test
#
# Like CI, this uses protocol mocks only. It does NOT verify Accessibility, Screen Recording, the Dock or
# physical displays; those cases stay BLOCKED_MANUAL until run on a physical Mac (see TEST_PLAN.md).
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

QUICK=0
case "${1:-}" in
    "") ;;
    --quick) QUICK=1 ;;
    -h|--help) sed -n '2,8p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown option: $1 (use --quick or --help)" >&2; exit 2 ;;
esac

SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/macmiter-checks.XXXXXX")"
trap 'rm -rf "${SCRATCH}"' EXIT

PASSED=()
STARTED=$SECONDS

step() {
    local name="$1"; shift
    echo
    echo "==> ${name}"
    local begin=$SECONDS
    if "$@"; then
        PASSED+=("${name} ($((SECONDS - begin))s)")
    else
        echo
        echo "FAILED: ${name}" >&2
        if [ "${#PASSED[@]}" -gt 0 ]; then
            echo "Passed before the failure:" >&2
            printf '  - %s\n' "${PASSED[@]}" >&2
        fi
        exit 1
    fi
}

toolchain() {
    xcodebuild -version
    swift --version
}

xcode_tests() {
    xcodebuild test -scheme MacMiter-Package -destination 'platform=macOS' \
        -derivedDataPath "${SCRATCH}/derived" -quiet
}

package_smoke_test() {
    local output="${SCRATCH}/package"
    # Ad-hoc, in a scratch directory: never replaces build/MacMiter.app or uses your local signing identity.
    SIGN_IDENTITY=- MACMITER_BUILD_DIR="${output}" ./scripts/package_app.sh
    test -x "${output}/MacMiter.app/Contents/MacOS/MacMiterApp"
    test -f "${output}/MacMiter.app/Contents/Resources/MacMiter.icns"
}

step "Check tracked public-source files" ./scripts/check_public_tree.sh
step "Toolchain versions" toolchain
step "swift test" swift test
if [ "${QUICK}" -eq 0 ]; then
    step "xcodebuild test" xcode_tests
    step "Package smoke test (not distributed)" package_smoke_test
fi

echo
echo "All checks passed in $((SECONDS - STARTED))s:"
printf '  - %s\n' "${PASSED[@]}"
if [ "${QUICK}" -eq 1 ]; then
    echo "(--quick skipped xcodebuild test and the packaging smoke test)"
fi
