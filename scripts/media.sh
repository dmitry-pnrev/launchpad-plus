#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/.."
input=${1:?Path to demo screenshots}
case ${2:?Expected en or ru} in
    en) output=docs ;;
    ru) output=docs/ru ;;
    *) exit 2 ;;
esac
mkdir -p "$output"
for screen in grid folder tab search organize; do
    sips -Z 1440 "$input/$screen.jpg" --out "$output/$screen.jpg" >/dev/null
done
mkdir -p build
tmp=$(mktemp -d "$PWD/build/slides.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
i=0
for screen in grid folder tab search organize; do
    cp "$input/$screen.jpg" "$tmp/slide-$i.jpg"
    (( ++i ))
done
ffmpeg -v error -y -framerate 1/2 -i "$tmp/slide-%d.jpg" \
    -filter_complex 'scale=900:-2:flags=lanczos,split[a][b];[a]palettegen=stats_mode=full[p];[b][p]paletteuse=dither=bayer:bayer_scale=3' \
    -loop 0 -final_delay 200 "$output/demo.gif"
