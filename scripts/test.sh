#!/bin/zsh
# Runs the tests. Works with only Apple's Command Line Tools installed.
set -e
cd "${0:A:h:h}"
source scripts/env.sh
frameworks="$(xcode-select -p)/Library/Developer/Frameworks"
extra=()
if [[ -d "$frameworks/Testing.framework" ]]; then
  libraries="$(xcode-select -p)/Library/Developer/usr/lib"
  # The Command Line Tools lack the optional Foundation overlay for Testing.
  extra=(-Xswiftc -Xfrontend -Xswiftc -disable-cross-import-overlays -Xswiftc -F -Xswiftc "$frameworks" -Xlinker -rpath -Xlinker "$frameworks" -Xlinker -rpath -Xlinker "$libraries")
fi
swift test $SPM_FLAGS $extra "$@"
