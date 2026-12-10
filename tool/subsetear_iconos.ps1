# Genera assets/fuentes/MaterialSymbolsRounded.ttf (subconjunto con sólo los glifos de lib/iconos.dart)
# a partir de la fuente completa, usando el subsetter de Flutter (HarfBuzz), el mismo del tree shaking.
param(
    [string]$Completa = (Join-Path $PSScriptRoot 'fuentes\MaterialSymbolsRounded-completa.ttf'),
    [string]$Flutter = 'C:\src\flutter'
)
$ErrorActionPreference = 'Stop'
$raiz = Split-Path $PSScriptRoot -Parent
$subsetter = Join-Path $Flutter 'bin\cache\artifacts\engine\windows-x64\font-subset.exe'
if (-not (Test-Path $Completa)) { throw "Falta la fuente completa: $Completa" }
if (-not (Test-Path $subsetter)) { throw "Falta font-subset.exe: $subsetter" }

$fuente = Get-Content (Join-Path $raiz 'lib\iconos.dart') -Raw
$codigos = [regex]::Matches($fuente, 'IconData\(0x([0-9a-fA-F]+)') |
    ForEach-Object { [Convert]::ToInt32($_.Groups[1].Value, 16) } | Sort-Object -Unique
if (-not $codigos) { throw 'No se encontraron IconData en lib/iconos.dart.' }

$salida = Join-Path $raiz 'assets\fuentes\MaterialSymbolsRounded.ttf'
($codigos -join ' ') | & $subsetter $salida $Completa
if ($LASTEXITCODE -ne 0) { throw 'font-subset falló.' }
"{0} glifos -> {1} ({2} bytes)" -f $codigos.Count, $salida, (Get-Item $salida).Length
