# Device test (iPhone 17 Pro Max)

## Quick test (~5 min)

Do these first. If the app is not installed yet, follow **Install** below.

1. **Clean file + mirror (1 min).** Hold up a label with text. Record 3 s with Mirror preview ON, then 3 s with it OFF. Pass: in Photos > Albums > **Prompter**, neither file shows the script, guide or dim, and the label reads correctly (not flipped) in both.
2. **Landscape + 4K/60 (1 min).** **Adjust** > 4K. Pass: the frame-rate picker shows 60. Pick 60, rotate to landscape and record 3 s. Pass: the video plays upright, and Photos info shows 3840x2160 at 60 fps.
3. **AirPods mid-record (1 min).** Start recording on the built-in mic and speak. Put AirPods in, speak, take them out, speak. Pass: no crash, the take saves, the mic chip updates, and you hear audio before and after each switch (note any gap).
4. **Unsaved take recovery (2 min).** Settings > Privacy & Security > Photos > Prompter > **None**. Record 3 s; the save fails with a banner. Set Photos back to **Full Access** (iOS restarts the app). Open Prompter. Pass: it offers "1 unsaved take" with Save to Photos / Discard / Later. Tap Save to Photos and the take appears in the **Prompter** album.

Report a failure by its number and what you saw.

## Install

1. In Terminal: `cd ~/Herd/prompter && ./build.sh` (this generates `Prompter.xcodeproj` with XcodeGen).
2. Open `Prompter.xcodeproj` in Xcode > target **Prompter** > **Signing & Capabilities** > Team **CL4Z3C7CSV**.
3. Plug in and unlock the iPhone, tap **Trust**, select it as the run destination, press **Run**.
4. If asked, turn on **Settings > Privacy & Security > Developer Mode**, restart, then press Run again.
5. Allow Camera and Microphone. On the first save, allow Photos twice: once to save, once to create the album.

## Full test (~20 min)

Have AirPods nearby and a short `.txt` file in the Files app (iCloud Drive or On My iPhone).

1. **Script + import (2 min).** Scripts > **Add** > **New from clipboard** (or New script and paste). Then **Add** > **Import .txt file** from Files. Pass: both appear, and the imported one has the file's text. Edit one, delete one, relaunch: changes are kept.
2. **Countdown + scroll (2 min).** Select a script, tap Record. Pass: 3-2-1 shows, then the timer starts and the text scrolls smoothly at the lowest speed (no stepping or jitter). Stop after ~10 s.
3. **Photos album (2 min).** On the first save allow add-only access, then full access for the album. Pass: the take is in Photos > Albums > **Prompter**. If you deny full access, the app says it went to Recents.
4. **Clean output + mirror (2 min).** Same as quick test 1.
5. **Landscape upright (2 min).** Rotate to landscape, record 5 s. Pass: the preview stays level and the saved video plays upright.
6. **4K / 60 fps (1 min).** **Adjust** > 4K. Pass: only supported rates are listed (expect 24/30/60). Record 5 s at 4K60; Photos info shows 3840x2160 at 60 fps.
7. **Controls while recording (3 min).** During a take: tap the script (pause), tap again (resume), drag to scrub both ways, tap Back to start, and change speed, font size, opacity, dim and area height. Pass: all respond live, recording never stops, and the file stays clean.
8. **AirPods mid-record (2 min).** Same as quick test 3.
9. **Unsaved take recovery (2 min).** Same as quick test 4. Also force-quit during a save and relaunch: the take is offered again, and Discard removes it.
10. **Settings + interruptions (2 min).** Change several settings, force-quit, relaunch: they are kept. Swipe down Control Center during preview: an interruption chip appears and clears. Revoke Microphone access and relaunch: a banner says it is recording video only.
