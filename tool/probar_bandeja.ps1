#requires -Version 7
# Prueba automática del ícono de la bandeja (tarea 15): alta al arrancar, tooltip y nivel desde Dart, globo del primer
# cierre (el de «sigue funcionando», sin id; los globos de incidentes los prueba probar_avisos.ps1), clic en el ícono,
# «Pausar avisos», TaskbarCreated (Explorer reiniciado) y NIM_DELETE en cada salida (menú «Salir», fin de sesión y
# salida por el canal, que es la que usa el actualizador).
#
# Uso: pwsh -File tool/probar_bandeja.ps1 [-Exe ruta\monitor_sistema.exe]
# Antes: flutter.bat build windows --debug
#
# Lanza el exe con USERPROFILE en una carpeta vacía (no toca los datos del usuario; la app nunca abre HWiNFO) y MONITOR_SIMULAR=1 (incidente de
# memoria en advertencia). Lee lo que anota el runner con MONITOR_LOG_BANDEJA y Dart con MONITOR_LOG_VENTANA.
# No toca Explorer: TaskbarCreated se manda directo a la ventana de la app. Lo visual (tooltip, color del punto, menú) y
# el reinicio real de Explorer quedan para la prueba manual.
# No arranca si ya hay una ventana de la app (p. ej. la instalada) y sólo maneja ventanas de procesos que lanzó.
# Respalda y restaura HKCU\Software\MonitorDelSistema\{Ventana, AvisoCerrar}. Mata todo lo que lanzó.
param(
  [string]$Exe = (Join-Path $PSScriptRoot '..\build\windows\x64\runner\Debug\monitor_sistema.exe')
)
$ErrorActionPreference = 'Stop'
$Exe = (Resolve-Path $Exe).Path

Add-Type -Namespace W -Name B -MemberDefinition @'
[DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr FindWindowW(string cls, string title);
[DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
[DllImport("user32.dll")] public static extern bool PostMessageW(IntPtr h, uint msg, IntPtr w, IntPtr l);
[DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern uint RegisterWindowMessageW(string s);
[DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr FindWindowExW(IntPtr parent, IntPtr after, string cls, string title);
[DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
'@

$clase = 'MonitorDelSistemaVentana'
$clave = 'HKCU:\Software\MonitorDelSistema'
$WM_CLOSE = 0x10; $WM_ENDSESSION = 0x16; $WM_COMMAND = 0x111
$WM_APP_BANDEJA = 0x8000 + 1          # Bandeja::kMensaje
$NIN_SELECT = 0x400                     # WM_USER
$CMD_PAUSAR = 40102; $CMD_SALIR = 40103 # Bandeja::kCmdPausar, kCmdSalir
$msgTaskbar = [W.B]::RegisterWindowMessageW('TaskbarCreated')

$perfil = Join-Path ([IO.Path]::GetTempPath()) ("monitor-perfil-" + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory $perfil | Out-Null
$logB = Join-Path $perfil 'bandeja.log'
$logV = Join-Path $perfil 'ventana.log'
$resultados = [System.Collections.Generic.List[object]]::new()
$lanzados = [System.Collections.Generic.List[System.Diagnostics.Process]]::new()

function Anotar([string]$prueba, [bool]$ok, [string]$detalle) {
  $resultados.Add([pscustomobject]@{ Prueba = $prueba; Resultado = $(if ($ok) { 'OK' } else { 'FALLA' }); Detalle = $detalle })
  Write-Host ("[{0}] {1} - {2}" -f $(if ($ok) { 'OK' } else { 'FALLA' }), $prueba, $detalle)
}

function Lanzar([string[]]$argumentos = @(), [hashtable]$extra = @{}) {
  $psi = [System.Diagnostics.ProcessStartInfo]::new($Exe)
  foreach ($a in $argumentos) { $psi.ArgumentList.Add($a) }
  $psi.UseShellExecute = $false
  $psi.Environment['USERPROFILE'] = $perfil
  # El historial persistente va a la carpeta temporal, nunca al de %LOCALAPPDATA% del usuario.
  $psi.Environment['MONITOR_DATOS'] = Join-Path $perfil 'historial'
  $psi.Environment['MONITOR_SIMULAR'] = '1'
  $psi.Environment['MONITOR_LOG_BANDEJA'] = $logB
  $psi.Environment['MONITOR_LOG_VENTANA'] = $logV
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
    $h = [W.B]::FindWindowExW([IntPtr]::Zero, $h, $clase, [NullString]::Value)
    if ($h -eq [IntPtr]::Zero) { return $h }
    [uint32]$duenio = 0
    [void][W.B]::GetWindowThreadProcessId($h, [ref]$duenio)
    if (@($lanzados | ForEach-Object Id) -contains [int]$duenio) { return $h }
  }
}
function Nuestros { @(Get-Process monitor_sistema -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $Exe }) }
function LeerLog([string]$ruta) { if (Test-Path $ruta) { Get-Content $ruta -Raw -Encoding utf8 } else { '' } }
function Veces([string]$patron) { ([regex]::Matches((LeerLog $logB), $patron)).Count }

# Sale y comprueba que el último NIM_DELETE quedó anotado antes de que terminara el proceso.
function ProbarSalida([string]$nombre, [System.Diagnostics.Process]$p, [scriptblock]$disparar) {
  $antes = Veces 'NIM_DELETE ok'
  & $disparar
  $termino = $p.WaitForExit(25000)
  $despues = Veces 'NIM_DELETE ok'
  Anotar $nombre ($termino -and $p.ExitCode -eq 0 -and $despues -eq $antes + 1) "terminó=$termino código=$(if ($termino) { $p.ExitCode }) NIM_DELETE ok: $antes -> $despues"
}

if ((Nuestros).Count -gt 0) { throw "Ya hay un monitor_sistema de $Exe corriendo; cerralo antes." }
if ([W.B]::FindWindowW($clase, [NullString]::Value) -ne [IntPtr]::Zero) {
  throw "Ya hay una ventana de Monitor del sistema abierta (quizás la app instalada); cerrala antes de probar."
}

$claveExistia = Test-Path $clave
$respaldo = @{}
foreach ($v in 'Ventana', 'AvisoCerrar') {
  $respaldo[$v] = (Get-ItemProperty $clave -Name $v -ErrorAction SilentlyContinue).$v
}

try {
  if (Test-Path $clave) { Remove-ItemProperty $clave -Name AvisoCerrar -ErrorAction SilentlyContinue }

  # 1. Al arrancar se agrega el ícono con NOTIFYICON_VERSION_4.
  $p1 = Lanzar
  $alta = Esperar { (LeerLog $logB) -match 'NIM_ADD ok \(inicio\).*version4=ok' } 30000
  Anotar 'NIM_ADD al arrancar' $alta (((LeerLog $logB) -split "`n" | Select-String 'NIM_ADD' | Select-Object -First 1) -as [string])

  # 2. Dart manda el tooltip y, con el simulador (memoria en advertencia), el nivel 1 (punto naranja).
  $nivel = Esperar { (LeerLog $logB) -match 'NIM_MODIFY ok nivel=1 tip=CPU \d+ % · RAM \d+ %' } 20000
  Anotar 'tooltip y punto de advertencia' $nivel (((LeerLog $logB) -split "`n" | Select-String 'NIM_MODIFY' | Select-Object -First 1) -as [string]).Trim()

  # 3. Cerrar con la X: oculta, sigue vivo y el primer cierre muestra el globo (una sola vez).
  [void](Esperar { $h = Ventana; $h -ne [IntPtr]::Zero -and [W.B]::IsWindowVisible($h) } 30000)
  $h = Ventana
  [void][W.B]::PostMessageW($h, $WM_CLOSE, 0, 0)
  $globo = Esperar { (LeerLog $logB) -match 'globo ok(?! id=)' } 8000
  $aviso = Esperar { (Get-ItemProperty $clave -Name AvisoCerrar -ErrorAction SilentlyContinue).AvisoCerrar -eq '1' } 5000
  Anotar 'cerrar: sigue vivo, globo y AvisoCerrar' ((-not $p1.HasExited) -and -not [W.B]::IsWindowVisible($h) -and $globo -and $aviso) "vivo=$(-not $p1.HasExited) globo=$globo AvisoCerrar=$aviso"

  # 4. Clic en el ícono (NIN_SELECT con VERSION_4) -> vuelve la ventana y Dart recibe «mostrada».
  [void][W.B]::PostMessageW($h, $WM_APP_BANDEJA, 0, [IntPtr](($NIN_SELECT -band 0xFFFF) -bor (1 -shl 16)))
  $visible = Esperar { [W.B]::IsWindowVisible($h) } 5000
  $mostrada = Esperar { (LeerLog $logV) -match 'visible \(mostrada\)' } 5000
  Anotar 'clic en el ícono abre' ($visible -and $mostrada) "visible=$visible mostrada=$mostrada"

  # 4b. Segundo cierre: el globo no se repite.
  [void][W.B]::PostMessageW($h, $WM_CLOSE, 0, 0)
  [void](Esperar { -not [W.B]::IsWindowVisible($h) } 5000)
  Start-Sleep -Milliseconds 1500
  Anotar 'el globo sale una sola vez' ((Veces 'globo ok(?! id=)') -eq 1) "globos=$(Veces 'globo ok(?! id=)')"

  # 5. «Pausar avisos 1 h» del menú -> Dart recibe pausarAvisos.
  [void][W.B]::PostMessageW($h, $WM_COMMAND, $CMD_PAUSAR, 0)
  $pausa = Esperar { (LeerLog $logV) -match 'pausar avisos' } 5000
  Anotar '«Pausar avisos» llega a Dart' $pausa ''

  # 6. TaskbarCreated (lo que manda Explorer al reiniciarse) -> el ícono se vuelve a agregar con el último estado.
  [void][W.B]::PostMessageW($h, $msgTaskbar, 0, 0)
  $readd = Esperar { (LeerLog $logB) -match 'NIM_ADD ok \(TaskbarCreated\).*version4=ok nivel=1' } 5000
  Start-Sleep -Milliseconds 500
  Anotar 'TaskbarCreated vuelve a agregar el ícono' ($readd -and -not $p1.HasExited) "readd=$readd vivo=$(-not $p1.HasExited)"

  # 7. «Salir» del menú -> NIM_DELETE y termina.
  ProbarSalida '«Salir» del menú saca el ícono' $p1 { [void][W.B]::PostMessageW($h, $WM_COMMAND, $CMD_SALIR, 0) }

  # 8. Fin de sesión de Windows con la ventana oculta -> NIM_DELETE y termina.
  $p2 = Lanzar -argumentos @('--minimizada')
  [void](Esperar { (Ventana) -ne [IntPtr]::Zero -and (Veces 'NIM_ADD ok \(inicio\)') -ge 2 } 30000)
  Start-Sleep -Seconds 3
  Anotar '--minimizada agrega el ícono' ((Veces 'NIM_ADD ok \(inicio\)') -eq 2 -and -not [W.B]::IsWindowVisible((Ventana))) ''
  $h = Ventana
  ProbarSalida 'WM_ENDSESSION saca el ícono' $p2 { [void][W.B]::PostMessageW($h, $WM_ENDSESSION, 1, 0) }

  # 9. Salida por el canal (ventana.salir, el mismo camino que usa el actualizador de Velopack).
  $p3 = Lanzar -extra @{ MONITOR_SALIR_A_LOS = '8' }
  ProbarSalida 'salir por el canal saca el ícono' $p3 { }
}
finally {
  $h = Ventana
  if ($h -ne [IntPtr]::Zero) { [void][W.B]::PostMessageW($h, $WM_COMMAND, $CMD_SALIR, 0) }
  foreach ($p in $lanzados) { if (-not $p.HasExited -and -not $p.WaitForExit(25000)) { $p.Kill(); [void]$p.WaitForExit(5000) } }
  foreach ($v in 'Ventana', 'AvisoCerrar') {
    if ($null -eq $respaldo[$v]) { if (Test-Path $clave) { Remove-ItemProperty $clave -Name $v -ErrorAction SilentlyContinue } }
    else { New-ItemProperty $clave -Name $v -Value $respaldo[$v] -PropertyType $(if ($v -eq 'Ventana') { 'Binary' } else { 'String' }) -Force | Out-Null }
  }
  if (-not $claveExistia -and (Test-Path $clave) -and (Get-Item $clave).ValueCount -eq 0 -and (Get-Item $clave).SubKeyCount -eq 0) {
    Remove-Item $clave
  }
  Write-Host "`nLog de la bandeja (runner):"; Write-Host (LeerLog $logB)
  Write-Host "Log de la ventana (Dart):"; Write-Host (LeerLog $logV)
  Remove-Item $perfil -Recurse -Force -ErrorAction SilentlyContinue
  Write-Host "Procesos que quedan: $((Nuestros).Count)"
}
$resultados | Format-Table -AutoSize -Wrap
if ($resultados.Resultado -contains 'FALLA') { exit 1 }
