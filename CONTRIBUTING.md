# Contributing to H2T

Thanks for helping. Bug reports, ideas, fixes and new features are all welcome.

## Report a bug or suggest an idea

[Open an issue](https://github.com/diliprt/H2T-Hold-To-Talk/issues). For a bug, please include:

- what you did, what you expected and what happened
- your macOS version, your H2T version (shown in its menu) and your Claude Code version
  (`claude --version`)
- the app you were dictating into

`~/Library/Logs/H2T.log` often shows the cause. It records timings and app names, not what you said,
but read the lines before you paste them.

## Send a change

1. For anything bigger than a small fix, open an issue first so we can agree on the approach.
2. Fork the repository and make a branch.
3. Make your change. Keep each pull request to one thing.
4. Run the tests. They need no microphone, no network and no Claude account:

   ```sh
   ./script/test.sh
   ```

5. Build the app and try your change with a real dictation. `./build.sh` quits H2T if it is
   running and installs the new build in `~/Applications`:

   ```sh
   ./build.sh
   open ~/Applications/H2T.app
   ```

6. Open a pull request that says what changed, why, and how you tested it.

The maintainer reviews and merges pull requests.

## What to keep in mind

- **Cleanup quality comes before speed.** If a change affects what the cleanup model sees, or skips
  cleanup, show before-and-after examples.
- **Never lose the user's words.** If cleanup or pasting fails, the original words must survive.
- **Keep it private.** H2T must not record or store audio, write dictated text to the log or read
  anyone's Claude login.
- **No new dependencies** without agreeing on it in an issue first.
- **Add a test** when you fix a bug or change behaviour that the offline tests can cover.
- **Version:** if the app itself changes, raise the number in `VERSION`: the last part for a fix,
  the middle part for a feature.
- **Never commit** anything from `signing/` that the setup script makes, or your own logs,
  dictations or dictionary.

## Licence

By contributing, you agree that your work is released under the project's [MIT licence](LICENSE).
