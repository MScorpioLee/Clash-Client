#!/bin/bash
# Device SDK for this fork. Run on macOS from a fresh client checkout.
set -euo pipefail
umask 077
die() { printf '%s\n' "$*" >&2; exit 1; }
root=$(cd "$(dirname "$0")/.." && pwd -P)
cd "$root"
patch=$root/custom/core.patch
[[ $# == 0 ]] || die "Usage: bash custom/build-sdk.sh"
[[ $(uname -s) == Darwin ]] || die "This build requires macOS and Xcode."
[[ ! -e Clash.xcframework && ! -L Clash.xcframework ]] || die "Clash.xcframework already exists. Use a fresh checkout."
[[ -s $patch ]] || die "Missing custom/core.patch"
for tool in git go xcrun python3 shasum; do
    command -v "$tool" >/dev/null || die "Missing $tool"
done
export GOWORK=off GOENV=off GOTOOLCHAIN=local GOFLAGS=-p=4
[[ $(go env GOVERSION) == go1.26.12 ]] || die "Install Go 1.26.12 and put its bin directory first on PATH."
case "$(go env GOROOT)/" in
    "$(go env GOMODCACHE)/"*) die "The iOS overlay requires a Go installation outside GOMODCACHE." ;;
esac
sysroot=$(xcrun --sdk iphoneos --show-sdk-path)

# Check the exact dependency set this patch was prepared against.
kernel=95105b805082717d14361b788312619a35249d20
adapter=9ba5c2724b68c753d57496c1036f4dfb1587e482
mobile=github.com/sagernet/gomobile/cmd
version=v0.1.13
python3 - "$kernel" "$adapter" "$mobile" "$version" <<'PY'
import json, sys
from pathlib import Path
kernel, adapter, mobile, version = sys.argv[1:]
lock = json.loads(Path("Dependencies.lock.json").read_text())
for key, repo, rev in (("kernel", "Clash", kernel), ("adapter", "Clash-Adapter", adapter)):
    if lock[key] != {"repository": "https://github.com/ProjectClash/" + repo + ".git", "revision": rev}:
        sys.exit("Unexpected dependency pin for " + key)
for tool in ("gomobile", "gobind"):
    if lock[tool] != mobile + "/" + tool + "@" + version:
        sys.exit("Unexpected dependency pin for " + tool)
PY

work=$(mktemp -d /tmp/clash-ios-sdk.XXXXXXXX)
trap 'rm -rf "$work"' EXIT
export GOBIN="$work/bin"
mkdir "$GOBIN"
export PATH="$GOBIN:$PATH"
checkout() {
    local repo=$1 revision=$2
    git init -q "$work/$repo"
    (
        cd "$work/$repo"
        git config core.abbrev 8
        git fetch --depth=1 --no-tags "https://github.com/ProjectClash/$repo.git" "$revision"
        git checkout -q --detach FETCH_HEAD
        [[ $(git rev-parse HEAD) == "$revision" ]] || die "Unexpected $repo revision"
    )
}
checkout Clash "$kernel"
checkout Clash-Adapter "$adapter"
cd "$work/Clash"
shasum -a 256 "$patch"
git apply --index --whitespace=error "$patch"
git diff --cached --check
(
    cd bind/clash
    go test -mod=readonly -tags=cmfa,with_gvisor,with_quic,no_easytier,with_low_memory \
        -count=1 -run '^Test(HomeAccess|HomeBonjour|LocalDNS)' . github.com/ProjectClash/Clash/adapter/outbound
)
for tool in gomobile gobind; do
    go install "$mobile/$tool@$version"
done
sdk=$work/Clash.xcframework
go run ./cmd/build_libbox -target apple -slices ios-device -output "$sdk"

archive=$sdk/ios-arm64/Clash.framework/Clash
[[ $(xcrun lipo -archs "$archive") == arm64 ]] || die "Expected iOS arm64"
cat > "$work/probe.swift" <<'SWIFT'
import Foundation
import Clash
func checkBindings(_ json: String) {
    var failure: NSError?
    let _: Void = ClashSetLocalDNSMode("inherit")
    let _: Bool = ClashSetHomeAccessJSON(json, &failure)
    let _: String = ClashHomeAccessStatusJSON()
    let _: String = ClashFetchHomeBonjour(json, &failure)
}
SWIFT
xcrun --sdk iphoneos swiftc -sdk "$sysroot" -target arm64-apple-ios15.0 \
    -F "$sdk/ios-arm64" -typecheck "$work/probe.swift"
xcrun --sdk iphoneos clang -isysroot "$sysroot" -target arm64-apple-ios15.0 \
    -dynamiclib -Wl,-force_load,"$archive" -lresolv -framework Foundation \
    -framework CoreFoundation -framework Security -framework SystemConfiguration -o "$work/probe.dylib"
xcrun nm -gU "$work/probe.dylib" > "$work/symbols"
for name in FetchHomeBonjour SetHomeAccessJSON HomeAccessStatusJSON SetLocalDNSMode; do
    grep -q " T _Clash${name}$" "$work/symbols" || die "Missing Clash$name"
done

cd "$root"
python3 - "$work" "$kernel" <<'PY'
import json, plistlib, shutil, sys
from pathlib import Path
work, kernel = Path(sys.argv[1]), sys.argv[2]
sdk = work / "Clash.xcframework"
slices = plistlib.loads((sdk / "Info.plist").read_bytes())["AvailableLibraries"]
if len(slices) != 1 or slices[0]["SupportedPlatform"] != "ios" or slices[0].get("SupportedPlatformVariant"):
    sys.exit("Expected a single iOS device slice")
info = json.loads((sdk / "ios-arm64/Clash.framework/Resources/ClashBuildInfo.json").read_text())
if (info["sourceRevision"] != kernel or not info["sourceDirty"] or info["debugBuild"]
        or info["internalDiagnostics"] or info["goToolchain"] != "go1.26.12"):
    sys.exit("Unexpected SDK build metadata")
src = work / "Clash-Adapter"
vendor = Path("Vendor/ClashAdapter")
swift = Path("Sources/ClashAdapter")
if vendor.exists() or vendor.is_symlink():
    def files(base):
        paths = [base / "LICENSE", *(base / swift).glob("*.swift")]
        return {p.relative_to(base): p.read_bytes() for p in paths}
    if vendor.is_symlink() or files(vendor) != files(src):
        sys.exit("Local Adapter differs from the pinned sources. Use a fresh checkout.")
else:
    shutil.copytree(src / swift, vendor / swift)
    shutil.copyfile(src / "LICENSE", vendor / "LICENSE")
# copytree refuses existing destinations and retains the framework symlinks.
shutil.copytree(sdk, "Clash.xcframework", symlinks=True)
PY
shasum -a 256 Clash.xcframework/ios-arm64/Clash.framework/Clash
printf 'iOS device SDK and ClashAdapter ready. See custom/SDK.md for the app build.\n'
