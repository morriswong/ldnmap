#!/bin/zsh
# A picture of one screen at every level of parking data, from most to least. Hampstead alone is the best case: only
# Camden and Hackney have their bays mapped.
# Usage: tools/data_levels.sh <simulator id> <folder for the pictures> [UI_PREVIEW screen, default look] [light or dark]
# The app must be installed already. Spots come from the data, so if it changes, check each is still what its name says.
U=$1 D=$2 SCREEN=${3:-look} LOOK=${4:-light}; mkdir -p $D
while IFS='|' read name at time; do
  SIMCTL_CHILD_UI_PREVIEW=$SCREEN SIMCTL_CHILD_UI_PREVIEW_AT=$at SIMCTL_CHILD_UI_PREVIEW_TIME=$time SIMCTL_CHILD_UI_PREVIEW_LOOK=$LOOK \
    xcrun simctl launch --terminate-running-process $U com.chw.FreePark >/dev/null </dev/null || exit 1
  sleep 6; xcrun simctl io $U screenshot --type=jpeg $D/$name.jpg >/dev/null 2>&1 </dev/null
done <<'SPOTS'
01-bays-camden-permit|51.54603,-0.18273|1,660
02-bays-camden-gap|51.5563,-0.1776|1,660
03-bays-hackney-paid|51.54571,-0.06973|1,660
04-bays-hackney-single-yellow|51.53042,-0.08446|1,660
05-bays-hackney-double-yellow|51.57192,-0.07683|1,660
06-zone-westminster|51.51505,-0.16898|1,660
07-zone-hammersmith|51.49583,-0.20941|1,660
08-zone-newham-free-by-double-yellow|51.5353,0.05536|0,660
09-zone-richmond-event-days|51.45505,-0.32793|1,660
10-red-route-lambeth|51.44053,-0.10878|1,660
11-hours-unread-barking|51.55944,0.14699|1,660
12-no-parking-greenwich|51.49374,0.06171|1,660
13-no-zone-known-sutton|51.34613,-0.18272|1,660
14-zones-missing-hounslow|51.46358,-0.37726|1,660
15-no-zone-map-barnet|51.56743,-0.19732|1,660
16-outside-london-watford|51.6632,-0.3960|1,660
SPOTS
