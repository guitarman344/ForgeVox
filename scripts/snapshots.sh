#!/bin/bash
# Genera istantanee dell'interfaccia in modalità demo (senza microfono): docs/screens/*.png
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="${1:-docs/screens}"
mkdir -p "$OUT"
BIN="build/VoxForge.app/Contents/MacOS/CoachingVocale"
for s in ${SCENARIOS:-welcome comfortable phase result history karaoke karaokerun warmup warmuprun warmupdone songsempty songs songrun songreport latency metronome pronunciaempty pronuncia pronunciarec}; do
  VOXFORGE_DEMO=$s VOXFORGE_SNAPSHOT="$PWD/$OUT/$s.png" "$BIN" >/dev/null 2>&1 || true
  echo "$OUT/$s.png"
done
