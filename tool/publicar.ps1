#Requires -Version 7
<#
.SYNOPSIS
  Compila Monitor del sistema y arma el instalador con Velopack; con -Upload lo publica en los Releases de GitHub.

.DESCRIPTION
  1. flutter analyze y flutter build windows (release, ofuscado, símbolos aparte) con la versión de pubspec.yaml.
  2. Arma la carpeta del paquete: lo compilado, el .exe renombrado y la librería de Velopack para C (actualizaciones).
     La librería no se versiona en el repo: se baja la primera vez a .cache\ y se verifica por su SHA-256 fijo (no viene
     firmada). HWiNFO ya no se empaqueta: la app sólo lee sus grados si el usuario lo tiene abierto.
     Los módulos de PawnIO (windows\pawnio-modulos, LGPL 2.1, con COPYING y LEEME.txt) los copia CMake a
     pawnio-modulos\ después de verificar su SHA-256; acá se vuelve a comprobar que estén.
     El instalador oficial de PawnIO va sin modificar en pawnio-instalador\ (el autor lo permite así). No se versiona: se
     baja la primera vez a .cache\ y se verifican su SHA-256 y su firma. La app sólo lo abre si el usuario lo pide.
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
$libcZip = "https://github.com/velopack/velopack/releases/download/$versionVpk/velopack_libc_$versionVpk.zip"
$libcSha256 = '31DE8F2CF05A47BD5328A9F98B0C41AEC1582156F6075F1058B26941F7F17C20'

$versionPawnio = '2.2.0'
# El mismo que fija lib/sensores/pawnio.dart (sha256InstaladorPawnio); test/sensores/pawnio_test.dart los compara.
$pawnioSha256 = '1F519A22E47187F70A1379A48CA604981C4FCF694F4E65B734AAA74A9FBA3032'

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
        Set-Content build\version-compilada.txt $version
    }
    if ($Upload -and (Get-Content build\version-compilada.txt -ErrorAction SilentlyContinue) -ne $version) {
        throw "La última compilación no es la $version`: publicar sin -SinCompilar."
    }

    # 2. Carpeta del paquete
    $paquete = Join-Path $raiz 'build\paquete'
    if (Test-Path $paquete) { [IO.Directory]::Delete($paquete, $true) }
    Copy-Item 'build\windows\x64\runner\Release' $paquete -Recurse
    Get-ChildItem $paquete -Directory -Filter hwinfo | ForEach-Object { [IO.Directory]::Delete($_.FullName, $true) }
    Move-Item (Join-Path $paquete 'monitor_sistema.exe') (Join-Path $paquete $exe)
    $modulosPawnio = @{ 'IntelMSR.bin' = '30A5A302283DE1E080DFEE99E686ECA91D7E53E911095CB91A320FB961F1CE12'; 'AMDFamily17.bin' = 'DAE74615761B78BDF064DFB3E136252DDCC6FC727D88F14738D0E5800D427A91' }
    foreach ($m in $modulosPawnio.Keys) {
        $ruta = Join-Path $paquete "pawnio-modulos\$m"
        if (-not (Test-Path $ruta) -or (Get-FileHash $ruta -Algorithm SHA256).Hash -ne $modulosPawnio[$m]) { throw "Falta el módulo de PawnIO $m o no coincide su SHA-256." }
    }
    # El helper empaquetado tiene que ser el que la app lleva incrustado (MonitorSha256Sensores): si no, la app se
    # niega a lanzarlo con UAC («fue modificado»).
    $hashHeader = Join-Path $raiz 'build\windows\x64\runner\generado\Release\sha256_sensores.h'
    if (-not (Test-Path $hashHeader)) { throw 'Falta build\windows\x64\runner\generado\Release\sha256_sensores.h (compilar sin -SinCompilar).' }
    $hashIncrustado = [regex]::Match((Get-Content -Raw $hashHeader), 'MONITOR_SHA256_SENSORES "([0-9a-fA-F]{64})"').Groups[1].Value
    $helper = Join-Path $paquete 'monitor_sensores.exe'
    if (-not $hashIncrustado) { throw 'sha256_sensores.h no trae el SHA-256 del helper.' }
    if (-not (Test-Path $helper) -or (Get-FileHash $helper -Algorithm SHA256).Hash -ne $hashIncrustado.ToUpperInvariant()) {
        throw 'monitor_sensores.exe del paquete no coincide con el SHA-256 incrustado en la app.'
    }
    foreach ($f in 'COPYING', 'LEEME.txt') { if (-not (Test-Path (Join-Path $paquete "pawnio-modulos\$f"))) { throw "Falta pawnio-modulos\$f (licencia LGPL de los módulos)." } }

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

    $setupPawnio = Join-Path $raiz '.cache\pawnio\PawnIO_setup.exe'
    if (-not (Test-Path $setupPawnio)) {
        New-Item -ItemType Directory -Force (Split-Path $setupPawnio) | Out-Null
        Invoke-WebRequest "https://github.com/namazso/PawnIO.Setup/releases/download/$versionPawnio/PawnIO_setup.exe" -OutFile $setupPawnio
    }
    if ((Get-FileHash $setupPawnio -Algorithm SHA256).Hash -ne $pawnioSha256) { [IO.File]::Delete($setupPawnio); throw 'PawnIO_setup.exe no coincide con el SHA-256 esperado.' }
    $firma = Get-AuthenticodeSignature $setupPawnio
    if ($firma.Status -ne 'Valid' -or $firma.SignerCertificate.Subject -notmatch 'CN=namazso') { throw "La firma de PawnIO_setup.exe no es válida ($($firma.Status))." }
    $destinoPawnio = Join-Path $paquete 'pawnio-instalador'
    New-Item -ItemType Directory -Force $destinoPawnio | Out-Null
    Copy-Item $setupPawnio $destinoPawnio
    Copy-Item 'windows\pawnio-instalador\LEEME.txt' $destinoPawnio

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
        # El tag va al commit compilado, no a main (que puede seguir en la versión anterior). Tiene que estar en GitHub.
        $commit = git rev-parse HEAD
        gh api "repos/$cuenta/monitor-sistema/commits/$commit" --silent 2>$null
        if ($LASTEXITCODE -ne 0) { throw "El commit $commit no está en GitHub: hay que hacer push antes de publicar." }
        vpk upload github --repoUrl $repo --channel win --token $token --outputDir $salida --tag $tag --releaseName "Monitor del sistema $version" --publish --targetCommitish $commit
        if ($LASTEXITCODE -ne 0) { throw 'vpk upload falló.' }
        # Sin los símbolos de esta misma compilación, los errores del registro no se pueden leer. Se guardan sólo los de
        # lo publicado, así una compilación posterior no los pisa.
        $simbolos = Join-Path $raiz ".cache\simbolos\$version"
        New-Item -ItemType Directory -Force (Split-Path $simbolos) | Out-Null
        Copy-Item 'build\simbolos' $simbolos -Recurse
        Write-Host "Publicado: $repo/releases/tag/$tag" -ForegroundColor Green
    }
}
finally { Pop-Location }
