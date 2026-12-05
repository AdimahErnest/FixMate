$ErrorActionPreference = 'Stop'

$required = @(
    'SUPABASE_URL',
    'SUPABASE_ANON_KEY',
    'SUPABASE_SERVICE_ROLE_KEY'
)

$missing = @()
foreach ($name in $required) {
    if ([string]::IsNullOrWhiteSpace([Environment]::GetEnvironmentVariable($name))) {
        $missing += $name
    }
}

if ($missing.Count -gt 0) {
    Write-Error "Missing verification environment values: $($missing -join ', ')"
}

Write-Host 'Server verification credentials are present.'
Write-Host 'Verify in Supabase Dashboard: email confirmations enabled, OTP length 6, SMTP configured.'
Write-Host 'Phone signup verification is disabled; email OTP is the supported signup channel.'
