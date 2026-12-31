#!/usr/bin/env bash
# Builds somme-keep, the small program Somme puts on Linux servers to keep
# terminals going, for both kinds of server. It needs nothing of the server's
# system. The app then carries both: crates/somme-infrastructure/build.rs takes
# them from target/keep-linux. An app built without them opens terminals that end
# with their connection.
set -euo pipefail
cd "$(dirname "$0")/.."
target=${CARGO_TARGET_DIR:-target}
mkdir -p "$target/keep-linux"
for arch in x86_64 aarch64; do
  triple=$arch-unknown-linux-musl
  rustup target list --installed | grep -qx "$triple" || rustup target add "$triple"
  # Rust's own linker and C library, so any computer can build it.
  flags="CARGO_TARGET_$(echo "$triple" | tr 'a-z-' 'A-Z_')_RUSTFLAGS"
  env "$flags=-Clinker=rust-lld -Clinker-flavor=ld.lld -Clink-self-contained=yes -Ctarget-feature=+crt-static" \
    cargo build --quiet --locked -p somme-keep --profile keep --target "$triple"
  cp "$target/$triple/keep/somme-keep" "$target/keep-linux/$arch.new"
  # Left as it is when nothing changed, so the app is not built again.
  if cmp -s "$target/keep-linux/$arch.new" "$target/keep-linux/$arch"; then rm "$target/keep-linux/$arch.new"; else mv "$target/keep-linux/$arch.new" "$target/keep-linux/$arch"; fi
done
ls -l "$target/keep-linux"
