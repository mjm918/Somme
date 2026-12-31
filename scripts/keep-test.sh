#!/usr/bin/env bash
# Tests the program that keeps terminals going on a Linux server, against a
# real sshd in Docker, and takes the server away again. Build the program
# first: scripts/build-keep.sh.
#
#   scripts/keep-test.sh [bash|zsh|sh]      the login shell of the user there
#   scripts/keep-test.sh serve <address> <port> <public key file> [shell]
#                                           only starts it, and prints its name
set -euo pipefail
cd "$(dirname "$0")/.."
image=somme-keep-test:2
docker image inspect $image >/dev/null 2>&1 || docker build -q -t $image - >/dev/null <<'D'
FROM debian:13-slim
RUN apt-get update && apt-get install -y --no-install-recommends openssh-server zsh procps git sudo && rm -rf /var/lib/apt/lists/* && mkdir -p /run/sshd \
 && useradd -m -s /bin/bash -G sudo ada && echo ada:lovelace | chpasswd && install -d -m 700 -o ada -g ada /home/ada/.ssh && echo 'Welcome to the test server.' >/etc/motd
CMD ["/usr/sbin/sshd", "-D", "-e"]
D
serve() { # address port key shell
  name=$(docker run -d --rm --init -p "$1:$2:22" $image /usr/sbin/sshd -D -e ${SSHD_MORE:-})
  docker exec -i "$name" sh -c "cat >/home/ada/.ssh/authorized_keys && chown ada /home/ada/.ssh/authorized_keys && chmod 600 /home/ada/.ssh/authorized_keys && usermod -s /bin/$4 ada >/dev/null" <"$3"
  echo "$name"
}
if [[ ${1:-} == serve ]]; then
  serve "$2" "$3" "$4" "${5:-bash}"
  exit
fi
work=$(mktemp -d)
name=
trap '[[ -z $name ]] || docker kill "$name" >/dev/null; rm -rf "$work"' EXIT
ssh-keygen -q -t ed25519 -N '' -C somme-keep-test -f "$work/key"
port=$((20000 + RANDOM % 20000))
# It makes new keys all the time, so a big file meets that on its way.
name=$(SSHD_MORE='-o RekeyLimit=4M' serve 127.0.0.1 $port "$work/key.pub" "${1:-bash}")
for _ in {1..50}; do nc -z 127.0.0.1 $port && break; sleep 0.1; done
SOMME_KEEP_TEST_SHELL=${1:-bash} SOMME_KEEP_TEST_SERVER=127.0.0.1:$port SOMME_KEEP_TEST_KEY="$work/key" \
  cargo test -q -p somme-infrastructure --test keep_e2e -- --ignored --nocapture --test-threads=1
