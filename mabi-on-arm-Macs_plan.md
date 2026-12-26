# Mabinogi on Apple Silicon — `Mabi-on-Mac` plan

Status: planning document, 2026-12-22. No Apple Silicon hardware has been tested yet.

This is intentionally separate from `mabi-on-arm` (ARM64 Linux/Android). It covers a new repository,
`Mabi-on-Mac`, and the last hardware class in the project: Apple Silicon Macs (M1–M4).

## 0. End goal and constraints

Mabinogi changed its anti-cheat/ToS enforcement in September 2026. Ordinary Wine sessions were
reported as kicked after roughly 15–30 minutes, including players not running cheat software. The
project goal is **compatibility and compliance, not bypassing or tampering with NGS/BlackCipher**:
make the Wine/ARM stack present a sufficiently normal Windows environment that an ordinary player is
not kicked merely for playing on Linux/ARM/macOS.

Existing progress:

- x86_64 Linux runner/prefix (`Mabi-on-Linux`) works with the h5/identity/SMBIOS/env/LFH hardening
  patches, launcher patches, DXVK, DirectX/VC++ prerequisites and BlackCipher/NGS handling; long
  sessions have been observed on Steam Deck (84 minutes without a kick in the current notes).
- ARM64 Android reached **in-game** on a Razer Edge 5G (walking/attacking verified) after the on-device
  fixes; the 8 GB phone was eventually killed by Android LMK, not by the game.
- Apple Silicon is the remaining target: we need to get a machine, prove the 32-bit launcher and
  64-bit client both run natively under ARM64 Wine/FEX, render D3D9, and survive NGS long enough to be
  useful.

**2026-12-25 update — Android parked, Mac active.** Android bring-up now waits for a
Snapdragon/Adreno phone with ≥12 GB RAM (the Razer Edge 5G working combo is in
`mabi-on-arm/docs/razer-edge-working-combo.md`). A Pixel 6 (Tensor G1 / Mali-G78, GrapheneOS,
Android 17, kernel 6.1.182, 7.6 GiB, no root) ran the arm64-v2 APK to launcher login + Play, then the
client died in the anti-cheat's private-ntdll map (`RPC_S_SERVER_UNAVAILABLE` → `FLT_DIVIDE_BY_ZERO`
→ AV at `ntdll+0xfee20` → `c0000026` loop), identical with the Edge's whole `.wine` prefix
transplanted and identical runner binaries/`Client.exe`; the one visible difference was the ntdll
mapping layout (Edge `0x150000`/`0x5f00000` vs Pixel `0x6f55bc4c0000`/`0x10f0000`). This is a direct
risk for a FEX-based ARM64 Mac: record the ntdll base addresses early in P1 and gate P3 on that path.
The exact combo the Mac prefix must replicate is in `docs/porting-checklist.md`.

**Non-goals / rules**

- Do not modify, patch, disable, or reverse-engineer NGS/BlackCipher binaries.
- Do not ship Nexon binaries, the game client, account state, or a logged-in prefix in the repository.
- Do not make “always disable anti-cheat” a solution. If NGS rejects the environment, document the
  rejection and improve compatibility evidence; do not hide it.
- The Mac port should preserve the same observable behavior as the working Linux runner where possible.

## 1. Why Apple Silicon is a distinct problem

### 1.1 Architecture mix is the first blocker

Mabinogi is not one architecture:

- 32-bit PE32 (x86): `NexonLauncherSetup.exe`, `nexon_launcher.exe`, the Electron `nexon_client.exe`
  processes, `Mabinogi.exe`, the legacy client path; the launcher's native FFI/ART service also lives
  here.
- 64-bit PE32+ (x86-64): the newer `Client.exe`, `nexon_x64.dll`, `BlackCipher64.aes`, and the game's
  64-bit runtime.

The working ARM64 runner solves this with two emulators: `libarm64ecfex.dll` (x86-64 → ARM64EC/FEX)
and `libwow64fex.dll` or `wowbox64.dll` (x86-32 → WoW64). Any Mac plan must prove **both** paths in
one usable prefix, not just launch a 64-bit probe.

### 1.2 Rosetta 2 is not a complete answer

- Rosetta 2 translates x86-64 Mac code; it is not a 32-bit x86 Windows emulator. The launcher and
  installer are 32-bit PE32.
- Apple has announced Rosetta is going away after macOS 27 (current reporting, late 2026). Building a
  long-term port on Rosetta is a dead end.
- CrossOver 27 (June 2026) is Apple-Silicon-only and explicitly removes 32-bit bottle support.
- GPTK/Whisky historically run x86-64 Wine under Rosetta and target x86-64 Windows games; they are
  useful for D3DMetal baselines but do not solve the 32-bit launcher requirement.
- **Native ARM64 Wine + FEX is the primary route**, not a Rosetta wrapper.

### 1.3 Current macOS Wine/FEX landscape (as of December 2026)

Useful current facts to re-check on the actual Mac:

- Wine 11.23 (27 Nov 2026) added native **ARM64 macOS** support, with AVX support in 32-bit emulation
  on ARM64; reporting says the native ARM64 build targets macOS 27. This is the first upstream Wine
  line that runs natively on Apple Silicon instead of Rosetta.
- CrossOver 26/27 ships ARM64 Wine + FEX; CrossOver 27 drops 32-bit bottles and Intel Macs, so it is
  a benchmark/possible launcher workaround, not automatically the production answer.
- Hadron (`Broyojo/hadron`) is an open-source Proton-style macOS Apple Silicon stack: native arm64
  Wine + FEX ARM64EC/WoW64 emulator + Metal (DXMT, mtld3d, KosmicKrisp) and no Rosetta. Its
  architecture docs document macOS constraints: low-4GB mappings need the cross-architecture
  entitlement on macOS 26.4+, RWX is restricted, x18 must be preserved, etc. These constraints matter
  to any custom Wine/FEX build.
- Ferrum (`PyroSoftPro/Ferrum`) / Bourbon is a closed-source FEX-on-Apple-Silicon experiment, not yet
  end-to-end game ready per its FAQ; useful as a reference, not a dependency.
- Apple Metal is the only practical GPU path; Vulkan is via MoltenVK/KosmicKrisp or equivalent.
  macOS has no native Vulkan driver. Mabinogi uses D3D9, so the candidate chain is
  D3D9 → DXVK/WineD3D/DXMT → Vulkan/Metal.

## 2. Recommended architecture

### Primary: native ARM64 Wine + FEX (no Rosetta)

Target stack:

```
Mabinogi PE32 / PE32+ Windows binaries
        │
        ▼
Wine 11.23+ / Wine 12 ARM64 macOS (native Mach-O)
  ├─ 32-bit x86: libwow64fex.dll (FEX) / wow64
  ├─ 64-bit x86-64: libarm64ecfex.dll (FEX) / ARM64EC
  └─ Windows services, registry, launcher ART/RPC
        │
        ├─ D3D9 → DXVK (starting with 1.10.3, then newer) → Vulkan → MoltenVK → Metal
        │           (fallbacks: WineD3D/OpenGL, mtld3d/DXMT if needed)
        └─ audio (CoreAudio/Wine), macOS windowing, input
```

Reasons:

1. It is the only route that can run **both** the 32-bit launcher and 64-bit client without Rosetta.
2. It gives us the same control over the Wine/prefix/registry/environment as the working Linux runner.
3. It avoids the Rosetta 2 retirement risk.
4. We can port the working h5 compatibility patches and launcher/prefix fixes from `mabi-on-arm` and
   `Mabi-on-Linux` rather than inventing a new compatibility layer.

Build candidates in order:

1. **Wine 11.23+ / Wine 12 native ARM64 on macOS** + FEX ARM64EC/WoW64 emulator DLLs; initially
   evaluate Hadron's build/patches as the macOS ARM64/FEX reference or build our own fork.
2. **CrossOver 26.x/27** as a commercial baseline for launcher/login/rendering and for comparing NGS
   behavior; verify whether its 32-bit path still exists in the version available.
3. **GPTK/Whisky** as a Rosetta + D3DMetal baseline for 64-bit client rendering only; not a final
   launcher solution.
4. **ARM64 Linux VM** (UTM/OrbStack/Parallels running our existing `mabi-on-arm`/Linux runner) as a
   contingency. It proves the server/account side while native Mac work continues, but it is not a
   native Mac solution and may present a different Linux fingerprint to NGS.

### 32-bit launcher gate (go/no-go before a 16 GB download)

Before spending time on the full client:

- Run a 32-bit PE probe and `NexonLauncherSetup.exe` under native ARM64 Wine + FEX.
- Verify `nexon_launcher.exe` starts its Electron/`nexon_client.exe` processes.
- Verify the launcher's native FFI/ART path (`artcore.dll`) works without the pure-JS FFI stub:
  ART must load and `Client.exe` must not show `Failed to Init NXALauncher`.
- If 32-bit FEX/WoW64 is not usable on the chosen macOS/Wine build, stop and pivot (CrossOver with a
  32-bit path, a 32-bit launcher workaround, or an ARM64 Linux VM); do not download the game first.

## 3. Porting the known fixes

### 3.1 Wine runner patches

From the Linux/ARM runner, port and re-verify:

- identity (`iphlpapi`/`mountmgr`/`ntdll`/`wineboot`) — Windows identity/registry consistency.
- SMBIOS type 0–3 masking/identity profile.
- hidden Unix environment / Windows environment sanitization.
- LFH heap reuse patch.
- Architecture-independent fixes must be rebased onto Wine 11.23/12 macOS ARM64.
- Android-specific `wineserver` temp-dir patch is not needed on macOS; audit paths for
  `~/Library/Application Support/...` and macOS sandbox/TCC behavior.
- macOS-specific build work: FEX ARM64EC/WoW64, low-memory mappings/x18 entitlement where required,
  code signing/notarization for a distributable app. Keep the runner usable as an unsigned
  developer build during bring-up.

**Runner build (2026-12-25).** `build/wine-arm64-macos.sh` builds native ARM64 macOS Wine 12.0-rc3
+ the Mach9 FEX-on-macOS patch series (iagodpassos/wine-macos-arm64 `v12.0-rc3`) + **the h5 patch
set** (`patches/wine-h5/`: identity, SMBIOS, env, LFH, rc3 smbios-compat + a new macOS
SMBIOS-identity patch) + FEX (athei/FEX @ `a51beb13…`). No unpatched upstream ARM64 macOS Wine build
(iagodpassos, callumgare, Hadron) is a supported runner — they lack the h5 set. Verified on the
host: Mach9 23/23 then h5 6/6 apply cleanly on a clean `wine-12.0-rc3` tree; patch 06 has not
been compiled yet. See `docs/macos-experimental.md` for the experimental release plan and the
signing gate (`com.apple.developer.cross-architecture-support` entitlement from a provisioning
profile).

Do not carry over Android-specific failures as Mac assumptions: e.g. the Android Turnip/Adreno
DXVK 1.10.3 requirement is a GPU-driver issue, not automatically a Metal requirement. Test both DXVK
1.10.3 and 3.2.1 on each Mac.

### 3.2 Prefix prerequisites

The same on-device prefix fixes from `edge-device-needs.md` apply, adapted to a non-root Mac prefix:

- genuine Microsoft DirectX Jun2010 + VC++ 2010 DLLs in `system32`/`syswow64`;
- `native,builtin` overrides for those DLLs;
- DirectX prerequisite key `HKCU\Software\Nexon Launcher\Prerequisites\directx`;
- VC++ 2010 product keys without braces in both 64-bit and 32-bit registry views
  (`...\Installer\Products\1926E8D15D0BCE53481466615F760A7F`,
  `...\1D5E3C0FEDA1E123187686FED06E995A` + `Wow6432Node`);
- patched Nexon launcher `app.asar`: **original `ffi-napi/lib/ffi.js`** for ART/`artcore.dll`, the
  pure-JS `windows-api.js` shim, hidden tooltip (Winlator's X server issue is Android-specific, but
  keep the diagnostic toggle), clean font registry;
- NGS/BlackCipher state: game-provided `BlackCipher64.aes`; `NGService.exe`/registration as a
  test variable, not a promise. On Edge the working state had `NGService.exe` on disk and
  `sc delete NGS` while BlackCipher ran; test both registered/stopped/removed states on Mac;
- check `LexianClientWrapper.dll` / `tcUserPolicy.dll` missing-module behavior; Edge used diagnostic
  copies of `nexon_x64.dll` in `appdata`. Do not mistake stand-ins for real fixes.

### 3.3 Launcher and NGS compatibility

- Keep the launcher alive through NGS/BlackCipher initialization. Never kill `nexon_client.exe` just
  because `client.exe` appeared; that produces `Failed to Init NXALauncher`.
- `BlackCipher64.aes` remains resident during play, so “wait until BlackCipher exits” is not a valid
  readiness test.
- The eventual memory cleanup, if any, must wait for a rendered `client.exe` window and proven NGS
  initialization; on macOS memory pressure is different from Android LMK and should not require
  killing the launcher on a 16 GB+ machine.
- Capture NGS/BlackCipher logs and process state before changing anything. Separate:
  - launch/initialization failure (`Failed to Init NXALauncher`, missing DLL, ART RPC),
  - graphics failure (DXVK / D3D9 / Metal),
  - anti-cheat rejection/kick (timing, dialog text, server disconnect),
  - host crash (Wine/FEX/Metal).

## 4. Graphics plan

Mabinogi's game client is D3D9. Start with the path that is already known to work in the ARM64
project and isolate variables:

1. **DXVK 1.10.3 x64** → MoltenVK/Vulkan → Metal (baseline; Adreno required DXVK 1.10.3 because DXVK
   3.2.1 lacked `storageBuffer8BitAccess`; Apple may differ).
2. **DXVK 3.2.1 x64** (if the macOS/MoltenVK/Metal feature set permits).
3. **mtld3d / DXMT** (Hadron's Metal-direct D3D paths) as an alternative if DXVK/MoltenVK is slow or
   incompatible.
4. **WineD3D/OpenGL** only as a diagnostic fallback (Apple OpenGL stops at 4.1; not a likely final
   path).
5. **D3DMetal/GPTK** as a Rosetta/x86-64 baseline for rendering and performance comparison; licensing
   and x86-64-only nature make it non-primary for the native ARM64 repo.

Acceptance: login UI and the game world render with no D3D/DXVK fatal errors, acceptable frame pacing
on the chosen Mac, and no graphics-driver resets. Test 1280×720 and 1920×1080, windowed and
fullscreen, and both native Retina scaling and external display if available.

## 5. NGS/compliance measurement plan

The September 2026 enforcement changes mean “it boots” is not success. Build a measured soak harness:

- Run unchanged Windows binaries; do not modify BlackCipher/NGS files.
- Capture from the first client launch: `client.exe` start/stop times, `BlackCipher64.aes` lifecycle,
  `nexon_client.exe` PIDs/RSS, Wine debug/SEH output, DXVK log, NGS/BlackCipher logs, and the exact
  game dialog/server disconnect text and elapsed session time.
- Establish a Windows reference and an x86_64 Linux reference session trace; compare observable
  identity/system properties (CPU, SMBIOS, GPU, OS version, locale, MAC/network, Wine version, host
  paths) and remove unintended Unix/macOS leakage.
- Track kick times across repeated sessions. Target: no anti-cheat kick in a multi-hour normal play
  session (start with 2 hours, then 4+ hours), not just surviving the 15–30 minute window.
- A kick is a compatibility defect until evidence shows the server is rejecting the Wine/translation
  environment categorically. Document either outcome; never ship a workaround that evades detection.

## 6. Hardware and test matrix

Minimum practical machine: **Apple Silicon with 16 GB unified memory** (24–32 GB preferred for
launcher + client + D3D translation + macOS). An 8 GB Mac may boot but memory pressure/swap is a poor
development target; the Android Edge already established that ~5+ GB of launcher+client memory is the
baseline.

| Target | Why |
|---|---|
| M1/M2 16 GB, macOS 27 | minimum native ARM64 Wine 11.23+ / FEX target |
| M3/M4 Pro 18–24 GB | realistic performance target; better Metal GPU |
| macOS 26.x (if supported) | fallback/comparison with Rosetta/CrossOver/GPTK; verify 32-bit path |
| 8 GB Mac (if available) | boundary/swap test only; not recommended |

Record exact macOS build, chip, RAM, display, Metal/Vulkan versions, Wine build, FEX build, DXVK
version, prefix state, and whether Rosetta is installed. Do not assume Rosetta is absent on a used
Mac.

## 7. Phased milestones and gates

### P0 — Acquire Mac + inventory (1 session)

- Borrow/obtain an M-series Mac, ideally 16 GB+, on macOS 27 (or verify a path to it).
- Run baseline probes: `sw_vers`, `uname -m`, `sysctl hw.memsize`, Metal device, x86_64/32-bit
  execution support, Rosetta status, `wine --version` (if present), CrossOver/GPTK availability.
- Deliverable: hardware/test matrix filled in, chosen primary stack, go/no-go on macOS version.

### P1 — Native ARM64 Wine + FEX smoke (gate)

- Build/acquire Wine 11.23+/12 ARM64 macOS + FEX ARM64EC + WoW64/FEX.
- Create a fresh prefix in app/user storage; verify 64-bit `cmd` and 32-bit `syswow64\cmd` under
  FEX; run a 32-bit installer/launcher probe.
- Deliverable: reproducible build commands and a tiny ARM64 Wine prefix smoke test.
- **Gate:** if 32-bit FEX/WoW64 cannot run or is blocked by macOS entitlements, pivot before the
  16 GB download.

### P2 — Launcher, ART, login, game download

- Apply the launcher `app.asar` patches (ART native FFI, registry shim, tooltip/fonts), DirectX/VC++
  prerequisites, and if needed the launcher runtime fixes.
- Log in; download ~16 GB client; confirm `artcore.dll`/ART RPC and no `Failed to Init NXALauncher`.
- Deliverable: `Mabi-on-Mac` prefix installer + launcher patch script; login/game-install log.

### P3 — Client, BlackCipher/NGS, D3D9

- Launch client; verify 64-bit `Client.exe` + `BlackCipher64.aes`; capture NGS/BlackCipher logs;
  resolve directx/VC++ and missing client DLL issues.
- Bring up D3D9 via DXVK 1.10.3 → MoltenVK; verify login screen and in-game world; input/walk/attack.
- Deliverable: first native Apple Silicon in-game screenshot/log and failure table.

### P4 — Compliance and stability soak

- Run 2h, then 4h+ sessions; repeat across M1/M2/M3/M4 if available; compare identity/system
  telemetry to Windows/Linux references; port h5 patches; iterate.
- Deliverable: NGS soak report (kick times, dialogs, logs, system state), known limitations.
- **Gate:** if NGS rejects categorically regardless of compatibility fidelity, stop and document; do
  not turn the project into anti-cheat evasion.

### P5 — Packaging and `Mabi-on-Mac` repository

Create the separate GitHub repo only after P1/P2 data exists:

```
Mabi-on-Mac/
  README.md
  docs/macos-plan.md
  edge-device-needs.md (adapted as macos-device-needs.md)
  build/{wine-arm64-macos,fex-macos,dxvk-macos,runner-package}
  patches/{wine,launcher,fex,prefix}
  scripts/{install-prefix,launch,soak,collect-logs}
  frontend/ (CLI first; later Swift/WKWebView wrapper reusing index.html)
  releases/ (runner/launcher; no Nexon assets)
```

Deliver clean releases only after NGS/compliance results; include third-party licenses and no Nexon
binaries or account/prefix state. Sign/notarize the app only once the runtime is stable.

## 8. Top risks and mitigations

| Risk | Impact | Mitigation |
|---|---|---|
| Native ARM64 Wine/FEX 32-bit path missing or blocked | launcher/installer cannot run | P1 gate before download; test CrossOver 26 32-bit/ARM64 path and ARM64 Linux VM fallback; do not assume Rosetta handles PE32 |
| FEX host fails at the anti-cheat's private-ntdll map (observed on Pixel 6 / Tensor G1) | client dies right after Play even with a verified prefix + runner | record ntdll base addresses (main + private copy) in P1; keep a Snapdragon/Adreno reference device; compare against the Edge layout (`0x150000`/`0x5f00000`) |
| macOS 27 versions/memory entitlements | FEX/Wine fails to map low memory / JIT | Use documented Hadron/Wine patches; verify macOS version and provisioning entitlements; keep macOS 26 comparison |
| Rosetta 2 retirement | Rosetta/GPTK path is temporary | native ARM64 Wine + FEX primary; GPTK only baseline |
| D3D9 performance via DXVK/MoltenVK | unplayable FPS or rendering glitches | benchmark DXVK 1.10.3/3.2.1, mtld3d/DXMT; tune resolution; compare GPTK/D3DMetal |
| NGS/BlackCipher rejection on macOS | kicks after 15–30 min | port h5 identity/SMBIOS/env/LFH, remove host leakage, log/compare, soak; accept/document if categorical |
| 32-bit Electron launcher + native FFI | ART RPC/launcher failure | keep original `ffi.js`; patch only `windows-api.js`; test `artcore.dll`/RPC early |
| Memory pressure | swap slowdown/OOM | 16 GB minimum target; do not auto-kill launcher; measure RSS |
| Apple code signing/notarization | distributed app blocked | ad-hoc dev build first; sign/notarize at packaging; FEX/Wine entitlements |
| Anti-cheat policy/ToS | account risk | compatibility-only, no tampering/evasion; document risks; test with an account you can afford to lose |

## 9. Open decisions for the next session

1. Which exact Mac can we get (chip, RAM, macOS version)? 16 GB+ strongly preferred.
2. Build our own Wine 11.23+/12 ARM64 macOS + FEX, or start from Hadron's patches/build scripts and
   layer our h5 fixes? Recommendation: **start from the smallest native ARM64 Wine+FEX build that
   runs 32-bit and 64-bit PE probes**, then port h5/launcher fixes; keep Hadron as reference.
3. Is CrossOver 26.x/27 available on the Mac for a quick 32-bit/launcher + NGS baseline?
4. Which D3D9 backend works first on the actual GPU: DXVK 1.10.3/MoltenVK, DXVK 3.2.1, mtld3d/DXMT,
   or GPTK D3DMetal baseline?
5. Does NGS accept the Mac ARM64/FEX host at all after compatibility fidelity work? This is the
   project-wide go/no-go for “Mabinogi on Mac” as a supported target.

## References (checked 2026-12-22)

- Wine releases page / Wine 11.23 native ARM64 macOS and AVX in 32-bit emulation on ARM64:
  https://gitlab.winehq.org/wine/wine/-/releases
- Wine 11.23 ARM64 macOS coverage:
  https://www.heise.de/en/news/Wine-for-Mac-adds-native-ARM64-support-on-macOS-11545090.html
  https://bytewider.com/news/wine-11-23-arm64-macos/
- CrossOver 27 (Apple Silicon-only, 32-bit bottles removed):
  https://www.codeweavers.com/blog/mjohnson/2026/6/11/whats-in-and-whats-out-for-crossover-27
- Hadron architecture (native arm64 Wine + FEX ARM64EC/WoW64 + Metal; macOS constraints):
  https://github.com/Broyojo/hadron/blob/main/docs/architecture.md
- Ferrum FAQ (FEX on Apple Silicon, closed source, not yet end-to-end game ready):
  https://github.com/PyroSoftPro/Ferrum/blob/main/docs/faq.md
- Rosetta 2 retirement / macOS 27 context:
  https://bridgeplay.dev/guides/rosetta-after-macos-27
- Existing project evidence: `mabi-on-arm/README.md`, `mabi-on-arm/edge-device-needs.md`,
  `mabi-on-arm/notes/android-apk-plan.md`, `mabi-on-linux/notes/arm64-support.md`.
