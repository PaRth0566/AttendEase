# beUI sounds

The app's sounds (`android/app/src/main/res/raw/sound_*.wav`) are beUI's, from
https://beui.dev/sounds, under the MIT licence next to this file.

beUI has no sound files. Each sound is a recipe in `lib/sounds/` that the
browser plays with Web Audio. These were rendered in Chrome from the unchanged
recipes at commit `11c8d54be59d5b2c2e425b60f02523b249979410` of
https://github.com/starc007/ui-components, through an `OfflineAudioContext`
(48 kHz stereo, `volume: 1`, `pitch: 1`), with the silence at the end cut off.

They were then softened a little, because the originals were too strong on a
phone: a low-pass filter takes the edge off the click (second order, Q 0.707),
the first 1.5 ms fade in, and each is turned down. These sit halfway, in loudness
and brightness, between the originals and a version that was too soft.
`UiSounds.kt` sets how loud they all are.

| File | Low-pass | Gain |
| --- | --- | --- |
| `sound_tap` | 5000 Hz | 8.19 |
| `sound_success` | 5700 Hz | 6.88 |
| `sound_error` | 1800 Hz | 7.08 |
| `sound_toggle_on` | 4400 Hz | 7.00 |
| `sound_toggle_off` | 4400 Hz | 7.04 |
| `sound_notify` | 4500 Hz | 6.51 |
| `sound_step` | 6200 Hz | 7.95 |

| File | beUI sound |
| --- | --- |
| `sound_tap` | Tap |
| `sound_success` | Success |
| `sound_error` | Error |
| `sound_toggle_on`, `sound_toggle_off` | Toggle |
| `sound_notify` | Notify |
| `sound_step` | Select |

beUI also shifts the pitch of Tap by up to 4% each time, so that repeats do not
sound stamped. `UiSounds.kt` does that.
