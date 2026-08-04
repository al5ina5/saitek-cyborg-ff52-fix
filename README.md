# Saitek Cyborg 3D Rumble Force: modern Windows force-feedback fix

Search terms: `Saitek Cyborg 3D Rumble Force`, `06A3:FF52`, `SaiPFF52.dll`, `force feedback`, `rumble`, `DirectInput`, `Windows 10`, `Windows 11`, `64-bit pointer truncation`.

This repository contains a reproducible patch for the 64-bit Saitek FF52 force-feedback driver. It is for the **Saitek Cyborg 3D Rumble Force** (`USB VID_06A3&PID_FF52`) when buttons and axes work as HID/DirectInput input but rumble does not.

## Result

The patched driver was tested on Windows 11 with the original device:

- DirectInput Constant Force: `CreateEffect=DI_OK`, `Start=DI_OK`, `Stop=DI_OK`.
- Full probe completed through constant, ramp, square, sine, triangle, sawtooth, spring, damper, inertia, friction, and saturation tests.
- The stock 64-bit driver crashed on a truncated pointer path; the patched build completed the same probe without a crash.
- Input calibration was then applied through the DirectInput registry profile. Centered calibrated readings stayed within roughly 0.2% of center for four seconds with no observable jitter.

The patch is based on the legacy Saitek `SaiPFF52.dll` version 6.0.4.1. The original vendor binary is **not redistributed here**; obtain it from a legitimate driver archive or an installation you own, verify its hash, and patch it locally.

## Quick start

Requirements: Windows 10/11 64-bit, Python 3, an installed Saitek FF52 driver, and an elevated PowerShell window for installation.

1. Obtain the stock 64-bit `SaiPFF52.dll`. The known-good source used for this patch has SHA-256:

   `C1CD0F857B60A92C5560CE7A53C42120FC9D5AB8C96FD1AC2E42929BE1EFEF1D`

2. Create the patched file:

   ```powershell
   python .\patch_pff52.py C:\path\to\stock\SaiPFF52.dll C:\Temp\SaiPFF52-patched.dll
   ```

3. From an elevated PowerShell prompt, install it. This stops the Saitek services briefly, preserves a rollback copy, replaces only `System32\SaiPFF52.dll`, and restarts the services:

   ```powershell
   .\apply-fix.ps1 -StockDll C:\path\to\stock\SaiPFF52.dll
   ```

4. Unplug the joystick for 10 seconds, reconnect it, and restart the game.

The active 64-bit DirectInput registration should point to the nested value:

`HKLM\SYSTEM\CurrentControlSet\Control\MediaProperties\PrivateProperties\Joystick\OEM\VID_06A3&PID_FF52\OEMForceFeedback\CLSID`

For the legacy FF52 package this CLSID is `{0B902069-F014-4ce5-93C9-B41E169CCE56}`, with the 64-bit COM server at `C:\Windows\System32\SaiPFF52.dll`.

## Calibration and drift

The old Saitek panel may expose no calibration wizard. `calibrate-directinput.ps1` samples the untouched stick and its full travel through Windows' joystick API, backs up the existing DirectInput profile to the Desktop, and writes the measured center points using the legacy layer's logical 0/65535 range:

```powershell
powershell -ExecutionPolicy Bypass -File .\calibrate-directinput.ps1
```

Keep the stick physically centered and untouched when requested, and move each control fully through its travel when prompted. The throttle has no spring center, so its midpoint is calculated from its measured range. Restart games after calibration. Calibration corrects a stable center offset; it cannot repair a worn potentiometer or mechanical looseness. Add a small in-game deadzone if hardware wear still causes movement.

To verify the resulting values through DirectInput, run `check_directinput.ps1` from a PowerShell window. This legacy device reports calibrated values on an approximately 0–255 scale; a centered main stick and rudder should remain near 128 and stable.

## What was wrong

The legacy driver is a 64-bit DLL that still carries 32-bit pointer assumptions in several internal paths. On a modern 64-bit process, effect/object pointers can have non-zero high bits. The stock code preserves or reconstructs only the low 32 bits, producing invalid addresses. The result is either no force-feedback effect or an access violation during effect creation, start/stop, or cleanup.

`patch_pff52.py` appends a small executable `.patch` section and redirects the affected sites to x64-safe wrappers. The wrappers reconstruct the affected pointer halves and guard the known cleanup paths that receive an invalid truncated pointer. The patch is deliberately applied to the user's own stock DLL so the input driver, device identity, and vendor resources remain unchanged.

The registry reset matters too: Windows caches per-user DirectInput device data. If a stale force-feedback registration remains, remove only the per-user FF52 device key or repair the nested `OEMForceFeedback` binding, then let Windows recreate it. Back up registry data first.

## Rollback

Restore the `.stock-before-public-fix-*` copy from `C:\Windows\System32`, restart `SaiHFF52` and `SaiUFF52`, and reboot or reconnect the joystick. Restore the Desktop `.reg` calibration backup if you want the prior calibration profile.

## References

- [Microsoft: DIOBJECTCALIBRATION](https://learn.microsoft.com/en-us/windows/win32/api/dinputd/ns-dinputd-diobjectcalibration)
- [WallyCZ: Saitek Cyborg force-feedback driver investigation and FF52 notes](https://github.com/WallyCZ/saitek-cyborg-ff/issues/2)
- [WallyCZ: per-user registry reset workaround](https://github.com/WallyCZ/saitek-cyborg-ff/issues/4)

## License

The patcher, PowerShell helpers, and documentation in this repository are released under the MIT License. Saitek driver binaries remain vendor software and are not included.
