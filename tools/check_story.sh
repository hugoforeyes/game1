#!/usr/bin/env bash
# No server, account, or generated run required. Each scene gets fresh autoloads.
set -eu
source_path=""
if [ "$#" -gt 0 ]; then
  if [ "$#" -ne 2 ] || [ "$1" != "--replay" ] || [ ! -e "$2" ]; then
    echo "Usage: $0 [--replay FLOW.json|SCENEBUILDER_RUN_DIR]" >&2
    exit 2
  fi
  case "$2" in
    /*) source_path="$2" ;;
    *) source_path="$PWD/$2" ;;
  esac
fi
cd "$(dirname "$0")/.."
godot="${GODOT_BIN:-godot}"
if ! command -v "$godot" >/dev/null && [ -z "${GODOT_BIN:-}" ] && [ -x /Applications/Godot.app/Contents/MacOS/Godot ]; then
  godot=/Applications/Godot.app/Contents/MacOS/Godot
fi
if ! command -v "$godot" >/dev/null; then
  echo "Set GODOT_BIN to the Godot 4.6 executable." >&2
  exit 2
fi
logs="$(mktemp -d "${TMPDIR:-/tmp}/story-qa.XXXXXXXX")"
failures=0
check_scene() {
  local scene="$1" seconds="${2:-15}" output="$logs/${1##*/}${4:-}.txt"
  if "$godot" --headless --path . --log-file "$output.godot" \
        res://scenes/dev/StrictSceneTestRunner.tscn -- "res://$scene.tscn" "$seconds" "${@:3}" >"$output" 2>&1 \
      && ! grep -Eq 'SCRIPT ERROR|Assertion failed|\[StrictSceneTestRunner\]|\] FAIL' "$output"; then
    if [ "$scene" = tools/StoryReplay ]; then
      grep -F '[StoryReplay]' "$output"
    fi
    printf 'PASS  %s\n' "$scene"
  else
    printf 'FAIL  %s (see %s)\n' "$scene" "$output" >&2
    tail -n 24 "$output" >&2
    failures=$((failures + 1))
  fi
}

if [ -n "$source_path" ]; then
  if [ -d "$source_path" ]; then
    builder="${SCENEBUILDER_DIR:-../SceneBuilder}"
    (cd "$builder" && .venv/bin/python - "$source_path" "$logs/flow.json" <<'PY'
import json
import sys
from pathlib import Path
from routes.chapter_intro import _build_run_flow

Path(sys.argv[2]).write_text(json.dumps(_build_run_flow(Path(sys.argv[1]))), encoding="utf-8")
PY
    )
    source_path="$logs/flow.json"
  fi
  check_scene tools/StoryReplay 30 "$source_path" first
  check_scene tools/StoryReplay 30 "$source_path" last
else
  check_scene tools/StoryContinuityTest
  check_scene tools/QuestJournalRuntimeTest
  check_scene tools/QuestJournalUiPreview
  check_scene tools/QuestCollectReachAdvanceTest
  check_scene tools/NpcGrantCollectObjectiveTest
  check_scene tools/QuestCompassPreview
  check_scene tools/InventoryOwnedOnlyRuntimeTest
  check_scene tools/ActorStateOutcomeTest
  check_scene tools/NotificationQueueTest
  check_scene scenes/dev/DefeatOrderSmoke
  check_scene tools/ZoneScenarioQATest 90
fi
if [ "$failures" -gt 0 ]; then
  echo "$failures scene(s) failed." >&2
  exit 1
fi
echo "All story checks passed."
rm -f "$logs"/*.txt "$logs"/*.godot "$logs/flow.json"
rmdir "$logs"
