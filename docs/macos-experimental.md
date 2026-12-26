# Experimental macOS release plan (runner + prefix builder)

Status 2026-12-25: **cobbled together, untested on Apple Silicon** (no M-series Mac available).
This is what an experimental Mabi-on-Mac release contains and the order to run it in.

## 1. What ships in `mac-experimental-1` (prerelease)

No binaries. A source tree with the runner build, the h5 patch set, the prefix builder, and the
probes:

| path | what |
|---|---|
| `build/wine-arm64-macos.sh` | builds the ARM64 macOS Wine runner: upstream **Wine 12.0-rc3** + Mach9 FEX-on-macOS patch series (23) + **our h5 patches (6)** + FEX (athei/FEX @ `a51beb13…`, wow64/arm64ec/unixlib) + libinotify-kqueue. Requires Apple Silicon + macOS 27+ + Xcode CLT + Homebrew (`bison freetype gnutls pkg-config cmake ninja git xz`). Outputs `dist/mabi-wine-12.0rc3-arm64-macos-h5.tar.xz` + `.sha256`. |
| `patches/wine-h5/` | the h5 NGS/BlackCipher compatibility set (identity, SMBIOS, env, LFH, rc3 smbios-compat) + the new macOS SMBIOS-identity patch. See its README. |
| `scripts/mabi-prefix-build.sh` | builds a prefix with the verified combo: DirectX Jun 2010 (18 DLLs), VC++ 2010 SP1 (16 DLLs), DXVK 1.10.3 (x64+x32), `DllOverrides` (30 names), Nexon prerequisite + Installer keys (5/5), registry env `FEX_SMCCHECKS=none` + `HODLL=libwow64fex.dll`. Downloads from Microsoft/GitHub, verified by sha256. |
| `scripts/p0_probe.sh` | P0 inventory + optional `--wine PATH` P1 gate (64-bit + 32-bit cmd in a throwaway prefix). |
| `docs/porting-checklist.md` | what the prefix must replicate from the verified Razer Edge combo, macOS deltas. |
| `mabi-on-arm-Macs_plan.md` | the project plan (P0–P5, risks). |

## 2. The runner rule: h5 patches are mandatory

**Do not ship or document an unpatched upstream macOS Wine build as the Mabi-on-Mac runner.**
Upstream ARM64 macOS Wine + FEX builds exist and are useful as a *base/reference* (they provide the
Mach9 FEX-on-macOS patch series and the FEX build recipe):

- `iagodpassos/wine-macos-arm64` — `wine-devel-12.0-rc3-macos-arm64.tar.xz` (81,859,600 B) — based
  on the same Wine tag, ships `libarm64ecfex.dll` / `libwow64fex.dll` (same emulator DLL names as
  the Android runner).
- `callumgare/wine-mac-builds` — `wine-macfixes-11.23-build9-macos-arm64.tar.xz` (FEX + DXMT).
- `Broyojo/hadron` — `Hadron-0.4.2.dmg` (full Wine+FEX+Metal stack).
- All of them are **missing the h5 set** (identity / SMBIOS / env / LFH) that the Razer Edge
  working combo needed for NGS/BlackCipher compatibility (see
  `Mabi-on-arm/docs/razer-edge-working-combo.md` and `edge-device-needs.md`). A user running one
  of those would be exposed to the same kicks the h5 patches were written to fix.

The build script is the only supported way to make the runner:

```sh
build/wine-arm64-macos.sh
```

### Patch series, verified on this host (no Mac needed)

From a clean `wine-12.0-rc3` checkout (`wine-mirror/wine`):

1. Mach9 patches (`iagodpassos/wine-macos-arm64` tag `v12.0-rc3`, `patches/wine/0001..0023`):
   **23/23 apply cleanly**.
2. `patches/wine-h5/01..06`: **6/6 apply cleanly** on top (`git apply --check`).

The only patch not written by Mabi-on-arm/-linux is `06-wine-12.0rc3-macos-smbios-identity.patch`:
the h5 SMBIOS identity work sits in Wine's `#ifdef linux` sysfs branch, so on macOS it would be
compiled out. Patch 06 adds the `__APPLE__` half (registry `HKLM\Software\Wine\Identity\SMBIOS`
overrides the IOKit `IOPlatformExpertDevice` answer: manufacturer/product/serial/UUID/BIOS/board/
chassis). It has **not been compiled** — first thing to check in a Mac build.

## 3. Prefix build

```sh
scripts/mabi-prefix-build.sh --runner <extracted runner dir> --prefix ~/Games/mabinogi/prefix
```

Then the Nexon launcher step (not automated here, no Nexon binaries in the repo):

1. `WINEPREFIX=… <runner>/bin/wine NexonLauncherSetup.exe /S`
2. run `nexon_launcher.exe` with `--disable-gpu --js-flags=--jitless --remote-debugging-port=9222`
   (Android workarounds — re-test on macOS; the CDP trusted-click for Play is portable);
3. patch `resources/app.asar` with the shims in `Mabi-on-arm/android/nexon-launcher-patches/`
   (`windows-api.js`, `ffi-napi-lib-ffi.js`, tooltip no-op — keep tooltip as a diagnostic toggle).

The prefix must end with the same values as the Edge combo (the checklist in
`docs/porting-checklist.md` §2 has the exact list; the builder writes them):

- DirectX Jun 2010 18 DLLs + VC++ 2010 SP1 16 DLLs, both bitnesses; DXVK 1.10.3 x64+x32;
- `DllOverrides` `native,builtin` for the 30 names incl. app-local VC++ 80/90/100/140;
- prereq/Installer keys 5/5 in both views;
- `HKLM\System\ControlSet001\Control\Session Manager\Environment`: `FEX_SMCCHECKS=none`,
  `HODLL=libwow64fex.dll` (registry — not the Unix env: the h5 `hide_wine_environment` patch hides it).

## 4. Signing: the macOS gate to know about before buying the Mac

The Mach9/iagodpassos/Hadron work shows macOS 27 requires the **restricted**
`com.apple.developer.cross-architecture-support` entitlement on the Wine loader to map the low 4GB
that 32-bit (i386/WoW64) Windows code needs — **the Nexon launcher is PE32**. It is self-serve in
the Apple Developer portal ("Cross-architecture Compatibility Framework" capability on the loader's
App ID, since 2026-09-29) but:

- it must come from a **provisioning profile** (Developer ID or macOS App Development);
- ad-hoc signed binaries carrying it are killed by AMFI;
- so a build machine needs an Apple Developer account (paid) + the loader's App ID/profile, or a
  development profile with the Mac registered.

`build/wine-arm64-macos.sh` builds the loader ad-hoc (`CODESIGN_IDENTITY=-`); signing with the
profile/entitlements is the next step on the Mac (see `scripts/sign.sh` in iagodpassos's repo and
`docs/apple-developer-setup.md` in Hadron for the entitlement list:
`cross-architecture-support`, `custom-x18-abi-toggle`, `cs.allow-jit`,
`cs.disable-executable-page-protection`, `cs.disable-library-validation`).

## 5. Order of work on the Mac (gates from the plan)

1. `scripts/p0_probe.sh` → P0 inventory (chip, RAM, macOS, Metal, Rosetta, Wine present).
2. `scripts/p0_probe.sh --wine <wine>` → P1 gate: 64-bit `cmd` and 32-bit `syswow64\cmd.exe` in a
   throwaway prefix; FEX DLLs present; FEX/WoW64/ARM64EC both work.
3. `build/wine-arm64-macos.sh` → runner tarball; verify the h5 patches took
   (`nt_get_version` exists / identity keys respected).
4. `scripts/mabi-prefix-build.sh` → prefix; then launcher install + asar patch.
5. Login → Play → record whether `Client.exe` + `BlackCipher64.aes` start and how long a session
   survives (the NGS soak from plan §5). Record the ntdll mapping layout (see
   `docs/porting-checklist.md` §3) — the Pixel 6/Tensor failure mode.

## 6. Known unknowns / untested parts

- `06-wine-12.0rc3-macos-smbios-identity.patch` never compiled.
- `03-wine-12.0rc1-env.patch` (`hide_wine_environment`) is in `dlls/ntdll/unix/env.c` — portable
  file, but not built on macOS yet; its interaction with macOS Wine's env handling is unverified.
- FreeType/GnuTLS: the build links Homebrew's dylibs (`brew install freetype gnutls`) instead of
  bundling them (iagodpassos's `bundle.sh` has the bundling recipe if a self-contained artifact is
  wanted).
- The Electron flags and the Start Mabinogi input workaround are Android/X-server findings — re-test
  on macOS.
- No Mac hardware has run any of this yet.
