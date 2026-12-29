#!/bin/zsh
set -euo pipefail

# Photographs the real panel in a named state: <scene>.png and <scene>.txt (what VoiceOver reads).
#   ./scripts/scene.sh --list                 # the scenes and what each shows
#   ./scripts/scene.sh chat permission        # those scenes, into .scratch/scenes
#   ./scripts/scene.sh -o /tmp/before all     # every scene, into a folder of your own
# TEST_RUNNER_BOLTTY_SCENE_GROUND=page puts a white page of words behind the panel, terminal a dark one, not the sunset.
# TEST_RUNNER_BOLTTY_SCENE_BACKDROP=dark wears that backdrop (standard, dark, sky, space).
# TEST_RUNNER_BOLTTY_SCENE_THEME=light wears the light theme; switch turns dark to light with the panel open.
# nightfall turns light to dark with the panel hidden, as Auto does in the evening.
# Scenes are in Tests/BolttyTests/SceneShots.swift; a new state of the panel gets one there.
# It takes the screen for about 4 s a scene. The test runner needs Screen Recording.

root=${0:a:h:h}
cd "$root"
registry="Tests/BolttyTests/SceneShots.swift"
out="${root:h:h}/.scratch/scenes"
scenes=()

list() {
  grep -Eo 'Scene\(name: "[^"]+", summary: "[^"]+"' "$registry" \
    | sed -E 's/Scene\(name: "([^"]+)", summary: "([^"]+)"/\1|\2/' \
    | awk -F'|' '{ printf "  %-16s %s\n", $1, $2 }'
}

while (( $# )); do
  case "$1" in
    --list|-l) list; exit 0 ;;
    -o) out="${2:?-o needs a folder}"; shift 2 ;;
    -h|--help) sed -n '4,12p' "$0" | sed 's|^# \{0,1\}||'; exit 0 ;;
    -*) print -u2 "unknown flag: $1"; exit 2 ;;
    *) scenes+=("$1"); shift ;;
  esac
done

(( ${#scenes} )) || { print -u2 "name a scene, or all:"; list >&2; exit 2 }
known=("${(@f)$(list | awk '{ print $1 }')}")
for s in $scenes; do
  [[ $s == all ]] || (( ${known[(I)$s]} )) || { print -u2 "no such scene: $s"; list >&2; exit 2 }
done

[[ ${scenes[1]} == all ]] && scenes=($known)
mkdir -p "$out"
out=${out:A}
for s in $scenes; do rm -f "$out/$s.png" "$out/$s.txt"; done

print "photographing: ${(j:, :)scenes} → $out"
set +e
TEST_RUNNER_BOLTTY_SCENE="${(j:,:)scenes}" TEST_RUNNER_BOLTTY_SCENE_DIR="$out" \
xcodebuild -scheme Boltty -configuration Debug -destination "platform=macOS,arch=$(uname -m)" \
  -derivedDataPath .derivedData -testLanguage en -testRegion US \
  -only-testing:BolttyTests/SceneShots test 2>&1 \
  | grep -vF "[Connection]" | grep -E "error: -\[|^[^ ]+\.swift:[0-9]+:[0-9]+: error:|crashed|Restarting after|\*\* TEST"
run_status=${pipestatus[1]}
set -e

missing=0
for s in $scenes; do
  if [[ -s "$out/$s.png" ]]; then print "  $out/$s.png"; else print -u2 "  missing: $s.png"; missing=1; fi
done
(( run_status == 0 && missing == 0 ))
