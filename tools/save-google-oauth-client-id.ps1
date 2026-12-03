param([string]$PrivateRoot)
# Windows PowerShell 5.1 (-File) : $PSScriptRoot est vide dans les valeurs par defaut de param.
if (-not $PrivateRoot) { $PrivateRoot = & (Join-Path $PSScriptRoot 'private-root.ps1') }
# Enregistre l'identifiant du client OAuth "Application Web" de Ouimoon (Google Cloud, connexion avec Google).
# Ce n'est pas un secret (il apparait dans la page de connexion) : il s'affiche pendant la saisie pour pouvoir le relire.
# Il est garde avec les autres cles (protection Windows) pour que les scripts le retrouvent :
#   - tools\build-release.ps1 le met dans l'application et l'administration (bouton "Continuer avec Google") ;
#   - tools\envoyer-cles-serveur.ps1 l'envoie au serveur, qui n'accepte que les jetons Google emis pour lui.
# L'identifiant du client "Android" n'est pas a enregistrer : Google s'en sert seul pour reconnaitre l'application.
$ErrorActionPreference = 'Stop'
$secrets = Join-Path $PrivateRoot 'Secrets'
$null = New-Item -ItemType Directory -Path $secrets -Force
$pattern = '^[0-9]{6,20}-[a-z0-9]{10,64}\.apps\.googleusercontent\.com$'
while ($true) {
    $value = (Read-Host 'Colle l identifiant client "Application Web" (il finit par .apps.googleusercontent.com)').Trim()
    if ($value.Length -eq 0) { Write-Host '  Rien n a ete colle. Copie l identifiant dans Google Cloud puis recommence (clic droit ou Ctrl+V).'; continue }
    if ($value -notmatch '\.apps\.googleusercontent\.com$') { Write-Host '  Refuse : l identifiant doit finir par .apps.googleusercontent.com (ne pas coller le "code secret du client").'; continue }
    if ($value -cnotmatch $pattern) { Write-Host '  Refuse : forme attendue 123456789012-abc...xyz.apps.googleusercontent.com (chiffres, tiret, lettres minuscules).'; continue }
    ConvertTo-SecureString $value -AsPlainText -Force | ConvertFrom-SecureString | Set-Content -LiteralPath (Join-Path $secrets 'WAKA_GOOGLE_OAUTH_CLIENT_IDS.dpapi')
    Write-Host '  OK. Suite : tools\envoyer-cles-serveur.ps1 (serveur), puis tools\build-release.ps1 (application et administration).'
    break
}
