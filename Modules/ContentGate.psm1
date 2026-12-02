#Requires -Version 5.1
Set-StrictMode -Version 1.0

# ContentGate.psm1 - Content validation gates for files before sync/push.
#
# Each gate type inspects a subset of files and reports violations.
# Gates are opt-in per type via gsync.config.json contentGate.gateTypes.

function Test-ContentGateLicenseHeader {
    <#
    .SYNOPSIS
        Checks that source files carry a license header comment.
    .DESCRIPTION
        Scans files with text extensions for a license header block
        (Copyright / SPDX-License-Identifier / MIT / Apache-2.0 / GPL).
        Files without a recognized header are reported as offenders.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string[]]$Files,
        [string[]]$Extensions = @('.ps1','.psm1','.js','.ts','.py','.java','.cpp','.hpp','.cs','.go','.rs'),
        [string]$HeaderPattern = 'Copyright|SPDX-License-Identifier|MIT License|Apache License|GNU General Public'
    )
    $offenders = @()
    foreach ($f in $files) {
        if ($f.Extension -notin $Extensions) { continue }
        $content = Get-Content -LiteralPath $f.FullName -Raw -ErrorAction SilentlyContinue
        if (-not $content) { continue }
        if ($content -notmatch $HeaderPattern) {
            $offenders += [PSCustomObject]@{ File = $f.Name; Path = $f.FullName; Reason = (Get-LocaleMessage -Key 'gsync.msg.contentGate.licenseHeaderMissing' -MessageArgs @($f.Name)) }
        }
    }
    return [PSCustomObject]@{ Gate = 'licenseHeader'; Offenders = @($offenders); Count = $offenders.Count }
}

function Invoke-ContentGate {
    <#
    .SYNOPSIS
        Runs all enabled content gate types against a file set.
    .DESCRIPTION
        Dispatches to the appropriate gate function based on gate type name.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)][string[]]$Files,
        [string[]]$GateTypes = @('licenseHeader'),
        [hashtable]$Config = @{}
    )
    $findings = @()
    foreach ($gt in $GateTypes) {
        switch ($gt) {
            'licenseHeader' {
                $exts = @('.ps1','.psm1','.js','.ts','.py','.java','.cpp','.hpp','.cs','.go','.rs')
                if ($Config.PSObject.Properties.Name -contains 'contentGate' -and $Config.contentGate.textExtensions) {
                    $exts = @($Config.contentGate.textExtensions)
                }
                $result = Test-ContentGateLicenseHeader -Files $files -Extensions $exts
                if ($result.Count -gt 0) {
                    $findings += [PSCustomObject]@{ Gate = 'licenseHeader'; Offenders = @($result.Offenders); Count = $result.Count }
                }
            }
        }
    }
    return [PSCustomObject]@{ GatesRun = @($GateTypes); TotalFindings = $findings.Count; Findings = @($findings) }
}

Export-ModuleMember -Function @('Test-ContentGateLicenseHeader', 'Invoke-ContentGate')
