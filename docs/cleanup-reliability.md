# Cleanup reliability

Cleanup uses a bounded, input-length-dependent deadline rather than a three-second
cutoff. Warm CLI processes can be reused; failed or incomplete requests fall back to
the exact original transcript. Stale completions must never insert text.

Validation allows filler removal while protecting important tokens and numbers.
Provider failures are detected from structured completion events rather than broad
substring searches in dictated text. Raw mode bypasses refinement.

Run `./script/test.sh` for offline regression tests. Optional integration checks:

```sh
bash script/test_cleanup_integration.sh claude
bash script/test_cleanup_integration.sh codex
```

Live tests require the tester's CLI login and consume subscription quota. Synthetic
text checks do not measure actual microphone or target-application insertion latency.
