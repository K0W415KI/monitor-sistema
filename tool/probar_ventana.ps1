#requires -Version 7
# Prueba automática de la ventana (tareas 14 y 15): cerrar = ocultar, instancia única, tamaño mínimo,
# posición guardada, salida por el runner y --minimizada.
#
# Uso: pwsh -File tool/probar_ventana.ps1 [-Exe ruta\monitor_sistema.exe]
# Antes: flutter.bat build windows --debug
#
# Lanza el exe con USERPROFILE en una carpeta vacía (no toca los datos del usuario; la app nunca abre HWiNFO) y con
# MONITOR_SIMULAR=1. No arranca si ya hay una ventana de la app (p. ej. la instalada) y sólo maneja ventanas de
# procesos que lanzó. Respalda y restaura HKCU\Software\MonitorDelSistema\{Ventana, AvisoCerrar}; si la
# clave no existía, la borra al terminar.
# Al terminar mata todos los procesos que lanzó.
param(
  [string]$Exe = (Join-Path $PSScriptRoot '..\build\windows\x64\runner\Debug\monitor_sistema.exe')
)
$ErrorActionPreference = 'Stop'
$Exe = (Resolve-Path $Exe).Path

Add-Type -Namespace W -Name U -MemberDefinition @'
[DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr FindWindowW(string cls, string title);
[DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr FindWindowExW(IntPtr parent, IntPtr after, string cls, string title);
[DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
[DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
[DllImport("user32.dll")] public static extern bool PostMessageW(IntPtr h, uint msg, IntPtr w, IntPtr l);
[DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
[DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int cx, int cy, uint flags);
[DllImport("user32.dll")] public static extern uint GetDpiForWindow(IntPtr h);
[DllImport("user32.dll")] public static extern IntPtr SetProcessDpiAwarenessContext(IntPtr ctx);
[DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern uint RegisterWindowMessageW(string s);
[DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
[DllImport("user32.dll")] public static extern IntPtr MonitorFromWindow(IntPtr h, uint flags);
[DllImport("user32.dll")] public static extern bool GetMonitorInfoW(IntPtr m, ref MONITORINFO i);
public struct RECT { public int Left, Top, Right, Bottom; }
public struct MONITORINFO { public int cbSize; public RECT rcMonitor, rcWork; public uint dwFlags; }
'@
# Coordenadas físicas reales (sin virtualizar por DPI).
[void][W.U]::SetProcessDpiAwarenessContext([IntPtr]-4)

$clase = 'MonitorDelSistemaVentana'
$clave = 'HKCU:\Software\MonitorDelSistema'
$WM_CLOSE = 0x10; $WM_ENDSESSION = 0x16
$msgMostrar = [W.U]::RegisterWindowMessageW('MonitorDelSistema.Mostrar')

$perfil = Join-Path ([IO.Path]::GetTempPath()) ("monitor-perfil-" + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory $perfil | Out-Null
$log = Join-Path $perfil 'ventana.log'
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
  $psi.Environment['MONITOR_LOG_VENTANA'] = $log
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
    $h = [W.U]::FindWindowExW([IntPtr]::Zero, $h, $clase, [NullString]::Value)
    if ($h -eq [IntPtr]::Zero) { return $h }
    [uint32]$duenio = 0
    [void][W.U]::GetWindowThreadProcessId($h, [ref]$duenio)
    if (@($lanzados | ForEach-Object Id) -contains [int]$duenio) { return $h }
  }
}
function Rect([IntPtr]$h) { $r = [W.U+RECT]::new(); [void][W.U]::GetWindowRect($h, [ref]$r); $r }
function TextoRect($r) { "({0},{1}) {2}x{3}" -f $r.Left, $r.Top, ($r.Right - $r.Left), ($r.Bottom - $r.Top) }
function Nuestros { @(Get-Process monitor_sistema -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $Exe }) }
function LeerLog { if (Test-Path $log) { Get-Content $log -Raw } else { '' } }
function RectGuardado {
  $b = (Get-ItemProperty $clave -Name Ventana -ErrorAction SilentlyContinue).Ventana
  if ($null -eq $b -or $b.Length -ne 44) { return $null }
  # WINDOWPLACEMENT: length, flags, showCmd, ptMin(8), ptMax(8), rcNormalPosition en el byte 28.
  [pscustomobject]@{ Left = [BitConverter]::ToInt32($b, 28); Top = [BitConverter]::ToInt32($b, 32); Right = [BitConverter]::ToInt32($b, 36); Bottom = [BitConverter]::ToInt32($b, 40); ShowCmd = [BitConverter]::ToInt32($b, 8) }
}

if ((Nuestros).Count -gt 0) { throw "Ya hay un monitor_sistema de $Exe corriendo; cerralo antes." }
if ([W.U]::FindWindowW($clase, [NullString]::Value) -ne [IntPtr]::Zero) {
  throw "Ya hay una ventana de Monitor del sistema abierta (quizás la app instalada); cerrala antes de probar."
}

# Respaldo de los valores que la prueba toca.
$claveExistia = Test-Path $clave
$respaldo = @{}
foreach ($v in 'Ventana', 'AvisoCerrar') {
  $respaldo[$v] = (Get-ItemProperty $clave -Name $v -ErrorAction SilentlyContinue).$v
}

try {
  if (Test-Path $clave) { Remove-ItemProperty $clave -Name Ventana, AvisoCerrar -ErrorAction SilentlyContinue }

  # 0. Tamaño inicial: 1100x720 lógicos (o 80 % del área de trabajo), centrada.
  $p1 = Lanzar
  $okVisible = Esperar { $h = Ventana; $h -ne [IntPtr]::Zero -and [W.U]::IsWindowVisible($h) } 30000
  $h = Ventana
  $dpi = [W.U]::GetDpiForWindow($h)
  $mi = [W.U+MONITORINFO]::new(); $mi.cbSize = 40
  [void][W.U]::GetMonitorInfoW([W.U]::MonitorFromWindow($h, 2), [ref]$mi)
  $areaW = $mi.rcWork.Right - $mi.rcWork.Left; $areaH = $mi.rcWork.Bottom - $mi.rcWork.Top
  $r = Rect $h
  $esperaW = [math]::Floor(1100 * $dpi / 96); if ($esperaW -gt $areaW) { $esperaW = [math]::Floor($areaW * 8 / 10) }
  $esperaH = [math]::Floor(720 * $dpi / 96); if ($esperaH -gt $areaH) { $esperaH = [math]::Floor($areaH * 8 / 10) }
  $minW = [math]::Min([math]::Floor(800 * $dpi / 96), [math]::Floor($areaW * 9 / 10))
  $minH = [math]::Min([math]::Floor(520 * $dpi / 96), [math]::Floor($areaH * 9 / 10))
  $esperaW = [math]::Max($esperaW, $minW); $esperaH = [math]::Max($esperaH, $minH)
  $centroOk = [math]::Abs(($r.Left + $r.Right) / 2 - ($mi.rcWork.Left + $mi.rcWork.Right) / 2) -le 2 -and [math]::Abs(($r.Top + $r.Bottom) / 2 - ($mi.rcWork.Top + $mi.rcWork.Bottom) / 2) -le 2
  Anotar 'tamaño inicial' ($okVisible -and ($r.Right - $r.Left) -eq $esperaW -and ($r.Bottom - $r.Top) -eq $esperaH -and $centroOk) "dpi=$dpi area=${areaW}x${areaH} rect=$(TextoRect $r) esperado=${esperaW}x${esperaH} centrada=$centroOk"

  # 1. Cerrar con la X (WM_CLOSE) -> oculta, el proceso sigue y Dart recibe «cerrada». El globo de «sigue
  # funcionando» sale la primera vez y, si Shell_NotifyIcon lo aceptó, AvisoCerrar queda en '1'.
  [void][W.U]::PostMessageW($h, $WM_CLOSE, 0, 0)
  $oculta = Esperar { -not [W.U]::IsWindowVisible($h) } 5000
  Start-Sleep -Seconds 2
  $vivo = -not $p1.HasExited
  $cerradaOk = Esperar { (LeerLog) -match 'oculta \(cerrada\)' } 5000
  $avisoGuardado = Esperar { (Get-ItemProperty $clave -Name AvisoCerrar -ErrorAction SilentlyContinue).AvisoCerrar -eq '1' } 5000
  $posOcultar = RectGuardado
  Anotar 'cerrar oculta' ($oculta -and $vivo) "oculta=$oculta vivo=$vivo"
  Anotar 'Dart recibe «cerrada»; el globo sale y guarda AvisoCerrar' ($cerradaOk -and $avisoGuardado) "cerrada=$cerradaOk AvisoCerrar guardado=$avisoGuardado"
  Anotar 'guarda al ocultar' ($null -ne $posOcultar) "$(if ($posOcultar) { TextoRect $posOcultar })"
  $cpu1 = $p1.TotalProcessorTime; Start-Sleep -Seconds 10; $p1.Refresh(); $cpu2 = $p1.TotalProcessorTime
  Anotar 'CPU oculta (10 s)' $true ("{0:N0} ms de CPU en 10 s ({1:N2} %)" -f ($cpu2 - $cpu1).TotalMilliseconds, (($cpu2 - $cpu1).TotalMilliseconds / 10000 / [Environment]::ProcessorCount * 100))

  # 1b. Un segundo WM_CLOSE vuelve a avisar a Dart (para bajar la lectura).
  # Antes, minimizar: se anota si el motor avisa onHide (ciclo de vida) o no.
  [void][W.U]::PostMessageW($h, $msgMostrar, 0, 0)
  [void](Esperar { [W.U]::IsWindowVisible($h) } 5000)
  [void][W.U]::PostMessageW($h, 0x112, 0xF020, 0) # WM_SYSCOMMAND SC_MINIMIZE
  [void](Esperar { [W.U]::IsIconic($h) } 5000)
  Start-Sleep -Seconds 1
  Anotar 'minimizar (informativo)' $true "minimizada=$([W.U]::IsIconic($h)); el motor avisa onHide: $((LeerLog) -match 'oculta \(ciclo\)')"

  [void][W.U]::PostMessageW($h, $msgMostrar, 0, 0)
  [void](Esperar { [W.U]::IsWindowVisible($h) } 5000)
  [void][W.U]::PostMessageW($h, $WM_CLOSE, 0, 0)
  [void](Esperar { -not [W.U]::IsWindowVisible($h) } 5000)
  Start-Sleep -Milliseconds 800
  $cerradas = ([regex]::Matches((LeerLog), 'oculta \(cerrada\)')).Count
  $aviso = (Get-ItemProperty $clave -Name AvisoCerrar -ErrorAction SilentlyContinue).AvisoCerrar
  # El globo no se repite: AvisoCerrar sigue en '1' (el log de la bandeja lo confirma en probar_bandeja.ps1).
  Anotar '«cerrada» en cada cierre' ($cerradas -eq 2 -and $aviso -eq '1') "veces=$cerradas AvisoCerrar=$aviso"

  # 2. Segunda instancia -> sale enseguida y la primera vuelve a mostrarse.
  $sw = [Diagnostics.Stopwatch]::StartNew()
  $p2 = Lanzar
  $salio = $p2.WaitForExit(10000)
  $ms = $sw.ElapsedMilliseconds
  $mostrada = Esperar { [W.U]::IsWindowVisible($h) } 5000
  $n = (Nuestros).Count
  Anotar 'segunda instancia' ($salio -and $p2.ExitCode -eq 0 -and $mostrada -and $n -eq 1 -and -not $p1.HasExited) "salió=$salio en $ms ms código=$($p2.ExitCode) ventana visible=$mostrada procesos=$n"
  Anotar 'Dart recibe «mostrada»' ((LeerLog) -match 'visible \(mostrada\)') ''

  # 3. Tamaño mínimo: achicar a 100x100.
  [void][W.U]::SetWindowPos($h, [IntPtr]::Zero, 200, 150, 100, 100, 0x14) # SWP_NOZORDER|SWP_NOACTIVATE
  Start-Sleep -Milliseconds 500
  $r = Rect $h
  $w = $r.Right - $r.Left; $hh = $r.Bottom - $r.Top
  Anotar 'mínimo' ($w -eq $minW -and $hh -eq $minH) "dpi=$dpi pedido=100x100 quedó=${w}x${hh} mínimo=${minW}x${minH}"

  # 4. Mover a un rectángulo conocido y salir por fin de sesión (WM_ENDSESSION) -> guarda y termina.
  [void][W.U]::SetWindowPos($h, [IntPtr]::Zero, 140, 90, [int](1000 * $dpi / 96), [int](640 * $dpi / 96), 0x14)
  Start-Sleep -Milliseconds 500
  $antes = Rect $h
  [void][W.U]::PostMessageW($h, $WM_ENDSESSION, 1, 0)
  $termino = $p1.WaitForExit(25000)
  $g = RectGuardado
  $guardadoOk = $null -ne $g -and $g.Left -eq $antes.Left -and $g.Top -eq $antes.Top -and $g.Right -eq $antes.Right -and $g.Bottom -eq $antes.Bottom
  Anotar 'WM_ENDSESSION sale y guarda' ($termino -and $guardadoOk) "terminó=$termino ventana=$(TextoRect $antes) guardado=$(if ($g) { TextoRect $g })"

  # 5. Volver a abrir -> misma posición; salir por el canal (ventana.salir) a los 10 s.
  $p3 = Lanzar -extra @{ MONITOR_SALIR_A_LOS = '10' }
  [void](Esperar { $x = Ventana; $x -ne [IntPtr]::Zero -and [W.U]::IsWindowVisible($x) } 30000)
  $h = Ventana
  $r = Rect $h
  Anotar 'misma posición al reabrir' ($r.Left -eq $antes.Left -and $r.Top -eq $antes.Top -and $r.Right -eq $antes.Right -and $r.Bottom -eq $antes.Bottom) "antes=$(TextoRect $antes) ahora=$(TextoRect $r)"
  [void][W.U]::SetWindowPos($h, [IntPtr]::Zero, 180, 110, [int](950 * $dpi / 96), [int](600 * $dpi / 96), 0x14)
  Start-Sleep -Milliseconds 300
  $antes = Rect $h
  $termino = $p3.WaitForExit(30000)
  $g = RectGuardado
  $guardadoOk = $null -ne $g -and $g.Left -eq $antes.Left -and $g.Top -eq $antes.Top -and $g.Right -eq $antes.Right -and $g.Bottom -eq $antes.Bottom
  Anotar 'salir por el canal' ($termino -and $p3.ExitCode -eq 0 -and $guardadoOk) "terminó=$termino código=$(if ($termino) { $p3.ExitCode }) guardado=$(if ($g) { TextoRect $g }) ventana=$(TextoRect $antes)"

  # 6. --minimizada -> la ventana existe pero nunca se muestra; Dart arranca en modo oculto.
  $p4 = Lanzar -argumentos @('--minimizada')
  $existe = Esperar { (Ventana) -ne [IntPtr]::Zero } 30000
  Start-Sleep -Seconds 8
  $h = Ventana
  $visible = [W.U]::IsWindowVisible($h)
  Anotar '--minimizada no muestra' ($existe -and -not $visible -and -not $p4.HasExited) "ventana creada=$existe visible=$visible vivo=$(-not $p4.HasExited)"
  $lineas = (LeerLog) -split "`n" | Select-Object -Last 3
  Anotar '--minimizada arranca oculta en Dart' ((LeerLog) -match 'oculta \(minimizada\)') ($lineas -join ' | ').Trim()
  [void][W.U]::PostMessageW($h, $msgMostrar, 0, 0)
  $aparece = Esperar { [W.U]::IsWindowVisible($h) } 5000
  Anotar '--minimizada aparece al pedirla' $aparece ''
}
finally {
  # Salir por «Salir» del menú del ícono (WM_COMMAND 40103) para no dejar íconos fantasma; si no sale, se mata.
  $h = Ventana
  if ($h -ne [IntPtr]::Zero) { [void][W.U]::PostMessageW($h, 0x111, 40103, 0) }
  foreach ($p in $lanzados) { if (-not $p.HasExited -and -not $p.WaitForExit(25000)) { $p.Kill(); [void]$p.WaitForExit(5000) } }
  foreach ($v in 'Ventana', 'AvisoCerrar') {
    if ($null -eq $respaldo[$v]) { if (Test-Path $clave) { Remove-ItemProperty $clave -Name $v -ErrorAction SilentlyContinue } }
    else { New-ItemProperty $clave -Name $v -Value $respaldo[$v] -PropertyType $(if ($v -eq 'Ventana') { 'Binary' } else { 'String' }) -Force | Out-Null }
  }
  # La creó la app durante la prueba: se borra si quedó vacía (si tiene otros valores, se deja).
  if (-not $claveExistia -and (Test-Path $clave) -and (Get-Item $clave).ValueCount -eq 0 -and (Get-Item $clave).SubKeyCount -eq 0) {
    Remove-Item $clave
  }
  Write-Host "`nLog de la ventana (Dart):"; Write-Host (LeerLog)
  Remove-Item $perfil -Recurse -Force -ErrorAction SilentlyContinue
  $quedan = (Nuestros).Count
  Write-Host "Procesos que quedan: $quedan"
}
$resultados | Format-Table -AutoSize -Wrap
if ($resultados.Resultado -contains 'FALLA') { exit 1 }
