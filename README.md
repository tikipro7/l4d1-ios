# Left4Dead1iOS (private adaptation)

Adaptado de la ruta L4D2 que ya jaló en el 16 Pro Max de Luis (O2, Documents/game, fix congelamiento, icono). L4D1 GOTY Title 45410830 / Media 23511D7D. Sin probar: primera corrida de Actions es para log de codegen (mtfsfi/setjmp). Ver ADAPTACION.md.

---

<div align="center">

# Left4Dead2iOS

**Left 4 Dead for Xbox 360, recompiled to native ARM64 and rendered with Metal on an iPhone.**

![Platform](https://img.shields.io/badge/platform-iOS%2026-black)
![CPU](https://img.shields.io/badge/CPU-native%20ARM64-blue)
![Graphics](https://img.shields.io/badge/graphics-direct%20Metal-orange)
![Frame rate](https://img.shields.io/badge/iPhone%20Duo-30%20FPS-brightgreen)
![Status](https://img.shields.io/badge/status-experimental-yellow)

</div>

This is an experimental static recompilation of the Xbox 360 release of Left 4 Dead, built with [ReXGlue](https://github.com/rexglue/rexglue-sdk). The game's PowerPC code is translated to C++ ahead of time and compiled for the phone, so no CPU is emulated at run time. Graphics go straight to Metal through the [XeniOS](https://github.com/xenios-jp/XeniOS) renderer. On an iPhone Duo the menus and the single-player campaign run at the game's 30 FPS cap: 29.5–30.0 FPS in 17 of 18 gameplay windows.

This repository holds only the build recipe, the iOS app shell, the Metal driver glue, two small game fixes and the runtime patches. It contains no game code or assets. You need your own disc image and your own iOS signing.

## Contents

- [Status](#status)
- [How it works](#how-it-works)
- [What you need](#what-you-need)
- [Build](#build)
- [Install and run](#install-and-run)
- [Controls, HUD and settings](#controls-hud-and-settings)
- [Performance](#performance)
- [Technical notes](#technical-notes)
- [Repository layout](#repository-layout)
- [License](#license)

## Status

| Area | State |
| --- | --- |
| Boot, intro movie, title screen, main menu | Working on macOS and on an iPhone Duo |
| Single Player campaign | Played on the iPhone Duo; on macOS, the first map of each of the five campaigns loaded and was played briefly (Dead Center, Dark Carnival, Swamp Fever, Hard Rain, The Parish) |
| Versus, Survival, Scavenge, online play | Not tried |
| Frame rate | 30 FPS, the game's cap, in menus and gameplay on an iPhone Duo, see [Performance](#performance) |
| Shaders | Compiled before first use, and every stored pipeline built behind a progress screen at launch, see [Shader compilation](#shader-compilation) |

### Known issues

- Frame pacing is uneven: even windows at 29.8–30.0 FPS hold 4–14 frames over 50 ms, most of them 51–54 ms. macOS shows the same.
- A shader the bundled store does not hold is compiled the first time it is drawn. The longest frame on the phone was 502 ms, in the first launch's gameplay. Each one pauses only once on a device.
- Only the start of the campaign has been played on the phone; later maps, finales and saves have not been tried there.
- The touch layout is the generic one shared by these ports and has not been tuned for this game.

## How it works

```mermaid
flowchart LR
    A[default.xex + 21 DLLs<br/>PowerPC] -->|ReXGlue codegen| B[884 generated files]
    B -->|clang, ARM64| C[Native game code<br/>app + 21 libraries]
    C --> D[ReXGlue runtime<br/>kernel, XAM, files, audio, input]
    C --> E[Xenos GPU emulation]
    E -->|direct Metal driver| F[iPhone GPU]
```

| Layer | Approach |
| --- | --- |
| CPU | Recompiled ahead of time to native ARM64. Nothing is interpreted or JIT-compiled. |
| GPU | Emulated. Xbox 360 graphics commands and shaders are translated straight to Metal by the bundled driver. |
| System | Reimplemented. ReXGlue provides the Xbox kernel, XAM, file system, audio and input. |

### Direct Metal driver

The app renders straight to Metal, without Vulkan or MoltenVK, using the XeniOS renderer packaged as a ReXGlue graphics driver in [metal-driver](metal-driver). It is the driver from [RivalsiOS](https://github.com/ibuhs/RivalsiOS), [CODMW3iOS](https://github.com/ibuhs/CODMW3iOS) and [POPTFSiOS](https://github.com/ibuhs/POPTFSiOS), with one addition: it can build every stored pipeline before the game starts. The driver needs iOS 26.

When the driver is bundled the app uses it. Without it, or with `L4D1_GPU=vulkan` in the environment, the app falls back to ReXGlue's Vulkan driver on MoltenVK. That path has not been tested with this game.

## What you need

- An Apple Silicon Mac with Xcode, CMake, Ninja and Python 3.9 or later
- The [ReXGlue 0.13.1](https://github.com/rexglue/rexglue-sdk/releases/tag/v0.13.1) macOS ARM64 SDK
- The [MoltenVK 1.4.2](https://github.com/KhronosGroup/MoltenVK/releases/expanded_assets/v1.4.2) iOS release, which the runtime links
- A [XeniOS](https://github.com/xenios-jp/XeniOS) checkout built for iOS, for the Metal driver
- Your own Left 4 Dead disc image, in the revision below
- An iOS development signing identity, or another way to sideload

### Verified disc revision

The World release (English, Japanese, French, German, Spanish, Italian, Portuguese, Chinese, Korean, Polish, Russian) is one disc with title ID `45410830`, media ID `23511D7D` and executable version `0.0.0.3`.

The game is the Source engine split into 22 executables: `default.xex` and 18 DLLs in `bin/`, plus `client_360.dll`, `server_360.dll` and `matchmaking_360.dll` in `left4dead/bin/`. [disc-manifest.json](disc-manifest.json) pins the hash of each. `stage.py` refuses any other revision.

## Build

All commands run from the repository root. Everything generated lands in `local/`, which git ignores. Keep it private: it holds the original executables, the generated C++, the compiled game code and any recorded shaders.

### 1. Translate the game code

```sh
rexglue_sdk='/path/to/extracted/rexglue-sdk'
python3 stage.py '/path/to/Left 4 Dead.iso'
cd local && "$rexglue_sdk/bin/rexglue" codegen l4d1_manifest.toml && cd ..
```

`stage.py` verifies the disc revision and the 22 executable hashes, then stages only those files. Code generation writes 884 files in about 33 seconds.

### 2. Build the iOS runtime

The released ReXGlue 0.13.1 libraries target macOS, so the runtime is built from source with the [runtime patches](runtime-patches) applied. Set `moltenvk_ios` to the full path of `static/MoltenVK.xcframework/ios-arm64/libMoltenVK.a` in the MoltenVK package.

```sh
git clone --branch v0.13.1 --recurse-submodules \
  https://github.com/rexglue/rexglue-sdk.git local/rexglue-source
for patch in runtime-patches/*.patch; do
  git -C local/rexglue-source apply "$PWD/$patch" || break
done
moltenvk_ios='/path/to/ios-arm64/libMoltenVK.a'
ios_sdk=$(xcrun --sdk iphoneos --show-sdk-path)
cmake -S local/rexglue-source -B local/rexglue-source/out/build/ios-arm64 -G Ninja \
  -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT=iphoneos \
  -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=18.0 \
  -DCMAKE_TRY_COMPILE_TARGET_TYPE=STATIC_LIBRARY -DCMAKE_MACOSX_BUNDLE=OFF \
  -DCMAKE_BUILD_TYPE=Release -DREXGLUE_BUILD_TESTS=OFF -DREXGLUE_ENABLE_TRACY=OFF \
  -DIconv_IS_BUILT_IN=OFF -DIconv_LIBRARY="$ios_sdk/usr/lib/libiconv.tbd" \
  -DREXGLUE_IOS_MOLTENVK_LIBRARY="$moltenvk_ios"
cmake --build local/rexglue-source/out/build/ios-arm64 --parallel 8 --target \
  rexapp rexxam rexxbdm rexfilesystem rexapu rexhid rexui rexgpu-xenos-vulkan \
  rexapu-sdl3 rexhid-sdl3 rexui-sdl3
```

The app expects the finished `.dylib` files in `local/rexglue-source/out/ios-arm64`.

### 3. Build the Metal driver

The driver compiles the XeniOS graphics sources unmodified against the stand-in headers in [metal-driver/shim](metal-driver/shim) and links XeniOS's own static libraries. Build XeniOS for iOS first, following its instructions, with Ninja in Release mode. This project was built against XeniOS commit `0761cac`.

```sh
XENIOS_SOURCE='/path/to/XeniOS' \
XENIOS_BUILD='/path/to/XeniOS/ios-release-build' \
REXGLUE_SDK="$rexglue_sdk" \
  metal-driver/build-ios.sh
```

The result is `local/xenios-gpu/ios/librexgpu-xenos-metal.dylib`.

### 4. Build the app

```sh
cmake -S ios-app -B local/build-ios -G Ninja \
  -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT=iphoneos \
  -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=18.0 \
  -DCMAKE_BUILD_TYPE=Release -DREXGLUE_RECOMP_OPTIMIZATION=O1 \
  -DREXGLUE_SDK="$rexglue_sdk" -DREXGLUE_IOS_SOURCE="$PWD/local/rexglue-source" \
  -DL4D1_METAL_DRIVER="$PWD/local/xenios-gpu/ios/librexgpu-xenos-metal.dylib"
cmake --build local/build-ios --parallel 8
```

This builds `default.xex` into the app and each of the 21 DLLs into its own library in the bundle's `Frameworks` folder. On an Apple M5 Max the build took about 2 minutes with 10 parallel jobs.

**Shader store.** Any `*.xsh` and `*.xpso` files in `local/shader-store` are copied into the app, and the app adds them to its shader cache at launch, see [Shader compilation](#shader-compilation). The folder is optional. Its files hold the game's own shader code, so they stay private like the rest of `local/`.

### Windowed macOS build for testing

`stage.py` also copies [mac-app](mac-app) and the [game fixes](game-fixes) into `local/`, which makes `local/` a buildable source tree for the same translated code. It is the quickest way to check a change before touching a phone. For Metal on the Mac, build XeniOS for macOS, run `metal-driver/build-mac.sh` with the same variables as above, and copy `local/xenios-gpu/librexgpu-xenos-metal.dylib` next to the executable. The SDK's build step does not copy it.

```sh
cmake -S local -B local/build-mac -G Ninja -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_OSX_ARCHITECTURES=arm64 -DREXGLUE_RECOMP_OPTIMIZATION=O1 \
  -Drexglue_DIR="$rexglue_sdk/lib/cmake/rexglue"
cmake --build local/build-mac --parallel 10
local/build-mac/l4d1 --app.root="$PWD/local/mac-run" \
  --title.game_root='/path/to/Left 4 Dead.iso' \
  --gpu.driver=metal --apu.mute=true --ui.fullscreen=false --hid.mnk_mode=true \
  --kernel.headless=true --runtime.title_memory_mb=0
```

The Mac host can also be driven without keyboard focus: with `L4D1_INPUT` set to a file, [input_script.cpp](mac-app/input_script.cpp) presents a virtual gamepad and plays the commands written to that file, such as `a`, `start`, `stick-up 2` or `stick-up+rt 2`.

## Install and run

1. Sign `local/build-ios/l4d1.app` with your development identity, or sideload it. The bundle ID is `org.l4d1recomp.ios`. The bundle contains compiled game code, so keep it with your private build outputs.
2. Copy the verified disc image to `Documents/Left 4 Dead.iso` inside the app's container.
3. Launch **Left 4 Dead** from the home screen. Each launch first builds the stored shaders behind a **Preparing shaders** screen; after the first launch this takes a fraction of a second.

**Icon.** To use your own icon, place an asset catalog with an `AppIcon.appiconset` at `local/AppIcon.xcassets` before configuring, or pass `-DL4D1_APP_ICON_ASSETS=/path/to/AppIcon.xcassets`.

**Memory.** The [entitlements file](ios-app/App.entitlements) requests the [Increased Memory Limit](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.kernel.increased-memory-limit) entitlement. The test builds were signed with a wildcard development profile that does not grant it, and the game ran without it.

## Controls, HUD and settings

**Touch controls.** The landscape overlay provides two analog sticks, a D-pad, ABXY, both bumpers and triggers, stick clicks, View and Menu. Tap **Layout** to drag individual controls, then **Done** to play. Positions are saved, and **Reset** restores the default layout. A connected controller hides the touch controls.

**System dialogs.** The app runs the runtime with `--kernel.headless=true`, so Xbox system dialogs such as the storage device selector take their default answer. The runtime draws them as windows that touch and controller input do not reach.

**Fit and Fill.** The switch keeps the original aspect ratio (**Fit**) or stretches the image to the full display (**Fill**).

**Performance HUD.** The panel shows FPS, the app's CPU share, GPU use, memory footprint and the iOS [thermal state](https://developer.apple.com/documentation/foundation/processinfo/thermalstate-swift.enum). The gear button opens the settings panel, where the HUD can be turned off. The FPS figure covers half a second, so a single long frame shows as a brief drop to a few FPS.

**Recorded Shaders.** The settings panel shows how many shaders and pipelines the phone has recorded. **Share** sends a copy through the iOS share sheet (AirDrop, Messages, Mail, Files). **Import** takes store files someone else shared and adds what is new the next time the game starts, behind the **Preparing shaders** screen. Files recorded for another game or by another version of the app are refused.

**Background shader compilation.** This switch in the settings panel decides what happens to a shader the bundled store does not hold. Off, the default, compiles it before its first draw, which pauses that frame. On compiles it in the background, which can reduce pauses in new areas, though some draws still wait and effects can briefly be missing or look wrong. It takes effect after the game is fully closed and opened again. The stored shaders are built at launch either way.

## Performance

Measured on an iPhone Duo with the direct Metal driver. The driver writes one line to `Documents/logs` for every 300 frames the game presents, which is a 10-second window at 30 FPS, with the frame rate, the longest frame, the share of time the GPU was busy, the busiest threads and the phone's thermal state. The figures below come from those lines.

**Two launches, about 4.6 and 2.5 minutes** (intro movie, title, menus, then the Single Player campaign). The app carried a store of 398 shaders and 1,048 pipelines recorded on macOS.

| Measure | First launch after a clean install | Second launch |
| --- | --- | --- |
| Thermal state | 0 throughout | 1, then 2 from the seventh gameplay window |
| Intro movie | 3 windows at 23.4–24.0 FPS, the movie's own rate | 1 window at 23.3 FPS |
| Title and menus | 12 windows at 29.6–29.9 FPS, GPU 3–4% busy | Skipped through in 3 windows |
| Campaign load | 3 windows, the longest frame 114 ms | Part of the 3 windows above, the longest frame 119 ms |
| Gameplay | 7 windows at 28.0–29.9 FPS, 5 of them at 29.7–29.9 | 11 windows at 29.8–30.0 FPS |
| Longest frames in gameplay | 502 ms once; otherwise 52–167 ms | 101 ms once; otherwise 51–65 ms |
| GPU busy in gameplay | 25–29% | 22–28% |

Across both launches 17 of the 18 gameplay windows were at 29.5–30.0 FPS, with a mean of 29.7. In gameplay the busiest thread used 30–39% of a core and the game's main thread 17–32%.

The two sessions recorded 19 shaders and 98 pipelines that the bundled store did not hold. They have since been added to the store, which now holds 417 shaders and 1,146 pipelines.

**Launch.** On the first launch after a clean install, the app copied 398 shaders and 1,048 pipelines into its cache in 6 ms and built them in 6.6 s. The second launch, with 417 shaders and 1,132 pipelines in the cache, built them in 179 ms.

**macOS.** On an Apple M5 Max, a session of nine campaign loads (Dead Center three times, then the first map of each of the five campaigns) ended with 40 windows of gameplay, menus and loads: 32 at 29.5–30.0 FPS, 4 at 25.5–29.2 and 4 loading windows above 30. Other games were running on the same Mac.

## Technical notes

### Recompilation

ReXGlue 0.13.1 generated 884 files holding 182,620 functions from the 22 verified executables.

| Executable | Functions | | Executable | Functions |
| --- | --- | --- | --- | --- |
| `default.xex` | 358 | | `vguimatsurface_360.dll` | 6,556 |
| `launcher_360.dll` | 1,227 | | `gameui_360.dll` | 10,074 |
| `tier0_360.dll` | 1,635 | | `soundemittersystem_360.dll` | 1,115 |
| `vstdlib_360.dll` | 1,260 | | `scenefilecache_360.dll` | 442 |
| `filesystem_stdio_360.dll` | 3,031 | | `vscript_360.dll` | 2,148 |
| `engine_360.dll` | 29,600 | | `datacache_360.dll` | 2,496 |
| `materialsystem_360.dll` | 6,470 | | `vphysics_360.dll` | 6,567 |
| `shaderapidx9_360.dll` | 12,425 | | `inputsystem_360.dll` | 734 |
| `stdshader_dx9_360.dll` | 3,351 | | `client_360.dll` | 41,568 |
| `studiorender_360.dll` | 2,360 | | `server_360.dll` | 44,452 |
| `vgui2_360.dll` | 1,986 | | `matchmaking_360.dll` | 2,765 |

`default.xex` is only a launcher. The engine's DLLs load by their disc paths at start-up, and `client`, `server`, `matchmaking`, `gameui` and `scenefilecache` after the intro movie. The [manifest](l4d1_manifest.toml) lists each as a module, ReXGlue translates each one separately, and the runtime loads the matching native library when the game asks for it. Two changes were needed in the manifest:

- **vscript's function table.** By default it would start at `0x84870000` and run into `materialsystem_360.dll`, which loads at `0x84900000`. The manifest moves it to `0x87900000`.
- **setjmp and longjmp.** `engine`, `shaderapidx9`, `vphysics` and `vscript` each carry their own copy, and each pair is named in the manifest so that ReXGlue translates them as a jump buffer.

The game also asks for `bin/vxbdm_360.dll`, which is not on the disc, and continues without it.

The local [registration template](templates/codegen/register_cpp.inja) walks the existing function mapping table instead of emitting one call per function, which keeps that unit quick to compile.

### Floating-point setup

`tier0_360.dll` and `engine_360.dll` each start by setting the FPU and the vector unit to the modes the engine expects. The first instruction, `mtfsfi 7,0`, selects IEEE mode with round to nearest. ReXGlue 0.13.1 cannot translate `mtfsfi`: code generation reports it and emits a call that stops the game when it runs. [game-fixes](game-fixes) replaces each of the two functions with a hook that sets the guest rounding mode to round to nearest, then runs the function's remaining generated code, which loads and sets the vector status register, unchanged.

### Title memory

The runtime limits the memory a title may commit to 480 MiB by default. Left 4 Dead counts against it with all 22 module images and its heaps. On macOS it used 296 MiB at the first main menu and 439–468 MiB once any map had loaded. With the limit in place the runtime ended the title during the second campaign load; with 512 MiB it ended on the fourth. Reloading the same map three times returned to the same level each time, so the use does not grow without bound. The app passes `--runtime.title_memory_mb=0`, which removes the limit. A session of nine loads on macOS peaked at 468 MiB.

### Shader compilation

XeniOS compiles new shaders on background threads by default and meanwhile skips the draw or draws without the pixel shader. With the **Background shader compilation** switch off, as it is by default, the app sets `--async_shader_compilation=false` ([renderer_options.h](renderer_options.h)), so each new shader is compiled before its first draw, and nothing is drawn wrong or left out while it builds.

The app also sets `--metal_prebuild_stored_pipelines=true`, an option this project's [driver](metal-driver/metal_driver.mm) adds. At launch the driver builds every pipeline in the stored cache on its compile threads before the game starts, and the app shows a **Preparing shaders** screen with a progress bar. Compilation then returns to the synchronous mode for anything new.

The stored cache grows as the game is played. [shader_store_seed.h](ios-app/shader_store_seed.h) adds the shaders and pipelines bundled in the app to the cache on each launch, keeping what the device recorded itself, and [tools/merge_shader_store.py](tools/merge_shader_store.py) merges recordings from several devices into one store. It takes folders or the files players send from **Recorded Shaders**, recognising each file by its header and the title ID its name starts with. Imports in the app are staged and added at the next launch, because the driver appends to the store files while the game runs. The driver records pipelines per graphics API, so recordings from Vulkan or Direct3D emulators cannot be used.

### Audio

The [iOS audio driver](ios-app/remoteio.mm) feeds a stereo RemoteIO device from a ring buffer kept about 32 ms full. A mixer thread at the user-interactive scheduling class asks ReXGlue for one 256-sample period every 5.33 ms, matching the Xbox audio frame interval, and makes up periods it missed after a late wake-up. The device callback only copies what is there.

### Runtime patches

| Patch | Purpose |
| --- | --- |
| [0001](runtime-patches/0001-darwin-vm-region.patch) | Memory region queries on Darwin |
| [0002](runtime-patches/0002-ios-runtime-build.patch) | Build the runtime libraries for iPhoneOS |
| [0003](runtime-patches/0003-ios-metal-presentation.patch) | Present through the UIKit window's Metal layer |
| [0004](runtime-patches/0004-ios-guest-memory.patch) | Guest memory backing on iOS |
| [0005](runtime-patches/0005-stream-large-disc-images.patch) | Read large disc images in chunks when a whole-file mapping fails |
| [0006](runtime-patches/0006-ios-gpu-timing.patch) | GPU timing for the HUD |
| [0007](runtime-patches/0007-sdl-display-pixel-density.patch) | Selectable output pixel density |
| [0008](runtime-patches/0008-integer-resolve-destinations.patch) | Correct integer-format render-target copies |
| [0009](runtime-patches/0009-readback-size-limit.patch) | `gpu.xenos.readback_resolve_max_kb` |
| [0010](runtime-patches/0010-idle-yield-sleep.patch) | Idle workers sleep instead of spinning |
| [0011](runtime-patches/0011-guest-memory-uploads-at-submission-start.patch) | `gpu.vulkan.upload_guest_memory_at_submission_start` |
| [0012](runtime-patches/0012-pause-gpu-while-inactive.patch) | Stop GPU work while the app is not active |
| [0013](runtime-patches/0013-resolve-to-texture.patch) | `gpu.xenos.resolve_to_texture` |
| [0014](runtime-patches/0014-no-placeholder-pipelines.patch) | No render-thread stalls for shader compilation |
| [0015](runtime-patches/0015-reset-gpu-ring-on-initialization.patch) | Reset both GPU ring positions when a ring is initialized again |
| [0016](runtime-patches/0016-memexport-readback-changed-words.patch) | Copy back only the words a shader export changed |
| [0017](runtime-patches/0017-stream-large-packages.patch) | Read large STFS packages in chunks when a whole-file mapping fails |

The patches are shared with the other ports they were written for, and 0007 to 0016 affect the Vulkan fallback driver only.

## Repository layout

| Path | Contents |
| --- | --- |
| [stage.py](stage.py), [tools/](tools) | Disc verification and staging, shader store merging |
| [l4d1_manifest.toml](l4d1_manifest.toml), [disc-manifest.json](disc-manifest.json) | Recompilation manifest and pinned disc hashes |
| [game-fixes/](game-fixes) | Floating-point setup hooks for `tier0` and `engine` |
| [renderer_options.h](renderer_options.h) | Renderer options, shared by both hosts |
| [templates/](templates) | Code generation template |
| [ios-cpu/](ios-cpu) | Build of the recompiled launcher executable |
| [ios-app/](ios-app) | App shell: entry point, touch overlay, settings, audio driver, shader store seeding and sharing |
| [mac-app/](mac-app) | Windowed macOS host for testing, with the scripted gamepad |
| [metal-driver/](metal-driver) | Direct Metal graphics driver built on the XeniOS renderer |
| [runtime-patches/](runtime-patches) | Patches for the ReXGlue 0.13.1 runtime |
| [third-party/](third-party) | Upstream license notices |
| `local/` | Your private build outputs, ignored by git |

## License

The ReXGlue-derived patches and code generation template retain the [upstream license notice](third-party/ReXGlue-LICENSE). The Metal driver's stand-in headers mirror interfaces from XeniOS and Xenia, whose [license notice](third-party/XeniOS-LICENSE) is included.

Left 4 Dead is the property of its respective owners. This project is not affiliated with or endorsed by them, ships none of their code or assets, and requires a disc you own.
