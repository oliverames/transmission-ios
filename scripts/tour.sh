#!/bin/bash
# TEMPORARY: screenshots for issue 59. Removed before merging.
set -u
OUT="$RUNNER_TEMP/shots"; mkdir -p "$OUT"
xcodebuild -version
xcrun simctl list runtimes | grep iOS || xcodebuild -downloadPlatform iOS
xcrun simctl list devices available
xcrun simctl list devicetypes | grep -i "duo\|ipad" | tail
xcrun simctl ui 2>&1 | head -40
brew install transmission-cli >/dev/null 2>&1
mkdir -p "$RUNNER_TEMP/tr/dl" "$RUNNER_TEMP/web"
head -c 3000000 /dev/urandom > "$RUNNER_TEMP/tr/dl/Ubuntu 26.04.1 Server.iso"
transmission-create -o "$RUNNER_TEMP/a.torrent" -t http://localhost:1/announce "$RUNNER_TEMP/tr/dl/Ubuntu 26.04.1 Server.iso"
transmission-daemon -g "$RUNNER_TEMP/tr/cfg" -w "$RUNNER_TEMP/tr/dl" -a '127.0.0.1,::1' -T
sleep 4; transmission-remote -a "$RUNNER_TEMP/a.torrent"; transmission-remote -l
python3 - "$RUNNER_TEMP/web" <<'P'
import sys
def feed(f,t,items):
    open(f"{sys.argv[1]}/{f}","w").write(f'<?xml version="1.0"?><rss version="2.0"><channel><title>{t}</title>'+''.join(f'<item><title>{i}</title><link>http://localhost:8000/{n}.torrent</link><guid>{t}{n}</guid><pubDate>Fri, 01 Jan 2027 10:0{n}:00 GMT</pubDate></item>' for n,i in enumerate(items))+'</channel></rss>')
feed("feed.xml","Linux Distribution Releases",["Ubuntu 26.04.1 LTS Desktop (ARM64) Official Release Image","Ubuntu 26.04.1 LTS Desktop (x86-64)","Debian 13"])
feed("second.xml","Fedora Torrents",["Fedora Workstation 44 Live (aarch64)","Fedora Server 44"])
P
(cd "$RUNNER_TEMP/web" && python3 -m http.server 8000 >/dev/null 2>&1 &)
xcodebuild build -quiet -project TransmissioniOS.xcodeproj -scheme Transmission -destination 'generic/platform=iOS Simulator' -derivedDataPath "$RUNNER_TEMP/dd" ARCHS=arm64 CODE_SIGNING_ALLOWED=NO || exit 1
APP="$(ls -d "$RUNNER_TEMP"/dd/Build/Products/Debug-iphonesimulator/*.app | head -1)"
ID="$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$APP/Info.plist")"

pick() { xcrun simctl list devices available -j | jq -r --arg n "$1" '[.devices[][] | select(.name | test($n))][-1].udid // empty'; }
shot() { # device label screen [args]
  local d="$1" l="$2" s="$3"; shift 3
  xcrun simctl terminate "$d" "$ID" 2>/dev/null
  xcrun simctl launch "$d" "$ID" --ui-testing-demo "--review-screen=$s" "$@" >/dev/null
  sleep "${WAIT:-5}"
  xcrun simctl io "$d" screenshot "$OUT/$l.png" >/dev/null 2>&1
}
look() { xcrun simctl ui "$1" appearance "$2"; xcrun simctl ui "$1" content_size "$3"; sleep 2; }
BIG=accessibility-extra-extra-extra-large
prepare() { xcrun simctl bootstatus "$1" -b; xcrun simctl install "$1" "$APP"; shot "$1" warmup transfers; sleep 15; }
SCREENS="${SCREENS:-tour-page-icon tour-qr tour-move tour-page-addfeed tour-page-rule tour-page-serverform settings-network settings-bandwidth settings-servers}"
all() { # device prefix
  for s in $SCREENS; do shot "$1" "$2-$s" "$s"; done
  WAIT=8 shot "$1" "$2-player-wait" tour-player-wait
  WAIT=14 shot "$1" "$2-player-problem" tour-player-problem
  WAIT=9 shot "$1" "$2-feeds" tour-feeds
  WAIT=12 shot "$1" "$2-server" tour-server
  WAIT=12 shot "$1" "$2-server-open" tour-server-open
  WAIT=12 shot "$1" "$2-server-move" tour-server-move
  xcrun simctl spawn "$1" defaults delete "$ID" shownServer
  shot "$1" "$2-transfers" transfers
  shot "$1" "$2-open" tour-open
}
phone="$(pick '^iPhone [0-9]+( Pro)?$')"; pad="$(pick '^iPad')"; duo="$(pick 'Duo')"
echo "phone=$phone pad=$pad duo=$duo"
source scripts/tour-plan.sh
