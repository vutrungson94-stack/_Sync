BeforeAll { $script:HygToolRoot = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..')) }

Describe 'Hygiene: message arguments interpolate paths, never divide them' {
    It 'never puts an unquoted $name/$name inside -MessageArgs' {
        # @($remoteName/$upstream) is parsed as arithmetic division, not as
        # "origin/main": PowerShell converts the left operand to Int32 and the
        # call fails with "Cannot convert value "origin" to type System.Int32".
        # The dry-run branch of gsync.ps1 shipped that bug in three places and
        # printed an InvalidArgument error while still reporting success.
        $toolRoot = $script:HygToolRoot
        $sources = @()
        foreach ($f in @('gsync.module.psm1', 'gsync.ps1')) {
            $p = Join-Path $toolRoot $f
            if (Test-Path -LiteralPath $p) { $sources += $p }
        }
        foreach ($dir in @('Modules', 'Core', 'Steps')) {
            $d = Join-Path $toolRoot $dir
            if (Test-Path -LiteralPath $d) {
                $sources += (Get-ChildItem $d -Filter *.psm1 -File -ErrorAction SilentlyContinue).FullName
            }
        }

        $offenders = @()
        foreach ($p in ($sources | Where-Object { $_ })) {
            $n = 0
            foreach ($line in [System.IO.File]::ReadAllLines($p)) {
                $n++
                # Remove quoted literals first: "origin/main" is the fix, not the bug.
                $stripped = [regex]::Replace($line, '"(?:`.|[^"`])*"', '""')
                $stripped = [regex]::Replace($stripped, "'(?:''|[^'])*'", "''")
                if ($stripped -match '-MessageArgs\s+@\([^)]*\$[A-Za-z_][A-Za-z0-9_]*\s*/\s*\$[A-Za-z_]') {
                    $offenders += "$([System.IO.Path]::GetFileName($p)):$n : $($line.Trim())"
                }
            }
        }
        $offenders | Should -BeNullOrEmpty -Because "unquoted `$a/`$b inside -MessageArgs divides instead of joining: $($offenders -join ' | ')"
    }
}
