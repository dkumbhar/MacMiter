#!/bin/bash
set -euo pipefail

# Check the Git index, not ignored files in a developer's working directory.
# This flags risky filenames. It is not a content or Git history secret scan.
check_paths() {
    local path failed=0
    shopt -s nocasematch
    while IFS= read -r -d '' path; do
        case "/${path}" in
            */.DS_Store|*/.build/*|*/build/*|*/DerivedData/*|*/xcuserdata/*|*.xcuserstate|*/.swiftpm/configuration/*|\
            */.env|*/.env.*|*/.netrc|*/.aws/*|*/.ssh/*|*/.codex/*|*/.agents/*|*/.bob/*|\
            *.p12|*.p8|*.pem|*.key|*.cer|*.mobileprovision|*.provisionprofile|*.keychain|*.keychain-db|\
            *.app|*.app/*|*.dmg|*.pkg|*.xcarchive/*|*.xcresult/*|*.framework/*|*.xcframework/*|*.dylib|*.a|\
            */clipboard-history.json|*/clipboard-history.json.*|*/settings-import-recovery.json)
                printf 'Public source must not include: %q\n' "$path" >&2
                failed=1
                ;;
        esac
    done
    return "$failed"
}

git ls-files --cached --full-name -z | check_paths
