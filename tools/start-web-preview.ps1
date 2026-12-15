param([string]$PrivateRoot = (& (Join-Path $PSScriptRoot 'private-root.ps1')),
      [string]$Python = 'python',
      [ValidateRange(1024, 65535)][int]$Port = 8090,
      [ValidateRange(1024, 65535)][int]$ApiPort = 8080)
# Lance l'apercu web (iPhone sur le meme Wi-Fi) avec les cles de carte protegees de ce poste, sans jamais les afficher :
# "waka-carte" de Google (tools/save-google-maps-keys.ps1) et, si elle existe, la cle publique Mapbox
# (tools/save-mapbox-token.ps1) : les clients voient alors la carte Mapbox. Sans aucune cle, l'apercu marche sans carte.
$ErrorActionPreference = 'Stop'
$names = @('WAKA_GOOGLE_MAP_KEY', 'WAKA_MAPBOX_PUBLIC_TOKEN')
$previous = @{}
foreach ($name in $names + 'WAKA_PREVIEW_PORT', 'WAKA_PREVIEW_API_PORT') { $previous[$name] = [Environment]::GetEnvironmentVariable($name, 'Process') }
try {
    $env:WAKA_PREVIEW_PORT = $Port
    $env:WAKA_PREVIEW_API_PORT = $ApiPort
    foreach ($name in $names) {
        $file = Join-Path $PrivateRoot "Secrets\$name.dpapi"
        if (-not (Test-Path -LiteralPath $file)) { Write-Host "Carte : $name absente"; continue }
        $pointer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR((Get-Content -LiteralPath $file | ConvertTo-SecureString))
        try { [Environment]::SetEnvironmentVariable($name, [Runtime.InteropServices.Marshal]::PtrToStringBSTR($pointer), 'Process') }
        finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($pointer) }
        Write-Host "Carte : $name prete"
    }
    & $Python -I (Join-Path $PSScriptRoot 'serve-web-preview.py')
} finally {
    foreach ($name in @($previous.Keys)) { [Environment]::SetEnvironmentVariable($name, $previous[$name], 'Process') }
}
