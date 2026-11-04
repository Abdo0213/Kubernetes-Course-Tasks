# Continuous loop to verify timestamp changes and zero-downtime
param(
    [string]$Url = "http://localhost:8080"
)

Write-Host "Monitoring $Url every second... Press Ctrl+C to stop." -ForegroundColor Cyan
$count = 1
while ($true) {
    try {
        $response = Invoke-RestMethod -Uri $Url -Method Get -TimeoutSec 2
        $time = Get-Date -Format "HH:mm:ss"
        Write-Host "[$time] [#$count] Success: $response" -ForegroundColor Green
    }
    catch {
        $time = Get-Date -Format "HH:mm:ss"
        Write-Host "[$time] [#$count] Failed: $_" -ForegroundColor Red
    }
    $count++
    Start-Sleep -Seconds 1
}

