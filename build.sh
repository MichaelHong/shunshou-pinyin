#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
src="$PWD/Sources"
resources="$PWD/Resources"
output="${1:-$PWD/build}"
mkdir -p "$output"
output="$(cd "$output" && pwd)"
trial="$output/顺手拼音.app"
input="$trial/Contents/Resources/ShunshouInput.app"
build_dir="$(mktemp -d "${TMPDIR:-/tmp}/shunshou-build.XXXXXX")"
trap 'rm -rf "$build_dir"' EXIT
for bundle in "$trial" "$input"; do
    mkdir -p "$bundle/Contents/"{MacOS,Resources}
    cp "$resources/pinyin_simp.dict.yaml" "$resources/extended_phrases.tsv" "$resources/ecommerce_phrases.tsv" \
        "$resources/"PinyinLexicon-*.txt "$resources/"WanxiangLexicon-*.txt "$bundle/Contents/Resources/"
done
xcrun swift "$resources/MakeIcons.swift" "$trial/Contents/Resources" "$input/Contents/Resources" "$build_dir"
cp "$resources/Trial.plist" "$trial/Contents/Info.plist"
cp "$resources/InputMethod.plist" "$input/Contents/Info.plist"
plutil -lint "$trial/Contents/Info.plist" "$input/Contents/Info.plist"
cat <<'MESSAGE'
Building the macOS trial app and input method
MESSAGE
common=("$src/Store.swift" "$src/Diagnostics.swift" "$src/PhraseEntry.swift" "$src/Engine.swift" "$src/Keyboard.swift" "$src/CandidateRow.swift"
        "$src/ReleaseUpdates.swift" "$src/UpdateDownload.swift" "$src/UpdateController.swift")
for arch in ${SHUNSHOU_ARCHS:-arm64 x86_64}; do
    xcrun swiftc -O -swift-version 5 -target "$arch-apple-macos13.0" -module-name ShunshouTrial \
        "${common[@]}" "$src/Trial.swift" "$src/PhraseEditor.swift" "$src/Installer.swift" -o "$build_dir/Trial-$arch" &
    trial_pid=$!
    xcrun swiftc -O -swift-version 5 -target "$arch-apple-macos13.0" -module-name ShunshouInput \
        "${common[@]}" "$src/InputMethod.swift" -o "$build_dir/Input-$arch" &
    input_pid=$!
    status=0
    wait "$trial_pid" || status=$?
    wait "$input_pid" || status=$?
    if [ "$status" -ne 0 ]; then exit "$status"; fi
done
xcrun lipo -create "$build_dir"/Trial-* -output "$trial/Contents/MacOS/ShunshouTrial"
xcrun lipo -create "$build_dir"/Input-* -output "$input/Contents/MacOS/ShunshouInput"
codesign --force --sign - "$input"
codesign --force --sign - "$trial"
codesign --verify --deep --strict "$trial"
echo "$trial"
