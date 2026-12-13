param([string]$PrivateRoot)
# Windows PowerShell 5.1 (-File) : $PSScriptRoot est vide dans les valeurs par defaut de param.
if (-not $PrivateRoot) { $PrivateRoot = & (Join-Path $PSScriptRoot 'private-root.ps1') }
# Boite assistance@ouimoon.com (decision du fondateur du 13 decembre 2026). Met en ligne le Worker Cloudflare
# « ouimoon-assistance » (tools\assistance-worker) et lui donne ses deux secrets, sans jamais les afficher :
#   - SUPPORT_MAIL_SECRET : le secret partage avec le serveur, cree ici au premier lancement (32 octets au hasard), garde
#     protege par Windows (DPAPI) sous WAKA_SUPPORT_MAIL_SECRET, puis envoye au serveur par tools\envoyer-cles-serveur.ps1 ;
#   - FORWARD_TO : l'adresse du fondateur (WAKA_FOUNDER_EMAIL), qui recoit une copie de chaque message.
# Les valeurs passent sur l'entree standard de wrangler, jamais en argument ; ce que wrangler ecrit n'est pas affiche.
# A lancer seulement apres l'accord du fondateur. La regle de routage de assistance@ reste vers sa boite tant que le
# Worker n'a pas ete essaye : aucun message ne se perd pendant le changement.
$ErrorActionPreference = 'Stop'
$secrets = Join-Path $PrivateRoot 'Secrets'
$null = New-Item -ItemType Directory -Path $secrets -Force
$secretFile = Join-Path $secrets 'WAKA_SUPPORT_MAIL_SECRET.dpapi'
$founderFile = Join-Path $secrets 'WAKA_FOUNDER_EMAIL.dpapi'
if (-not (Test-Path -LiteralPath $founderFile)) { throw 'Adresse du fondateur absente de ce poste (WAKA_FOUNDER_EMAIL).' }
if (-not (Test-Path -LiteralPath $secretFile)) {
    $bytes = New-Object byte[] 32
    [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
    $created = [Convert]::ToBase64String($bytes) -replace '\+', '-' -replace '/', '_' -replace '=', ''
    [Array]::Clear($bytes, 0, $bytes.Length)
    ConvertTo-SecureString $created -AsPlainText -Force | ConvertFrom-SecureString | Set-Content -LiteralPath $secretFile
    $created = $null
    Write-Host 'Secret partage cree et enregistre sur ce poste (jamais affiche).'
}
function Read-Protected([string]$File) {
    $pointer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR((Get-Content -LiteralPath $File | ConvertTo-SecureString))
    try { return [Runtime.InteropServices.Marshal]::PtrToStringBSTR($pointer).Trim() } finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($pointer) }
}
$worker = Join-Path $PSScriptRoot 'assistance-worker'
Push-Location $worker
# Windows PowerShell 5.1 turns each line a program writes on its error output (wrangler's notices) into an error that
# stops the script: only the exit codes decide here.
$ErrorActionPreference = 'Continue'
# What is piped to wrangler: UTF-8 without byte-order mark (the Worker also removes a line break or a mark around it).
$OutputEncoding = New-Object Text.UTF8Encoding $false
try {
    $null = & npm.cmd install --no-audit --no-fund --silent 2>&1
    if ($LASTEXITCODE -ne 0) { throw 'Installation des dependances du Worker impossible.' }
    $null = & npx.cmd --yes wrangler deploy 2>&1
    if ($LASTEXITCODE -ne 0) { throw 'Mise en ligne du Worker refusee (connexion Cloudflare : npx wrangler login).' }
    Write-Host '  Worker ouimoon-assistance : en ligne'
    foreach ($pair in @(@('SUPPORT_MAIL_SECRET', $secretFile, '^[A-Za-z0-9_-]{43}$'), @('FORWARD_TO', $founderFile, '^[a-z0-9._%+-]{1,64}@[a-z0-9.-]{1,190}\.[a-z]{2,24}$'))) {
        $value = Read-Protected $pair[1]
        if ($value -cnotmatch $pair[2]) { $value = $null; throw ('Valeur inattendue pour ' + $pair[0] + ' : rien n a ete envoye.') }
        $null = $value | & npx.cmd --yes wrangler secret put $pair[0] 2>&1
        $ok = $LASTEXITCODE -eq 0
        $value = $null
        if (-not $ok) { throw ('Secret ' + $pair[0] + ' refuse par Cloudflare.') }
        Write-Host ('  ' + $pair[0] + ' : enregistre sur le Worker')
    }
} finally { Pop-Location }
Write-Host 'Reste a faire : envoyer le secret au serveur (tools\envoyer-cles-serveur.ps1), essayer, puis diriger assistance@ vers le Worker.'
