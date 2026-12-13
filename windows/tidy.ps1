<#
.SYNOPSIS
  Send desktop shortcuts, and Downloads older than five days, to the
  Recycle Bin.

.DESCRIPTION
  Installers add a desktop shortcut on every install, and winget upgrades
  re-add them, so a clean desktop doesn't stay clean. Everything they point
  to is also in Start. Only shortcuts (.lnk and .url) go, from the user's
  desktop and the Public one; any other file is left where it is. Recycled,
  not deleted, so a wrong call is one restore away.

  Downloads gets the Mac's rule (the tmpreaper launch agent): anything not
  modified in five days goes. Storage Sense can't do it, since its
  shortest Downloads age is 14 days.

  setup.ps1 runs it, and so does script/update after winget. The Public
  desktop needs windows/admin.ps1's grant first, and both desktops need its
  Controlled Folder Access allowance; until then this warns and moves on.
  Windows PowerShell 5.1, like setup.ps1.
#>
[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Add-Type -AssemblyName Microsoft.VisualBasic
$desktops = [Environment]::GetFolderPath('Desktop'), [Environment]::GetFolderPath('CommonDesktopDirectory')
foreach ($dir in $desktops) {
	foreach ($item in @(Get-ChildItem -LiteralPath $dir -File -Force -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in '.lnk', '.url' })) {
		try {
			[Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($item.FullName, 'OnlyErrorDialogs', 'SendToRecycleBin')
		} catch {
			Write-Warning "couldn't recycle $($item.FullName) (run windows/admin.ps1 as admin once): $($_.Exception.Message)"
			continue
		}
		# Controlled Folder Access blocks without an error, so check.
		if (Test-Path -LiteralPath $item.FullName) {
			Write-Warning "Controlled Folder Access kept $($item.Name) (run windows/admin.ps1 as admin once)"
		} else {
			Write-Output "Recycled $($item.Name)"
		}
	}
}

# [Environment] has no Downloads folder, so ask the shell for it (it may be
# redirected, like Documents).
$downloads = (New-Object -ComObject Shell.Application).NameSpace('shell:Downloads').Self.Path
$cutoff = (Get-Date).AddDays(-5)
foreach ($item in @(Get-ChildItem -LiteralPath $downloads -Force -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -lt $cutoff -and $_.Name -ne 'desktop.ini' })) {
	try {
		if ($item.PSIsContainer) {
			[Microsoft.VisualBasic.FileIO.FileSystem]::DeleteDirectory($item.FullName, 'OnlyErrorDialogs', 'SendToRecycleBin')
		} else {
			[Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($item.FullName, 'OnlyErrorDialogs', 'SendToRecycleBin')
		}
		Write-Output "Recycled Downloads\$($item.Name)"
	} catch { Write-Warning "couldn't recycle $($item.FullName): $($_.Exception.Message)" }
}
