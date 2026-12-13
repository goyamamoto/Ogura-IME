<#
.SYNOPSIS
Checks the firewall rules install.ps1 makes for the conversion server: after an install, one rule per direction named
"Ogura conversion server" blocks the installed ogura-server.exe, and a program blocked by a rule of the same kind cannot
open a connection; after an uninstall, no rule of Ogura's is left.

.DESCRIPTION
-Expect Installed (the default), each a line PASS or FAIL:
  1. Exactly the two rules Ogura-ConversionServer-Out and Ogura-ConversionServer-In, and no other in the group Ogura
  2. Each: display name "Ogura conversion server", enabled, action Block, its direction, every profile (Any)
  3. Each rule's program (Get-NetFirewallApplicationFilter) is the installed ogura-server.exe, which is there
  4. Windows Defender Firewall is on for every profile (the rules do nothing for a profile where it is off)
  5. A connection is refused by a rule like the outbound one: curl.exe copied into -Work, a temporary rule with the
     outbound rule's direction, action and profiles for that copy, then the copy fetches -Url (it must fail) and
     Windows' own curl.exe the same URL (it must succeed: else the network is not there and the check proves
     nothing, and it fails as such). The temporary rule and the copy are removed again. -SkipConnect leaves it out
     (a machine without the network)
The server itself has no way to open a connection, so the blocked connection is tried from a stand-in at another
path: what is checked is that a rule of this kind blocks the program it names, and (3) that the rules name the server.

-Expect Uninstalled: no rule by those names and none in the group Ogura.

Ends with "firewall: <n> of <m> checks passed", and exit 1 when not all. Run as administrator (the temporary rule).
ASCII only: Windows PowerShell 5.1 reads a script without a byte-order mark in the system's code page.

.EXAMPLE
powershell -NoProfile -ExecutionPolicy Bypass -File tests\firewall.ps1 -Work C:\ogura\firewall
#>
param(
    [ValidateSet('Installed', 'Uninstalled')][string]$Expect = 'Installed',
    [string]$Destination = "$env:ProgramFiles\Ogura",
    [string]$Work = "$env:TEMP\ogura-firewall-test",
    [string]$Url = 'https://www.microsoft.com/',
    [switch]$SkipConnect
)
$ErrorActionPreference = 'Stop'

$Group = 'Ogura'
$DisplayName = 'Ogura conversion server'
$Rules = [ordered]@{ Outbound = 'Ogura-ConversionServer-Out'; Inbound = 'Ogura-ConversionServer-In' }
$checks = 0
$passed = 0
function Check([string]$Name, [bool]$Ok, [string]$Detail) {
    $script:checks++
    $line = if ($Detail) { "${Name}: $Detail" } else { $Name }
    if ($Ok) { $script:passed++; Write-Output "PASS $line" } else { Write-Output "FAIL $line" }
}
function Get-OguraRules {
    $found = @()
    foreach ($name in $Rules.Values) { $found += @(Get-NetFirewallRule -Name $name -ErrorAction SilentlyContinue) }
    $found += @(Get-NetFirewallRule -Group $Group -ErrorAction SilentlyContinue)
    @($found | Sort-Object Name -Unique)
}

if ($Expect -eq 'Uninstalled') {
    $left = @(Get-OguraRules)
    $names = ($left | ForEach-Object { $_.Name }) -join ', '
    Check 'no rule of Ogura left' ($left.Count -eq 0) ("{0} left {1}" -f $left.Count, $names)
} else {
    $server = [System.IO.Path]::GetFullPath((Join-Path $Destination 'ogura-server.exe'))
    $all = @(Get-OguraRules)
    $named = @($all | Where-Object { $Rules.Values -contains $_.Name })
    Check '1 the two rules, no other' ($named.Count -eq 2 -and $all.Count -eq 2) ('rules: ' + (($all | ForEach-Object { $_.Name }) -join ', '))

    foreach ($direction in $Rules.Keys) {
        $rule = Get-NetFirewallRule -Name $Rules[$direction] -ErrorAction SilentlyContinue
        if (-not $rule) {
            Check "2 $direction rule" $false 'missing'
            Check "3 $direction program" $false 'missing'
            continue
        }
        $shape = "display name '$($rule.DisplayName)', enabled $($rule.Enabled), action $($rule.Action), direction $($rule.Direction), profile $($rule.Profile)"
        $ok = $rule.DisplayName -eq $DisplayName -and [string]$rule.Enabled -eq 'True' -and [string]$rule.Action -eq 'Block' -and
            [string]$rule.Direction -eq $direction -and [string]$rule.Profile -eq 'Any'
        Check "2 $direction rule" $ok $shape
        $program = [string]($rule | Get-NetFirewallApplicationFilter).Program
        $expanded = [System.IO.Path]::GetFullPath([Environment]::ExpandEnvironmentVariables($program))
        $there = Test-Path -LiteralPath $server
        $ok = [string]::Equals($expanded, $server, [StringComparison]::OrdinalIgnoreCase) -and $there
        Check "3 $direction program" $ok "$program (the installed server $server, there: $there)"
    }

    $profiles = @(Get-NetFirewallProfile | ForEach-Object { "$($_.Name) $($_.Enabled)" })
    $off = @(Get-NetFirewallProfile | Where-Object { [string]$_.Enabled -eq 'False' })
    Check '4 the firewall on for every profile' ($off.Count -eq 0) ($profiles -join ', ')

    if (-not $SkipConnect) {
        $outbound = Get-NetFirewallRule -Name $Rules.Outbound -ErrorAction SilentlyContinue
        $curl = "$env:SystemRoot\System32\curl.exe"
        $folder = Join-Path $Work 'stand-in'
        $copy = Join-Path $folder 'curl.exe'
        $temporary = 'Ogura-FirewallTest-Out'
        New-Item -ItemType Directory -Force -Path $folder | Out-Null
        Copy-Item -LiteralPath $curl -Destination $copy -Force
        Get-NetFirewallRule -Name $temporary -ErrorAction SilentlyContinue | Remove-NetFirewallRule
        try {
            if (-not $outbound) { throw 'no outbound rule to take the kind from' }
            New-NetFirewallRule -Name $temporary -DisplayName 'Ogura firewall test (temporary)' -Direction $outbound.Direction `
                -Action $outbound.Action -Profile $outbound.Profile -Program $copy -Enabled True | Out-Null
            # curl writes its error to the standard error: the preference must not turn that into a stop, and each record
            # is kept as its text alone
            $ErrorActionPreference = 'Continue'
            $blocked = ((& $copy --silent --show-error --max-time 20 --output NUL --write-out '%{http_code}' $Url 2>&1 | ForEach-Object { "$_" }) -join ' ').Trim()
            $blockedCode = $LASTEXITCODE
            $open = ((& $curl --silent --show-error --max-time 20 --output NUL --write-out '%{http_code}' $Url 2>&1 | ForEach-Object { "$_" }) -join ' ').Trim()
            $openCode = $LASTEXITCODE
            $ErrorActionPreference = 'Stop'
            Check '5a the network is there (Windows curl)' ($openCode -eq 0) "exit $openCode, $open"
            Check '5b a program under such a rule cannot connect' ($openCode -eq 0 -and $blockedCode -ne 0) "exit $blockedCode, $blocked"
        } catch {
            $ErrorActionPreference = 'Stop'
            Check '5 the connection check' $false $_.Exception.Message
        } finally {
            Get-NetFirewallRule -Name $temporary -ErrorAction SilentlyContinue | Remove-NetFirewallRule
            Remove-Item -LiteralPath $folder -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

Write-Output "firewall: $passed of $checks checks passed"
if ($passed -ne $checks) { exit 1 }
