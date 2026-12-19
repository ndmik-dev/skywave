#!/bin/sh
# Live endpoints change independently of the app. Keep this outside CI.
set -eu
cd "$(dirname "$0")/.."
./Scripts/bundle.sh
python3 - <<'PY'
import concurrent.futures
import json
import subprocess
import sys

def check(station):
    name = station["id"]
    try:
        run = subprocess.run(
            ["build/Skywave.app/Contents/MacOS/Skywave", "--play", name, "12"],
            capture_output=True, text=True, timeout=30,
        )
    except subprocess.TimeoutExpired:
        print(f"FAIL {name} timed out")
        return False
    passed = run.returncode == 0 and f"OK {name}" in run.stdout.splitlines()
    print(f"OK {name}" if passed else f"FAIL {name}\n{run.stdout}{run.stderr}", flush=True)
    return passed

with open("Sources/SkywaveKit/Resources/stations.json") as catalog:
    stations = json.load(catalog)["stations"]
with concurrent.futures.ThreadPoolExecutor(5) as pool:
    results = list(pool.map(check, stations))
print(f"{sum(results)}/{len(results)} started")
sys.exit(0 if results and all(results) else 1)
PY
