# Device tiers research

Why `DeviceTier.kt` puts each phone chip at Off, Reduced or Full visual effects by default (Settings › Reduce visual effects and Call screen effects, until the user picks a level).

- [report.md](report.md): the findings, the tier table keyed by the strings Android reports (`Build.SOC_MODEL`, `ro.board.platform`, GL renderer), and what is verified vs inferred.
- [notes/](notes/): the raw research notes with sources: MediaTek, Qualcomm and Exynos, the South Asia market with Unisoc, and runtime detection with blur cut-offs.

Researched November 2026 for 1.0.0-beta.8. The tiers come from GPU benchmarks, not measured blur frame times: when Crashlytics lag reports (keys `device_soc`, `device_gpu`, `effects_default`, `effects_source`) show a chip lagging at its default, move it in `DeviceTier.kt` and note it here.

## Moved since

- **December 2026: Snapdragon 6 Gen 4 (`SM6650`) and 7s Gen 3/7s Gen 4 (`SM7635`), Adreno 810, from Full to Reduced.** In lag reports from 1.0.0 to 1.3.2 at Full, the main app's median frame took longer to draw than 120 Hz allows (8.3 ms) in 44 of 49 from `SM6650` (typically 11.5 ms with Edge glow, 16.2 ms with Liquid glass) and 5 of 5 from `SM7635` with Edge glow (10.7 ms). One `SM6650` phone at Off took 4.5 ms. No report came from either chip at Reduced, so that level is the next step down, not a measured fix: weaker Adreno phones (`SM6450`, `SM7435`) still took 19–24 ms there. If these chips keep lagging at Reduced, move them to Off. The call screen, which shares the default, was within budget at Full (2–7 ms in 5 `SM6650` reports).
