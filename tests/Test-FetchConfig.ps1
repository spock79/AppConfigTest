# Tests scripts\Fetch-Config.ps1 with mock IMDS and AWS cmdlets.
$ErrorActionPreference = 'Stop'
$script = Join-Path $PSScriptRoot '..\scripts\Fetch-Config.ps1'
$work = Join-Path $env:TEMP ('fetch-test-' + [guid]::NewGuid())
$global:fails = 0

function global:Invoke-WebRequest {
    param($Uri, $Method, $Headers, $TimeoutSec, [switch]$UseBasicParsing)
    if ($global:imdsDown) { throw 'connection refused' }
    $u = [string]$Uri
    if ($u -like '*/api/token') { return [pscustomobject]@{ Content = 'tok' } }
    if ($u -like '*/placement/region') { return [pscustomobject]@{ Content = 'us-east-1' } }
    $name = $u.Split('/')[-1]
    if ($global:tags.ContainsKey($name)) { return [pscustomobject]@{ Content = $global:tags[$name] } }
    $e = New-Object System.Exception 'Not Found'
    Add-Member -InputObject $e -NotePropertyName Response -NotePropertyValue ([pscustomobject]@{ StatusCode = 404 })
    throw $e
}
function global:New-Response {
    $bytes = [Text.Encoding]::UTF8.GetBytes($global:body)
    $s = New-Object IO.MemoryStream
    $s.Write($bytes, 0, $bytes.Length)
    $key = @{ $true = 'Configuration'; $false = 'Content' }[$args[0] -eq 'latest']
    [pscustomobject]@{ $key = $s; VersionLabel = 'r-001' }
}
function global:Get-APPCHostedConfigurationVersion {
    param($ApplicationId, $ConfigurationProfileId, $VersionNumber, $Region, $Select)
    $global:calls += "hosted $VersionNumber"
    if ($global:awsFails) { throw 'AccessDeniedException' }
    New-Response 'pinned'
}
function global:Start-ACDConfigurationSession {
    param($ApplicationIdentifier, $EnvironmentIdentifier, $ConfigurationProfileIdentifier, $Region)
    $global:calls += 'session'
    if ($global:awsFails) { throw 'AccessDeniedException' }
    'session-token'
}
function global:Get-ACDLatestConfiguration {
    param($ConfigurationToken, $Region, $Select)
    $global:calls += "latest $ConfigurationToken"
    New-Response 'latest'
}

function Setup($case, $mode, $version) {
    $script:case = $case
    $script:dir = Join-Path $work $case
    New-Item -ItemType Directory -Force $script:dir | Out-Null
    $global:tags = @{ 'appconfig-enabled' = 'true'; 'appconfig-app' = 'app1'; 'appconfig-env' = 'env1'
        'appconfig-profile' = 'prf1'; 'appconfig-mode' = $mode }
    if ($version) { $global:tags['appconfig-version'] = $version }
    $global:calls = @(); $global:awsFails = $false; $global:imdsDown = $false
    $global:body = '{"logLevel":"debug"}'
    $script:base = '{"greeting":"hello","logLevel":"info"}'
    Set-Base $script:base
}
function Set-Base($text) {
    $script:base = $text
    [IO.File]::WriteAllText("$script:dir\base.json", $text)
    [IO.File]::WriteAllText("$script:dir\config.json", $text)
}
function Run($version) {
    $global:LASTEXITCODE = 0
    $script:log = (& $script -AppDir $script:dir -ImdsUrl 'http://imds' -Version $version *>&1 | Out-String)
    $script:rc = $LASTEXITCODE
}
function Assert($ok, $message) {
    if (-not $ok) { Write-Host "FAIL [$script:case] $message"; $global:fails++ }
}
function Read-Out($name) { [IO.File]::ReadAllText("$script:dir\$name") | ConvertFrom-Json }
function Assert-Unchanged {
    Assert ([IO.File]::ReadAllText("$script:dir\config.json") -eq $script:base) 'config.json changed'
    $files = (Get-ChildItem -Force $script:dir | ForEach-Object Name | Sort-Object) -join ' '
    Assert ($files -eq 'base.json config.json') "leftover files: $files"
}
function Assert-Failure { Assert ($script:rc -ne 0) 'expected non-zero exit'; Assert-Unchanged }

try {
    Setup 'enabled_missing' 'pinned' '1'; $global:tags.Remove('appconfig-enabled'); Run ''
    Assert ($rc -eq 0) "exit $rc"; Assert-Unchanged; Assert ($global:calls.Count -eq 0) 'AWS called'
    Setup 'enabled_false' 'pinned' '1'; $global:tags['appconfig-enabled'] = 'false'; Run ''
    Assert ($rc -eq 0) "exit $rc"; Assert-Unchanged; Assert ($global:calls.Count -eq 0) 'AWS called'

    Setup 'pinned_ok' 'pinned' '1'; Run ''
    Assert ($rc -eq 0) "exit $rc $log"
    if ($rc -eq 0) {
        $c = Read-Out 'config.json'; $m = Read-Out 'config.meta'
        Assert ($c.greeting -eq 'hello' -and $c.logLevel -eq 'debug') 'merge'
        Assert ($m.mode -eq 'pinned' -and $m.version -eq 1 -and $m.label -eq 'r-001' -and $m.fetchedAt) 'meta'
        Assert ([IO.File]::ReadAllBytes("$dir\config.json")[0] -eq [byte][char]'{') 'BOM written'
    }
    Assert ($global:calls -contains 'hosted 1') 'call'
    Assert ($log -match 'start ' -and $log -match 'done ') 'timing lines'

    Setup 'latest_ok' 'latest' $null; Run ''
    Assert ($rc -eq 0) "exit $rc $log"
    if ($rc -eq 0) { $m = Read-Out 'config.meta'; Assert ($m.mode -eq 'latest' -and $null -eq $m.version -and $m.label -eq 'r-001') 'meta' }
    Assert ($global:calls -contains 'latest session-token') 'call'

    Setup 'arg_overrides_tag' 'pinned' '1'; Run '2'; Assert ($global:calls -contains 'hosted 2') 'call'
    Setup 'latest_ignores_arg' 'latest' $null; Run '2'
    Assert ($rc -eq 0) "exit $rc"; Assert (-not ($global:calls -match 'hosted')) 'hosted call'; Assert ($log -match 'ignor') 'not logged'

    Setup 'deep_merge' 'pinned' '1'; Set-Base '{"a":{"x":1,"y":2},"l":[1,2]}'; $global:body = '{"a":{"y":3},"l":[9]}'; Run ''
    Assert ($rc -eq 0) "exit $rc $log"
    if ($rc -eq 0) {
        $c = Read-Out 'config.json'
        Assert ($c.a.x -eq 1 -and $c.a.y -eq 3) 'object merge'
        Assert ($c.l -is [array] -and $c.l.Count -eq 1 -and $c.l[0] -eq 9) 'single_item_array_stays_array'
    }

    Setup 'no_version_pinned' 'pinned' $null; Run ''; Assert-Failure
    Setup 'bad_mode' 'newest' '1'; Run ''; Assert-Failure
    Setup 'imds_down' 'pinned' '1'; $global:imdsDown = $true; Run ''; Assert-Failure
    Setup 'aws_fails' 'pinned' '1'; $global:awsFails = $true; Run ''; Assert-Failure
    Setup 'empty_body' 'latest' $null; $global:body = ''; Run ''; Assert-Failure
    Setup 'invalid_json' 'pinned' '1'; $global:body = '{oops'; Run ''; Assert-Failure
    Setup 'array_root' 'pinned' '1'; $global:body = '[{"a":1}]'; Run ''; Assert-Failure
}
finally { Remove-Item -Recurse -Force $work -ErrorAction SilentlyContinue }

if ($global:fails) { Write-Host "$global:fails failure(s)"; exit 1 }
Write-Host 'OK: Fetch-Config.ps1'
exit 0
