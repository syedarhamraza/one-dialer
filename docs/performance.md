# Performance

How to measure the main app's smoothness on a real phone, and what Settings › **Reduce visual effects** changes.

## Visual effects levels

One setting, read in one place (`OneUIEffectsController` in `lib/theme/one_ui_effects.dart`, saved by `DialerPrefs.visualEffects`), switches live:

| Level | Look | Backdrop reads while scrolling Calls |
|---|---|---|
| Full effects (default) | the call glass (cached glow artwork over a sigma-20 blur) and the header's progressive blur (a 49-tap shader), as designed | two: the tabs' group (header, pills, keypad sheet) and the nav bar, plus one per glass bar or menu on screen |
| Reduced effects | One UI glass: OneSpend's flat translucent fill over the blur, no glow artwork (light mode: flat grey, no shadows), flat One UI keypad keys; the header is one even blur that the shader only fades out (1 tap) | **one**, shared by everything (header, pills, keypad sheet, nav bar, glass bars) |
| Effects off | solid One UI fills everywhere (light mode: flat grey, no shadows); the header is its tint only | none |

Colours, shapes, the press glow, springs and page transitions are the same at every level.

The call screen (its own engine) has no backdrop blurs and its own setting, **Call screen effects** (`DialerPrefs.callEffects`, the same three levels). Below full its frosted controls are One UI's flat fill (translucent when reduced, solid when off) instead of the cached glow artwork, which was re-rasterized every frame the keypad morph resized it, and Answer, Decline and End are flat colour with no coloured glow, sheen or rim. The in-call engine reads it in `inCallMain` and on every resume, never awaited, so a ringing call never waits on storage. Read it in widgets with `callFlat(context)` (under `CallEffects`). The in-call engine never loads Reduce visual effects, so `inCallMain` sets that engine's copy to follow Call screen effects: shared widgets on the call screen (the More and audio menus) blur only at Full there. The call background is baked into images (`CallPictures`), its gradients and blurs alike, and its fades are one strip of plain vertex colours: Impeller has no raster cache, so the aurora's five full-screen gradients were five full-screen passes every frame, the call screen's biggest cost at Off (it drew at ~70 ms a frame on budget PowerVR phones in 1.2.1).

## Why blurs cost what they cost

Every `BackdropFilter` group ends the GPU render pass, copies what's drawn so far, blurs it and starts a new pass (Impeller on Vulkan). Adreno GPUs (Snapdragon) are tilers and pay the most per split. Lowering sigma doesn't make a blur cheaper: Impeller downsamples by 4x from sigma ~12 up, so a small sigma (like the menu's mid-grow blur at full effects) is the costliest per pixel. What reduced cuts, and off removes entirely:
- backdrop reads (reduced shares one for the whole page, off has none);
- the header's 49-tap progressive shader (reduced uses one plain blur and a 1-tap fade);
- the call glass artwork, which is re-rasterized (with mask blurs) every frame its size changes: the nav bar's morph, a menu growing. The One UI fill is a plain colour.

Impeller's backend can't be switched in release (`--impeller-backend` is debug/profile only), so measure what ships: Vulkan where the phone supports it.

## Benchmark (profile build, real phone)

`integration_test/perf_test.dart` drives the real app once per level (full, reduced, off), restoring the saved level at the end: Calls scrolling (6 flings each way), call details, ⋮ menu, search (open and Cancel, three times), keypad, tab switches, Contacts scrolling, contact details, Settings › Call background and the call screen. For each scenario it records every frame's build, raster and total time (`FrameTiming`) and reports p50/p90/p95/p99/max and the frames over the **display's own** budget (`1000 / refreshRate`: 16.67 ms at 60 Hz, 11.11 at 90, 8.33 at 120).

Before running:
- **Always pass `--keep-app-running`.** Without it `flutter drive` uninstalls the app when the test ends, which wipes its data (settings, speed dial, quick replies, blocking rules) and hands the default phone app role back to the system dialer.
- Unlock the phone and keep it awake: behind the lock screen nothing is drawn, and the run fails saying so.
- The app must already be the default phone app on that phone, with real calls and contacts (the test uses the phone's data).
- A profile build installs over a debug build (same signing). Like any install, never during a call.
- Set the phone to its normal refresh rate, plug it in, let it cool, close other apps.

Run (one phone attached; add `-d <serial>` and `adb -s <serial>` with two). Results go to `build/perf/<PERF_DEVICE>.json`:

```bash
[ "$(adb shell dumpsys telephony.registry | grep -o 'mCallState=[0-9]' | sort -u)" = "mCallState=0" ] && PERF_DEVICE=t3x flutter drive --profile --keep-app-running --driver=test_driver/perf_driver.dart --target=integration_test/perf_test.dart || echo "CALL IN PROGRESS - not running"
```

Add `--dart-define=PERF_ONLY=<start of a name>` to measure only those scenarios at each level: `search`, `call_screen` (the call screen over a gradient, a photo and a blurred photo) or `background` (Settings › Call background: opening it, swiping the cards, changing pattern and colour, dragging Blur, the preview). Run it three times per phone and compare the median of each number. Read it like this:
- `raster` p90/p95 over budget, `build` well under: GPU-bound, which blur levels should fix.
- `build` over budget: Dart work (rebuilds, data loading); blur levels won't help; open DevTools' CPU profiler on that scenario.
- `jankyRaster` dropping sharply from full to reduced to off on one phone and not another: that phone's GPU/driver is the bottleneck.

### What the test can't cover

- **Cold start:** `adb shell am force-stop com.syedarhamraza.onedialer` (only with every SIM idle, gated like above), then `adb shell am start -W -n com.syedarhamraza.onedialer/com.syedarhamraza.dialer.MainActivity` and read `TotalTime`. Repeat 5 times. Compare two builds back to back: the same build drifts by about 30 ms between batches.
- **Call screen** (a separate engine): with a debug build's fake Test line (see AGENTS.md), or a profile build and a real call, open DevTools (`flutter attach --profile`, pick the in-call isolate) and record the timeline while ringing, answering and opening the in-call keypad.
- **Memory:** DevTools › Memory on the profile build after scrolling Contacts and Calls a few times; compare levels (Off allocates no blur textures).
- **Throttling:** `adb shell dumpsys thermalservice` before and after a run; a run that starts hot isn't comparable.
- **Quick look:** a local, never committed `showPerformanceOverlay: true` on `DialerApp`'s `MaterialApp` in a profile build shows the UI and raster graphs live.

## What a cold start does before its first frame

Keep this short; everything else waits until the first frame is on screen.

- **Settings, in one read** (`DialerPrefs.loadChoices`): one at a time, about 30 reads landed after the first frame and changed rows already drawn.
- **Small copies of the last run**, in the cache folder: the newest 200 or so calls (`call_log.json`) and those callers' names, photos and the block list (`callers.json`, `ContactsRepository.saveCallers`). The whole call log and all contacts follow after the frame. Losing contacts access deletes the copies of contacts.
- **Not Firebase**: it starts 5 seconds after the first frame (`initCrashReporting`), or when a call's own report needs it, never in the process's first 5 seconds (`DialerApplication.awaitFirebase`). Its plugins register then too (`Engines.registerRest`). Dart errors before that wait for it; a native crash in those seconds shows only in Play's Android vitals. A new plugin that Dart uses in its first frame goes in `Engines.registerFirst`.
- **Not the Contacts tab**: `MainShell` builds it once contacts are read, or when it's opened.
- **Contacts are read and sorted off the UI thread** once there are more than a few hundred.

Tried and dropped: compiling the whole app ahead of time (no gain), and drawing the glass once early so its GPU pipelines exist (60 ms slower: it competes with Android setting up the window).

vivo V2413, 120 Hz, Android 17, profile build, medians of 5 cold starts, before → after (December 2026). The 5,000-contact column is from before Firebase left launch:

| | 312 contacts | 5,000 contacts |
|---|---|---|
| `TotalTime` | 590 → 472 ms | 591 → 456 ms |
| First frame on screen | 503 → 391 ms | 510 → 354 ms |
| Splash gone | 577 → 426 ms | 563 → 431 ms |
| Changes to rows already drawn | 17 → 0 | not counted |

The same phone held to slow cores, as a stand-in for weaker ones (medians of 5, 312 contacts). It can't imitate an old GPU or slow storage: in users' slowdown reports (December 2026), budget phones took a median 3.5 s to the first screen, 0.75 s of it the first draw.

| | 4 slow cores, Reduced effects | 1 slow core, effects Off |
|---|---|---|
| `TotalTime` | 792 → 641 ms | 1,277 → 892 ms |
| First frame on screen | 689 → 551 ms | 1,171 → 782 ms |
| Splash gone | 831 → 633 ms | 1,285 → 915 ms |

Incoming calls on the same two builds, at normal speed, from Telecom handing over the call to the call screen's first frame (the fake Test line, opening full screen): 299 → 240 ms with the app not running (medians of 5), and no real change with it running (84 → 95 ms, medians of 3, ranges overlap).

## Results

Add each phone's medians here (device, refresh rate, Android version, level, raster p90/p95, janky frames).

Galaxy S25 (SM-S931U1), 120 Hz (8.33 ms budget), `PERF_ONLY` runs, median of three:

| Scenario | Level | Raster p90 / p99 / max (ms) | Frames over budget (raster) |
|---|---|---|---|
| search (3× open, 1.5 s, Cancel) | full | 5.8 / 10.4 / 13.4 | 26 |
| search | reduced | 2.2 / 10.0 / 11.2 | 25 |
| search | off | 1.0 / 2.4 / 3.8 | 0 |
| call_details (1×, one run) | full | 6.4 / 13.6 / 45.0 | 18 |
| call_details | reduced | 6.9 / 13.6 / 41.6 | 17 |
| call_details | off | 1.4 / 7.8 / 35.0 | 2 |

The call background and the call screen (December 2026, Android 17; background_* from one run, call_screen_* medians of three; build and raster p90, ms):

| Scenario | Full | Reduced | Off |
|---|---|---|---|
| background_open | 1.1 / 1.9 | 1.4 / 1.5 | 1.2 / 1.1 |
| background_grow (3 times to the preview and back) | 0.8 / 3.6 | 0.8 / 3.8 | 0.7 / 2.4 |
| background_swipe (6 swipes) | 1.2 / 1.9 | 1.2 / 1.4 | 1.2 / 1.2 |
| background_pattern (3 patterns, 3 colours) | 0.6 / 1.6 | 0.6 / 1.5 | 0.6 / 1.2 |
| background_blur (dragged there and back) | 1.1 / 1.7 | 1.1 / 1.5 | 1.1 / 1.2 |
| background_preview | 1.3 / 2.7 | 1.3 / 2.8 | 1.3 / 2.0 |
| call_screen_gradient | 3.0 / 1.5 | 3.0 / 1.2 | 3.2 / 1.2 |
| call_screen_photo | 3.1 / 1.4 | 3.2 / 1.2 | 3.1 / 1.2 |
| call_screen_soft_photo | 3.3 / 1.4 | 3.2 / 1.2 | 3.2 / 1.1 |

Swiping the cards (one run, about 870 frames a level) draws none over budget (slowest build 6.7 ms, raster 6.3 ms), the buttons below moving over included. Its p90 never showed the stutter it first had: 8-12 ms builds only as a swipe started, passed a card and ended, because each rebuilt three whole call screens. Each card now keeps its call screen while it shows the same (`_scene` in `call_background_screen.dart`). Look at `max` and the janky counts too, not just p90.

Growing a card to the preview and back leaves 3-4 of 642 frames over budget (at most 9.4 ms): the one that takes the call's snapshot, and the one that lands. It was 26, up to 24 ms, while the route was opaque (the page below had to be drawn again as it started to shrink) and melted into the card with an `Opacity` as big as the screen (a new layer that size); `CardPageRoute` stays see-through and fades the snapshot's own paint instead.

The call screen's are the same as before backgrounds were rebuilt. Its fades once were small pictures made for each step of the dial pad's morph: that alone took raster p90 from 1.4 to 2.2 ms.

A ringing call on the locked Galaxy S25, from Android handing it over to the call screen's first frame, before → after (medians, back to back, fake Test line): 363 → 365 ms with the engine warm (10 and 8 rings), 405 → 374 ms cold (3 and 2). The background was ready 40 to 90 ms in, before the screen existed. It stays that way because `CallPictures.clear` keeps the last gradient: painted again for every call, it made the first frame about 15 ms later. Budget and midrange phones haven't been measured.

The search morph's slow frames are the first few of the open and of the close, where two pages of glass are on screen together (as in any page transition); the morph between them stays inside the budget.

Glass style › Liquid glass (Full effects only) draws the glass package's `GlassTabBar` instead of our call glass pill, and a `GlassContainer` for every other floating element (header pills, search, menus, action bars, dialogs), outside `MainShell`'s `BackdropGroup`. At Full refraction (`premium`) each surface has a blur/frost pass and a refraction pass; a `GlassBackdropGroup` (beside `MainShell`'s and each page's `BackdropGroup`) makes the side-by-side glass of a tab or page share one blur/frost read, so only refraction stays per surface. The nav bar stays out (it must see the keypad sheet under it; `GlassTabBar` groups its own glass), and so do menus, dialogs and modals (one surface over other glass). Glass under an `Opacity`, `ShaderMask`, `BackdropFilter` or `antiAliasWithSaveLayer` clip silently leaves the group. Light (`standard`) can't be grouped: the package draws it with a plain keyless `BackdropFilterLayer`. Automatic (`auto`, `LiquidQualityScope` in `lib/widgets/liquid_body.dart`) mounts the package's `GlassAdaptiveScope` around the app: it times the first ~180 frames, then keeps watching, capping every liquid surface from full refraction down to frost-free premium and then Light, never to minimal. Liquid glass on › Nav bar only is the cheapest liquid choice: one glass surface (the nav bar) instead of every pill. Its Full refraction effect (`GlassQuality.premium`) is a multi-pass shader with its own backdrop read every frame; Light (`standard`) is one lightweight shader. It's the user's opt-in, off by default: judge it in a `--profile` build on the Snapdragon phone.
