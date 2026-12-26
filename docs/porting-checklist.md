# Porting checklist — what the Mac prefix must replicate

Source of truth for the verified recipe: `mabi-on-arm/docs/razer-edge-working-combo.md`
(verified in-game on a Razer Edge 5G, 2026-12-25) and `mabi-on-linux` notes. This file is the
Mac-facing summary: the pieces that are known to matter, the failure each one fixes, and where the
macOS stack is expected to differ.

## 1. The six pieces (and the failure each fixes)

| # | Piece | Failure without it (observed on Android/Linux) | macOS note |
|---|---|---|---|
| 1 | **DirectX Jun 2010 (18 DLLs) + VC++ 2010 SP1 runtime, both bitnesses** in `system32` / `syswow64` | Launcher/redist prerequisite modals; the guarded client rejects Wine stubs | same DLLs; fetch with the official redist + `cabextract` (brew) or port `mabi-on-arm/core/fetch_directx.sh` |
| 2 | **`DllOverrides` = `native,builtin`** for every Microsoft redistributable name, incl. the **app-local** VC++ 80/90/100/140 runtimes | `"An Error has occured while loading imports. Wrong DLL present."` dialog; client stuck at ~850 MB; else 4 × `handle_syscall_fault c0000005` and exit | same list; if the Wine build has `wine-12.0rc1-env.patch`-style h5 patches, verify the override names still take |
| 3 | **DXVK for both bitnesses** (`system32` x64 + `syswow64` x32) | DXVK 3.2.1 on Turnip/Adreno 660: `Skipping: … storageBuffer8BitAccess`, `No adapters found` → no D3D9 window, client exits after ~4–5 min | Adreno-specific; on Metal/MoltenVK test **1.10.3 first** (known baseline), then 3.2.1, mtld3d/DXMT (plan §4) |
| 4 | **Registry environment** `FEX_SMCCHECKS=none`, `HODLL=libwow64fex.dll` under `HKLM\System\ControlSet001\Control\Session Manager\Environment` | `BlackXchg.aes` (PE32) spins at ~200 % CPU under Box64 for 13+ min, `BlackCipher64.aes` never spawns | values must be in the **registry**, not only the process env: the h5 env patch (`hide_wine_environment`) hides the Unix env from the Windows block, and FEX/Hangover read the Windows env |
| 5 | **Launcher (Electron) flags + `app.asar` patches** | login page never finishes loading; V8 JIT hang under emulation; pure-JS shim missing; tooltip window paints/black covers | `--disable-gpu --js-flags=--jitless --remote-debugging-port=9222` were Android-specific workarounds — re-test on macOS; the `app.asar` patches (`windows-api.js` shim, `ffi-napi` stub, tooltip no-op, clean font registry) are the ported set (`mabi-on-arm/android/nexon-launcher-patches/`) |
| 6 | **Prerequisite / Installer keys** (5/5, both views) | DirectX / VC++ 2010 prerequisite dialogs reappear on Play | same keys (see §2.4) |

Order matters only in that 1–2 must be in place before the client's import guard passes, 3 before a
D3D9 device is created, and 4 before NGS hands off (`BlackXchg.aes` → `BlackCipher64.aes`).

## 2. Exact values

### 2.1 DirectX June 2010 (18 DLLs, both bitnesses)

`system32/` (x64) and `syswow64/` (x86), same names:
`d3dx9_43`, `d3dx10_43`, `d3dx11_43`, `d3dcsx_43`, `d3dcompiler_43`, `xaudio2_7`, `xactengine3_7`,
`xapofx1_5`, `xinput1_3`.

`xinput1_3.dll` must come from `APR2007_xinput_x86.cab` (PE32, 81 768 B) and
`APR2007_xinput_x64.cab` (PE32+, 107 368 B) — a staging script that skipped the x86 copy produced the
`Wrong DLL present` dialog.

### 2.2 VC++ 2010 SP1 runtime (10.0.40219 → nested `vc_red.cab`)

`F_CENTRAL_msvcr100_{x86,x64}`, `F_CENTRAL_msvcp100_{x86,x64}`:

| file | tree | bytes |
|---|---|---|
| `msvcr100.dll` | `system32` | 829 264 |
| `msvcr100.dll` | `syswow64` | 773 968 |
| `msvcp100.dll` | `system32` | 608 080 |
| `msvcp100.dll` | `syswow64` | 421 200 |

Read back md5/size for every placed file.

### 2.3 `DllOverrides` (`user.reg` `[Software\\Wine\\DllOverrides]`) — `native,builtin`

```
d3d8, d3d9, d3d10core, d3d11, dxgi
d3dx9_43, d3dx10_43, d3dx11_43, d3dcsx_43, d3dcompiler_43
xaudio2_7, xactengine3_7, xapofx1_5, xinput1_3
msvcr100, msvcp100
msvcp140, vcruntime140, vcruntime140_1, concrt140, vccorlib140
msvcp80, msvcr80, msvcp90, msvcr90
```

The last two lines are the easily missed ones: `appdata/` ships genuine Microsoft `msvcp140.dll`,
`vcruntime140.dll`, `vcruntime140_1.dll`, `concrt140.dll`, `vccorlib140.dll`, `msvcp80/90.dll`,
`msvcr80/90.dll`, yet Wine loads its builtin unless pinned.

### 2.4 Prerequisite / Installer keys (5/5)

- `HKCU\Software\Nexon Launcher\Prerequisites\directx`
- `HKLM\Software\Classes\Installer\Products\{1926E8D15D0BCE53481466615F760A7F}` (x86, ProductName
  "Microsoft Visual C++ 2010  x86 Redistributable")
- `HKLM\Software\Classes\Installer\Products\{1D5E3C0FEDA1E123187686FED06E995A}` (x64)
- both `Wow6432Node\Classes\Installer\Products\{…}` mirrors
- `HKCU\Software\Nexon\NGS\NGService\0`

### 2.5 Registry environment

`HKLM\System\ControlSet001\Control\Session Manager\Environment`:
`FEX_SMCCHECKS=none`, `HODLL=libwow64fex.dll`.

### 2.6 Not needed (contrary to earlier notes)

- `NGService.exe` / `C:\ProgramData\Nexon\NGS` / `Services\NGS` — absent in the verified working prefix.
- DroidDeck-patched FEX — stock Hangover 12.0-rc3 FEX + the registry env reached in-game.
- `identity.env` / SMBIOS machinery — the runner's compiled h5 patches were enough.

## 3. Where the Mac fuzzing starts (differences, not answers)

- The h5 Wine patches (`mabi-on-arm/build/wine-12.0rc1-{identity,smbios,env,lfh}.patch`) must be
  rebased onto Wine 11.23+/12 native ARM64 macOS (plan §3.1). Whether `hide_wine_environment` is
  kept decides whether `FEX_SMCCHECKS`/`HODLL` must go via the registry as on Android.
- Android's Turnip/`turnip,zink` is an Adreno driver path; on macOS the chain is
  D3D9 → DXVK → Vulkan → MoltenVK/KosmicKrisp → Metal. DXVK 1.10.3 is the known baseline.
- `--disable-gpu --js-flags=--jitless` and the pointer MOVE+DOWN+UP workaround for
  **Start Mabinogi** are Android/X-server quirks — re-test on macOS; the CDP trusted-click approach
  for the launcher's Play button (`--remote-debugging-port=9222`) is portable.
- The tooltip-window suppression (`nexon/app/main/windows-handler.js`) was Winlator's missing
  XShape; keep it as a diagnostic toggle on macOS (plan §3.2).
- **FEX host environment can fail where a Snapdragon did not**: on the Pixel 6 (Tensor G1, FEX) the
  client died in the anti-cheat's private-ntdll map (`RPC_S_SERVER_UNAVAILABLE` →
  `FLT_DIVIDE_BY_ZERO` → AV at `ntdll+0xfee20` → `c0000026` loop) even with the Edge's whole prefix
  transplanted. The one visible difference was the ntdll mapping layout (Edge main ntdll `0x150000`,
  private copy `0x5f00000`; Pixel main `0x6f55bc4c0000`, private copy `0x10f0000`). Record the ntdll
  base addresses on the Mac in P1/P3 and treat this path as a gate.
