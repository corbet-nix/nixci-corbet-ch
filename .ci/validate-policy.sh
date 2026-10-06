#!/usr/bin/env bash
# SPDX-License-Identifier: MIT OR Apache-2.0
set -euo pipefail
: "${CI_TOOL_BINARY:?Use the verified ccid adapter to check the runtime contract}"
: "${CI_FORGE_BINARY:?Use the verified cfrg adapter to check the placement contract}"
policy=$(nix build --no-link --print-out-paths .#checks.x86_64-linux.repository-policy)
"$CI_FORGE_BINARY" validate --policy "$policy"
"$CI_FORGE_BINARY" plan --policy "$policy" --repository widget
# Receipt for consumers adding this exact public module revision to their lock.
if [[ -n ${CI_COMMIT_SHA:-} ]]; then
  nix flake prefetch --json "git+https://git.corbet.ch/corbet-nix/nixci-corbet-ch.git?rev=$CI_COMMIT_SHA&allRefs=1"
fi
