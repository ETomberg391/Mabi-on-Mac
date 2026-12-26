# Mabinogi on ARM Macs

> **Warning: Highly experimental / planning stage.** There is no working Apple Silicon build yet, and we do not currently have an M-series Mac to test on. Do not expect this repository to run Mabinogi today.

This is a separate project from [Mabi-on-arm](https://github.com/ETomberg391/Mabi-on-arm) (ARM64 Linux and Android) and [Mabi-on-Linux](https://github.com/ETomberg391/Mabi-on-Linux) (x86_64 Linux). The goal is to build an Apple Silicon (M1–M4) port of the same stack, with a native ARM64 Wine/FEX runner, a patched Nexon launcher/prefix installer, Direct3D 9 rendering through Metal, and the same NGS/BlackCipher compatibility work that got the ARM64 Android APK into the game.

## Status

- **Untested on Apple Silicon hardware.** No M-series Mac is currently available.
- **Planning document:** [`mabi-on-arm-Macs_plan.md`](mabi-on-arm-Macs_plan.md) covers the architecture, hardware target, gates, risks, and repository layout.
- No binaries, downloaders, releases, or a working runtime are published yet.
- **2026-12-25 — Android line parked; Mac is the active track.** The Android APK (`Mabi-on-arm`) reached in-game on a Razer Edge 5G with the verified working combo but is parked until a Snapdragon/Adreno phone with ≥12 GB RAM is available: a Pixel 6 (Tensor G1 / Mali-G78, FEX-based Hangover Wine) still dies inside the anti-cheat's private-ntdll map with the Edge's whole prefix transplanted. See [`docs/porting-checklist.md`](docs/porting-checklist.md) for the exact combo the Mac prefix must replicate (and where macOS is expected to differ) and [`scripts/p0_probe.sh`](scripts/p0_probe.sh) for the inventory probe to run first on a Mac.
- **Experimental cobble (`mac-experimental-1`, prerelease) — no binaries, untested on hardware.**
  [`docs/macos-experimental.md`](docs/macos-experimental.md) is the plan and contents: the runner
  build ([`build/wine-arm64-macos.sh`](build/wine-arm64-macos.sh): Wine 12.0-rc3 + Mach9 FEX patches
  + **the h5 NGS/BlackCipher patch set** [`patches/wine-h5/`](patches/wine-h5/)), the prefix builder
  ([`scripts/mabi-prefix-build.sh`](scripts/mabi-prefix-build.sh)), and the probes. **The runner must
  be built with the h5 patches** — unpatched upstream ARM64 macOS Wine+FEX builds (iagodpassos,
  callumgare, Hadron) are reference/base only, not a supported runner.

## Planned direction

The Mac project will follow the same shape as the ARM Android effort, adapted to macOS:

- Native **ARM64 Wine** (Wine 11.23+ / Wine 12 macOS) with **FEX** for 64-bit x86-64 (`libarm64ecfex.dll`) and 32-bit x86 (`libwow64fex.dll`/WoW64) Windows binaries.
- A **32-bit launcher gate** before downloading the ~16 GB client: the Nexon installer/launcher and its Electron/ART stack are 32-bit PE32, while `Client.exe` and the NGS/BlackCipher runtime are 64-bit.
- **Direct3D 9** through DXVK (1.10.3 first, then newer) via Vulkan/MoltenVK to Metal, with alternative Metal/D3D paths evaluated as needed.
- A prefix/launcher tool like the Android APK's Prepare/Install flow: DirectX/VC++ prerequisites, patched Nexon launcher `app.asar` with native ART/FFI, font/registry cleanup, and NGS/BlackCipher compatibility testing.
- **16 GB unified memory minimum** recommended (24–32 GB preferred); an 8 GB Mac is a boundary test only.
- Long-session soak testing to verify that ordinary NGS/BlackCipher play does not result in the 15–30 minute Wine kicks.

## Compliance stance

The goal is compatibility with NGS/BlackCipher for ordinary play on Apple Silicon — **not bypassing or tampering with anti-cheat**. We will not modify NGS/BlackCipher binaries, and no Nexon binaries, game client, account state, or logged-in prefix will be committed here. If the environment is rejected, that will be documented.

## Related

- [Mabi-on-arm](https://github.com/ETomberg391/Mabi-on-arm) — ARM64 Linux runner and Android APK; Razer Edge reached in-game (see `edge-device-needs.md` there).
- [Mabi-on-Linux](https://github.com/ETomberg391/Mabi-on-Linux) — x86_64 Linux project and full measurement notes.
- [`mabi-on-arm-Macs_plan.md`](mabi-on-arm-Macs_plan.md) — this repository's implementation plan.
- [`docs/porting-checklist.md`](docs/porting-checklist.md) — the verified working combo to replicate (DLLs, `DllOverrides`, registry env, launcher patches), macOS deltas, and the FEX/private-ntdll caveat.
- [`scripts/p0_probe.sh`](scripts/p0_probe.sh) — P0 inventory probe for the Mac (OS, hardware, Metal, Rosetta, Wine/FEX, optional P1 32/64-bit Wine gate).
- [`docs/macos-experimental.md`](docs/macos-experimental.md) — experimental release plan: runner build, h5 patch requirement, prefix builder, signing gate (cross-architecture entitlement), order of work, known unknowns.
- [`build/wine-arm64-macos.sh`](build/wine-arm64-macos.sh) — ARM64 macOS runner build (Wine 12.0-rc3 + Mach9 FEX patches + h5 patches + FEX 0.8.1 commit).
- [`patches/wine-h5/`](patches/wine-h5/) — the h5 compatibility patches (+ the new macOS SMBIOS-identity patch) and their provenance.
- [`scripts/mabi-prefix-build.sh`](scripts/mabi-prefix-build.sh) — macOS prefix builder for the verified working combo.
