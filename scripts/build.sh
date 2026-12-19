#!/bin/bash
# Builds Catapult with Xcode. Needs XcodeGen, and Config/Local.xcconfig with your developer team for signed builds.
# Usage: build.sh [--install] | build.sh --local | build.sh --test | build.sh --screenshots | build.sh --release [BUILD_SETTING=VALUE ...]
# --local needs no developer account. --release signs with Developer ID, has Apple notarize the app and writes build/Catapult.dmg, which people
# download, and build/Catapult.zip, which installed copies update from.
set -euo pipefail
cd "$(dirname "$0")/.."
root=$PWD
mkdir -p build/Catapult.iconset build/tools

# macOS remembers every copy of an app that it sees, and could then open one of these at login instead of the one in
# Applications.
forget_copies() {
	find "$root/build/xcode.noindex" "$root/build/release.noindex" -name Catapult.app -type d -prune \
		-exec /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u {} \; >/dev/null 2>&1 || true
}
# Bash 3.2 would report success after an unset variable, so the script says itself that it got to its end.
finished=
trap 'code=$?; forget_copies; [[ $code != 0 || -n $finished ]] || code=1; exit $code' EXIT

if [[ ${1:-} == --screenshots ]]; then
	xcodegen generate --quiet
	xcodebuild build -quiet -project Catapult.xcodeproj -scheme Catapult -configuration Release \
		-destination "platform=macOS,arch=arm64" -derivedDataPath build/xcode.noindex CODE_SIGNING_ALLOWED=NO
	products=build/xcode.noindex/Build/Products/Release
	swiftc -swift-version 6 -target arm64-apple-macos14.0 -I "$products" -L "$products" -lCatapultCore -o build/tools/screenshot \
		Sources/Catapult/{FooterIcons,Logo,LogoMotion,PanelView,Portal,PortalView,Shortcut,Transfer}.swift scripts/screenshot/*.swift
	build/tools/screenshot docs
	finished=1
	exit
fi

swiftc -swift-version 6 -parse-as-library -o build/tools/icon Sources/Catapult/Logo.swift scripts/icon.swift
build/tools/icon build/Catapult.iconset
iconutil -c icns build/Catapult.iconset -o build/Catapult.icns
xcodegen generate --quiet

if [[ ${1:-} == --test ]]; then
	xcodebuild test -quiet -project Catapult.xcodeproj -scheme Tests -destination "platform=macOS,arch=arm64" -derivedDataPath build/xcode.noindex
	finished=1
	exit
fi

if [[ ${1:-} == --release ]]; then
	[[ -z $(git status --porcelain) ]] || { echo "Commit your changes first: a release is built from a commit." >&2; exit 1; }
	archive=build/release.noindex/Catapult.xcarchive
	rm -rf build/release.noindex build/Catapult.{zip,dmg}
	mkdir -p build/release.noindex
	xcodebuild archive -quiet -project Catapult.xcodeproj -scheme Catapult -configuration Release \
		-destination "generic/platform=macOS" -derivedDataPath build/xcode.noindex -archivePath "$archive" \
		-allowProvisioningUpdates "${@:2}"
	for key in CatapultTeam CatapultUpdateRepository; do
		[[ -n $(/usr/libexec/PlistBuddy -c "Print :$key" "$archive/Products/Applications/Catapult.app/Contents/Info.plist") ]] ||
			{ echo "$key is empty, so this build could never update itself." >&2; exit 1; }
	done
	xcodebuild -exportArchive -archivePath "$archive" -exportOptionsPlist Config/Export/ExportOptions.plist \
		-exportPath build/release.noindex/upload -allowProvisioningUpdates
	echo "Uploaded. Waiting for Apple's check…"
	for _ in $(seq 1 60); do
		if xcodebuild -exportNotarizedApp -archivePath "$archive" -exportPath build/release.noindex/app >/dev/null 2>&1; then
			# Without resource forks: other unzip tools would turn them into extra files that break the signature.
			ditto -c -k --norsrc --keepParent build/release.noindex/app/Catapult.app build/Catapult.zip
			unzip -q build/Catapult.zip -d build/release.noindex/unzipped
			codesign --verify --deep --strict build/release.noindex/unzipped/Catapult.app ||
				{ rm build/Catapult.zip; echo "The signature does not survive unzip." >&2; exit 1; }
			# The same app in both.
			diff -r build/release.noindex/app/Catapult.app build/release.noindex/unzipped/Catapult.app >&2
			scripts/dmg/dmg.sh build/release.noindex/app/Catapult.app build/Catapult.dmg
			# macOS may notice a new copy only after the end of this script, too late to forget it.
			rm -r build/release.noindex/{app,unzipped}
			echo "Ready: build/Catapult.zip and build/Catapult.dmg"
			finished=1
			exit
		fi
		sleep 20
	done
	echo "Apple has not approved the app yet. See Xcode → Window → Organizer." >&2
	exit 1
fi

signing=(-allowProvisioningUpdates)
[[ " $* " != *" --local "* ]] || signing=(CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM=)
xcodebuild build -quiet -project Catapult.xcodeproj -scheme Catapult -configuration Release \
	-destination "platform=macOS,arch=arm64" -derivedDataPath build/xcode.noindex "${signing[@]}"
app=build/xcode.noindex/Build/Products/Release/Catapult.app
echo "Built: $app"

if [[ " $* " == *" --install "* ]]; then
	ditto "$app" /Applications/Catapult.app
	echo "Installed: /Applications/Catapult.app"
fi
finished=1
