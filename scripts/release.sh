#!/bin/zsh
# Builds a Tidemark release: universal app, Developer ID signature, notarization, disk image and update feed.
#
#   scripts/release.sh           everything; nothing is uploaded except to Apple's notary service
#   scripts/release.sh --trial   without notarization and without the update key, to try the build
#
# The script never pushes and never publishes. It ends with the commands that do.
#
# It needs a "Developer ID Application" certificate, a notarytool profile and the Sparkle signing key in the keychain.
#   TIDEMARK_NOTARY_PROFILE  name of the notarytool profile  (default: tidemark)
#   TIDEMARK_KEY_ACCOUNT     account of the Sparkle key      (default: tidemark)
#   TIDEMARK_DERIVED_DATA    where Xcode builds              (default: Xcode's DerivedData/Latest-sonikupp)
#   TIDEMARK_OUTPUT          where the results go            (default: next to the build, Tidemark-Releases)
set -euo pipefail
cd "${0:A:h}/.."

trial=0
[[ "${1:-}" == "--trial" ]] && trial=1
profile=${TIDEMARK_NOTARY_PROFILE:-tidemark}
account=${TIDEMARK_KEY_ACCOUNT:-tidemark}
derived=${TIDEMARK_DERIVED_DATA:-$HOME/Library/Developer/Xcode/DerivedData/Latest-sonikupp}
output=${TIDEMARK_OUTPUT:-${derived:h}/Tidemark-Releases}
repository=https://github.com/tnalbant/tidemark
plist=Latest/Resources/Info.plist
bold() { print -P "%B==> $1%b" }
fail() { print -u2 -- "error: $1"; exit 1 }

# ---- Checks that cost nothing, before anything is built
version=$(sed -n 's/.*MARKETING_VERSION = \(.*\);/\1/p' Latest.xcodeproj/project.pbxproj | sort -u)
[[ "$version" == <->.<->(.<->|) ]] || fail "The project has no single version: $version"
notes=$(awk -v title="# Tidemark $version" '$0 == title { found = 1; next } /^# / { found = 0 } found' CHANGELOG.md)
[[ -n "${notes//[[:space:]]/}" ]] || fail "CHANGELOG.md has no section \"# Tidemark $version\""
! git rev-parse -q --verify "refs/tags/v$version" >/dev/null || fail "The tag v$version exists already"
identity=$(security find-identity -v -p codesigning | grep "Developer ID Application" | awk '{ print $2 }' | sort -u)
[[ $(print -- "$identity" | grep -c .) == 1 ]] || fail "Expected exactly one Developer ID Application certificate"
team=$(security find-identity -v -p codesigning | grep "Developer ID Application" | sed -E 's/.*\(([A-Z0-9]{10})\)".*/\1/' | sort -u)
key=$(/usr/libexec/PlistBuddy -c "Print SUPublicEDKey" $plist 2>/dev/null || true)
tools=$derived/SourcePackages/artifacts/sparkle/Sparkle/bin
if (( ! trial )); then
	git diff --quiet HEAD || fail "There are uncommitted changes"
	[[ -n "$key" ]] || fail "$plist has no SUPublicEDKey, so installed copies could not verify the update"
	[[ -x $tools/sign_update ]] || fail "Sparkle's tools are missing. Build the project once"
	[[ "$($tools/generate_keys --account $account -p)" == "$key" ]] || fail "The key in the keychain does not belong to SUPublicEDKey"
	xcrun notarytool history --keychain-profile $profile >/dev/null || fail "The notarytool profile \"$profile\" does not work"
fi

# ---- Build
bold "Building Tidemark $version"
work=$output/$version
rm -rf $work.tmp && mkdir -p $work.tmp
xcodebuild -project Latest.xcodeproj -scheme Latest -configuration Release -destination 'generic/platform=macOS' \
	-derivedDataPath $derived ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO \
	CLANG_COVERAGE_MAPPING=NO CLANG_ENABLE_CODE_COVERAGE=NO DEPLOYMENT_POSTPROCESSING=YES STRIP_INSTALLED_PRODUCT=YES \
	CODE_SIGN_STYLE=Manual "CODE_SIGN_IDENTITY=Developer ID Application" DEVELOPMENT_TEAM=$team \
	clean build > $work.tmp/build.log 2>&1 || { grep -E "error:" $work.tmp/build.log | sort -u | head; fail "The build failed, see $work.tmp/build.log" }
app=$work.tmp/Tidemark.app
ditto $derived/Build/Products/Release/Tidemark.app $app
build=$(/usr/libexec/PlistBuddy -c "Print CFBundleVersion" $app/Contents/Info.plist)

# Xcode does not sign Sparkle's helpers with the Developer ID certificate, and the notary service refuses them. Inside out:
bold "Signing build $build"
framework=$app/Contents/Frameworks/Sparkle.framework
current=$framework/Versions/$(readlink $framework/Versions/Current)
for helper in $current/XPCServices/*.xpc(N) $current/Autoupdate $current/Updater.app; do
	codesign --force --sign $identity -o runtime --timestamp --preserve-metadata=entitlements $helper 2>&1 | grep -v "replacing existing" || true
done
codesign --force --sign $identity -o runtime --timestamp $framework 2>&1 | grep -v "replacing existing" || true
codesign --force --sign $identity -o runtime --timestamp --preserve-metadata=entitlements $app 2>&1 | grep -v "replacing existing" || true

# ---- Checks of the result
codesign --verify --deep --strict --all-architectures $app || fail "The signature is broken"
[[ "$(lipo -archs $app/Contents/MacOS/Tidemark)" == *x86_64*arm64* || "$(lipo -archs $app/Contents/MacOS/Tidemark)" == *arm64*x86_64* ]] || fail "The app is not universal"
[[ "$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" $app/Contents/Info.plist)" == "$version" ]] || fail "The app has another version"
find $app -type f -print0 | while IFS= read -r -d '' file; do
	if [[ "$(file -b $file)" == *Mach-O* ]]; then
		info=$(codesign -dvv $file 2>&1)
		[[ "$info" == *"TeamIdentifier=$team"* ]] || fail "Signed by someone else: ${file#$app/}"
		[[ "$info" == *flags=*runtime* ]] || fail "No hardened runtime: ${file#$app/}"
	fi
	# Paths of this Mac must not leave it. Bytes, because strings(1) does not see everything in a Mach-O file.
	! LC_ALL=C grep -a -q "$HOME/" $file || fail "Contains a path of this Mac: ${file#$app/}"
done

notarize() {
	xcrun notarytool submit $1 --keychain-profile $profile --wait > $work.tmp/notary.log 2>&1 && grep -q "status: Accepted" $work.tmp/notary.log || { tail -5 $work.tmp/notary.log; fail "The notary service refused ${1:t}" }
}

if (( ! trial )); then
	bold "Notarizing the app"
	ditto -c -k --keepParent $app $work.tmp/app.zip
	notarize $work.tmp/app.zip
	rm $work.tmp/app.zip
	xcrun stapler staple -q $app
fi

# ---- Disk image
bold "Creating the disk image"
dmg=$work.tmp/Tidemark-$version.dmg
stage=$work.tmp/stage
mkdir $stage && ditto $app $stage/Tidemark.app && ln -s /Applications $stage/Applications
hdiutil create -quiet -volname "Tidemark $version" -srcfolder $stage -fs HFS+ -format UDZO $dmg
rm -rf $stage
codesign --sign $identity --timestamp $dmg
if (( ! trial )); then
	bold "Notarizing the disk image"
	notarize $dmg
	xcrun stapler staple -q $dmg
	spctl --assess --type open --context context:primary-signature $dmg || fail "Gatekeeper refuses the disk image"
	spctl --assess --type execute $app || fail "Gatekeeper refuses the app"
fi

# ---- Update feed
if [[ -n "$key" ]]; then
	bold "Writing the update feed"
	signature=$($tools/sign_update ${TIDEMARK_KEY_FILE:+--ed-key-file} ${TIDEMARK_KEY_FILE:-} --account $account $dmg)
	minimum=$(/usr/libexec/PlistBuddy -c "Print LSMinimumSystemVersion" $app/Contents/Info.plist)
	NOTES=$notes python3 -I - $version $build $minimum "$repository/releases/download/v$version/${dmg:t}" $signature > $work.tmp/appcast.xml <<'PYTHON'
import email.utils, os, sys
version, build, minimum, url, signature = sys.argv[1:6]
notes = os.environ["NOTES"].strip().replace("]]>", "]] >")
print(f"""<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Tidemark</title>
    <item>
      <title>Tidemark {version}</title>
      <pubDate>{email.utils.formatdate(usegmt=True)}</pubDate>
      <sparkle:version>{build}</sparkle:version>
      <sparkle:shortVersionString>{version}</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>{minimum}</sparkle:minimumSystemVersion>
      <description sparkle:format="markdown"><![CDATA[{notes}]]></description>
      <enclosure url="{url}" type="application/octet-stream" {signature} />
    </item>
  </channel>
</rss>""")
PYTHON
	xmllint --noout $work.tmp/appcast.xml
fi
print -r -- "$notes" > $work.tmp/notes.md

rm -rf $work && mv $work.tmp $work
bold "Done: Tidemark $version ($build)"
print -- "$work"
shasum -a 256 $work/${dmg:t} | awk '{ print "SHA-256 " $1 }'
if (( trial )); then
	print "This was a trial. Do not publish it: it is not notarized."
else
	print "\nTo publish, one after the other:"
	print "  git push origin HEAD:main"
	print "  gh release create v$version $work/${dmg:t} $work/appcast.xml --repo ${repository#https://github.com/} --target main --title \"Tidemark $version\" --notes-file $work/notes.md"
fi
