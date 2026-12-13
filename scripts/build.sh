#!/bin/zsh
# Builds build/ebieb.app. Usage: [CONFIG=debug] [UNIVERSAL=1] scripts/build.sh [version]
set -e
cd "${0:A:h:h}"
source scripts/env.sh
version="${1:-1.0.0}"
config="${CONFIG:-release}"
if [[ -n "$UNIVERSAL" ]]; then
  # Apple silicon and Intel in one app. Built separately because the Command Line Tools can't do both at once.
  for arch in arm64 x86_64; do
    swift build $SPM_FLAGS -c $config --product ebieb --triple $arch-apple-macosx26.0
  done
  mkdir -p build
  lipo -create .build/{arm64,x86_64}-apple-macosx/$config/ebieb -output build/ebieb-binary
  binary=build/ebieb-binary
else
  swift build $SPM_FLAGS -c $config --product ebieb
  binary=.build/$config/ebieb
fi
app=build/ebieb.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/nl.lproj"
cp "$binary" "$app/Contents/MacOS/ebieb"
cp Resources/ebieb.icns "$app/Contents/Resources/ebieb.icns"
# Dutch as the only localisation makes macOS show the standard menus in Dutch too.
echo '"CFBundleDisplayName" = "ebieb";' > "$app/Contents/Resources/nl.lproj/InfoPlist.strings"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>nl.ebieb.app</string>
<key>CFBundleName</key><string>ebieb</string>
<key>CFBundleExecutable</key><string>ebieb</string>
<key>CFBundleIconFile</key><string>ebieb</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>CFBundleVersion</key><string>$version</string>
<key>CFBundleDevelopmentRegion</key><string>nl</string>
<key>CFBundleLocalizations</key><array><string>nl</string></array>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>LSApplicationCategoryType</key><string>public.app-category.books</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSDownloadsFolderUsageDescription</key><string>ebieb zet nieuwe e-books uit Downloads in je bibliotheek.</string>
<key>NSDocumentsFolderUsageDescription</key><string>ebieb bewaart je bibliotheek in de map Documenten.</string>
<key>NSRemovableVolumesUsageDescription</key><string>ebieb leest en bewaart boeken op je Kobo.</string>
</dict></plist>
PLIST
plutil -lint -s "$app/Contents/Info.plist"
# No paid developer account, so the signature is ad hoc. The fixed requirement is meant to let macOS
# recognise a new version as the same app, so it doesn't ask for folder access after every update.
codesign --force --sign - -r='designated => identifier "nl.ebieb.app"' "$app"
echo "Klaar: $PWD/$app"
