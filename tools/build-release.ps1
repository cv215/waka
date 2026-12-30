param(
    # Le nom de domaine de Ouimoon, par exemple ouimoon.com (l'application appellera https://<domaine>).
    [Parameter(Mandatory = $true)][string]$Domain,
    [Parameter(Mandatory = $true)][string]$JavaHome,
    [string]$PrivateRoot,
    [string]$Flutter = 'C:\src\flutter\flutter\bin\flutter.bat',
    # Le site et l'administration seulement (livraison sans nouvelle application Android, copie de demonstration).
    [switch]$SansAndroid
)
# Windows PowerShell 5.1 (-File, parametre obligatoire) : $PSScriptRoot est vide dans les valeurs par defaut de param.
if (-not $PrivateRoot) { $PrivateRoot = & (Join-Path $PSScriptRoot 'private-root.ps1') }
# Construit les versions de production des trois parties visibles de WAKA, pour le domaine donne :
#   - deux applications Android signees de la meme cle (decision du fondateur du 6 decembre 2026), chacune en
#     paquet Play Store (.aab) et en APK a envoyer aux testeurs :
#       Ouimoon (client, com.ouimoon.app) : Ouimoon-playstore.aab et Ouimoon.apk ;
#       Ouimoon Chauffeur (com.ouimoon.driver) : Ouimoon-Chauffeur-playstore.aab et Ouimoon-Chauffeur.apk ;
#   - la version web de l'application (iPhone et navigateurs), servie a https://<domaine> ;
#   - l'administration web, servie a https://admin.<domaine>.
# La cle de signature Android est creee une seule fois dans le dossier prive, protegee par Windows.
# IMPORTANT : la sauvegarder (voir docs/mise-en-ligne/README.md). Perdue, aucune mise a jour de l'application n'est possible.
$ErrorActionPreference = 'Stop'
$Domain = $Domain.Trim().ToLowerInvariant()
if ($Domain -notmatch '^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,24}$') { throw 'Nom de domaine invalide (exemple : ouimoon.com).' }
$repo = Split-Path -Parent $PSScriptRoot
$secrets = Join-Path $PrivateRoot 'Secrets'
$androidDir = Join-Path $secrets 'android'
$null = New-Item -ItemType Directory -Path $androidDir -Force
$keystore = Join-Path $androidDir 'waka-release.p12'
$passwordFile = Join-Path $androidDir 'WAKA_ANDROID_KEYSTORE_PASSWORD.dpapi'

function Read-WakaDpapi([string]$Path) {
    $pointer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR((Get-Content -LiteralPath $Path | ConvertTo-SecureString))
    try { return [Runtime.InteropServices.Marshal]::PtrToStringBSTR($pointer) } finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($pointer) }
}

if (-not (Test-Path -LiteralPath $keystore)) {
    Write-Host 'Creation de la cle de signature Android (une seule fois)...'
    $bytes = New-Object byte[] 24
    [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
    $password = [Convert]::ToBase64String($bytes) -replace '[+/=]', 'x'
    [Array]::Clear($bytes, 0, $bytes.Length)
    ConvertTo-SecureString $password -AsPlainText -Force | ConvertFrom-SecureString | Set-Content -LiteralPath $passwordFile
    $env:WAKA_KS_PASS = $password
    try {
        & cmd /c "`"$(Join-Path $JavaHome 'bin\keytool.exe')`" -genkeypair -noprompt -keystore `"$keystore`" -storetype PKCS12 -alias waka -keyalg RSA -keysize 4096 -validity 10000 -dname `"CN=Ouimoon, O=Ouimoon, C=CM`" -storepass:env WAKA_KS_PASS >nul 2>nul"
        if ($LASTEXITCODE -ne 0) { throw 'Creation de la cle de signature impossible.' }
    } finally { Remove-Item Env:\WAKA_KS_PASS -ErrorAction SilentlyContinue; $password = $null }
    Write-Host ('Cle creee : ' + $keystore + ' . SAUVEGARDE-LA (cle USB ou coffre) avec le fichier de mot de passe a cote.')
}

$output = Join-Path $PrivateRoot ('livraisons\' + (Get-Date -Format 'yyyy-MM-dd-HHmm'))
$null = New-Item -ItemType Directory -Path $output -Force
$api = 'https://' + $Domain
$names = 'WAKA_ANDROID_KEYSTORE', 'WAKA_ANDROID_KEYSTORE_PASSWORD', 'WAKA_GOOGLE_MAP_KEY', 'JAVA_HOME'
$previous = @{}
foreach ($name in $names) { $previous[$name] = [Environment]::GetEnvironmentVariable($name, 'Process') }
try {
    [Environment]::SetEnvironmentVariable('JAVA_HOME', $JavaHome, 'Process')
    [Environment]::SetEnvironmentVariable('WAKA_ANDROID_KEYSTORE', $keystore, 'Process')
    [Environment]::SetEnvironmentVariable('WAKA_ANDROID_KEYSTORE_PASSWORD', (Read-WakaDpapi $passwordFile), 'Process')
    $mapKey = Join-Path $secrets 'WAKA_GOOGLE_MAP_KEY.dpapi'
    if (Test-Path -LiteralPath $mapKey) { [Environment]::SetEnvironmentVariable('WAKA_GOOGLE_MAP_KEY', (Read-WakaDpapi $mapKey), 'Process') }
    else { Write-Host 'Attention : aucune cle Google de carte enregistree (tools\save-google-maps-keys.ps1) ; la carte sera vide.' }

    $defines = "--dart-define=WAKA_ENV=prod --dart-define=WAKA_API_BASE_URL=$api"
    # Connexion avec Google (pas un secret) : l'identifiant du client OAuth "Application Web", enregistre par
    # tools\save-google-oauth-client-id.ps1. Sans lui, le bouton Google n'apparait pas et le numero suffit.
    $googleDefine = ''
    $googleFile = Join-Path $secrets 'WAKA_GOOGLE_OAUTH_CLIENT_IDS.dpapi'
    if ($Domain -like 'demo.*') { Write-Host 'Copie de demonstration : sans le bouton Google.' }
    elseif (Test-Path -LiteralPath $googleFile) {
        $googleId = ((Read-WakaDpapi $googleFile) -split ',')[0].Trim()
        if ($googleId -cmatch '^[0-9]{6,20}-[a-z0-9]{10,64}\.apps\.googleusercontent\.com$') { $googleDefine = " --dart-define=WAKA_GOOGLE_WEB_CLIENT_ID=$googleId" }
        else { Write-Host 'Attention : identifiant Google enregistre illisible ; relancer tools\save-google-oauth-client-id.ps1.' }
    } else { Write-Host 'Information : connexion avec Google non configuree (tools\save-google-oauth-client-id.ps1) ; le numero suffit.' }
    $defines += $googleDefine
    # Carte vectorielle en relief dans le navigateur (pas un secret) : l'identifiant de carte cree dans Google Cloud,
    # donne par la variable OUIMOON_GOOGLE_MAP_ID. Sans lui, la carte web reste grise et plate ; Android s'incline quand meme.
    # Seulement pour la version web de l'application (ni Android, ni l'administration).
    $mapDefine = ''
    $mapId = [Environment]::GetEnvironmentVariable('OUIMOON_GOOGLE_MAP_ID')
    # Enregistree pour l'utilisateur Windows : lue aussi la, meme dans une fenetre ouverte avant son enregistrement.
    if (-not $mapId) { $mapId = [Environment]::GetEnvironmentVariable('OUIMOON_GOOGLE_MAP_ID', 'User') }
    if ($mapId) {
        $mapId = $mapId.Trim()
        if ($mapId -cmatch '\A[A-Za-z0-9_-]{8,64}\z') { $mapDefine = " --dart-define=OUIMOON_GOOGLE_MAP_ID=$mapId" }
        else { Write-Host 'Attention : OUIMOON_GOOGLE_MAP_ID illisible ; carte sans relief dans le navigateur.' }
    }
    # Rappels sur les telephones Android (K45, Firebase) : identifiants publics de l'application, enregistres par
    # tools\save-firebase-keys.ps1. Seulement pour Android ; sans eux, l'application marche sans proposer les rappels.
    $firebaseDefine = ''
    $firebaseFile = Join-Path $secrets 'WAKA_FIREBASE_ANDROID.dpapi'
    if (Test-Path -LiteralPath $firebaseFile) {
        $parts = (Read-WakaDpapi $firebaseFile) -split '\|'
        if ($parts.Count -eq 4 -and $parts[0] -cmatch '^AIza[0-9A-Za-z_-]{35}$' -and $parts[1] -cmatch '^1:[0-9]{6,20}:android:[0-9a-f]{6,40}$' -and
            $parts[2] -cmatch '^[0-9]{6,20}$' -and $parts[3] -cmatch '^[a-z][a-z0-9-]{4,40}$') {
            $firebaseDefine = " --dart-define=FIREBASE_API_KEY=$($parts[0]) --dart-define=FIREBASE_APP_ID=$($parts[1])" +
                " --dart-define=FIREBASE_SENDER_ID=$($parts[2]) --dart-define=FIREBASE_PROJECT_ID=$($parts[3])"
        } else { Write-Host 'Attention : identifiants Firebase illisibles ; relancer tools\save-firebase-keys.ps1.' }
        $parts = $null
    } else { Write-Host 'Information : rappels sur Android non configures (tools\save-firebase-keys.ps1).' }
    # The driver app is another Android application (com.ouimoon.driver): Firebase gives it identifiers of its own,
    # saved by tools\save-firebase-keys.ps1 once com.ouimoon.driver is in the Firebase project. Without them it works without the reminders.
    $driverFirebaseDefine = ''
    $driverFirebaseFile = Join-Path $secrets 'WAKA_FIREBASE_ANDROID_DRIVER.dpapi'
    if (Test-Path -LiteralPath $driverFirebaseFile) {
        $parts = (Read-WakaDpapi $driverFirebaseFile) -split '\|'
        if ($parts.Count -eq 4 -and $parts[0] -cmatch '^AIza[0-9A-Za-z_-]{35}$' -and $parts[1] -cmatch '^1:[0-9]{6,20}:android:[0-9a-f]{6,40}$' -and
            $parts[2] -cmatch '^[0-9]{6,20}$' -and $parts[3] -cmatch '^[a-z][a-z0-9-]{4,40}$') {
            $driverFirebaseDefine = " --dart-define=FIREBASE_API_KEY=$($parts[0]) --dart-define=FIREBASE_APP_ID=$($parts[1])" +
                " --dart-define=FIREBASE_SENDER_ID=$($parts[2]) --dart-define=FIREBASE_PROJECT_ID=$($parts[3])"
        } else { Write-Host 'Attention : identifiants Firebase du chauffeur illisibles ; relancer tools\save-firebase-keys.ps1.' }
        $parts = $null
    } else { Write-Host 'Information : rappels sur Android non configures pour Ouimoon Chauffeur (ajouter com.ouimoon.driver dans Firebase, puis tools\save-firebase-keys.ps1).' }
    Push-Location (Join-Path $repo 'apps\mobile')
    try {
        foreach ($app in @(@{ Flavor = 'client'; Name = 'Ouimoon'; Firebase = $firebaseDefine },
                           @{ Flavor = 'driver'; Name = 'Ouimoon-Chauffeur'; Firebase = $driverFirebaseDefine })) {
            if ($SansAndroid) { continue }
            $flavor = $app.Flavor
            Write-Host ('Application Android ' + $app.Name + ' (signee)...')
            # Through cmd: Windows PowerShell 5.1 would stop on Java's harmless warnings written to stderr.
            & cmd /c "`"$Flutter`" --no-version-check --suppress-analytics build apk --release --flavor $flavor $defines$($app.Firebase) 2>&1"
            if ($LASTEXITCODE -ne 0) { throw ('Construction de l APK ' + $app.Name + ' en echec.') }
            Copy-Item ('build\app\outputs\flutter-apk\app-' + $flavor + '-release.apk') (Join-Path $output ($app.Name + '.apk'))
            Write-Host ('Paquet Play Store ' + $app.Name + ' (.aab, meme signature)...')
            & cmd /c "`"$Flutter`" --no-version-check --suppress-analytics build appbundle --release --flavor $flavor $defines$($app.Firebase) 2>&1"
            if ($LASTEXITCODE -ne 0) { throw ('Construction du paquet Play Store ' + $app.Name + ' en echec.') }
            Copy-Item ('build\app\outputs\bundle\' + $flavor + 'Release\app-' + $flavor + '-release.aab') (Join-Path $output ($app.Name + '-playstore.aab'))
        }
        Write-Host 'Version web de l application...'
        & cmd /c "`"$Flutter`" --no-version-check --suppress-analytics build web --release $defines$mapDefine 2>&1"
        if ($LASTEXITCODE -ne 0) { throw 'Construction de la version web en echec.' }
        Copy-Item 'build\web' (Join-Path $output 'web') -Recurse
        # Founder, 11 December 2026: the 3D pictures of the most common cars in Cameroon (CC BY models, authors named on
        # voitures-credits.html), rendered on this computer and kept out of Git (about 17 MB). Without them, the app
        # draws the car as before. Only folder and file names the app can ask for are copied.
        $carPictures = Join-Path $PrivateRoot 'voitures-3d\rendus'
        if (Test-Path -LiteralPath $carPictures) {
            $carCount = 0
            Get-ChildItem -LiteralPath $carPictures -Directory | Where-Object { $_.Name -cmatch '^[a-z0-9]+(-[a-z0-9]+)*$' } | ForEach-Object {
                $carDir = New-Item -ItemType Directory -Force -Path (Join-Path $output ('web\voitures\' + $_.Name))
                Get-ChildItem -LiteralPath $_.FullName -File -Filter '*.webp' | Where-Object { $_.Name -cmatch '^[a-z]+(-taxi)?\.webp$' } | ForEach-Object {
                    Copy-Item -LiteralPath $_.FullName -Destination $carDir.FullName
                    $carCount++
                }
            }
            Write-Host ('Images des voitures : ' + $carCount + ' fichiers.')
        } else { Write-Host 'Information : images des voitures absentes de ce poste ; l application dessinera la voiture.' }
        # Founder, 30 December 2026: one short video per feature, for comment-ca-marche.html. Kept out of Git; only the names
        # the page can ask for are copied. A video the page names and this computer does not have stops the build.
        $featureVideos = Join-Path $PrivateRoot 'videos-fonctions'
        $page = Get-Content -LiteralPath (Join-Path $output 'web\comment-ca-marche.html') -Raw -Encoding UTF8
        $videoDir = New-Item -ItemType Directory -Force -Path (Join-Path $output 'web\videos')
        foreach ($name in ([regex]::Matches($page, 'videos/([a-z0-9]+(?:-[a-z0-9]+)*\.(?:mp4|webp))') | ForEach-Object { $_.Groups[1].Value } | Select-Object -Unique)) {
            $video = Join-Path $featureVideos $name
            if (-not (Test-Path -LiteralPath $video)) { throw ('Video absente de ce poste : ' + $name) }
            Copy-Item -LiteralPath $video -Destination $videoDir.FullName
        }
        # Browser map key (public by design, limited to the domain in the Google console), as the local relay serves it.
        # A key of its own for the web when saved (tools/save-google-web-map-key.ps1): Google allows one restriction kind per key.
        $webMapKey = Join-Path $secrets 'WAKA_GOOGLE_WEB_MAP_KEY.dpapi'
        $mapValue = if (Test-Path -LiteralPath $webMapKey) { Read-WakaDpapi $webMapKey } else { [Environment]::GetEnvironmentVariable('WAKA_GOOGLE_MAP_KEY', 'Process') }
        if ($mapValue -notmatch '^AIza[0-9A-Za-z_-]{35}$') { $mapValue = '' }
        # Founder, 20 December 2026: the map of the passengers and the drivers is chosen in the administration (Cartes),
        # Google's or ours (MapLibre, no key). Only Google's browser key goes in the page, nothing else.
        [IO.File]::WriteAllText((Join-Path $output 'web\maps-config.js'), ('window.WAKA_MAPS_KEY = "' + $mapValue + '";' + "`n"), (New-Object Text.UTF8Encoding $false))
        Write-Host "Carte : choisie dans l'administration (Cartes)."
        $mapValue = $null
    } finally { Pop-Location }
    Push-Location (Join-Path $repo 'apps\admin')
    try {
        Write-Host 'Administration web...'
        & cmd /c "`"$Flutter`" --no-version-check --suppress-analytics build web --release --dart-define=WAKA_API_BASE_URL=$api$googleDefine 2>&1"
        if ($LASTEXITCODE -ne 0) { throw 'Construction de l administration en echec.' }
        Copy-Item 'build\web' (Join-Path $output 'admin') -Recurse
    } finally { Pop-Location }
} finally {
    foreach ($name in $names) { [Environment]::SetEnvironmentVariable($name, $previous[$name], 'Process') }
}
Copy-Item (Join-Path $repo 'backend\target\waka-backend-0.0.1-SNAPSHOT.jar') (Join-Path $output 'waka-backend.jar') -ErrorAction SilentlyContinue
Write-Host ('Pret dans ' + $output + ' : ' + $(if ($SansAndroid) { '' } else { 'Ouimoon.apk, Ouimoon-playstore.aab, Ouimoon-Chauffeur.apk, Ouimoon-Chauffeur-playstore.aab, ' }) + 'web, admin' + $(if (Test-Path (Join-Path $output 'waka-backend.jar')) { ', waka-backend.jar' } else { ' (serveur non compile : lancer tools\build-backend.ps1 puis relancer)' }))
