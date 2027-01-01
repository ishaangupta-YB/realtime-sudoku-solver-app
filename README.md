# Sudoku AR

Show a printed sudoku to the camera and the solution is drawn into the
empty cells of the live picture, in the perspective of the page. One
Flutter codebase for Android, iPhone and macOS.

| Newspaper page | Steep angle | Sudoku in dark mode | Sample video |
| --- | --- | --- | --- |
| ![A newspaper sudoku, solved](docs/screenshots/iphone-newspaper.png) | ![A page seen at a steep angle, solved](docs/screenshots/iphone-steep-angle.png) | ![Light digits on a dark page, solved](docs/screenshots/iphone-dark-page.png) | ![The bundled sample video, solved](docs/screenshots/iphone-sample-video.png) |

| Looking for a grid | Grid found, no solution | No camera |
| --- | --- | --- |
| ![A page with another puzzle on it](docs/screenshots/iphone-searching.png) | ![A sudoku with two 8s in one row](docs/screenshots/iphone-cannot-solve.png) | ![No camera found](docs/screenshots/iphone-no-camera.png) |

On macOS:

![The bundled sample image, solved on macOS](docs/screenshots/macos-sample-image.png)

The iPhone pictures are of the app in an iPhone 17 simulator, opening still
pictures and the sample video; a simulator has no camera. The newspaper pages
are photos from `fixtures/`: one was tilted by computer, and one was given a
second 8 so that it has no solution. The dark page was drawn for the tests.

- **Fast**: a clear page is solved on the second camera frame, in less than a
  tenth of a second.
- **Made for a moving hand**: the grid is followed from frame to frame, and the
  digits are drawn where the page is now, not where it was.
- **Any view**: from far away, at 45 degrees, turned, in shadow, on paper or on
  a screen in light or dark mode.
- **Never a guess**: only a verified, unique solution is shown.
- **Private**: everything runs on the device; no picture leaves it.

## How it works

```text
camera / video / image -> grey frame -> grid detector (OpenCV)
  -> 81 cells -> digit recognizer (small CNN, OpenCV DNN)
  -> agree over two or more frames -> solver -> verifySolution -> overlay
```

- Everything after the frame source runs in a background isolate; a frame
  that arrives while one is being analysed is dropped, not queued.
- Once found, the grid is followed by optical flow on its 100 line crossings,
  so motion blur or a hand over the page does not lose it.
- A puzzle is accepted only when at least two looks agree on the printed
  digits, it has exactly one solution, and `verifySolution` passes.
  Otherwise nothing is drawn.
- The overlay draws only the cells that are blank in the print, in blue,
  through the homography of the detected grid, predicted to the frame that is
  on screen.

More in [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md); the history is in
[docs/handoff/](docs/handoff/).

## Using it

1. Start the app. It opens the camera (it asks for permission the first
   time). Without a camera it says so and offers the sample video.
2. Hold the whole grid in view. The banner at the bottom of the picture
   says what is happening:

   | Banner | Meaning |
   | --- | --- |
   | Looking for a sudoku | No grid found. White corner marks show where to hold it. |
   | Reading the grid | A grid is outlined in amber and its digits are being read. |
   | Solved | The outline turns green and the missing digits appear in blue. |
   | Can't solve this one yet | A grid has been in view for 4 s without a solution it can verify: move closer, flatten the page, avoid glare. |
   | Scanner unavailable | The digit model could not be loaded. |

3. **Video** and **Image** open a file of your own; the sparkle button
   plays the bundled sample video or image. The sun/moon button switches
   between light and dark.

## Install

No version has been released yet. Every pull request and every push to `main`
has a macOS zip and an Android APK as workflow artifacts (Actions > Release
builds); tagged versions will have them under [Releases](../../releases).

- **macOS** (Apple silicon, macOS 12+): unzip, move `Sudoku AR.app` to
  Applications. Builds from CI are signed ad hoc, not notarized, so
  Gatekeeper blocks the first start of a downloaded copy: right-click the
  app > Open, or `xattr -dr com.apple.quarantine "Sudoku AR.app"`.
- **Android** (arm64, Android 7.0 / API 24+):
  `adb install SudokuAR-android-arm64.apk`, or open the file on the
  device and allow installing from that source.
- **iPhone and iPad** (iOS 15+): there is no download. iOS only runs apps
  signed for the device, so build it yourself; see
  [Run it on an iPhone](#run-it-on-an-iphone).

## Build from source

Needs Flutter 3.50.1 (Dart 3.14), CMake and Ninja (`opencv_dart` builds
OpenCV from source on the first build, which takes several minutes).

```sh
cd app
flutter pub get

# macOS (needs Xcode)
flutter run -d macos
flutter build macos --release
open "build/macos/Build/Products/Release/Sudoku AR.app"

# Android (needs the Android SDK and NDK, and JDK 21)
export JAVA_HOME=/path/to/jdk-21
flutter build apk --release --target-platform android-arm64
adb install build/app/outputs/flutter-apk/app-release.apk
```

### Run it on an iPhone

Needs a Mac with Xcode, a USB cable and an Apple Account. A free account
is enough; its signature expires after 7 days, then run it again. AirDrop
and Bluetooth cannot install an app on an iPhone.

1. Connect the iPhone, unlock it and tap **Trust**.
2. `cd app && flutter pub get && open ios/Runner.xcworkspace`.
3. In Xcode > Settings > Accounts, add your Apple Account. Then select
   Runner > target Runner > Signing & Capabilities and choose your team.
   If Xcode says the bundle identifier is not available, change it to one
   of your own.
4. On the iPhone, turn on Settings > Privacy & Security > Developer Mode
   and restart it. The setting appears once Xcode has seen the phone.
5. `flutter devices` lists the phone; then
   `flutter run --release -d <device id>`. The first build compiles OpenCV
   and takes several minutes.
6. If iOS refuses to open the app, trust your account under Settings >
   General > VPN & Device Management and start it again.
7. Allow the camera when asked.

The release build stays on the phone and starts from the home screen
without the cable. Choosing a team edits `project.pbxproj`; do not commit
that. To install without a cable or share the app, use TestFlight, which
needs a paid Apple Developer Program membership.

In a simulator, which has no camera: `flutter run -d <simulator id>`, then
play the bundled samples.

### Android notes

Only `android-arm64` is supported: on an Apple-silicon host the other
ABIs fail to build, and the APK is restricted to `arm64-v8a`. With JDK 17
the release build fails in the lint step of `image_picker_android`. If
Maven Central answers HTTP 429, run the build again.

### Signing with your own keys

No key is in this repository, and none should be committed.

**Android.** Without a key the release APK is signed with the debug key:
it installs, but cannot be published or updated across machines. To use
your own:

```sh
keytool -genkey -v -keystore ~/sudoku-ar.jks -keyalg RSA -keysize 2048 \
  -validity 10000 -alias sudoku-ar
```

then create `app/android/key.properties` (ignored by git):

```properties
storeFile=/Users/you/sudoku-ar.jks
storePassword=...
keyAlias=sudoku-ar
keyPassword=...
```

`storeFile` is absolute or relative to `app/android/`. In GitHub Actions,
set the repository secrets `ANDROID_KEYSTORE_BASE64` (the `.jks` through
`base64`), `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS` and
`ANDROID_KEY_PASSWORD`; the workflow then writes the same file. A version tag
without these secrets fails the Android job rather than publishing an APK
signed with a runner's throwaway debug key, which later releases could not
update.

**macOS.** Without a team the app is signed ad hoc ("Sign to Run
Locally"), with the sandbox, camera and user-selected-file entitlements.
To sign with your Apple developer team, copy
`app/macos/Runner/Configs/Signing.xcconfig.example` to `Signing.xcconfig`
(ignored by git) and put in your team ID; it also turns on the hardened
runtime, which notarization requires and which cannot be on for ad hoc
builds (the app then fails library validation at start). For distribution
outside the App Store, sign with a Developer ID certificate and notarize:

```sh
app="build/macos/Build/Products/Release/Sudoku AR.app"
codesign --force --deep --options runtime --timestamp \
  --entitlements macos/Runner/Release.entitlements \
  --sign "Developer ID Application: Your Name (TEAMID)" "$app"
ditto -c -k --keepParent "$app" SudokuAR.zip
xcrun notarytool submit SudokuAR.zip --keychain-profile your-profile --wait
xcrun stapler staple "$app"
```

The bundle identifier is `com.ishaangupta.sudoku_ar` on Android and macOS,
and `com.ishaangupta.sudokuAr` on iOS, which does not allow underscores.
Xcode warns that an underscore is not a valid character in a macOS
bundle identifier; the build and ad hoc signing work, App Store and
notarization acceptance of it were not tested.

## Measured results

Full detail: [docs/handoff/5.md](docs/handoff/5.md) (hand-held speed and
alignment), [3A.md](docs/handoff/3A.md) (accuracy) and
[3C.md](docs/handoff/3C.md) (Android emulator).

**Hand-held.** 40 labelled photos (`fixtures/images/`), never used for
training, filmed by a simulated shaky phone camera in 11 scenes. Run with
`cd app && HANDHELD_EVERY=1 flutter test benchmark/handheld_benchmark.dart`:

| Scene | Solved | Typical time to solve | Typical distance of digits from their place |
| --- | --- | --- | --- |
| Steady hand | 39 of 40 | 2 frames (0.07 s) | 0.03 of a cell |
| Trembling hand | 40 of 40 | 2 frames | 0.09 |
| Moving hand | 40 of 40 | 2 frames | 0.07 |
| Tilted 30 degrees | 39 of 40 | 2 frames | 0.04 |
| Tilted 45 degrees | 37 of 38 | 2 frames | 0.05 |
| Turned 35 degrees | 40 of 40 | 2 frames | 0.04 |
| Far away | 39 of 40 | 2 frames | 0.04 |
| Very far away | 39 of 40 | 2 frames | 0.04 |
| Dim light | 36 of 40 | 2 frames | 0.06 |
| Shadow | 40 of 40 | 2 frames | 0.04 |
| Camera swinging in | 40 of 40 | 2 frames | 0.04 |

429 of 438 in all, 0 wrong digits. 20 sudokus drawn as on a screen, five styles
with pale lines or in dark mode, in the same scenes: 220 of 220, 0 wrong.
"Typical" is the median; for a moment, in fast movement, digits can be about
half a cell off.

**Still photos**, the same 40, `flutter test benchmark/fixtures_benchmark.dart`:

| | |
| --- | --- |
| Grids detected | 39 of 40 |
| Cells read correctly (one look per detected grid) | 3,159 of 3,159 |
| Solved correctly | 38 |
| Shown wrong | 0 |
| Not solved (nothing shown) | 2 |

**The running app**, playing the sample video (1280 x 720, 30 fps) for 10 s on
an Apple M5 Pro Mac:

| | macOS, profile build | iPhone 17 simulator, debug build |
| --- | --- | --- |
| Frames processed | 29.9 per second, 0 dropped | 29.8 per second, 1 dropped |
| Latency, frame received to result ready to draw | p50 6.4 ms, p95 14.3 ms, max 20.9 ms | p50 7.1 ms, p95 21.1 ms, max 33.0 ms |
| Results solved | 354 of 355, 0 wrong | 340 of 341, 0 wrong |
| Sample image, first look to solution | 0.11 s | 0.10 s |
| Fixture photos | 38 of 40, 0 wrong | 38 of 40, 0 wrong |

A simulator runs on the Mac's processor, so these are not iPhone numbers.

Zero wrong is a measurement, not a guarantee: a digit misread the same way in
every look with high confidence, leaving a different uniquely solvable puzzle,
would be shown.

Android, x86_64 emulator (Android 15, KVM, software graphics), debug build,
before the scanner was made faster: 34 of 40 photos solved, 0 wrong; sample
video latency p50 289 ms. These are emulator numbers, not phone numbers.

## What was and was not tested

Tested:

- Unit and widget tests (`flutter test` in `app/`, `packages/`), in CI on
  every pull request: solver, detector, recognizer, voting, following the
  grid, the 40 fixture photos and both samples through the whole pipeline, a
  sample of the hand-held scenes, the overlay's pixels, the UI states with a
  fake camera.
- The macOS **release** build, started from Finder outside `flutter run`
  on an Apple-silicon VM: sample video, sample image, own image files (a
  solvable photo, an unsolvable one, a broken file), switching sources,
  light and dark, resizing down to the minimum window, the no-camera
  state. That was before the scanner was made faster; since then the profile
  build has run both samples and the 40 photos.
- The Android arm64 **release** APK builds, and its manifest was
  inspected: package `com.ishaangupta.sudoku_ar`, label Sudoku AR, min
  SDK 24, `CAMERA` permission, camera hardware not required, native
  libraries for `arm64-v8a` only, the model and samples inside.
- The app in an iOS simulator: both samples, the 40 fixture photos and the
  photo picker.
- The signed iPhone **release** build on an iPhone 13 (iOS 27.2), by hand: the
  sample video and printed puzzles with the live back camera.
- The release builds in GitHub Actions.

Not tested:

- **Real cameras, by measurement.** The live camera was tried by hand on an
  iPhone 13 and solves printed puzzles; no accuracy or timing was measured
  there. On Android and macOS no puzzle has been solved from a real camera.
- **A physical Android phone.** The app was run only on an x86_64
  emulator (launch, camera permission, virtual camera pointed at a
  puzzle, samples, background and resume; see handoff 3C). The arm64 APK
  was built and inspected, never started, and there are no phone frame
  rate or latency numbers. Front camera, the system file picker and
  rotation with a real accelerometer are unverified.
- **More of a physical iPhone.** The front camera, rotation and the photo
  picker are unverified there.
- macOS on Intel, Developer ID signing, notarization, the hardened
  runtime with a real team, and Gatekeeper on a downloaded copy.
- Handwritten digits and curved pages. Sudokus on a screen were only drawn for
  the tests, not filmed from a real one, which can flicker or show moire.

## Repository layout

| Path | Contents |
| --- | --- |
| `app/` | Flutter app (Android, iOS, macOS): sources, pipeline, AR overlay, UI |
| `packages/sudoku_solver/` | Pure Dart solver and solution verifier |
| `packages/sudoku_vision/` | OpenCV grid detection and digit recognition |
| `ml/` | Training code for the digit classifier |
| `fixtures/` | Labelled sudoku photos for accuracy tests |
| `docs/` | Architecture, contracts, per-phase handoff notes, screenshots |

## Licences and attribution

- **Fixture photos** (`fixtures/images/wichtounet_image*`): from the
  [Sudoku Dataset](https://github.com/wichtounet/sudoku_dataset) by
  Baptiste Wicht, released under
  [CC-BY-4.0](https://creativecommons.org/licenses/by/4.0/). Changes made
  to them (re-measured corners, one rotation) are listed in
  [fixtures/README.md](fixtures/README.md). They are used for tests and
  in the screenshots `iphone-newspaper`, `iphone-steep-angle` (tilted),
  `iphone-searching` (cropped) and `iphone-cannot-solve` (one digit added) in
  `docs/screenshots/`, and are not shipped in the app.
- **Bundled samples** (`app/assets/samples/`) and the **app icon** are
  generated by `app/tool/make_sample_assets.py` and
  `app/tool/make_icons.py`; they contain no third-party material.
- **Digit model** (`packages/sudoku_vision/assets/digits.onnx`): trained
  by `ml/` on rendered fonts (SIL OFL 1.1, Apache 2.0), MNIST and the
  Sudoku Dataset; sources and licences are in [ml/README.md](ml/README.md).
- **Dependencies**: Flutter (BSD-3-Clause), OpenCV through `opencv_dart`
  (Apache-2.0) and the Flutter plugins named in `app/pubspec.yaml`, each
  under its own licence.
- This repository's own code has no licence file yet; the owner has to
  choose one.
