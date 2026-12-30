#!/bin/zsh
# Builds the Windows installer on a Mac (or Linux): needs Swift 6.4 with its WebAssembly SDK, Node, curl and unzip.
#   windows/package.sh            everything
#   windows/package.sh app        only the packaging (core.wasm and bundle are there already)
# SWIFT and SDK may name another swift and SDK; TOOLS a folder where electron-builder is installed.
set -e
cd "${0:A:h}"
SWIFT=${SWIFT:-swift}; SDK=${SDK:-swift-6.4.4-RELEASE_wasm}; TOOLS=${TOOLS:-$PWD/build/tools}
if [[ $1 != app ]]; then
  (cd .. && RIA_WASM=1 ${=SWIFT} build -c release --product cbwasm --swift-sdk $SDK --scratch-path .build/wasm)
  cp "$(cd ..; find "$PWD/.build/wasm" -name cbwasm.wasm | head -1)" app/core.wasm
fi
get() {   # url sha256 folder: downloads and unpacks, checked
  mkdir -p build/dl; local f=build/dl/${1:t}
  [[ -f $f ]] || curl -fL -o $f $1
  [[ "$(shasum -a 256 $f | cut -c1-64)" == $2 ]] || { echo "$f is not the expected file"; rm $f; exit 1 }
  rm -rf build/x; mkdir -p build/x; unzip -q $f -d build/x
}
if [[ ! -f bundle/stockfish/stockfish.exe ]]; then
  get https://github.com/official-stockfish/Stockfish/releases/download/sf_19/stockfish-windows-x86-64-universal.zip 3c8bf1f9ea66a09350a40df4f632288285ac206d99f33ab5842c408fc30b48a7
  mkdir -p bundle/stockfish; mv build/x/stockfish/*.exe bundle/stockfish/stockfish.exe; mv build/x/stockfish/Copying.txt bundle/stockfish/
fi
if [[ ! -f bundle/ffmpeg/ffmpeg.exe ]]; then   # the "latest" build changes every day, so its checksum comes from the same release
  B=https://github.com/BtbN/FFmpeg-Builds/releases/download/latest F=ffmpeg-n8.1-latest-win64-lgpl-shared-8.1.zip
  get $B/$F $(curl -fsSL $B/checksums.sha256 | grep " $F" | cut -c1-64)
  mkdir -p bundle/ffmpeg; mv build/x/*/bin/{ffmpeg.exe,*.dll} build/x/*/LICENSE.txt bundle/ffmpeg/
fi
sips -s format png -z 512 512 ../Resources/AppIcon.icns --out bundle/icon.png >/dev/null
[[ -x $TOOLS/node_modules/.bin/electron-builder ]] || npm install --prefix $TOOLS electron-builder@26 electron@45
$TOOLS/node_modules/.bin/electron-builder --projectDir app --config ../builder.json --win --x64 --publish never
ls -la build/out/*.exe
