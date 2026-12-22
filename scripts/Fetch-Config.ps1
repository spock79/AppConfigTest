# Fetch config from AppConfig, merge it over base.json and install it.
# -Version overrides the tag in pinned mode.
param(
    [string]$Version = '',
    [string]$AppDir = 'C:\ProgramData\PocApp',
    [string]$ImdsUrl = 'http://169.254.169.254'
)
$ErrorActionPreference = 'Stop'

function Get-Stamp { (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ') }
function Write-Log($message) { Write-Host "$(Get-Stamp) fetch-config: $message" }

# Returns the metadata value, or '' if it does not exist (404).
function Get-Metadata($path) {
    try {
        $r = Invoke-WebRequest -UseBasicParsing -TimeoutSec 5 -Headers $script:headers -Uri "$ImdsUrl/latest/meta-data/$path"
        return ([string]$r.Content).Trim()
    } catch {
        if ($_.Exception.Response -and [int]$_.Exception.Response.StatusCode -eq 404) { return '' }
        throw
    }
}
function Get-Tag($name) { Get-Metadata "tags/instance/appconfig-$name" }

function ConvertFrom-JsonObject($text, $what) {
    if (-not $text.TrimStart().StartsWith('{')) { throw "$what is not a JSON object" }
    $text | ConvertFrom-Json
}
function Read-Stream($stream) {
    if ($null -eq $stream) { return '' }
    [Text.Encoding]::UTF8.GetString($stream.ToArray()).TrimStart([char]0xFEFF)
}
function Merge-Object($base, $over) {
    foreach ($p in $over.PSObject.Properties) {
        $current = $base.PSObject.Properties[$p.Name]
        if ($current -and $current.Value -is [pscustomobject] -and $p.Value -is [pscustomobject]) {
            Merge-Object $current.Value $p.Value | Out-Null
        } else {
            Add-Member -InputObject $base -NotePropertyName $p.Name -NotePropertyValue $p.Value -Force
        }
    }
    $base
}
function Save-Json($path, $data) {
    [IO.File]::WriteAllText($path, (ConvertTo-Json -InputObject $data -Depth 20), (New-Object Text.UTF8Encoding $false))
}

$work = $null
try {
    Write-Log "start $(Get-Stamp)"
    $token = (Invoke-WebRequest -UseBasicParsing -TimeoutSec 5 -Method Put -Uri "$ImdsUrl/latest/api/token" `
            -Headers @{ 'X-aws-ec2-metadata-token-ttl-seconds' = '300' }).Content
    $script:headers = @{ 'X-aws-ec2-metadata-token' = [string]$token }

    if ((Get-Tag 'enabled') -ne 'true') {
        Write-Log 'appconfig-enabled is not true, skipping'
        exit 0
    }
    $app = Get-Tag 'app'
    $environment = Get-Tag 'env'
    $profileId = Get-Tag 'profile'
    $mode = Get-Tag 'mode'
    $region = Get-Metadata 'placement/region'
    if (-not ($app -and $environment -and $profileId -and $region)) { throw 'missing app, env or profile tag, or region' }

    $number = $null
    if ($mode -ceq 'pinned') {
        $wanted = if ($Version) { $Version } else { Get-Tag 'version' }
        if ($wanted -notmatch '^[0-9]+$') { throw "pinned mode needs a numeric version, got '$wanted'" }
        $number = [int]$wanted
        $response = Get-APPCHostedConfigurationVersion -ApplicationId $app -ConfigurationProfileId $profileId `
            -VersionNumber $number -Region $region -Select '*'
        $text = Read-Stream $response.Content
    } elseif ($mode -ceq 'latest') {
        if ($Version) { Write-Log "latest mode: ignoring version argument $Version" }
        $session = Start-ACDConfigurationSession -ApplicationIdentifier $app -EnvironmentIdentifier $environment `
            -ConfigurationProfileIdentifier $profileId -Region $region
        $response = Get-ACDLatestConfiguration -ConfigurationToken $session -Region $region -Select '*'
        $text = Read-Stream $response.Configuration
    } else {
        throw "appconfig-mode must be pinned or latest, got '$mode'"
    }
    if (-not $text) { throw 'AppConfig returned an empty configuration' }

    $fetched = ConvertFrom-JsonObject $text 'fetched configuration'
    $base = ConvertFrom-JsonObject ([IO.File]::ReadAllText("$AppDir\base.json")) 'base.json'
    $label = [string]$response.VersionLabel

    $work = Join-Path $AppDir ('.fetch.' + [guid]::NewGuid())
    New-Item -ItemType Directory $work | Out-Null
    Save-Json "$work\config.json" (Merge-Object $base $fetched)
    Save-Json "$work\config.meta" ([ordered]@{ mode = $mode; label = $label; version = $number; fetchedAt = Get-Stamp })
    Move-Item -Force "$work\config.json" "$AppDir\config.json"
    Move-Item -Force "$work\config.meta" "$AppDir\config.meta"
    Write-Log "done $(Get-Stamp) mode=$mode label=$label version=$number"
    exit 0
} catch {
    Write-Log "ERROR: $($_.Exception.Message)"
    exit 1
} finally {
    if ($work) { Remove-Item -Recurse -Force $work -ErrorAction SilentlyContinue }
}
