#!/bin/zsh
# Runs the phone app's test on a real iPhone and keeps pictures of its screen.
#
#   scripts/phone-test.sh <device id> <folder for pictures> [profile|debug]
#
# Ids: xcrun devicectl list devices. The phone has to be unlocked.
# The test connects over SSH to this Mac: an sshd of its own that takes only a
# key made for this run, only from the network both are on, and ends with it.
# The first time, the phone asks if Somme may use that network: tap Allow.
#
# PARTS picks what runs: walk, account (after walk), and away, which puts the
# app behind another one for 45 s and 4 minutes while a command runs.
# keep, and again after it, need a Linux server that holds terminals: that one
# runs in Docker (keep-test.sh), so they go without the other parts. pages (a
# server's files), saved (notes, secrets, activity, settings) and speed (large
# files and long terminals, which prints numbers) use it too.
#
# APP names a test app that is built already, to run other parts of it.
# ONLY picks steps inside pages and saved by words in their names, with commas.
#
# Signing in is tested too when TURSODB names Turso's own `tursodb` (from
# github.com/tursodatabase/turso/releases, the version in Cargo.lock): it
# holds a made-up account, and phone-test-cloud.py stands in for GitHub.
set -eu -o pipefail
cd "$(dirname "$0")/.."
device=$1 shots=$2 mode=${3:-profile}
mkdir -p "$shots"
work=$(mktemp -d)
sshd_pid= app_pid= db_pid= cloud_pid= box=
trap '[[ -z $box ]] || docker kill $box >/dev/null; for pid in $sshd_pid $app_pid $db_pid $cloud_pid; do kill $pid 2>/dev/null || true; done; rm -rf "$work"' EXIT
# Stopped from outside, it cleans up too.
trap 'exit 143' INT TERM HUP

# The address of this Mac on the network the phone is on too.
here=$(ipconfig getifaddr en0 || ipconfig getifaddr en1)

for name in hostkey client; do ssh-keygen -q -t ed25519 -N '' -C somme-phone-test -f "$work/$name"; done
port=$((20000 + RANDOM % 20000))
user=$USER
if [[ ${PARTS:-} == *(keep|pages|saved|speed)* ]]; then
  scripts/build-keep.sh >/dev/null
  box=$(scripts/keep-test.sh serve $here $port "$work/client.pub" bash) user=ada
else
/usr/sbin/sshd -D -e -f /dev/null -p $port -h "$work/hostkey" -o "ListenAddress=$here:$port" -o "AuthorizedKeysFile=$work/client.pub" \
  -o "AllowUsers=$USER@${here%.*}.0/24" -o StrictModes=no -o UsePAM=no -o PasswordAuthentication=no -o KbdInteractiveAuthentication=no -o "PidFile=$work/pid" 2>"$shots/sshd.log" &
sshd_pid=$!
fi

parts=(${=PARTS:-walk}) failed=() cloud=
if [[ -n ${TURSODB:-} ]]; then
  db="$here:$((port + 1))" cloud="http://$here:$((port + 2))"
  "$TURSODB" "$work/account.db" --sync-server "$db" >"$shots/tursodb.log" 2>&1 &
  db_pid=$!
  python3 scripts/phone-test-cloud.py $here $((port + 2)) "http://$db" https://somme-cloud.fly.dev 2>"$shots/cloud.log" &
  cloud_pid=$!
  [[ -n ${PARTS:-} ]] || parts+=(account)
fi

cd app
app=${APP:-build/ios/iphoneos/Runner.app}
[[ -n ${APP:-} ]] || flutter build ios --$mode -t integration_test/phone_test.dart | tail -3
for i in {1..60}; do
  xcrun devicectl device info lockState --device "$device" 2>/dev/null | grep -q 'passcodeRequired: false' && break
  [[ $i == 1 ]] && echo "Waiting for the phone to be unlocked"
  sleep 2
done
xcrun devicectl device install app --device "$device" "$app" | tail -2 || { sleep 5; xcrun devicectl device install app --device "$device" "$app" | tail -2; }
# The app's lines come through a pipe with a name, so its end can be told.
mkfifo "$work/lines"
again=
while (( $#parts )); do
  part=$parts[1]
  given="{\"PHONE_TEST_PART\":\"$part\",${ONLY:+\"PHONE_TEST_ONLY\":\"$ONLY\",}\"SSH_HOST\":\"$here\",\"SSH_PORT\":\"$port\",\"SSH_USER\":\"$user\",\"SSH_KEY\":\"$(base64 <"$work/client" | tr -d '\n')\",\"BEAT_FILE\":\"$work/beat\"${cloud:+,\"SOMME_CLOUD_URL\":\"$cloud\"}}"
  xcrun devicectl device process launch --terminate-existing --console --environment-variables "$given" --device "$device" app.somme.phone >"$work/lines" 2>&1 &
  app_pid=$!
  while IFS= read -r line; do
    print -r -- "$line"
    if [[ $line == *'SHOT '* ]]; then
      name=${${line##*SHOT }%%[^a-z0-9-]*}
      xcrun devicectl device capture screenshot --device "$device" --destination "$shots/$name.png" >/dev/null 2>&1 || echo "no picture of $name"
    fi
    if [[ $line == *'AWAY '* ]]; then
      # Another app comes in front, and Somme comes back after that long.
      away=${${line##*AWAY }%%[^0-9]*}
      xcrun devicectl device process launch --device "$device" com.apple.Preferences >/dev/null
      left=$(date +%s)
      sleep $away
      [[ -n $box ]] || echo "away for $away s: the command went on for $(($(tail -1 "$work/beat") - left)) s"
      xcrun devicectl device process launch --device "$device" app.somme.phone >/dev/null
    fi
    case $line in
      *'s CUT'*) docker exec $box pkill -f 'sshd-session: ada' || echo "nothing to cut" ;;
      *'s FREEZE '*) (docker pause $box; sleep ${${line##*FREEZE }%%[^0-9]*}; docker unpause $box) >/dev/null & ;;
      *'s LEFT'*) echo "left on the server: $(docker exec $box ps -u ada -o args= | tr '\n' ';')" ;;
    esac
    [[ $line == *'PHONE '*'s DONE'* ]] && break
  done <"$work/lines" | tee "$shots/$part.log" || true
  kill $app_pid 2>/dev/null || true
  wait $app_pid 2>/dev/null || true
  # No end at all means the link to the phone broke: once more, from the start.
  if [[ $again != $part ]] && ! grep -q "PHONE .*s DONE" "$shots/$part.log"; then
    echo "The link to the phone broke, so $part starts again"
    again=$part
    sleep 5
    continue
  fi
  grep -q PASSED "$shots/$part.log" || failed+=($part)
  shift parts
done
[[ -z $failed ]] || { echo "failed: $failed"; exit 1; }
