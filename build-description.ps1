# Builds CURSEFORGE.md, the text of the CurseForge project page: DESCRIPTION.md
# followed by the patch notes, newest first. Also copies it to the clipboard.
#
# CurseForge's API can't change a project page, so paste it in by hand at
# https://authors.curseforge.com/#/projects/1924328
#
# Usage: .\build-description.ps1 [-NoClipboard] [-Check]
#   -Check  change nothing, and fail if CURSEFORGE.md is out of date

param([switch]$NoClipboard, [switch]$Check)

$ErrorActionPreference = "Stop"

function Read-Text([string]$name) {
    $path = Join-Path $PSScriptRoot $name
    return [IO.File]::ReadAllText($path).Replace("`r`n", "`n").Trim()
}

# One entry per release. Anything unreleased has no date and is left out.
$pattern = '(?ms)^## \[(\d+\.\d+\.\d+)\] - (\d{4}-\d{2}-\d{2})\n(.*?)(?=^## |\z)'
$releases = foreach ($match in [regex]::Matches((Read-Text "PATCH_NOTES.md"), $pattern)) {
    [pscustomobject]@{
        Version = [version]$match.Groups[1].Value
        Date = $match.Groups[2].Value
        # "### [FEATURE]" becomes "**Feature**"
        Notes = [regex]::Replace($match.Groups[3].Value.Trim(), '(?m)^### \[(\w)(\w*)\]$', {
            param($heading)
            "**" + $heading.Groups[1].Value + $heading.Groups[2].Value.ToLower() + "**`n"
        })
    }
}
if (-not $releases) { throw "No releases found in PATCH_NOTES.md" }

$sections = @($releases | Sort-Object Date, Version -Descending | ForEach-Object {
    "### $($_.Version) - $($_.Date)`n`n$($_.Notes)"
})
$text = (@(Read-Text "DESCRIPTION.md") + "## Patch notes" + $sections) -join "`n`n"

if ($Check) {
    if ((Read-Text "CURSEFORGE.md") -cne $text) { throw "CURSEFORGE.md is out of date. Run build-description.ps1" }
    Write-Host "[OK] CURSEFORGE.md is up to date"
    return
}

[IO.File]::WriteAllText((Join-Path $PSScriptRoot "CURSEFORGE.md"), "$text`n")
Write-Host "[OK] Wrote CURSEFORGE.md"
if (-not $NoClipboard) {
    Set-Clipboard -Value $text
    Write-Host "[OK] Copied. Paste it at https://authors.curseforge.com/#/projects/1924328"
}
