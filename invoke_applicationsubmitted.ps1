# --- SETTINGS ---
$MgmtUrl    = "http://localhost:15672"
$VHost      = "/"                                # %2F in URL
$Exchange   = "apply-payment-pain"
$RoutingKey = "ApplicationSubmitted"
$User       = "guest"
$Pass       = "guest"
$JsonPath   = ".\sample_application.json"

Write-Host "PRE-CHECKS '$MgmtUrl'..."
# --- PRE-CHECKS ---
if (-not (Test-Path $JsonPath)) {
  throw "Payload file not found: $JsonPath"
}

# Disable 100-Continue (avoids hangs on some servers)
[System.Net.ServicePointManager]::Expect100Continue = $false
# (Optional) Disable Keep-Alive if you still see hangs:
# [System.Net.ServicePointManager]::SetTcpKeepAlive($false, 0, 0)

# Build Basic auth header safely
$Basic    = [Convert]::ToBase64String([Text.Encoding]::ASCII.GetBytes("${User}:${Pass}"))
$Headers  = @{ Authorization = "Basic $Basic" }

Write-Host "Check mgmg API health '$MgmtUrl'..."
# Quick health check of the Management API (fast GET, short timeout)
try {
  Invoke-RestMethod -Method GET -Uri "$MgmtUrl/api/overview" -Headers $Headers -TimeoutSec 5 | Out-Null
} catch {
  throw "RabbitMQ Management API not reachable or auth failed. Open $MgmtUrl in a browser and verify login. Error: $($_.Exception.Message)"
}

Write-Host "LOAD PAYLOAD '$JsonPath'..."
# --- LOAD PAYLOAD ---
$Payload = Get-Content -Raw -Path $JsonPath


# --- EZBUS HEADERS ---
$EzHeaders = @{
  "ezbus-message-type"    = $RoutingKey
  "ezbus-message-id"      = [guid]::NewGuid().ToString()
  "ezbus-correlation-id"  = [guid]::NewGuid().ToString()
  "ezbus-content-type"    = "application/json"
  "ezbus-source-endpoint" = "zapote.apply.service"
  "ezbus-intent"          = "Publish"
  "ezbus-sent-time"       = (Get-Date).ToUniversalTime().ToString("o")
}

Write-Host "EZBUS HEADERS..."
$EzHeaders;
Write-Host "EZBUS HEADERS. DONE"

# --- PUBLISH BODY ---
$PublishBody = @{
  properties = @{
    headers        = $EzHeaders
    content_type   = "application/json"
    delivery_mode  = 2                       # persistent
  }
  routing_key      = $RoutingKey
  payload          = $Payload
  payload_encoding = "string"
} | ConvertTo-Json -Depth 10

Write-Host "TARGET URL. Create Uri..."

# --- TARGET URL ---
$Uri = "{0}/api/exchanges/{1}/{2}/publish" -f `
  $MgmtUrl, [Uri]::EscapeDataString($VHost), [Uri]::EscapeDataString($Exchange)

Write-Host "TARGET URL '$Uri'..."

# --- PUBLISH (short timeout, stop on error) ---
try {
  Write-Host "Publishing to exchange '$Exchange' (vhost '$VHost') with routing key '$RoutingKey'..."
  $resp = Invoke-RestMethod -Method POST -Uri $Uri -Headers $Headers -ContentType "application/json" -Body $PublishBody -TimeoutSec 10 -ErrorAction Stop
  Write-Host "Publish result:" ($resp | ConvertTo-Json)
} catch {
  Write-Host "Publish failed: $($_.Exception.GetType().Name) - $($_.Exception.Message)"
  if ($_.Exception.InnerException) {
    Write-Host "Inner: $($_.Exception.InnerException.Message)"
  }
  throw
}
