#!/usr/bin/env bash
# SPDX-License-Identifier: MIT OR Apache-2.0
# Explicit, networked integration check on an already provisioned worker.
set -euo pipefail
: "${NIX_LD:?Worker must supply its real glibc loader}"
: "${NIX_LD_LIBRARY_PATH:?Worker must supply its glibc runtime libraries}"
: "${SMOKE_STATE:?Supply a persistent, dedicated smoke-test directory}"
: "${SMOKE_REPOSITORY:?Supply the Rust fixture repository URL}"
: "${SMOKE_REVISION:?Supply its exact commit}"
CI_TOOL_BINARY="${CI_TOOL_BINARY:-${CCID_BIN:-}}"
: "${CI_TOOL_BINARY:?Use the checksum-verifying job adapter}"
[[ $SMOKE_STATE = /* && $SMOKE_REVISION =~ ^[0-9a-f]{40}$ ]]
test -x "$NIX_LD"
printf 'runtime loader=%s libraries=%s\n' "$NIX_LD" "$NIX_LD_LIBRARY_PATH"
mapfile -t tools < <(nix build --inputs-from . nixpkgs#proto nixpkgs#moon --no-link --print-out-paths)
test "${#tools[@]}" = 2
export PATH="${tools[0]}/bin:${tools[1]}/bin:$(dirname "$CI_TOOL_BINARY"):$PATH"
proto --version
moon --version
mkdir -p "$SMOKE_STATE"
exec 9>"$SMOKE_STATE/lock"
flock 9
export PROTO_HOME="$SMOKE_STATE/proto" RUSTUP_HOME="$SMOKE_STATE/rustup"
shared_cargo_home="${CARGO_HOME:-}"
export CARGO_HOME="$SMOKE_STATE/cargo" CARGO_TARGET_DIR="$SMOKE_STATE/target"
export PROTO_AUTO_CLEAN=false PROTO_TELEMETRY=false PROTO_YES=true
export RUSTUP_INIT_SKIP_PATH_CHECK=yes RUSTUP_TOOLCHAIN=stable
export CI_JOBS="${CI_JOBS:-2}" CARGO_BUILD_JOBS="${CI_JOBS:-2}"
mkdir -p "$SMOKE_STATE/install" "$CARGO_HOME" "$RUSTUP_HOME"
# Keep this toolchain's proxies separate from the shared package cache.
if [[ ! -e $CARGO_HOME/registry && -n $shared_cargo_home && -d $shared_cargo_home/registry ]]; then
  ln -s "$shared_cargo_home/registry" "$CARGO_HOME/registry"
fi
cd "$SMOKE_STATE/install"
export PATH="$CARGO_HOME/bin:$PATH"
proto install node lts --pin=local
proto install rust stable --pin=local
node_bin=$(proto bin node)
cargo_bin=$(proto bin rust)
case "$node_bin" in "$PROTO_HOME"/*) ;; *) echo "Node did not come from proto" >&2; exit 1;; esac
case "$cargo_bin" in "$RUSTUP_HOME"/*) ;; *) echo "Cargo did not come from rustup" >&2; exit 1;; esac
export PATH="$(dirname "$node_bin"):$(dirname "$cargo_bin"):$PATH"
node --version
cargo --version
rustc -vV
rustc -vV | grep -Fx 'host: x86_64-unknown-linux-gnu'
# Verify actual ELF loading, including Node's libstdc++ and Rust's libgcc.
node -e 'console.log("node-child=" + require("node:child_process").execFileSync(process.execPath, ["--version"], {encoding: "utf8"}).trim())'
fixture="$SMOKE_STATE/source-$SMOKE_REVISION"
if [[ ! -d $fixture/.git ]]; then
  git init "$fixture"
  git -C "$fixture" remote add origin "$SMOKE_REPOSITORY"
  git -C "$fixture" fetch --depth=1 origin "$SMOKE_REVISION"
  git -C "$fixture" switch --detach FETCH_HEAD
fi
test "$(git -C "$fixture" rev-parse HEAD)" = "$SMOKE_REVISION"
git -C "$fixture" diff --exit-code HEAD
test -f "$fixture/Cargo.lock"
# The product source stays exact; this separate fixture manifest defines only
# the compile gate and records the downloaded compiler in the cache identity.
mkdir -p "$fixture/.ci"
cat > "$fixture/.ci/toolchain-smoke.toml" <<'TOML'
schema = 1
project = "toolchain-smoke"
[checks.compile]
kind = "cargo"
actions = ["build"]
cache_env = ["NIX_LD", "NIX_LD_LIBRARY_PATH"]
TOML
export CI_REPOSITORY_URL="$SMOKE_REPOSITORY"
cd "$fixture"
ccid cached --manifest .ci/toolchain-smoke.toml --check compile
ccid cached --manifest .ci/toolchain-smoke.toml --check compile
