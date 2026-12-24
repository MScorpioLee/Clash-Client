#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
client=../apple/ClashClient
temp=$(mktemp -d)
trap 'rm -rf "$temp"' EXIT
swiftcheck() {
    local test=$1
    shift
    swiftc -swift-version 6 "$@" "tests/$test.swift" -o "$temp/$test"
    "$temp/$test"
}
swiftcheck LocalDNSModeChecks "$client/Shared/LocalDNSMode.swift"
for test in HomeAccessChecks DiscoveryChecks; do
    swiftcheck "$test" "$client/Shared/HomeBonjour.swift" "$client/Shared/HomeAccessPolicy.swift"
done
swiftcheck HomeBonjourPublisherChecks "$client/Shared/HomeBonjour.swift" "$client/Extension/HomeBonjourPublisher.swift"
cd relay
python3 -B -m unittest test_relay.py
