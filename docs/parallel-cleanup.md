# Parallel cleanup

Claude voice capture uses the authenticated CLI voice path. Separate cleanup workers
can refine stable preview snapshots while dictation continues. Codex uses distinct
draft and final workers. Grok and Raw mode remain unchanged.

An early result is reused only when its full input and dictionary-aware prompt match
the authoritative final transcript. Revised text goes through final cleanup. Preview
requests are debounced and capped at four per dictation; previews are never inserted.
Cancellation and generation checks prevent stale results from reaching another session.

Preview processing uses additional subscription quota. Disable Parallel cleanup for
serial processing. Logs record timing and outcomes, not transcript text.

Run `./script/test.sh` offline. For optional synthetic live comparisons:

```sh
bash script/test_parallel_cleanup.sh claude
bash script/test_parallel_cleanup.sh codex
```

Performance depends on provider load, transcript stability, and pauses. Synthetic
benchmarks are not microphone-to-paste measurements or latency guarantees.
