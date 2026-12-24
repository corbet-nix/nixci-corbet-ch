Checks are selected through `.ci/ccid.toml` and run by the pinned shared ccid runner on a trusted worker.

The default selection is `native`. Native Linux success does not certify a foreign architecture, a separately selected image or hardware gate, or publication. Use `list` to inspect available native Nix checks, and select existing results or affected checks before scheduling more work.

Additional coverage limits:

- Independent exact check inventory clients-eval/cluster-eval/cluster-render must survive command extraction.
- There is no native ARM run: the GitHub workflow that ran it is removed and no Forgejo runner label is aarch64 (`linux`, `windows`, `macos`). An x86 Linux pass does not certify `aarch64-linux`; the `systems` check only proves that the flake still declares the same checks for it.

Forgejo Actions runs the portable x86 checks in the `verify` job of `.forgejo/workflows/ci.yml` on every push to `main`; the job runs the `native`, `list` and `systems` checks. The check inventory is asserted there twice: `expected_checks` on the `native` and `list` checks must equal the flake's check names exactly, and the `systems` check (`.ci/assert-systems.sh`) asserts the declared systems and that each system declares the same names.
