#!/bin/bash
set -euo pipefail
SIDESTORE_REF=613382511840fe3a8bcbb604eeb16edee492ce8e
MINIMUXER_REF=f7799c48a95a09ec4c94a8df58b0a55e0d8bb2bb
xcodebuild -version
ls /Applications | grep -i xcode || true
brew install ldid xcbeautify
rm -rf upstream
git clone --filter=blob:none https://github.com/SideStore/SideStore.git upstream
cd upstream
git checkout "$SIDESTORE_REF"
git submodule update --init --recursive
actual="$(git -C Dependencies/minimuxer rev-parse HEAD)"
echo "minimuxer HEAD: $actual"
test "$actual" = "$MINIMUXER_REF"
git -C Dependencies/minimuxer apply --check "$GITHUB_WORKSPACE/patches/minimuxer-heartbeat.patch"
git -C Dependencies/minimuxer apply "$GITHUB_WORKSPACE/patches/minimuxer-heartbeat.patch"
grep -Fq 'holdLockdownHeartbeat(serviceName: serviceName)' Dependencies/minimuxer/DeviceGateway/idevice/IdeviceGateway.swift
grep -Fq 'lockdown heartbeat established' Dependencies/minimuxer/DeviceGateway/idevice/IdeviceGateway.swift
git -C Dependencies/minimuxer diff --stat
version="$(python3 scripts/ci/workflow.py get-marketing-version)"
python3 scripts/ci/workflow.py set-marketing-version "${version}-heartbeat"
python3 scripts/ci/workflow.py build
test -f SideStore.ipa
unzip -l SideStore.ipa | grep -Fq 'Payload/SideStore.app/SideStore'
rm -rf /tmp/ipa-check && mkdir -p /tmp/ipa-check
unzip -q SideStore.ipa 'Payload/SideStore.app/Info.plist' -d /tmp/ipa-check
bundle_id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' /tmp/ipa-check/Payload/SideStore.app/Info.plist)"
echo "CFBundleIdentifier: $bundle_id"
case "$bundle_id" in com.SideStore.SideStore*) ;; *) echo "Unexpected bundle ID" >&2; exit 1;; esac
shasum -a 256 SideStore.ipa
ls -lh SideStore.ipa
cp SideStore.ipa "$GITHUB_WORKSPACE/APP.ipa"
