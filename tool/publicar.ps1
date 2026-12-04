#Requires -Version 7
<#
.SYNOPSIS
  Compila Monitor del sistema y arma el instalador con Velopack; con -Upload lo publica en los Releases de GitHub.

.DESCRIPTION
  1. flutter analyze y flutter build windows (release, ofuscado, símbolos aparte) con la versión de pubspec.yaml.
  2. Arma la carpeta del paquete: lo compilado, el .exe renombrado, la librería de Velopack para C (actualizaciones)
     y HWiNFO portable con su configuración. Ninguna de las dos se versiona en el repo: se bajan la primera vez a .cache\
     y se verifican (HWiNFO por su firma de REALiX; velopack_libc, que no viene firmada, por su SHA-256 fijo).
  3. vpk download github (para el delta, si hay una versión anterior) y vpk pack (canal win, sin portable).
  4. Con -Upload: vpk upload github con el tag v<versión>. Falla si esa versión ya existe.
  El token sale de la cuenta personal de gh (K0W415KI) y nunca se imprime.

  -VersionPrueba 1.2.0-prueba.1: arma el paquete con otra versión que la de pubspec.yaml (para probar actualizaciones en local).
     No se combina con -Upload.
  -SinCompilar: reusa la última compilación (sólo cambia el número de versión del paquete).
#>
param([switch]$Upload, [string]$VersionPrueba, [switch]$SinCompilar)
$ErrorActionPreference = 'Stop'

$raiz = Split-Path $PSScriptRoot -Parent
$flutter = if ($env:FLUTTER) { $env:FLUTTER } else { 'C:\src\flutter\bin\flutter.bat' }
$cuenta = 'K0W415KI'
$repo = "https://github.com/$cuenta/monitor-sistema"
$exe = 'MonitorDelSistema.exe'
$versionVpk = '1.2.161'
$hwinfoZip = 'https://www.sac.sk/download/utildiag/hwi_860.zip'
$libcZip = "https://github.com/velopack/velopack/releases/download/$versionVpk/velopack_libc_$versionVpk.zip"
$libcSha256 = '31DE8F2CF05A47BD5328A9F98B0C41AEC1582156F6075F1058B26941F7F17C20'

$version = ((Get-Content (Join-Path $raiz 'pubspec.yaml')) -match '^version:\s*' | Select-Object -First 1) -replace '^version:\s*([\d.]+).*$', '$1'
if ($version -notmatch '^\d+\.\d+\.\d+$') { throw "No se pudo leer la versión de pubspec.yaml (vino '$version')." }
$base = $version
if ($VersionPrueba) {
    if ($Upload) { throw '-VersionPrueba es para probar en local: no se combina con -Upload.' }
    if ($VersionPrueba -notmatch '^\d+\.\d+\.\d+-[0-9A-Za-z.]+$') { throw "-VersionPrueba tiene que ser como 1.2.0-prueba.1 (vino '$VersionPrueba')." }
    $version = $VersionPrueba
    $base = $VersionPrueba -replace '-.*$', ''
}
Write-Host "=== Monitor del sistema $version ===" -ForegroundColor Cyan

if (-not ((dotnet tool list -g) -match "^vpk\s+$([regex]::Escape($versionVpk))\s")) {
    throw "Falta vpk $versionVpk`: dotnet tool install -g vpk --version $versionVpk"
}
$token = (gh auth token --user $cuenta 2>$null)
if (-not $token) { throw "gh no tiene sesión con la cuenta $cuenta (gh auth login)." }

Push-Location $raiz
try {
    # 1. Compilación
    if (-not $SinCompilar) {
        & $flutter analyze --no-fatal-infos
        if ($LASTEXITCODE -ne 0) { throw 'flutter analyze encontró problemas.' }
        & $flutter build windows --release --obfuscate --split-debug-info=build\simbolos --build-name $base --dart-define=VERSION=$version
        if ($LASTEXITCODE -ne 0) { throw 'flutter build falló.' }
    }

    # 2. Carpeta del paquete
    $paquete = Join-Path $raiz 'build\paquete'
    if (Test-Path $paquete) { [IO.Directory]::Delete($paquete, $true) }
    Copy-Item 'build\windows\x64\runner\Release' $paquete -Recurse
    Get-ChildItem $paquete -Directory -Filter hwinfo | ForEach-Object { [IO.Directory]::Delete($_.FullName, $true) }
    Move-Item (Join-Path $paquete 'monitor_sistema.exe') (Join-Path $paquete $exe)

    $cache = Join-Path $raiz '.cache\hwinfo'
    $hw = Join-Path $cache 'HWiNFO64.exe'
    if (-not (Test-Path $hw)) {
        New-Item -ItemType Directory -Force $cache | Out-Null
        $zip = Join-Path $cache 'hwi.zip'
        Invoke-WebRequest $hwinfoZip -OutFile $zip
        Expand-Archive $zip $cache -Force
    }
    $firma = Get-AuthenticodeSignature $hw
    if ($firma.Status -ne 'Valid' -or $firma.SignerCertificate.Subject -notmatch 'REALiX') { throw "HWiNFO64.exe no tiene una firma válida de REALiX ($($firma.Status))." }
    New-Item -ItemType Directory -Force (Join-Path $paquete 'hwinfo') | Out-Null
    Copy-Item $hw, (Join-Path $raiz 'empaquetado\HWiNFO64.INI') (Join-Path $paquete 'hwinfo')

    $cacheLibc = Join-Path $raiz '.cache\velopack-libc'
    $dllLibc = Join-Path $cacheLibc "lib\velopack_libc_win_x64_msvc.dll"
    if (-not (Test-Path $dllLibc)) {
        New-Item -ItemType Directory -Force $cacheLibc | Out-Null
        $zip = Join-Path $cacheLibc 'libc.zip'
        Invoke-WebRequest $libcZip -OutFile $zip
        if ((Get-FileHash $zip -Algorithm SHA256).Hash -ne $libcSha256) { [IO.File]::Delete($zip); throw 'velopack_libc no coincide con el SHA-256 esperado.' }
        Expand-Archive $zip $cacheLibc -Force
    }
    Copy-Item $dllLibc $paquete

    # 3. Velopack
    $salida = Join-Path $raiz 'releases'
    if (Test-Path $salida) { [IO.Directory]::Delete($salida, $true) }
    New-Item -ItemType Directory -Force $salida | Out-Null
    vpk download github --repoUrl $repo --channel win --token $token --outputDir $salida 2>&1 | Out-Host
    if ($LASTEXITCODE -ne 0) { Write-Warning 'No hay versión anterior para el delta (normal la primera vez).' }

    vpk pack -u MonitorDelSistema -v $version -p $paquete -e $exe -o $salida --channel win --runtime win-x64 --noPortable `
        -i (Join-Path $raiz 'windows\runner\resources\app_icon.ico') --packTitle 'Monitor del sistema' --packAuthors 'Jonatan Fedele' `
        --shortcuts 'Desktop,StartMenuRoot'
    if ($LASTEXITCODE -ne 0) { throw 'vpk pack falló.' }
    Write-Host "Instalador: $(Join-Path $salida 'MonitorDelSistema-win-Setup.exe')" -ForegroundColor Green

    # 4. Publicación
    if ($Upload) {
        $tag = "v$version"
        gh release view $tag --repo "$cuenta/monitor-sistema" *> $null
        if ($LASTEXITCODE -eq 0) { throw "El release $tag ya existe: subí la versión en pubspec.yaml." }
        vpk upload github --repoUrl $repo --channel win --token $token --outputDir $salida --tag $tag --releaseName "Monitor del sistema $version" --publish
        if ($LASTEXITCODE -ne 0) { throw 'vpk upload falló.' }
        Write-Host "Publicado: $repo/releases/tag/$tag" -ForegroundColor Green
    }
}
finally { Pop-Location }
