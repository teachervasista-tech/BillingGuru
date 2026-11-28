<#
.SYNOPSIS
  Billing Guru license administration on Keygen.sh (for the vendor only).

.DESCRIPTION
  Never ship this script or the admin token to clients. Set these first:

    $env:KEYGEN_ACCOUNT_ID   = '<account id>'
    $env:KEYGEN_ADMIN_TOKEN  = '<admin token from Keygen -> Settings -> Tokens>'
    $env:KEYGEN_POLICY_ID    = '<policy id>'   # only for 'new'

  -License accepts the license ID or the license key.

.EXAMPLE
  .\keygen_admin.ps1 new -Name "Sri Lakshmi Stores"            # generate a license key
  .\keygen_admin.ps1 new -Name "Shop" -Expiry 2027-12-31        # with a fixed end date
  .\keygen_admin.ps1 show    -License <id|key>                  # status, end date, machines
  .\keygen_admin.ps1 renew   -License <id|key>                  # extend by the policy duration
  .\keygen_admin.ps1 extend  -License <id|key> -Expiry 2028-03-31   # set a new end date
  .\keygen_admin.ps1 suspend -License <id|key>                  # lock the app (next online check)
  .\keygen_admin.ps1 reinstate -License <id|key>
  .\keygen_admin.ps1 offline -License <id|key> -MachineId <Machine ID from the app> [-Days 365]
                                                                # machine file (.lic) for an offline PC
  .\keygen_admin.ps1 release -License <id|key>                  # remove its machines (move to a new PC)
#>
param(
  [Parameter(Mandatory = $true, Position = 0)]
  [ValidateSet('new', 'show', 'renew', 'extend', 'suspend', 'reinstate', 'offline', 'release')]
  [string]$Command,
  [string]$License,
  [string]$Name,
  [string]$Expiry,
  [string]$MachineId,
  [int]$Days = 365,
  [string]$OutFile
)

$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$account = $env:KEYGEN_ACCOUNT_ID
$token = $env:KEYGEN_ADMIN_TOKEN
if (-not $account -or -not $token) {
  throw 'Set $env:KEYGEN_ACCOUNT_ID and $env:KEYGEN_ADMIN_TOKEN first.'
}
$base = "https://api.keygen.sh/v1/accounts/$account"
$headers = @{
  'Authorization' = "Bearer $token"
  'Accept'        = 'application/vnd.api+json'
}

function Invoke-Keygen([string]$Method, [string]$Path, $Body) {
  $req = @{ Method = $Method; Uri = "$base$Path"; Headers = $headers }
  if ($null -ne $Body) {
    $req.ContentType = 'application/vnd.api+json'
    $req.Body = ($Body | ConvertTo-Json -Depth 10)
  }
  try {
    return Invoke-RestMethod @req
  } catch {
    $detail = $_.ErrorDetails.Message
    if ($detail) { throw "Keygen: $detail" } else { throw }
  }
}

function Get-IsoDate([string]$Date) {
  ([datetime]::Parse($Date)).Date.AddDays(1).AddSeconds(-1).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
}

function Show-License($l) {
  $a = $l.attributes
  [pscustomobject]@{
    Id        = $l.id
    Name      = $a.name
    Key       = $a.key
    Status    = $a.status
    Expiry    = $a.expiry
    Suspended = $a.suspended
  } | Format-List
}

function Require-License {
  if (-not $License) { throw '-License <id or key> is required.' }
  return (Invoke-Keygen GET "/licenses/$([uri]::EscapeDataString($License))" $null).data
}

switch ($Command) {
  'new' {
    if (-not $Name) { throw '-Name is required (usually the shop name).' }
    if (-not $env:KEYGEN_POLICY_ID) { throw 'Set $env:KEYGEN_POLICY_ID first.' }
    $attrs = @{ name = $Name }
    if ($Expiry) { $attrs.expiry = Get-IsoDate $Expiry }
    $body = @{ data = @{
        type          = 'licenses'
        attributes    = $attrs
        relationships = @{ policy = @{ data = @{ type = 'policies'; id = $env:KEYGEN_POLICY_ID } } }
      } }
    $l = (Invoke-Keygen POST '/licenses' $body).data
    Show-License $l
    Write-Host "Give the client this license key: $($l.attributes.key)" -ForegroundColor Green
  }
  'show' {
    $l = Require-License
    Show-License $l
    $m = Invoke-Keygen GET "/licenses/$($l.id)/machines" $null
    foreach ($x in $m.data) {
      Write-Host ("Machine {0}  {1}  fingerprint {2}" -f $x.id, $x.attributes.name, $x.attributes.fingerprint)
    }
  }
  'renew' {
    $l = Require-License
    Show-License (Invoke-Keygen POST "/licenses/$($l.id)/actions/renew" $null).data
    Write-Host 'Online PCs pick this up within 6 hours (or "Check for renewal now"). Offline PCs need a new machine file: use "offline".'
  }
  'extend' {
    if (-not $Expiry) { throw '-Expiry yyyy-mm-dd is required.' }
    $l = Require-License
    $body = @{ data = @{ type = 'licenses'; attributes = @{ expiry = (Get-IsoDate $Expiry) } } }
    Show-License (Invoke-Keygen PATCH "/licenses/$($l.id)" $body).data
    Write-Host 'Online PCs pick this up within 6 hours (or "Check for renewal now"). Offline PCs need a new machine file: use "offline".'
  }
  'suspend' {
    $l = Require-License
    Show-License (Invoke-Keygen POST "/licenses/$($l.id)/actions/suspend" $null).data
  }
  'reinstate' {
    $l = Require-License
    Show-License (Invoke-Keygen POST "/licenses/$($l.id)/actions/reinstate" $null).data
  }
  'offline' {
    if (-not $MachineId) { throw '-MachineId is required (the Machine ID shown in the app; dashes are fine).' }
    $fp = ($MachineId -replace '[^0-9A-Fa-f]', '').ToLower()
    if ($fp.Length -ne 64) { throw 'The Machine ID should have 64 hex characters.' }
    $l = Require-License

    $existing = (Invoke-Keygen GET "/licenses/$($l.id)/machines" $null).data |
      Where-Object { $_.attributes.fingerprint -eq $fp } | Select-Object -First 1
    if ($existing) {
      $machine = $existing
    } else {
      $body = @{ data = @{
          type          = 'machines'
          attributes    = @{ fingerprint = $fp; name = "Offline $($l.attributes.name)" }
          relationships = @{ license = @{ data = @{ type = 'licenses'; id = $l.id } } }
        } }
      $machine = (Invoke-Keygen POST '/machines' $body).data
    }

    $ttl = [int]([TimeSpan]::FromDays($Days).TotalSeconds)
    $res = Invoke-Keygen POST "/machines/$($machine.id)/actions/check-out?encrypt=true&include=license&ttl=$ttl" $null
    $cert = $res.data.attributes.certificate
    if (-not $OutFile) {
      $safe = ($l.attributes.name -replace '[^\w\-]+', '_')
      $OutFile = "BillingGuru-$safe-$(Get-Date -Format yyyy-MM-dd).lic"
    }
    [IO.File]::WriteAllText((Join-Path (Get-Location) $OutFile), $cert)
    Write-Host "Saved $OutFile (valid $Days days, this PC only)." -ForegroundColor Green
    Write-Host "Give the client the file AND the license key: $($l.attributes.key)"
  }
  'release' {
    $l = Require-License
    $m = (Invoke-Keygen GET "/licenses/$($l.id)/machines" $null).data
    foreach ($x in $m) {
      Invoke-Keygen DELETE "/machines/$($x.id)" $null | Out-Null
      Write-Host "Deactivated machine $($x.id) ($($x.attributes.name))"
    }
    Write-Host 'The old PC locks at its next online check. The license can now be activated on a new PC.'
  }
}
