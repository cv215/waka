param([string]$PrivateRoot)
# Windows PowerShell 5.1 (-File) : $PSScriptRoot est vide dans les valeurs par defaut de param.
if (-not $PrivateRoot) { $PrivateRoot = & (Join-Path $PSScriptRoot 'private-root.ps1') }
# Surveillance d'ouimoon.com depuis l'exterieur du serveur (fondateur, 19 decembre 2026 : "Les 4 corrections").
# Met en ligne le Worker Cloudflare "ouimoon-surveillance" (tools\surveillance-worker) : toutes les 5 minutes, il verifie
# le site et sa base de donnees et ecrit au fondateur quand ils ne repondent plus, puis quand ils repondent de nouveau.
# Son seul secret, DESTINATAIRE, est l'adresse du fondateur (WAKA_FOUNDER_EMAIL, gardee protegee par Windows) : elle
# passe sur l'entree standard de wrangler, jamais en argument, et ce que wrangler ecrit n'est pas affiche.
# Compris dans l'offre Workers payante deja prise (aucun nouvel abonnement). A lancer seulement apres l'accord du fondateur.
# Un premier e-mail "La surveillance d'Ouimoon est en place" arrive dans les 5 minutes : c'est la preuve que tout marche.
$ErrorActionPreference = 'Stop'
$founderFile = Join-Path (Join-Path $PrivateRoot 'Secrets') 'WAKA_FOUNDER_EMAIL.dpapi'
if (-not (Test-Path -LiteralPath $founderFile)) { throw 'Adresse du fondateur absente de ce poste (WAKA_FOUNDER_EMAIL).' }
function Read-Protected([string]$File) {
    $pointer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR((Get-Content -LiteralPath $File | ConvertTo-SecureString))
    try { return [Runtime.InteropServices.Marshal]::PtrToStringBSTR($pointer).Trim() } finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($pointer) }
}
$worker = Join-Path $PSScriptRoot 'surveillance-worker'
Push-Location $worker
# Windows PowerShell 5.1 turns each line a program writes on its error output (wrangler's notices) into an error that
# stops the script: only the exit codes decide here.
$ErrorActionPreference = 'Continue'
$OutputEncoding = New-Object Text.UTF8Encoding $false
$env:WRANGLER_HIDE_BANNER = 'true'
try {
    $null = & node.exe --test test/ 2>&1
    if ($LASTEXITCODE -ne 0) { throw 'Les verifications du Worker ne passent pas : rien n a ete mis en ligne.' }
    $null = & npx.cmd --yes wrangler deploy 2>&1
    if ($LASTEXITCODE -ne 0) { throw 'Mise en ligne du Worker refusee (connexion Cloudflare : npx wrangler login).' }
    Write-Host '  Worker ouimoon-surveillance : en ligne, une verification toutes les 5 minutes'
    $value = Read-Protected $founderFile
    if ($value -cnotmatch '^[a-z0-9._%+-]{1,64}@[a-z0-9.-]{1,190}\.[a-z]{2,24}$') { $value = $null; throw 'Valeur inattendue pour DESTINATAIRE : rien n a ete envoye.' }
    $null = $value | & npx.cmd --yes wrangler secret put DESTINATAIRE 2>&1
    $ok = $LASTEXITCODE -eq 0
    $value = $null
    if (-not $ok) { throw 'Secret DESTINATAIRE refuse par Cloudflare.' }
    Write-Host '  DESTINATAIRE : enregistre sur le Worker'
} finally { Pop-Location }
Write-Host 'Dans les 5 minutes : un e-mail "La surveillance d Ouimoon est en place" doit arriver dans votre boite.'
