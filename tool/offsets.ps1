# Compila y corre tool/offsets/offsets.cpp con el SDK de Windows instalado (sin elevación).
# Uso: powershell -ExecutionPolicy Bypass -File tool/offsets.ps1
$ErrorActionPreference = 'Stop'
$vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
if (-not (Test-Path $vswhere)) { throw 'No se encontró vswhere.exe: instalar Visual Studio con la carga de trabajo de C++.' }
$vs = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
if (-not $vs) { throw 'Visual Studio sin herramientas de C++ para x64.' }
$vcvars = Join-Path $vs 'VC\Auxiliary\Build\vcvars64.bat'
$fuente = Join-Path $PSScriptRoot 'offsets\offsets.cpp'
$salida = Join-Path ([IO.Path]::GetTempPath()) ('offsets_' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory $salida | Out-Null
try {
  # Un .bat evita los problemas de comillas de cmd con rutas como "Program Files (x86)".
  $bat = Join-Path $salida 'compilar.bat'
  @(
    '@echo off',
    "set `"PATH=%PATH%;$(Split-Path $vswhere)`"",
    "call `"$vcvars`" >nul || exit /b 1",
    "cd /d `"$salida`"",
    "cl /nologo /EHsc `"$fuente`" /Fe:offsets.exe > cl.log || (type cl.log & exit /b 2)",
    '"%CD%\offsets.exe"'
  ) | Set-Content -Encoding ASCII $bat
  cmd.exe /c $bat
  if ($LASTEXITCODE -ne 0) { throw "Falló la compilación o la ejecución (código $LASTEXITCODE)." }
} finally {
  Remove-Item -Recurse -Force $salida -ErrorAction SilentlyContinue
}
