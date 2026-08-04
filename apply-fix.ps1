[CmdletBinding()]
param(
  [Parameter(Mandatory=$true)] [string]$StockDll,
  [string]$Python = 'python'
)

$ErrorActionPreference = 'Stop'
$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
  throw 'Run this script from an elevated PowerShell window.'
}
if (-not (Test-Path $StockDll)) { throw "Stock DLL not found: $StockDll" }
$patcher = Join-Path $PSScriptRoot 'patch_pff52.py'
$out = Join-Path $env:TEMP 'SaiPFF52-patched.dll'
& $Python $patcher $StockDll $out
if ($LASTEXITCODE -ne 0) { throw 'The patcher failed.' }

$destination = Join-Path $env:WINDIR 'System32\SaiPFF52.dll'
$backup = "$destination.stock-before-public-fix-$(Get-Date -Format yyyyMMdd-HHmmss)"
Get-Service SaiHFF52,SaiUFF52 -ErrorAction SilentlyContinue | Stop-Service -Force -ErrorAction SilentlyContinue
Start-Sleep -Milliseconds 500
Copy-Item $destination $backup -Force
Copy-Item $out $destination -Force
Get-Service SaiHFF52,SaiUFF52 -ErrorAction SilentlyContinue | Start-Service
Write-Host "Installed $destination"
Write-Host "Rollback copy: $backup"
