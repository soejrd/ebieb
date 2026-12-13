# Keeps every compiler cache inside .build, so nothing is written elsewhere on the Mac.
# Source this from the project folder.
export CLANG_MODULE_CACHE_PATH="$PWD/.build/modulecache"
export SWIFTPM_MODULECACHE_OVERRIDE="$PWD/.build/modulecache"
SPM_FLAGS=(--disable-sandbox --cache-path .build/spm/cache --config-path .build/spm/config --security-path .build/spm/security --manifest-cache local)
mkdir -p .build/modulecache
