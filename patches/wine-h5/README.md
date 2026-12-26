# `patches/wine-h5/` — h5 compatibility patches for the Mac runner

Carried over from `Mabi-on-arm/build` (the NGS/BlackCipher compatibility set the Razer Edge
working combo ran on). **The Mac runner must include these — an unpatched upstream Wine
(iagodpassos, callumgare, Hadron, …) is not a supported runner for Mabi-on-Mac.**

| file | source (`Mabi-on-arm/build/`) | what it does |
|---|---|---|
| `01-wine-12.0rc1-identity.patch` | `wine-12.0rc1-identity.patch` | prefix identity: `HKLM\Software\Wine\Identity` overrides for iphlpapi adapter names/MAC, mountmgr drive identity, Windows version/build strings (`nt_get_version` etc.), wineboot/winecfg/winedbg/winetest/winver/wscript |
| `02-wine-12.0rc1-smbios.patch` | `wine-12.0rc1-smbios.patch` | firmware table (SMBIOS) from `HKLM\Software\Wine\Identity\SMBIOS` instead of host sysfs (Linux branch) |
| `03-wine-12.0rc1-env.patch` | `wine-12.0rc1-env.patch` | `hide_wine_environment()`: the Windows environment block no longer carries the Unix environment; `WINE_HIDE_ENV=0` restores upstream |
| `04-wine-12.0rc1-lfh.patch` | `wine-12.0rc1-lfh.patch` | ntdll LFH: reuse free blocks of partially used groups |
| `05-wine-12.0rc3-smbios-compat.patch` | `wine-12.0rc3-smbios-compat.patch` | wineboot smbios: `get_smbios_string()` returns `WCHAR *` on 12.0-rc3 (apply after 01–04) |
| `06-wine-12.0rc3-macos-smbios-identity.patch` | **new for the Mac** | the `__APPLE__` half of `02`/`05`: IOKit's `IOPlatformExpertDevice` values are overwritten by `HKLM\Software\Wine\Identity\SMBIOS` (`SystemManufacturer`, `SystemProductName`, `SystemSerial`, `UUID`, `BIOS*`, `BaseBoard*`, `Chassis*`, `SystemVersion`, `SystemSKU`, `SystemFamily`) |

## Order and base

Base: upstream **`wine-12.0-rc3`** (`https://github.com/wine-mirror/wine.git`, tag `wine-12.0-rc3`).

The build script (`build/wine-arm64-macos.sh`) applies, in order:

1. the Mach9 FEX-on-macOS patch series (23 patches) — `patches/wine/*.patch` of
   `iagodpassos/wine-macos-arm64` tag `v12.0-rc3` (Mach9, Alexander Theißen, zlib/LGPL);
2. **these six patches, in file-name order.**

Validated 2026-12-25 on the plain source tree: Mach9 23/23 apply cleanly, then h5 6/6 apply
cleanly (`git apply --check`). The macOS-only patch 06 could not be compiled (no Mac at the time) —
it is the first thing to check on a Mac build.

## Notes

- `03` (env) + `02`/`06` (SMBIOS) + `04` (LFH) + `01` (identity) are the set that matters for
  NGS/BlackCipher compatibility (see `mabi-on-arm/docs/razer-edge-working-combo.md`). With `03`
  applied, `FEX_SMCCHECKS`/`HODLL` must be in the registry `Session Manager\Environment` (the
  prefix builder writes them) — the Unix env no longer reaches the Windows block.
- The Android-only `wine-12.0rc3-android-tmp.patch` (wineserver tmp dir) is **not** carried:
  macOS has no `/tmp/.wine-*` permission problem.
- `01`'s `dlls/ntdll/unix/system.c` hunk changes the generic `#else` `create_smbios_data()`;
  `06` does the same for the `__APPLE__` branch (the `#ifdef linux` sysfs block that `02` edits is
  not compiled on macOS).
