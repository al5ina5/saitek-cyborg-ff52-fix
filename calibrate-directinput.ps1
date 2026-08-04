<#
  Guided DirectInput calibration for the Saitek Cyborg 3D Rumble Force.
  Run in the user's normal Windows session with the joystick connected.
#>
[CmdletBinding()]
param([int]$JoystickId = 0)

$ErrorActionPreference = 'Stop'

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
$size = [Runtime.InteropServices.Marshal]::SizeOf([SaitekRawJoystick+JOYINFOEX]::new())
$base = 'HKCU:\System\CurrentControlSet\Control\MediaProperties\PrivateProperties\DirectInput\VID_06A3&PID_FF52'
$backup = Join-Path ([Environment]::GetFolderPath('Desktop')) ('Saitek-DirectInput-calibration-before-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.reg')
& reg.exe export 'HKCU\System\CurrentControlSet\Control\MediaProperties\PrivateProperties\DirectInput\VID_06A3&PID_FF52' $backup /y | Out-Null
foreach ($axis in @('0','1','2','5')) {
  Remove-ItemProperty -Path "$base\Calibration\0\Type\Axes\$axis" -Name Calibration -ErrorAction SilentlyContinue
}
Write-Host 'Existing calibration was backed up and temporarily cleared so the wizard can measure raw travel.'

function Read-Sample([int]$Milliseconds = 1000) {
  $values = @{
    X = [System.Collections.Generic.List[int]]::new()
    Y = [System.Collections.Generic.List[int]]::new()
    Z = [System.Collections.Generic.List[int]]::new()
    R = [System.Collections.Generic.List[int]]::new()
  }
  $until = (Get-Date).AddMilliseconds($Milliseconds)
  while ((Get-Date) -lt $until) {
    $j = [SaitekRawJoystick+JOYINFOEX]::new()
    $j.dwSize = $size; $j.dwFlags = 0xFF
    if ([SaitekRawJoystick]::joyGetPosEx($JoystickId, [ref]$j) -ne 0) { throw 'The joystick could not be read.' }
    $values.X.Add([int]$j.dwXpos); $values.Y.Add([int]$j.dwYpos)
    $values.Z.Add([int]$j.dwZpos); $values.R.Add([int]$j.dwRpos)
    Start-Sleep -Milliseconds 50
  }
  $result = @{}
  foreach ($axis in $values.Keys) {
    $a = @($values[$axis])
    $result[$axis] = [pscustomobject]@{
      Min = [int](($a | Measure-Object -Minimum).Minimum)
      Max = [int](($a | Measure-Object -Maximum).Maximum)
      Average = [int][Math]::Round(($a | Measure-Object -Average).Average)
    }
  }
  return $result
}

function Capture([string]$Instruction) {
  Write-Host ""
  Write-Host $Instruction -ForegroundColor Cyan
  Read-Host 'Press Enter when you are holding that position' | Out-Null
  return Read-Sample
}

Write-Host 'Saitek Cyborg 3D Rumble Force guided calibration' -ForegroundColor Green
Write-Host 'Do not run a game or the Windows controller panel during this process.'
$initialCenter = Capture 'Release the main stick and twist. Leave the throttle wherever it is; throttle center will be calculated from its full travel.'
$stickA = Capture 'Hold the main stick fully LEFT and UP. Keep it there.'
$stickB = Capture 'Hold the main stick fully RIGHT and DOWN. Keep it there.'
$throttleA = Capture 'Set the throttle fully BACK/MINIMUM and twist the rudder fully LEFT. Keep both there.'
$throttleB = Capture 'Set the throttle fully FORWARD/MAXIMUM and twist the rudder fully RIGHT. Keep both there.'
$finalCenter = Capture 'Release the main stick and twist. Leave the throttle wherever it is.'

$mins = @{
  X = [Math]::Min($stickA.X.Min, $stickB.X.Min)
  Y = [Math]::Min($stickA.Y.Min, $stickB.Y.Min)
  Z = [Math]::Min($throttleA.Z.Min, $throttleB.Z.Min)
  R = [Math]::Min($throttleA.R.Min, $throttleB.R.Min)
}
$maxs = @{
  X = [Math]::Max($stickA.X.Max, $stickB.X.Max)
  Y = [Math]::Max($stickA.Y.Max, $stickB.Y.Max)
  Z = [Math]::Max($throttleA.Z.Max, $throttleB.Z.Max)
  R = [Math]::Max($throttleA.R.Max, $throttleB.R.Max)
}
$centers = @{
  X = $finalCenter.X.Average
  Y = $finalCenter.Y.Average
  Z = [int][Math]::Round(($mins.Z + $maxs.Z) / 2)
  R = $finalCenter.R.Average
}

foreach ($axis in @('X','Y','Z','R')) {
  if ($maxs[$axis] -le $mins[$axis] + 100) { throw "$axis did not show enough travel; repeat the calibration and move that control fully." }
  if ($centers[$axis] -le $mins[$axis] -or $centers[$axis] -ge $maxs[$axis]) { throw "$axis center is outside its measured travel; repeat with the control released at center." }
  "{0}: min={1} center={2} max={3}" -f $axis, $mins[$axis], $centers[$axis], $maxs[$axis]
}

$axisNumbers = @{ X = '0'; Y = '1'; Z = '2'; R = '5' }
foreach ($axis in $axisNumbers.Keys) {
  $path = "$base\Calibration\0\Type\Axes\$($axisNumbers[$axis])"
  New-Item -Path $path -Force | Out-Null
  # This legacy Microsoft joystick layer expects the logical full range here;
  # the measured center is the only device-specific calibration point.
  $bytes = [byte[]](@(0,0,0,0) + [BitConverter]::GetBytes([int]$centers[$axis]) + @(255,255,0,0))
  Set-ItemProperty -Path $path -Name Calibration -Value $bytes -Type Binary
}

Write-Host ""
Write-Host "Calibration written. Backup: $backup" -ForegroundColor Green
Write-Host 'Unplug the joystick for 10 seconds, reconnect it, then run the DirectInput verifier or a game.'
