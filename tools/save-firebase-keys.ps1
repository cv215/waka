param([string]$PrivateRoot = (& (Join-Path $PSScriptRoot 'private-root.ps1')))
# Enregistre sur ce poste, protege par Windows (DPAPI, utilisateur courant), ce qu'il faut pour les notifications sur les
# telephones Android (K45, Firebase Cloud Messaging) :
#   - le compte de service Firebase (fichier JSON telecharge depuis la console Firebase : Parametres du projet,
#     Comptes de service, Generer une nouvelle cle privee). C'est un SECRET : il reste sur ce poste et sur le serveur ;
#   - les identifiants publics des applications Android (fichier google-services.json du projet : com.ouimoon.app, et
#     com.ouimoon.driver pour Ouimoon Chauffeur quand elle est ajoutee au projet), mis dans chaque application au moment
#     de la construction. Ce ne sont pas des secrets, mais ils restent hors de Git.
# Rien n'est affiche. Ensuite : tools\envoyer-cles-serveur.ps1 -Server ubuntu@149.202.45.176
$ErrorActionPreference = 'Stop'
$secrets = Join-Path $PrivateRoot 'Secrets'
$null = New-Item -ItemType Directory -Path $secrets -Force

function Read-JsonFile([string]$Question) {
    while ($true) {
        $path = (Read-Host $Question).Trim().Trim('"')
        if (-not $path) { Write-Host '  Rien n a ete donne.'; continue }
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { Write-Host '  Fichier introuvable. Clic droit sur le fichier, Copier en tant que chemin d acces, puis colle ici.'; continue }
        if ((Get-Item -LiteralPath $path).Length -gt 20000) { Write-Host '  Fichier trop grand : ce n est pas le bon.'; continue }
        try { return @{ Path = $path; Bytes = [IO.File]::ReadAllBytes($path); Json = (Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json) } }
        catch { Write-Host '  Ce fichier n est pas un fichier JSON lisible.' }
    }
}

# 1. Le compte de service (secret).
while ($true) {
    $account = Read-JsonFile 'Chemin du fichier du compte de service Firebase (ouimoon-...-firebase-adminsdk-....json)'
    $j = $account.Json
    $ok = ($j.type -eq 'service_account') -and ($j.project_id -cmatch '^[a-z][a-z0-9-]{4,40}$') -and
          ($j.client_email -cmatch '^[a-z0-9-]{1,60}@[a-z0-9.-]{1,100}\.iam\.gserviceaccount\.com$') -and
          ([string]$j.private_key).Contains('BEGIN PRIVATE KEY')
    if ($ok) { break }
    Write-Host '  Ce n est pas un compte de service Firebase. Dans la console Firebase : Parametres du projet, Comptes de service, Generer une nouvelle cle privee.'
}
$project = $account.Json.project_id
$encoded = [Convert]::ToBase64String($account.Bytes)
[Array]::Clear($account.Bytes, 0, $account.Bytes.Length)
ConvertTo-SecureString $encoded -AsPlainText -Force | ConvertFrom-SecureString | Set-Content -LiteralPath (Join-Path $secrets 'WAKA_FCM_SERVICE_ACCOUNT.dpapi')
$encoded = $null
$account.Json = $null
Write-Host ('  Compte de service enregistre (projet ' + $project + ').')

# 2. L'application Android (identifiants publics).
while ($true) {
    $services = Read-JsonFile 'Chemin du fichier google-services.json de l application Android com.ouimoon.app'
    $g = $services.Json
    $client = @($g.client | Where-Object { $_.client_info.android_client_info.package_name -eq 'com.ouimoon.app' }) | Select-Object -First 1
    $apiKey = if ($client) { [string](@($client.api_key)[0].current_key) } else { '' }
    $appId = if ($client) { [string]$client.client_info.mobilesdk_app_id } else { '' }
    $sender = [string]$g.project_info.project_number
    $ok = $client -and ($g.project_info.project_id -eq $project) -and ($apiKey -cmatch '^AIza[0-9A-Za-z_-]{35}$') -and
          ($appId -cmatch '^1:[0-9]{6,20}:android:[0-9a-f]{6,40}$') -and ($sender -cmatch '^[0-9]{6,20}$')
    if ($ok) { break }
    if ($g.project_info.project_id -and $g.project_info.project_id -ne $project) { Write-Host '  Ce fichier est celui d un autre projet Firebase que le compte de service.' }
    else { Write-Host '  Ce fichier ne contient pas l application com.ouimoon.app. Dans la console Firebase, ajoute une application Android avec ce nom de package.' }
}
ConvertTo-SecureString ($apiKey + '|' + $appId + '|' + $sender + '|' + $project) -AsPlainText -Force | ConvertFrom-SecureString |
    Set-Content -LiteralPath (Join-Path $secrets 'WAKA_FIREBASE_ANDROID.dpapi')
$apiKey = $null
Write-Host '  Application Android enregistree.'

# 3. Ouimoon Chauffeur (com.ouimoon.driver), dans le meme fichier quand elle a ete ajoutee au projet Firebase.
$driver = @($g.client | Where-Object { $_.client_info.android_client_info.package_name -eq 'com.ouimoon.driver' }) | Select-Object -First 1
$driverKey = if ($driver) { [string](@($driver.api_key)[0].current_key) } else { '' }
$driverId = if ($driver) { [string]$driver.client_info.mobilesdk_app_id } else { '' }
if ($driver -and ($driverKey -cmatch '^AIza[0-9A-Za-z_-]{35}$') -and ($driverId -cmatch '^1:[0-9]{6,20}:android:[0-9a-f]{6,40}$')) {
    ConvertTo-SecureString ($driverKey + '|' + $driverId + '|' + $sender + '|' + $project) -AsPlainText -Force | ConvertFrom-SecureString |
        Set-Content -LiteralPath (Join-Path $secrets 'WAKA_FIREBASE_ANDROID_DRIVER.dpapi')
    Write-Host '  Application Ouimoon Chauffeur enregistree.'
} else {
    Write-Host '  Ouimoon Chauffeur absente de ce fichier : ajoute l application Android com.ouimoon.driver dans la console Firebase, puis relance ce script.'
}
$driverKey = $null

# 3. Le fichier secret telecharge ne doit pas trainer.
$answer = (Read-Host ('Supprimer maintenant le fichier telecharge du compte de service (' + (Split-Path -Leaf $account.Path) + ') ? o/n')).Trim().ToLowerInvariant()
if ($answer -eq 'o') { Remove-Item -LiteralPath $account.Path -Force; Write-Host '  Fichier supprime (il reste protege sur ce poste).' }
else { Write-Host '  Pense a le supprimer toi-meme des Telechargements et de la corbeille.' }
Write-Host 'Enregistre sur ce poste. Pour l envoyer au serveur : tools\envoyer-cles-serveur.ps1 -Server ubuntu@149.202.45.176'
