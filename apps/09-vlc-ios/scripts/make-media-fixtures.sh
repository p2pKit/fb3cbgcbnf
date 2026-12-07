#!/usr/bin/env bash
# Generate deterministic, tiny, royalty-free media fixtures for VLC-iOS qualification.
#
# Everything is synthesized with ffmpeg (color bars + sine tones + drawn text), so no
# external media service is contacted and every asset is public-domain-safe.
# Output: <out-dir>/fixtures/*.{mp4,mkv,webm,srt,flac,mp3,wav} and a SHA256SUMS file.
#
# Usage: scripts/make-media-fixtures.sh [OUT_DIR]     (default: $PWD/fixtures)
set -euo pipefail

out=${1:-"$PWD/fixtures"}
mkdir -p "$out"

command -v ffmpeg >/dev/null || { echo "ffmpeg is required" >&2; exit 1; }
command -v ffprobe >/dev/null || { echo "ffprobe is required" >&2; exit 1; }

# Small, fast, deterministic: 6 s, 480p, 25 fps, static geometry, no randomness.
common_video=(-f lavfi -i "testsrc2=size=854x480:rate=25:duration=6"
              -f lavfi -i "sine=frequency=440:sample_rate=48000:duration=6")
base_opts=(-map 0:v -map 1:a -pix_fmt yuv420p -movflags +faststart -y)

echo "== H.264/AAC MP4 (VideoToolbox path) =="
ffmpeg -hide_banner -loglevel error "${common_video[@]}" \
  -c:v libx264 -profile:v high -level 4.0 -b:v 600k -g 25 \
  -c:a aac -b:a 96k -ac 2 "${base_opts[@]}" "$out/h264_aac_480p.mp4"

echo "== HEVC/AAC MP4 (VideoToolbox HEVC path) =="
ffmpeg -hide_banner -loglevel error "${common_video[@]}" \
  -c:v libx265 -preset ultrafast -tag:v hvc1 -b:v 400k \
  -c:a aac -b:a 96k -ac 2 "${base_opts[@]}" "$out/hevc_aac_480p.mp4"

echo "== VP9/Opus WebM (software avcodec path) =="
ffmpeg -hide_banner -loglevel error "${common_video[@]}" \
  -c:v libvpx-vp9 -deadline realtime -cpu-used 8 -b:v 400k \
  -c:a libopus -b:a 64k -ac 2 -y "$out/vp9_opus_webm.webm"

echo "== Multi-track Matroska: 2 audio + 2 subtitles =="
srt1="$out/track_en.srt"
srt2="$out/track_fr.srt"
cat >"$srt1" <<'SRT'
1
00:00:00,500 --> 00:00:02,500
fixture subtitle: track one

2
00:00:03,000 --> 00:00:05,500
second cue, track one
SRT
cat >"$srt2" <<'SRT'
1
00:00:00,500 --> 00:00:02,500
sous-titre de test : piste deux

2
00:00:03,000 --> 00:00:05,500
deuxieme cue, piste deux
SRT
ffmpeg -hide_banner -loglevel error \
  -f lavfi -i "testsrc2=size=854x480:rate=25:duration=6" \
  -f lavfi -i "sine=frequency=440:sample_rate=48000:duration=6" \
  -f lavfi -i "sine=frequency=880:sample_rate=48000:duration=6" \
  -i "$srt1" -i "$srt2" \
  -map 0:v -map 1:a -map 2:a -map 3:s -map 4:s \
  -c:v libx264 -profile:v main -b:v 500k -pix_fmt yuv420p \
  -c:a aac -b:a 96k -ac 2 \
  -c:s srt \
  -metadata:s:a:0 language=eng -metadata:s:a:0 title="English tone" \
  -metadata:s:a:1 language=fra -metadata:s:a:1 title="French tone" \
  -metadata:s:s:0 language=eng -metadata:s:s:0 title="English subs" \
  -metadata:s:s:1 language=fra -metadata:s:s:1 title="French subs" \
  -y "$out/multitrack.mkv"

echo "== Standalone external subtitle =="
cat >"$out/external.srt" <<'SRT'
1
00:00:00,000 --> 00:00:06,000
external subtitle fixture
SRT

echo "== Audio-only: FLAC / MP3 / WAV =="
ffmpeg -hide_banner -loglevel error -f lavfi -i "sine=frequency=440:sample_rate=48000:duration=6" \
  -c:a flac -y "$out/audio.flac"
ffmpeg -hide_banner -loglevel error -f lavfi -i "sine=frequency=440:sample_rate=48000:duration=6" \
  -c:a libmp3lame -b:a 128k -ac 2 -y "$out/audio.mp3"
ffmpeg -hide_banner -loglevel error -f lavfi -i "sine=frequency=440:sample_rate=48000:duration=6" \
  -c:a pcm_s16le -y "$out/audio.wav"

echo "== Manifest =="
(
  cd "$out"
  for f in h264_aac_480p.mp4 hevc_aac_480p.mp4 vp9_opus_webm.webm multitrack.mkv \
           external.srt track_en.srt track_fr.srt audio.flac audio.mp3 audio.wav; do
    ffprobe -v error -show_entries format=duration,size,format_name -of default=nw=1 "$f" \
      | tr '\n' ' ' | sed "s|^|$f |"
    echo
  done
) | tee "$out/fixture-report.txt"

( cd "$out" && sha256sum ./*.mp4 ./*.webm ./*.mkv ./*.srt ./*.flac ./*.mp3 ./*.wav \
    > SHA256SUMS )

# Assert the fixtures really are tiny and short, so they stay cheap to upload as artifacts.
limit_bytes=$((2 * 1024 * 1024))
for f in "$out"/*.mp4 "$out"/*.webm "$out"/*.mkv "$out"/*.flac "$out"/*.mp3 "$out"/*.wav; do
  size=$(stat -c %s "$f")
  if (( size > limit_bytes )); then
    echo "fixture too large: $f ($size bytes)" >&2
    exit 1
  fi
done

echo "fixtures written to $out"
