#!/bin/bash
set -euo pipefail
mkdir -p Vendor build
curl -fsSL --retry 3 'https://github.com/ggml-org/llama.cpp/releases/download/b13418/llama-b13418-xcframework.zip' -o build/llama.zip
echo '212ea52b2167d2672782ca25c163dba1bc75c3a8772a7e8a808893e0496153db  build/llama.zip' | shasum -a 256 -c -
unzip -oq build/llama.zip 'build-apple/llama.xcframework/*' -d build/vendor
ditto build/vendor/build-apple/llama.xcframework Vendor/llama.xcframework
test -s Vendor/llama.xcframework/ios-arm64/llama.framework/llama
