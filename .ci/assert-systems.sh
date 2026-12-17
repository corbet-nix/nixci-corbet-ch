#!/usr/bin/env bash
# SPDX-License-Identifier: MIT OR Apache-2.0
# The cross-system tripwire: the flake declares checks for exactly the two systems this repository
# claims, and each system declares the same check names. The native run proves the checks of the
# current system pass; this proves no system and no check is hidden from it. It evaluates names only
# (nixidy parses rendered YAML through an intentional import-from-derivation, so a cross-system build
# or `--no-build` evaluation would be false coverage). The exact name list is `expected_checks` in
# .ci/ccid.toml; this script only compares the systems with each other.
set -euo pipefail

expected_systems='["aarch64-linux","x86_64-linux"]'
actual_systems="$(nix eval --json .#checks --apply builtins.attrNames)"
if [ "$actual_systems" != "$expected_systems" ]; then
  echo "declared systems changed: expected $expected_systems, got $actual_systems" >&2
  exit 1
fi

reference="$(nix eval --json .#checks.x86_64-linux --apply builtins.attrNames)"
for system in aarch64-linux x86_64-linux; do
  actual="$(nix eval --json ".#checks.$system" --apply builtins.attrNames)"
  if [ "$actual" != "$reference" ]; then
    echo "$system checks differ from x86_64-linux: $actual vs $reference" >&2
    exit 1
  fi
  echo "$system: $actual"
done
