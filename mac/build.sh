#!/bin/zsh
# Builds PC Link.app and installs it in ~/Applications.
set -e
cd "${0:A:h}"
A=build/"PC Link.app"/Contents
rm -rf build; mkdir -p "$A/MacOS" "$A/Resources"
for arch in arm64 x86_64; do
  swiftc -O -swift-version 5 -parse-as-library -target $arch-apple-macosx14.0 PCLink.swift Browser.swift -o build/PCLink-$arch &
done
wait
lipo -create build/PCLink-arm64 build/PCLink-x86_64 -output "$A/MacOS/PCLink"
cp heartbeat.ps1 ../icon/AppIcon.icns "$A/Resources/"
cat > "$A/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.pclink.mac</string>
<key>CFBundleName</key><string>PC Link</string>
<key>CFBundleExecutable</key><string>PCLink</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
</dict></plist>
P
codesign --force --sign - "build/PC Link.app"
mkdir -p ~/Applications
rm -rf ~/Applications/"PC Link.app"
cp -R "build/PC Link.app" ~/Applications/
echo "Installed ~/Applications/PC Link.app"
