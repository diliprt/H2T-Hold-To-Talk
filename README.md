# H2T

**Hold-to-talk dictation for any Mac app, using the Claude Code you already have.**

Hold a key, talk, let go. The words land where your cursor is, with the "um"s and false starts
cleaned up.

```
you say:   um so I was thinking we could, we could ship this on Friday
you get:   So I was thinking we could ship this on Friday.
```

H2T is a small menu-bar app. It drives Claude Code's own
[`/voice` dictation](https://code.claude.com/docs/en/voice-dictation) to turn speech into text,
then asks Claude to tidy the text before it is inserted. It has no API key, no server and no
account of its own.

> H2T is an independent project. It is not made, endorsed or supported by Anthropic.
> It needs your own Claude account, and it uses your own plan's limits. Check that your use fits
> [Anthropic's terms](https://code.claude.com/docs/en/legal-and-compliance).

## How fast it is

Your words appear about 0.4 seconds after you let go. The cleaned-up version replaces them a moment
later.

**One sentence**

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/timing-short-dark.svg">
  <img src="docs/images/timing-short-light.svg" width="760" alt="One sentence: your words appear at 0.4 seconds. The cleaned-up text replaces them at 0.9 seconds with Haiku or 1.2 seconds with Sonnet.">
</picture>

**A full paragraph**

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/timing-long-dark.svg">
  <img src="docs/images/timing-long-light.svg" width="760" alt="A full paragraph: your words appear at 0.4 seconds. The cleaned-up text replaces them at 1.4 seconds with Haiku or 2.1 seconds with Sonnet.">
</picture>

<sub>Typical times on one Mac; yours depend on your connection. The first dictation in each app, and
any app where the swap can't be done safely, is cleaned up before it is typed.</sub>

## Styles

| Style | What you get |
|---|---|
| Raw | Your exact words |
| Clean | No "um"s or repeats; punctuation and grammar fixed |
| **Polish** (default) | Clean, plus clearer and smoother |
| Concise | Polish, but shorter |
| Professional | Clear work writing |
| Developer prompt | An organised task for a coding assistant |

## What you need

| | |
|---|---|
| **macOS 12 or newer** | Apple Silicon or Intel |
| **Xcode Command Line Tools** | `xcode-select --install` |
| **[Claude Code](https://claude.com/product/claude-code)** | Signed in with a Claude account: `claude auth login`. An API key alone is not enough, because `/voice` needs an account. |

## Install

There is no ready-made download. You build it on your own Mac:

```sh
git clone https://github.com/diliprt/H2T-Hold-To-Talk.git
cd H2T-Hold-To-Talk
./signing/install-identity.sh    # recommended, once per Mac
./build.sh
open ~/Applications/H2T.app
```

`install-identity.sh` makes a self-signed certificate in its own keychain, on your Mac only.
Without it the app still works, but macOS forgets the two permissions below after every rebuild.

On first launch H2T asks for:

- **Microphone**, so Claude Code can hear you.
- **Accessibility**, so the trigger key works and H2T can type into other apps.
- **Claude Code**, so it can run in H2T's own private folder. If Claude Code isn't installed or
  signed in yet, the same step helps you do that.
- **Globe key**, so holding 🌐 doesn't open the emoji picker. This sets "Press 🌐 key to" to
  "Do Nothing" in Keyboard settings.

If the menu-bar icon is there but the key does nothing, Accessibility is the thing to check.

## Use it

1. Click into any text field.
2. **Hold 🌐 (fn)** and talk. Hold **right ⌘** instead for a more careful cleanup.
3. Let go. The text appears.

**Escape** cancels. **⌃⌥V** pastes your last dictation again. If text is selected when you start,
the dictation replaces it.

Click the menu-bar icon to change anything:

- **Trigger**: Control, right ⌘, right ⌥, 🌐 or F5; hold, single tap or double tap. Each key can
  use Haiku (faster) or Sonnet (more careful) for cleanup. By default 🌐 uses Haiku and right ⌘
  uses Sonnet, which counts more towards your plan's limits.
- **Refinement style**: how much the cleanup changes. See [Styles](#styles).
- **Refinement engine**: Claude Code (default), Codex CLI or Grok CLI, whichever you have.
- **Paste now, tidy after**: inserts your words immediately and swaps in the cleaned text when it
  arrives. On by default, in apps where H2T has checked that the swap works.
- **Personal dictionary**: teaches cleanup the names and terms you use.
- **Refine Text** (⌃⌥R): proofread selected text, make it professional or turn it into an email.
  "Write in My Voice" can follow a Claude skill you have written called `my-voice`.
- **Appearance**: a small planet whose moons follow your voice (default), or a transcript panel.

Saying "open Grok" opens Grok Build in a terminal if you have it installed. That comes from the
original Quill.

## How it works

1. H2T keeps a Claude Code session running in a hidden terminal, in voice mode.
2. Holding the key starts Claude Code's own recording. Claude Code streams the audio to Anthropic,
   exactly as it does when you use `/voice` yourself.
3. A `UserPromptSubmit` hook hands H2T the finished transcript and stops the turn, so nothing is
   answered.
4. A separate `claude -p` process with tools turned off tidies the text. The result is checked
   on your Mac: if it drops a number, a link, an email address or a file path, or drifts too far
   from what you said, H2T keeps your original words instead. Claude is told to keep names as you
   said them, but this check doesn't cover names.
5. The text is written through macOS Accessibility, or by a paste that restores your clipboard.

The live preview is read from Claude Code's terminal screen, which is not a supported interface.
A Claude Code update can break the preview, or dictation itself, until H2T is updated.

## Privacy

- Audio goes from Claude Code to Anthropic. H2T never records, stores or sends audio. It measures
  loudness while you dictate, to notice a silent microphone.
- With cleanup on, your text goes to the engine you chose after you let go. **Parallel cleanup**
  also sends early drafts while you are still talking. It is off by default.
- H2T never reads or stores your Claude login. It removes API keys from the tools it starts.
- Claude Code may keep its usual session files on your Mac.
- Your last 20 dictations and your dictionary stay on your Mac. To clear the dictations:
  `defaults delete io.github.diliprt.h2t history`
- `~/Library/Logs/H2T.log` records timings and which app was used, not what you said.

## Limits

- Claude Code ends a recording after two minutes, or after 15 seconds of silence.
- Cleanup usually takes a second or so, and depends on your connection.
- The app is not notarised, which is why you build it yourself.

## Development

```sh
./script/test.sh                                  # offline tests
bash script/test_cleanup_integration.sh claude    # real cleanup; uses your plan
./script/latency_report.sh                        # timings from today's log
```

There is no Xcode project and there are no dependencies. More detail is in [docs](docs/).

## Contributing

Bug reports, ideas and pull requests are welcome. Start with [CONTRIBUTING.md](CONTRIBUTING.md).

## Credits and licence

H2T is based on [Quill](https://github.com/xfreeze2/quill) by xfreeze2. Both are under the
[MIT licence](LICENSE).
