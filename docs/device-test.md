# Device test (iPhone 17 Pro Max, ~20 min)

Have AirPods nearby and a short `.txt` file in the Files app (iCloud Drive or On My iPhone).

1. **Install (3 min).** Open `Prompter.xcodeproj` in Xcode > target **Prompter** > **Signing & Capabilities** > Team **CL4Z3C7CSV**. Plug in and unlock the iPhone, tap **Trust**, select it as the run destination, press **Run**. If asked, turn on **Settings > Privacy & Security > Developer Mode** (restart), then Run again. Allow Camera and Microphone.
2. **Script + import (2 min).** Scripts > **Add** > **New from clipboard** (or New script and paste). Then **Add** > **Import .txt file** from Files. Pass: both appear, the imported one has the file's text. Edit one, delete one, relaunch the app: changes are kept.
3. **Countdown + scroll (2 min).** Select a script, tap Record. Pass: 3-2-1 shows, then the timer starts and the text scrolls smoothly at the lowest speed (no stepping or jitter). Stop after ~10 s.
4. **Photos album (2 min).** On the first save allow add-only access, then allow full access for the album. Pass: the take is in Photos > Albums > **Prompter**. (If you deny full access, the app says it went to Recents.)
5. **Clean output + mirror (2 min).** Mirror preview ON, hold up text (e.g. a label) and record a few seconds. Repeat with mirror OFF. Pass: in Photos both files have NO script, guide or dim, and the label reads correctly (not flipped) in both.
6. **Landscape upright (2 min).** Rotate to landscape, record 5 s. Pass: preview stays level and the saved video plays upright in Photos.
7. **4K / 60 fps (1 min).** **Adjust** > 4K, then check the frame-rate picker. Pass: only supported rates listed (expect 24/30/60 at 4K on 17 Pro Max); record 5 s at 4K60, Photos info shows 3840x2160 60 fps.
8. **Controls while recording (3 min).** During a take: tap the script (pauses), tap again (resumes), drag to scrub both ways, tap Back to start, change speed, font size, opacity, dim, area height. Pass: all respond live, recording never stops, the file stays clean.
9. **AirPods mid-record (2 min).** Start recording on the built-in mic, put AirPods in (connect), speak, take them out, speak. Pass: no crash, the take saves, the mic status chip updates, audio is present before and after the switch (note any gap).
10. **Settings + interruptions (1 min).** Change several settings, force-quit, relaunch: they are kept. Swipe down Control Center during preview: an interruption chip appears and clears.

Report anything that fails with the step number and what you saw.
