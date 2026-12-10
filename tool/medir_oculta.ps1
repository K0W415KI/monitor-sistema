#requires -Version 7
# Mide el consumo de la app con la ventana oculta (tarea 1.7): CPU medio y memoria.
#
# Uso: pwsh -File tool/medir_oculta.ps1 [-Exe ruta\monitor_sistema.exe] [-Minutos 5] [-Calentar 60]
# Antes: flutter.bat build windows --release
#
# Lanza el exe con --minimizada, con USERPROFILE en una carpeta vacía (no toca los datos del usuario; la app
# nunca abre HWiNFO ni pide UAC) y SIN MONITOR_SIMULAR (lecturas reales con los sensores nativos). No arranca si ya hay una ventana de la app.
# Espera -Calentar segundos, mide -Minutos y escribe una línea de resumen (también en medir_oculta.txt junto al
# script). Al terminar sale por «Salir» de la bandeja (si no, Stop-Process) y restaura HKCU\Software\MonitorDelSistema.
param(
  [string]$Exe = (Join-Path $PSScriptRoot '..\build\windows\x64\runner\Release\monitor_sistema.exe'),
  [double]$Minutos = 5,
  [int]$Calentar = 60
)
$ErrorActionPreference = 'Stop'
$Exe = (Resolve-Path $Exe).Path

Add-Type -Namespace W -Name U -MemberDefinition @'
[DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr FindWindowW(string cls, string title);
[DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr FindWindowExW(IntPtr parent, IntPtr after, string cls, string title);
[DllImport("user32.dll")] public static extern bool PostMessageW(IntPtr h, uint msg, IntPtr w, IntPtr l);
[DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
'@

$clase = 'MonitorDelSistemaVentana'
$clave = 'HKCU:\Software\MonitorDelSistema'

if (@(Get-Process monitor_sistema -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $Exe }).Count -gt 0) {
  throw "Ya hay un monitor_sistema de $Exe corriendo; ciérralo antes."
}
if ([W.U]::FindWindowW($clase, [NullString]::Value) -ne [IntPtr]::Zero) {
  throw "Ya hay una ventana de Monitor del sistema abierta (quizás la app instalada); ciérrala antes de medir."
}

$claveExistia = Test-Path $clave
$respaldo = @{}
foreach ($v in 'Ventana', 'AvisoCerrar') { $respaldo[$v] = (Get-ItemProperty $clave -Name $v -ErrorAction SilentlyContinue).$v }

$perfil = Join-Path ([IO.Path]::GetTempPath()) ("monitor-perfil-" + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory $perfil | Out-Null
$p = $null
$resumen = $null

function VentanaDe([int]$procId) {
  $h = [IntPtr]::Zero
  while ($true) {
    $h = [W.U]::FindWindowExW([IntPtr]::Zero, $h, $clase, [NullString]::Value)
    if ($h -eq [IntPtr]::Zero) { return $h }
    [uint32]$d = 0
    [void][W.U]::GetWindowThreadProcessId($h, [ref]$d)
    if ([int]$d -eq $procId) { return $h }
  }
}

try {
  $psi = [System.Diagnostics.ProcessStartInfo]::new($Exe)
  $psi.ArgumentList.Add('--minimizada')
  $psi.UseShellExecute = $false
  $psi.Environment['USERPROFILE'] = $perfil
  # El historial persistente va a la carpeta temporal, nunca al de %LOCALAPPDATA% del usuario.
  $psi.Environment['MONITOR_DATOS'] = Join-Path $perfil 'historial'
  [void]$psi.Environment.Remove('MONITOR_SIMULAR')
  $p = [System.Diagnostics.Process]::Start($psi)
  Write-Host "Lanzado pid $($p.Id); calentando $Calentar s..."
  Start-Sleep -Seconds $Calentar
  if ($p.HasExited) { throw "El proceso terminó durante el calentamiento (código $($p.ExitCode))." }

  $p.Refresh()
  $cpu0 = $p.TotalProcessorTime
  $sw = [Diagnostics.Stopwatch]::StartNew()
  Start-Sleep -Seconds ([int]($Minutos * 60))
  $p.Refresh()
  $cpu1 = $p.TotalProcessorTime
  $seg = $sw.Elapsed.TotalSeconds
  $nucleos = [Environment]::ProcessorCount
  $pct = ($cpu1 - $cpu0).TotalSeconds / $seg / $nucleos * 100
  $priv = $p.PrivateMemorySize64 / 1MB
  $ws = $p.WorkingSet64 / 1MB
  $resumen = ("{0:yyyy-MM-dd HH:mm} CPU medio {1:N3} % del total ({2:N2} s de CPU en {3:N0} s, {4} núcleos lógicos); memoria privada {5:N1} MB; working set {6:N1} MB; sensores nativos." -f (Get-Date), $pct, ($cpu1 - $cpu0).TotalSeconds, $seg, $nucleos, $priv, $ws)
  Write-Host $resumen
  Set-Content (Join-Path $PSScriptRoot 'medir_oculta.txt') $resumen -Encoding utf8
}
finally {
  if ($p -and -not $p.HasExited) {
    $h = VentanaDe $p.Id
    if ($h -ne [IntPtr]::Zero) { [void][W.U]::PostMessageW($h, 0x111, 40103, 0) } # Salir del menú de la bandeja
    if (-not $p.WaitForExit(25000)) { Stop-Process -Id $p.Id -Force; [void]$p.WaitForExit(5000) }
  }
  # Tamaño del historial (tarea 1.18): bytes por minuto de lo que grabó la app desde que arrancó (al salir vuelca todo).
  if ($resumen -and $p) {
    $minutosApp = ($p.ExitTime - $p.StartTime).TotalMinutes
    $hist = Join-Path $perfil 'historial'
    function BytesDe([string]$d) { if (Test-Path $d) { (Get-ChildItem $d -Recurse -File | Measure-Object Length -Sum).Sum } else { 0 } }
    $crudo = BytesDe (Join-Path $hist 'crudo')
    $total = BytesDe $hist
    $linea = ("historial: crudo {0:N0} B/min, total {1:N0} B/min ({2:N1} min grabados)" -f ($crudo / $minutosApp), ($total / $minutosApp), $minutosApp)
    Write-Host $linea
    Add-Content (Join-Path $PSScriptRoot 'medir_oculta.txt') $linea -Encoding utf8
  }
  foreach ($v in 'Ventana', 'AvisoCerrar') {
    if ($null -eq $respaldo[$v]) { if (Test-Path $clave) { Remove-ItemProperty $clave -Name $v -ErrorAction SilentlyContinue } }
    else { New-ItemProperty $clave -Name $v -Value $respaldo[$v] -PropertyType $(if ($v -eq 'Ventana') { 'Binary' } else { 'String' }) -Force | Out-Null }
  }
  if (-not $claveExistia -and (Test-Path $clave) -and (Get-Item $clave).ValueCount -eq 0 -and (Get-Item $clave).SubKeyCount -eq 0) { Remove-Item $clave }
  Remove-Item $perfil -Recurse -Force -ErrorAction SilentlyContinue
  Write-Host "Procesos que quedan: $(@(Get-Process monitor_sistema -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $Exe }).Count)"
}
