# Automatic learning, readiness sounds, and glass

Short, stable corrections to recently inserted text become active spelling hints when
edit learning is enabled. Unreadable or secure fields are skipped. This is a personal
dictionary, not model retraining. Each user starts with their own empty dictionary.

After successful non-Raw delivery, background maintenance can classify up to 50
discovered terms through the selected authenticated CLI. It waits three seconds and
is cancelled by new dictation. After the initial eligible batch, both ten deliveries
and thirty minutes are required. Human corrections and manually added terms are protected.
Noise is archived and can be restored. No full transcript is sent for dictionary review.

Sound choices are fourteen macOS system cues and Off.
Selection previews the sound while idle. Recording cues wait for the CLI recording
indicator.

On macOS 26, the HUD uses clear native glass at 45% material opacity with separate,
fully opaque text. Reduce Transparency or Increase Contrast restores stronger material.
Older systems use a frosted fallback. The recording panel stays click-through.

Run the offline regression suite with `./script/test.sh`. Live provider tests consume
the tester's subscription quota; microphone and insertion behavior need manual testing.
