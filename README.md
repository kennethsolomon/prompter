# Prompter

A native iOS teleprompter camera for iPhone (SwiftUI + AVFoundation, no third-party packages, no network). Your script scrolls near the top of the screen, close to the front camera, while you record yourself. Finished takes go to Photos, into an album called "Prompter".

## Why the recorded file is clean

The camera pipeline is `AVCaptureSession -> AVCaptureMovieFileOutput` with only the front camera and the microphone as inputs. The script is a SwiftUI layer drawn over `AVCaptureVideoPreviewLayer`, so it exists only on screen and never enters the capture pipeline. There is no "burned-in" variant.

- **Mirror preview** flips only the preview connection. The movie connection always has `isVideoMirrored = false`, so the file shows the true (unflipped) view, like the built-in Camera app.
- **Orientation**: `AVCaptureDevice.RotationCoordinator` drives the preview angle live and sets `videoRotationAngle` on the movie connection when recording starts, so landscape takes are saved upright.

## Features (V1)

- Front camera, 4K / 1080p, 24 / 30 / 60 fps (only rates the active format supports are offered), tap to focus and expose, exposure lock, pinch zoom (clamped), mirror-preview toggle, portrait and landscape.
- Audio from the built-in mic, AirPods, or an external mic. Route changes, session interruptions and runtime errors are observed and shown as a status chip; the session restarts itself where it can.
- 3-2-1 countdown, then recording and scrolling start together. Recording timer.
- Smooth scroll driven by `CADisplayLink` frame deltas (sub-pixel offsets, frame-rate independent). Tap the script to pause or resume, drag to scrub, back-to-start button. Speed, font size, line spacing, text opacity, background dim, text area height, current-line guide, mirrored text. All adjustable while recording.
- Multiple scripts: create, paste, edit, delete, import `.txt`.

## Build and test

Needs Xcode 26 and XcodeGen (`brew install xcodegen`). `project.yml` is the source of truth; `build.sh` regenerates `Prompter.xcodeproj` first. The generated project is committed, so Xcode alone also works.

```sh
./build.sh        # unsigned build for generic iOS device + iOS Simulator
./build.sh test   # unit tests, headless, on the first available iPhone simulator
```

Tests cover scroll math, settings persistence, the script store, and capture-format selection.

## Install on your iPhone

1. Open `Prompter.xcodeproj` in Xcode, select the **Prompter** target > **Signing & Capabilities**, and check Team is **CL4Z3C7CSV** (Automatic signing).
2. Connect and unlock the iPhone, tap **Trust**, pick it as the run destination, press **Run** (Cmd+R).
3. If iOS asks, enable **Settings > Privacy & Security > Developer Mode** (the phone restarts), then run again. With a personal team, trust the certificate in **Settings > General > VPN & Device Management**.

Step-by-step device checks: [docs/device-test.md](docs/device-test.md).

## Persistence

- **Settings**: one JSON-encoded `AppSettings` value in `UserDefaults`. Missing keys decode to defaults, so new settings never wipe saved ones.
- **Scripts**: one `scripts.json` in Application Support, written atomically on every change. Small text data, no query needs, so SwiftData/Core Data would add weight without benefit.
- **Takes**: recorded to the temp directory, then saved to Photos and the temp file deleted.

## Photos permissions

Saving needs only **add-only** access. Finding or creating the "Prompter" album needs **read-write** access (PhotoKit cannot fetch or create collections under add-only), so the app asks for it separately. If you decline, the take still saves, to Recents, and the app says so.

## Known limits

- The Simulator has no camera: it shows a "camera unavailable" placeholder; scripts, the prompter and the countdown ("rehearsal") still work, nothing is recorded.
- The audio input is not swapped during a take (that would end the file). If AirPods connect or disconnect mid-take, the capture device follows the system route; the status chip shows the new input. Expect a short audio gap at the switch point; verify on device.
- The current-line guide is a fixed position in the text area, not word tracking. No voice-driven scrolling.
- Format selection prefers 8-bit, non-binned formats; codec is the `AVCaptureMovieFileOutput` default. No HDR/ProRes options.
- Front camera only.
