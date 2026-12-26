#!/usr/bin/env bash
# Boot a simulator, install the Debug simulator build and photograph every screen into
# build/screenshots: one launch walks through them all (App/DemoGallery.swift), a few states need
# their own launch. Usage: SHOTS=<regex> tools/screenshots.sh <sim-udid> <Assiette.app>
set -euo pipefail
SIM="$1"; APP="$2"; OUT=build/screenshots; BID=app.assiette.ios
mkdir -p "$OUT"
xcrun simctl boot "$SIM" 2>/dev/null || true
xcrun simctl bootstatus "$SIM" -b
xcrun simctl ui "$SIM" appearance dark || true
xcrun simctl status_bar "$SIM" override --time 9:41 --batteryState charged --batteryLevel 100 --cellularBars 4 --wifiBars 3 || true
xcrun simctl spawn "$SIM" defaults write com.apple.keyboard.preferences DidShowContinuousPathIntroduction -bool true || true
xcrun simctl install "$SIM" "$APP"
FR=(-AppleLanguages "(fr)" -AppleLocale fr_FR)
picture() { xcrun simctl io "$SIM" screenshot --type=png "$OUT/$1.png" >/dev/null 2>&1; }

DOCS="$(xcrun simctl get_app_container "$SIM" "$BID" data)/Documents"
mkdir -p "$DOCS"; rm -f "$DOCS/shown.txt"
xcrun simctl launch "$SIM" "$BID" "${FR[@]}" -demo -gallery "${SHOTS:-.}" >/dev/null
last=""; SECONDS=0; idle=0
while :; do
  name="$(cat "$DOCS/shown.txt" 2>/dev/null || true)"
  if [[ -n "$name" && "$name" != "$last" ]]; then
    [[ "$name" == done ]] && break
    picture "$name"
    printf %s "$name" > "$DOCS/next.tmp"; mv "$DOCS/next.tmp" "$DOCS/next.txt"
    last="$name"; idle=0; echo "captured $name (${SECONDS}s)"
  else
    sleep 0.15; idle=$((idle + 1))
    if (( idle > 1200 )); then echo "gallery stuck after '$last'"; picture zz-stuck; exit 1; fi
  fi
done

shot() { # name, args...
  local name="$1"; shift
  [[ "$name" =~ ${SHOTS:-.} ]] || return 0
  xcrun simctl terminate "$SIM" "$BID" 2>/dev/null || true
  xcrun simctl launch "$SIM" "$BID" "${FR[@]}" -demo "$@" >/dev/null
  sleep "${WAIT:-10}"
  # A slow machine is still black after the wait: such a picture is tiny.
  local try
  for try in 1 2 3 4 5 6 7 8 9 10; do
    picture "$name"
    if (( $(wc -c < "$OUT/$name.png") > 100000 )); then echo "captured $name (try $try)"; return 0; fi
    sleep 6
  done
  echo "BLACK $name"
}
shot 11-mise-a-jour -startTab progress -updateBanner
WAIT=16 shot 29-widget -startTab progress -showWidget
shot 34-speciale-journal -startTab today -specialDay
shot 34-speciale-menu -startTab today -startSheet more -specialDay
shot 34-speciale-semaine -startTab progress -startTool week -specialDay
shot 34-speciale-accueil -startTab progress -specialDay
# Last: removes today's weigh-in and meals from the demo data.
shot 35-matin -startTab progress -morning
# Not a picture: a real first launch, without demo data.
if [[ 00-premier-lancement =~ ${SHOTS:-.} ]]; then
  xcrun simctl uninstall "$SIM" "$BID"
  xcrun simctl install "$SIM" "$APP"
  xcrun simctl launch "$SIM" "$BID" >/dev/null; sleep 8
  tools/check_balance_start.sh "$SIM"
fi
ls "$OUT" | wc -l
