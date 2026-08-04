<#
  Calibrate the Saitek/DirectInput center position without the legacy joy.cpl
  calibration wizard. Run in the user's normal Windows session with the stick
  physically centered and untouched when prompted.
#>
[CmdletBinding()]
param(
  [int]$JoystickId = 0,
  [int]$Samples = 60
)

$ErrorActionPreference = 'Stop'
if ($Samples -lt 20) { throw 'Samples must be at least 20.' }

Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class SaitekRawJoystick {
  [StructLayout(LayoutKind.Sequential)]
  public struct JOYINFOEX {
    public uint dwSize, dwFlags, dwXpos, dwYpos, dwZpos, dwRpos, dwUpos, dwVpos;
    public uint dwButtons, dwButtonNumber, dwPOV, dwReserved1, dwReserved2;
  }
  [DllImport("winmm.dll")]
  public static extern uint joyGetNumDevs();
  [DllImport("winmm.dll")]
  public static extern uint joyGetPosEx(uint id, ref JOYINFOEX info);
}
'@

$num = [SaitekRawJoystick]::joyGetNumDevs()
if ($JoystickId -lt 0 -or $JoystickId -ge $num) { throw "Joystick id $JoystickId is not available." }
Read-Host 'Center the stick, release the throttle/twist, and press Enter'

$series = @{
  X = [System.Collections.Generic.List[double]]::new()
  Y = [System.Collections.Generic.List[double]]::new()
  Z = [System.Collections.Generic.List[double]]::new()
  R = [System.Collections.Generic.List[double]]::new()
}
$size = [Runtime.InteropServices.Marshal]::SizeOf([SaitekRawJoystick+JOYINFOEX]::new())
for ($i = 0; $i -lt $Samples; $i++) {
  $j = [SaitekRawJoystick+JOYINFOEX]::new()
  $j.dwSize = $size
  $j.dwFlags = 0xFF
  if ([SaitekRawJoystick]::joyGetPosEx($JoystickId, [ref]$j) -ne 0) { throw 'The joystick could not be read.' }
  $series.X.Add($j.dwXpos); $series.Y.Add($j.dwYpos)
  $series.Z.Add($j.dwZpos); $series.R.Add($j.dwRpos)
  Start-Sleep -Milliseconds 100
}

$centers = @{}
foreach ($axis in $series.Keys) {
  # Ignore the first sample, which can be a transient 32767 value after open.
  $values = @($series[$axis] | Select-Object -Skip 1 | Sort-Object)
  $trim = [Math]::Max(1, [Math]::Floor($values.Count * 0.1))
  $stable = @($values[$trim..($values.Count - $trim - 1)])
  $centers[$axis] = [int][Math]::Round(($stable | Measure-Object -Average).Average)
  "{0}: center={1} min={2} max={3}" -f $axis, $centers[$axis], $values[0], $values[-1]
}

$base = 'HKCU:\System\CurrentControlSet\Control\MediaProperties\PrivateProperties\DirectInput\VID_06A3&PID_FF52'
$backup = Join-Path ([Environment]::GetFolderPath('Desktop')) ('Saitek-DirectInput-calibration-before-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.reg')
& reg.exe export 'HKCU\System\CurrentControlSet\Control\MediaProperties\PrivateProperties\DirectInput\VID_06A3&PID_FF52' $backup /y | Out-Null
$axisNumbers = @{ X = '0'; Y = '1'; Z = '2'; R = '5' }
foreach ($axis in $axisNumbers.Keys) {
  $path = "$base\Calibration\0\Type\Axes\$($axisNumbers[$axis])"
  New-Item -Path $path -Force | Out-Null
  $bytes = [byte[]](@(0,0,0,0) + [BitConverter]::GetBytes([int]$centers[$axis]) + @(255,255,0,0))
  Set-ItemProperty -Path $path -Name Calibration -Value $bytes -Type Binary
}

Write-Host "Calibration written. Backup: $backup"
Write-Host 'Restart games, or unplug the joystick for 10 seconds before testing.'
