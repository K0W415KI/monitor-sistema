#requires -Version 7
# Prueba automática de los avisos de incidentes (tarea 16): con la ventana oculta un incidente nuevo intenta el toast
# y, si Windows no lo acepta (build de desarrollo sin el acceso directo con el AUMID), usa el globo de la bandeja; el
# clic en el globo y el clic simulado en «Ver detalles» del toast abren la ventana en la sección del incidente.
#
# Uso: pwsh -File tool/probar_avisos.ps1 [-Exe ruta\monitor_sistema.exe] [-ConAccesoDirecto]
# Antes: flutter.bat build windows --debug (MONITOR_CLIC_NOTIFICACION y MONITOR_SIN_ACCESO_DIRECTO sólo existen en
# depuración).
#
# Por omisión el runner se porta como en una máquina sin la app instalada (MONITOR_SIN_ACCESO_DIRECTO=1): el toast se
# rechaza y sale el globo, sin mostrar un toast real. Con -ConAccesoDirecto usa el acceso directo real del menú Inicio
# si existe (la app instalada por Velopack): entonces aparece un toast de verdad en el escritorio.
#
# Lanza el exe con --minimizada (ventana oculta desde el arranque), USERPROFILE en una carpeta vacía (no toca los
# datos del usuario; la app nunca abre HWiNFO ni pide UAC) y MONITOR_SIMULAR=1 (incidente «memoria:» en advertencia en la primera muestra). Lee lo que anotan el
# runner y Dart con MONITOR_LOG_AVISOS y la ventana con MONITOR_LOG_VENTANA.
# Quedan para la prueba manual: el toast real con el AUMID de la app instalada, su botón y No molestar de Windows.
# No toca Explorer. No arranca si ya hay una ventana de la app (p. ej. la instalada) y sólo maneja ventanas de procesos
# que lanzó. Respalda y restaura HKCU\Software\MonitorDelSistema\{Ventana, AvisoCerrar}. Mata todo lo que lanzó.
param(
  [string]$Exe = (Join-Path $PSScriptRoot '..\build\windows\x64\runner\Debug\monitor_sistema.exe'),
  [switch]$ConAccesoDirecto
)
$ErrorActionPreference = 'Stop'
$Exe = (Resolve-Path $Exe).Path

Add-Type -Namespace W -Name A -MemberDefinition @'
[DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr FindWindowW(string cls, string title);
[DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
[DllImport("user32.dll")] public static extern bool PostMessageW(IntPtr h, uint msg, IntPtr w, IntPtr l);
[DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr FindWindowExW(IntPtr parent, IntPtr after, string cls, string title);
[DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
'@

$clase = 'MonitorDelSistemaVentana'
$clave = 'HKCU:\Software\MonitorDelSistema'
$WM_COMMAND = 0x111
$WM_APP_BANDEJA = 0x8000 + 1          # Bandeja::kMensaje
$NIN_BALLOONUSERCLICK = 0x405           # WM_USER + 5
$CMD_SALIR = 40103                      # Bandeja::kCmdSalir

$perfil = Join-Path ([IO.Path]::GetTempPath()) ("monitor-perfil-" + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory $perfil | Out-Null
$logA = Join-Path $perfil 'avisos.log'
$logV = Join-Path $perfil 'ventana.log'
$resultados = [System.Collections.Generic.List[object]]::new()
$lanzados = [System.Collections.Generic.List[System.Diagnostics.Process]]::new()

function Anotar([string]$prueba, [bool]$ok, [string]$detalle) {
  $resultados.Add([pscustomobject]@{ Prueba = $prueba; Resultado = $(if ($ok) { 'OK' } else { 'FALLA' }); Detalle = $detalle })
  Write-Host ("[{0}] {1} - {2}" -f $(if ($ok) { 'OK' } else { 'FALLA' }), $prueba, $detalle)
}

function Lanzar([hashtable]$extra = @{}) {
  $psi = [System.Diagnostics.ProcessStartInfo]::new($Exe)
  $psi.ArgumentList.Add('--minimizada')
  $psi.UseShellExecute = $false
  $psi.Environment['USERPROFILE'] = $perfil
  # El historial persistente va a la carpeta temporal, nunca al de %LOCALAPPDATA% del usuario.
  $psi.Environment['MONITOR_DATOS'] = Join-Path $perfil 'historial'
  $psi.Environment['MONITOR_SIMULAR'] = '1'
  $psi.Environment['MONITOR_LOG_AVISOS'] = $logA
  $psi.Environment['MONITOR_LOG_VENTANA'] = $logV
  if (-not $ConAccesoDirecto) { $psi.Environment['MONITOR_SIN_ACCESO_DIRECTO'] = '1' }
  foreach ($k in $extra.Keys) { $psi.Environment[$k] = $extra[$k] }
  $p = [System.Diagnostics.Process]::Start($psi)
  $lanzados.Add($p)
  $p
}

function Esperar([scriptblock]$condicion, [int]$ms = 15000) {
  $sw = [Diagnostics.Stopwatch]::StartNew()
  while ($sw.ElapsedMilliseconds -lt $ms) {
    if (& $condicion) { return $true }
    Start-Sleep -Milliseconds 100
  }
  $false
}

# Sólo la ventana de un proceso lanzado por este script (nunca la de la app instalada del dueño).
function Ventana {
  $h = [IntPtr]::Zero
  while ($true) {
    $h = [W.A]::FindWindowExW([IntPtr]::Zero, $h, $clase, [NullString]::Value)
    if ($h -eq [IntPtr]::Zero) { return $h }
    [uint32]$duenio = 0
    [void][W.A]::GetWindowThreadProcessId($h, [ref]$duenio)
    if (@($lanzados | ForEach-Object Id) -contains [int]$duenio) { return $h }
  }
}
function Nuestros { @(Get-Process monitor_sistema -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $Exe }) }
function LeerLog([string]$ruta) { if (Test-Path $ruta) { Get-Content $ruta -Raw -Encoding utf8 } else { '' } }
function Linea([string]$patron) { (((LeerLog $logA) -split "`n" | Select-String $patron | Select-Object -Last 1) -as [string]).Trim() }

function Terminar([System.Diagnostics.Process]$p) {
  $h = Ventana
  if ($h -ne [IntPtr]::Zero) { [void][W.A]::PostMessageW($h, $WM_COMMAND, $CMD_SALIR, 0) }
  if (-not $p.WaitForExit(25000)) { $p.Kill(); [void]$p.WaitForExit(5000) }
}

if ((Nuestros).Count -gt 0) { throw "Ya hay un monitor_sistema de $Exe corriendo; cerralo antes." }
if ([W.A]::FindWindowW($clase, [NullString]::Value) -ne [IntPtr]::Zero) {
  throw "Ya hay una ventana de Monitor del sistema abierta (quizás la app instalada); cerrala antes de probar."
}

$claveExistia = Test-Path $clave
$respaldo = @{}
foreach ($v in 'Ventana', 'AvisoCerrar') {
  $respaldo[$v] = (Get-ItemProperty $clave -Name $v -ErrorAction SilentlyContinue).$v
}

try {
  if ($ConAccesoDirecto) {
    # Con USERPROFILE en la carpeta vacía el runner busca el menú Inicio ahí: se copia el acceso directo real (conserva
    # el AUMID). Windows resuelve el AUMID con el real.
    $real = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\Monitor del sistema.lnk'
    if (-not (Test-Path $real)) { throw "No está instalada la app (falta $real): no se puede probar con el acceso directo." }
    $menu = Join-Path $perfil 'AppData\Roaming\Microsoft\Windows\Start Menu\Programs'
    New-Item -ItemType Directory $menu -Force | Out-Null
    Copy-Item $real $menu
  }

  # 1. Oculta desde el arranque + incidente simulado -> un intento de toast; si Windows no lo acepta, el globo.
  $p1 = Lanzar
  $intento = Esperar { (LeerLog $logA) -match '\[toast\] notificar memoria: ' } 30000
  $decision = Esperar { (LeerLog $logA) -match '\[avisos\] aviso memoria:: (toast|globo)' } 5000
  $toast = Linea '\[toast\] notificar memoria: '
  $via = Linea '\[avisos\] aviso memoria:'
  Anotar 'oculta: un incidente nuevo intenta el toast' ($intento -and $decision) "$toast | $via"
  $usoGlobo = $via -match 'globo$'
  if ($toast -match ' ok$') {
    Anotar 'toast aceptado (hay acceso directo con el AUMID)' ($ConAccesoDirecto -and -not $usoGlobo) 'Windows lo aceptó: no hace falta el globo'
  } else {
    $sinAcceso = $toast -match 'sin acceso directo'
    Anotar 'sin acceso directo con el AUMID: usa el globo' ($usoGlobo -and ($sinAcceso -or $ConAccesoDirecto)) $via
  }
  Start-Sleep -Seconds 3
  $avisos = ([regex]::Matches((LeerLog $logA), '\[avisos\] aviso memoria:')).Count
  Anotar 'el mismo incidente avisa una sola vez' ($avisos -eq 1) "avisos=$avisos"

  # 2. Clic en el globo (NIN_BALLOONUSERCLICK) -> la ventana se abre en Rendimiento con el incidente seleccionado.
  if ($usoGlobo) {
    $h = Ventana
    [void][W.A]::PostMessageW($h, $WM_APP_BANDEJA, 0, [IntPtr](($NIN_BALLOONUSERCLICK -band 0xFFFF) -bor (1 -shl 16)))
    $clic = Esperar { (LeerLog $logA) -match '\[avisos\] clic memoria: boton=\(cuerpo\)' } 5000
    $seccion = Esperar { (LeerLog $logA) -match '\[avisos\] sección rendimiento incidente memoria:' } 5000
    $visible = Esperar { [W.A]::IsWindowVisible($h) } 5000
    Anotar 'clic en el globo abre el incidente' ($clic -and $seccion -and $visible) "clic=$clic sección=$seccion visible=$visible"
  }
  Terminar $p1

  # 3. Clic simulado en «Ver detalles» del toast: el runner lo manda desde otro hilo con PostMessage, igual que el
  #    evento Activated, y Dart abre la ventana en el incidente.
  Remove-Item $logA -ErrorAction SilentlyContinue
  $p2 = Lanzar -extra @{ MONITOR_CLIC_NOTIFICACION = 'memoria:' }
  $simulado = Esperar { (LeerLog $logA) -match '\[toast\] activado \(simulado\) id=memoria%3A&boton=ver' } 30000
  $clic = Esperar { (LeerLog $logA) -match '\[avisos\] clic memoria: boton=ver' } 5000
  $seccion = Esperar { (LeerLog $logA) -match '\[avisos\] sección rendimiento incidente memoria:' } 5000
  $visible = Esperar { $h = Ventana; $h -ne [IntPtr]::Zero -and [W.A]::IsWindowVisible($h) } 5000
  $mostrada = Esperar { (LeerLog $logV) -match 'visible \(mostrada\)' } 5000
  Anotar '«Ver detalles» del toast abre el incidente' ($simulado -and $clic -and $seccion -and $visible -and $mostrada) "activado=$simulado clic=$clic sección=$seccion visible=$visible mostrada=$mostrada"
  Terminar $p2
}
finally {
  foreach ($p in $lanzados) { if (-not $p.HasExited) { Terminar $p } }
  foreach ($v in 'Ventana', 'AvisoCerrar') {
    if ($null -eq $respaldo[$v]) { if (Test-Path $clave) { Remove-ItemProperty $clave -Name $v -ErrorAction SilentlyContinue } }
    else { New-ItemProperty $clave -Name $v -Value $respaldo[$v] -PropertyType $(if ($v -eq 'Ventana') { 'Binary' } else { 'String' }) -Force | Out-Null }
  }
  if (-not $claveExistia -and (Test-Path $clave) -and (Get-Item $clave).ValueCount -eq 0 -and (Get-Item $clave).SubKeyCount -eq 0) {
    Remove-Item $clave
  }
  Write-Host "`nLog de avisos (runner y Dart):"; Write-Host (LeerLog $logA)
  Write-Host "Log de la ventana (Dart):"; Write-Host (LeerLog $logV)
  Remove-Item $perfil -Recurse -Force -ErrorAction SilentlyContinue
  Write-Host "Procesos que quedan: $((Nuestros).Count)"
}
$resultados | Format-Table -AutoSize -Wrap
if ($resultados.Resultado -contains 'FALLA') { exit 1 }
