#requires -Version 7
# Mide si el modo eficiencia de Windows (EcoQoS) sirve: potencia, grados y trabajo hecho, alternando con el modo normal.
#
# Uso: pwsh -File tool/medir_eficiencia.ps1 [-Repeticiones 3] [-Segundos 60] [-Asentar 10] [-EsperarMinutos 0]
# Tarda unos 16 minutos. No usar el equipo mientras tanto.
#
# Compila un programa de carga propio en una carpeta temporal y lo corre:
#   - «media»: con la mitad de los hilos lógicos. Interesan la potencia del procesador y los grados.
#   - «llena»: con todos los hilos, más un segundo programa de un hilo que nunca pasa a modo eficiencia. Interesa cuánto
#     trabajo hace ese segundo programa.
# El orden normal/eficiencia se invierte en cada repetición, para que el calentamiento no favorezca siempre al mismo.
# Una repetición con más de 15 % de CPU usada por otros programas no vale y se repite (hasta 3 veces más por carga).
#
# Alcanza si en TODAS las repeticiones se cumple lo mismo: potencia >= 15 % menor o >= 5 °C menos con carga media, u otro
# programa >= 10 % más rápido con carga llena.
#
# Sólo toca los procesos que crea, y los termina al salir. No eleva ni cambia la configuración de energía. Los grados se
# leen de la memoria que publica la app con PawnIO, si está; la potencia, del contador «Energy Meter», si existe.
# Códigos de salida: 0 midió, 2 el equipo está ocupado, 3 no hubo repeticiones válidas suficientes.
param(
  [ValidateRange(1, 10)][int]$Repeticiones = 3,
  [ValidateRange(5, 600)][int]$Segundos = 60,
  [ValidateRange(0, 120)][int]$Asentar = 10,
  # Cuánto esperar a que el equipo se desocupe, probando cada 20 s. 0: una sola prueba.
  [ValidateRange(0, 240)][int]$EsperarMinutos = 0
)
$ErrorActionPreference = 'Stop'
$maxOtros = 15.0
# Con menos repeticiones válidas que esto no hay veredicto, aunque el número dé bien.
$minimo = [math]::Max(3, $Repeticiones)
$logicos = [Environment]::ProcessorCount

Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Threading;
public static class Medidor {
  [StructLayout(LayoutKind.Sequential)] struct Throttling { public uint Version, ControlMask, StateMask; }
  [DllImport("kernel32.dll", SetLastError = true)] static extern IntPtr OpenProcess(uint acceso, bool hereda, int pid);
  [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
  [DllImport("kernel32.dll", SetLastError = true)] static extern bool SetProcessInformation(IntPtr h, int clase, ref Throttling t, int tam);
  [DllImport("kernel32.dll", SetLastError = true)] static extern bool GetProcessInformation(IntPtr h, int clase, ref Throttling t, int tam);
  [DllImport("kernel32.dll")] static extern bool GetSystemTimes(out long idle, out long kernel, out long user);
  [DllImport("kernel32.dll")] static extern ulong GetTickCount64();
  [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern IntPtr CreateBoundaryDescriptorW(string n, uint f);
  [DllImport("kernel32.dll")] static extern bool AddSIDToBoundaryDescriptor(ref IntPtr b, byte[] sid);
  [DllImport("kernel32.dll")] static extern void DeleteBoundaryDescriptor(IntPtr b);
  [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern IntPtr OpenPrivateNamespaceW(IntPtr b, string alias);
  [DllImport("kernel32.dll")] static extern byte ClosePrivateNamespace(IntPtr h, uint f);
  [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern IntPtr OpenFileMappingW(uint acceso, bool hereda, string n);
  [DllImport("kernel32.dll")] static extern IntPtr MapViewOfFile(IntPtr h, uint acceso, uint alto, uint bajo, UIntPtr tam);
  [DllImport("kernel32.dll")] static extern bool UnmapViewOfFile(IntPtr p);

  // Clase 4 = ProcessPowerThrottling; el bit 1 es la velocidad de ejecución (EcoQoS).
  public static bool Eficiencia(int pid, bool poner) {
    IntPtr h = OpenProcess(0x1200, false, pid);
    if (h == IntPtr.Zero) return false;
    try {
      var t = new Throttling { Version = 1, ControlMask = poner ? 1u : 0u, StateMask = poner ? 1u : 0u };
      return SetProcessInformation(h, 4, ref t, 12);
    } finally { CloseHandle(h); }
  }

  // "1,1" = puesto, "0,0" = lo decide Windows (lo normal).
  public static string Modo(int pid) {
    IntPtr h = OpenProcess(0x1000, false, pid);
    if (h == IntPtr.Zero) return "?";
    try {
      var t = new Throttling { Version = 1 };
      return GetProcessInformation(h, 4, ref t, 12) ? (t.ControlMask & 1) + "," + (t.StateMask & 1) : "?";
    } finally { CloseHandle(h); }
  }

  // { ocupado, total } en segundos de CPU sumados de todos los hilos lógicos.
  public static double[] Cpu() {
    long i, k, u;
    GetSystemTimes(out i, out k, out u); // kernel incluye idle
    return new[] { (k + u - i) / 1e7, (k + u) / 1e7 };
  }

  // Grados del paquete que publica el lector de PawnIO de la app (mismo formato que lib/sensores/pawnio.dart); NaN si no hay.
  public static double Grados(int sesion) {
    IntPtr b = CreateBoundaryDescriptorW("MonitorDelSistema-" + sesion, 0), esp = IntPtr.Zero, sec = IntPtr.Zero, v = IntPtr.Zero;
    if (b == IntPtr.Zero) return double.NaN;
    try {
      byte[] admins = { 1, 2, 0, 0, 0, 0, 0, 5, 32, 0, 0, 0, 32, 2, 0, 0 }; // S-1-5-32-544
      if (!AddSIDToBoundaryDescriptor(ref b, admins)) return double.NaN;
      esp = OpenPrivateNamespaceW(b, "MonitorDelSistema");
      if (esp == IntPtr.Zero) return double.NaN;
      sec = OpenFileMappingW(4, false, "MonitorDelSistema\\Sensores");
      if (sec == IntPtr.Zero) return double.NaN;
      v = MapViewOfFile(sec, 4, 0, 0, (UIntPtr)160);
      if (v == IntPtr.Zero) return double.NaN;
      for (int n = 0; n < 4; n++) {
        int s1 = Marshal.ReadInt32(v, 8);
        if ((s1 & 1) != 0) { Thread.Sleep(1); continue; }
        Thread.MemoryBarrier();
        int magia = Marshal.ReadInt32(v, 0);
        short version = Marshal.ReadInt16(v, 4), estado = Marshal.ReadInt16(v, 6), g = Marshal.ReadInt16(v, 24);
        long marca = Marshal.ReadInt64(v, 16);
        Thread.MemoryBarrier();
        if (Marshal.ReadInt32(v, 8) != s1) continue;
        if (magia != 0x5353444D || version != 1 || estado != 0 || g == -32768) return double.NaN;
        return Math.Abs((long)GetTickCount64() - marca) > 6000 ? double.NaN : g / 10.0;
      }
      return double.NaN;
    } finally {
      if (v != IntPtr.Zero) UnmapViewOfFile(v);
      if (sec != IntPtr.Zero) CloseHandle(sec);
      if (esp != IntPtr.Zero) ClosePrivateNamespace(esp, 0);
      DeleteBoundaryDescriptor(b);
    }
  }
}
'@

# Cada hilo hace cuentas y anota cuántas tandas terminó. Responde a cada línea de la entrada con «reloj total». Termina
# solo si se cierra la entrada (el script murió) o a los 15 minutos.
$fuenteCarga = @'
using System;
using System.Diagnostics;
using System.Threading;
static class Carga {
  static long[] tandas;
  static double[] restos;
  static void Trabajar(object o) {
    int n = (int)o;
    ulong x = 88172645463325252UL + (ulong)n;
    double d = 1;
    while (true) {
      for (int i = 0; i < 20000; i++) {
        x ^= x << 13; x ^= x >> 7; x ^= x << 17;
        d = d * 0.999999 + (x & 1023) * 1e-6;
      }
      restos[n * 16] = d;
      Volatile.Write(ref tandas[n * 16], tandas[n * 16] + 1);
    }
  }
  static void Main(string[] a) {
    int hilos = int.Parse(a[0]);
    tandas = new long[hilos * 16]; // separados para que los hilos no compartan línea de caché
    restos = new double[hilos * 16];
    Thread.CurrentThread.Priority = ThreadPriority.Highest; // sólo para contestar a tiempo con la CPU llena
    for (int i = 0; i < hilos; i++) new Thread(Trabajar) { IsBackground = true, Priority = ThreadPriority.Normal }.Start(i);
    using (new Timer(_ => Environment.Exit(1), null, 900000, -1))
      while (Console.ReadLine() != null) {
        long total = 0;
        for (int i = 0; i < hilos; i++) total += Volatile.Read(ref tandas[i * 16]);
        Console.WriteLine((Stopwatch.GetTimestamp() * 1000 / Stopwatch.Frequency) + " " + total);
      }
  }
}
'@

$csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if (-not (Test-Path $csc)) { throw "Falta el compilador de .NET Framework: $csc" }
$carpeta = Join-Path ([IO.Path]::GetTempPath()) ('monitor-eficiencia-' + [guid]::NewGuid().ToString('N'))
$propios = [Collections.Generic.List[Diagnostics.Process]]::new()
$sesion = (Get-Process -Id $PID).SessionId

# Los nombres en inglés sirven en cualquier idioma de Windows.
$contadorPot = @()
try {
  if ([Diagnostics.PerformanceCounterCategory]::Exists('Energy Meter')) {
    $contadorPot = @([Diagnostics.PerformanceCounterCategory]::new('Energy Meter').GetInstanceNames() |
        Where-Object { $_ -match '^RAPL_Package\d+_PKG$' } |
        ForEach-Object { [Diagnostics.PerformanceCounter]::new('Energy Meter', 'Power', $_, $true) })
  }
} catch { Write-Host "No se pudo abrir el contador de energía: $($_.Exception.Message)" }
$contadorRend = $null
try { $contadorRend = [Diagnostics.PerformanceCounter]::new('Processor Information', '% Processor Performance', '_Total', $true); [void]$contadorRend.NextValue() } catch { $contadorRend = $null }

function Potencia {
  if ($contadorPot.Count -eq 0) { return $null }
  ($contadorPot | ForEach-Object { $_.NextValue() } | Measure-Object -Sum).Sum / 1000
}
function Media($valores) { $v = @($valores | Where-Object { $null -ne $_ -and -not [double]::IsNaN($_) }); if ($v.Count) { ($v | Measure-Object -Average).Average } else { $null } }
function Num($x, [string]$f = 'N1') { if ($null -eq $x) { '—' } else { ([double]$x).ToString($f) } }
function Cambio($antes, $despues) { if ($null -eq $antes -or $null -eq $despues -or $antes -le 0) { $null } else { ($despues / $antes - 1) * 100 } }

function Lanzar([int]$hilos) {
  $psi = [Diagnostics.ProcessStartInfo]::new((Join-Path $carpeta 'carga_eficiencia.exe'), "$hilos")
  $psi.UseShellExecute = $false
  $psi.CreateNoWindow = $true
  $psi.RedirectStandardInput = $true
  $psi.RedirectStandardOutput = $true
  $pr = [Diagnostics.Process]::Start($psi)
  $propios.Add($pr)
  $pr
}
function Terminar($pr) {
  if ($pr -and -not $pr.HasExited) { try { $pr.Kill() } catch { }; [void]$pr.WaitForExit(5000) }
}
function Trabajo($pr) {
  $pr.StandardInput.WriteLine('?')
  $t = $pr.StandardOutput.ReadLine()
  if (-not $t) { throw 'El programa de carga terminó antes de tiempo.' }
  $a, $b = $t.Split(' ')
  , @([double]$a, [double]$b)
}

# CPU ocupada durante 20 s, sin carga propia.
function Reposo {
  $a = [Medidor]::Cpu(); Start-Sleep -Seconds 20; $b = [Medidor]::Cpu()
  ($b[0] - $a[0]) / ($b[1] - $a[1]) * 100
}

function Medir([string]$carga, [int]$rep, [bool]$eficiencia) {
  $principal = $null; $otro = $null
  try {
    $principal = Lanzar ($carga -eq 'media' ? [math]::Max(1, [int]($logicos / 2)) : $logicos)
    if ($carga -eq 'llena') { $otro = Lanzar 1 }
    if ($eficiencia -and -not [Medidor]::Eficiencia($principal.Id, $true)) { throw 'Windows no dejó poner el modo eficiencia.' }
    $esperado = $eficiencia ? '1,1' : '0,0'
    Start-Sleep -Seconds $Asentar
    $modoIni = [Medidor]::Modo($principal.Id)
    [void](Potencia); if ($contadorRend) { [void]$contadorRend.NextValue() }
    $mios = @($principal, $otro | Where-Object { $_ })
    $cpu0 = [Medidor]::Cpu(); $pro0 = ($mios | ForEach-Object { $_.Refresh(); $_.TotalProcessorTime.TotalSeconds } | Measure-Object -Sum).Sum
    $tp0 = Trabajo $principal; $to0 = $otro ? (Trabajo $otro) : $null
    $pot = [Collections.Generic.List[object]]::new(); $gra = [Collections.Generic.List[object]]::new(); $ren = [Collections.Generic.List[object]]::new()
    $reloj = [Diagnostics.Stopwatch]::StartNew()
    for ($i = 1; $i -le $Segundos; $i++) {
      $falta = $i * 1000 - $reloj.ElapsedMilliseconds
      if ($falta -gt 0) { Start-Sleep -Milliseconds $falta }
      $pot.Add((Potencia))
      if ($contadorRend) { $ren.Add($contadorRend.NextValue()) }
      # Los grados tardan en acomodarse: cuenta la segunda mitad.
      if ($i -gt $Segundos / 2) { $gra.Add([Medidor]::Grados($sesion)) }
    }
    $tp1 = Trabajo $principal; $to1 = $otro ? (Trabajo $otro) : $null
    $cpu1 = [Medidor]::Cpu(); $pro1 = ($mios | ForEach-Object { $_.Refresh(); $_.TotalProcessorTime.TotalSeconds } | Measure-Object -Sum).Sum
    $modoFin = [Medidor]::Modo($principal.Id)
    $total = $cpu1[1] - $cpu0[1]
    $otros = [math]::Max(0.0, (($cpu1[0] - $cpu0[0]) - ($pro1 - $pro0)) / $total * 100)
    $fila = [pscustomobject]@{
      Carga = $carga; Rep = $rep; Modo = $eficiencia ? 'eficiencia' : 'normal'
      W = Media $pot; C = Media $gra; Rend = Media $ren
      Propio = ($tp1[1] - $tp0[1]) / ($tp1[0] - $tp0[0]) * 1000
      Otro = $otro ? ($to1[1] - $to0[1]) / ($to1[0] - $to0[0]) * 1000 : $null
      CpuPropia = ($pro1 - $pro0) / $total * 100
      Otros = $otros; ModoOk = ($modoIni -eq $esperado -and $modoFin -eq $esperado); Valida = $false
    }
    $fila.Valida = $fila.ModoOk -and $otros -le $maxOtros
    Write-Host ('{0} rep {1} {2,-10} {3,6} W {4,6} °C  propio {5,8}/s  otro {6,7}/s  rend {7,6} %  CPU propia {8,5} %  otros {9,5} %  modo {10}→{11} {12}' -f `
        $carga, $rep, $fila.Modo, (Num $fila.W 'N2'), (Num $fila.C), (Num $fila.Propio 'N0'), (Num $fila.Otro 'N0'), (Num $fila.Rend), (Num $fila.CpuPropia), (Num $otros), $modoIni, $modoFin, ($fila.Valida ? '' : 'NO VALE'))
    $fila
  }
  finally { Terminar $principal; Terminar $otro }
}

$codigo = 0
try {
  New-Item -ItemType Directory $carpeta | Out-Null
  $limite = (Get-Date).AddMinutes($EsperarMinutos)
  while ($true) {
    $ocupada = Reposo
    Write-Host ('{0:HH:mm:ss} CPU ocupada en reposo: {1} %' -f (Get-Date), (Num $ocupada))
    if ($ocupada -le $maxOtros) { break }
    if ((Get-Date) -ge $limite) { Write-Host "El equipo está ocupado (más de $maxOtros %): no se mide."; $codigo = 2; break }
  }
  if ($codigo -eq 0) {
    Set-Content (Join-Path $carpeta 'carga.cs') $fuenteCarga -Encoding utf8
    $salida = & $csc /nologo /optimize+ /target:exe "/out:$(Join-Path $carpeta 'carga_eficiencia.exe')" (Join-Path $carpeta 'carga.cs')
    if ($LASTEXITCODE -ne 0) { throw "No compiló la carga: $salida" }
    if ($contadorPot.Count -eq 0) { Write-Host 'Sin contador de energía del procesador: se juzga con los grados y el trabajo.' }
    if ([double]::IsNaN([Medidor]::Grados($sesion))) { Write-Host 'Sin grados del procesador (PawnIO no publica): se juzga con lo demás.' }
    Write-Host "$logicos hilos lógicos; $Repeticiones repeticiones de $Segundos s tras $Asentar s."

    $filas = [Collections.Generic.List[object]]::new()
    $pares = [Collections.Generic.List[object]]::new()
    foreach ($carga in 'media', 'llena') {
      # Precalentar: si no, la primera medida sale en frío y con el turbo inicial.
      $cal = Lanzar ($carga -eq 'media' ? [math]::Max(1, [int]($logicos / 2)) : $logicos)
      Start-Sleep -Seconds ([math]::Min(30, $Segundos))
      Terminar $cal
      $validos = 0
      for ($rep = 1; $validos -lt $Repeticiones -and $rep -le $Repeticiones + 3; $rep++) {
        $orden = $rep % 2 ? @($false, $true) : @($true, $false)
        $dos = foreach ($e in $orden) { Medir $carga $rep $e }
        $dos | ForEach-Object { $filas.Add($_) }
        if (@($dos | Where-Object { -not $_.Valida }).Count) { continue }
        $validos++
        $n = $dos | Where-Object Modo -EQ 'normal'; $f = $dos | Where-Object Modo -EQ 'eficiencia'
        $porTrabajo = { param($x) $null -eq $x.W ? $null : $x.W / ($x.Propio + ($x.Otro ?? 0)) }
        $pares.Add([pscustomobject]@{
            Carga = $carga; Rep = $rep
            W = Cambio $n.W $f.W
            C = ($null -eq $n.C -or $null -eq $f.C) ? $null : $f.C - $n.C
            Propio = Cambio $n.Propio $f.Propio
            Otro = Cambio $n.Otro $f.Otro
            Energia = Cambio (& $porTrabajo $n) (& $porTrabajo $f)
          })
      }
    }

    Write-Host "`n| Carga | Rep. | Modo | Potencia (W) | Grados (°C) | Trabajo propio/s | Trabajo del otro/s | CPU de los demás (%) | Vale |"
    Write-Host '|---|---|---|---|---|---|---|---|---|'
    foreach ($x in $filas) {
      Write-Host "| $($x.Carga) | $($x.Rep) | $($x.Modo) | $(Num $x.W 'N2') | $(Num $x.C) | $(Num $x.Propio 'N0') | $(Num $x.Otro 'N0') | $(Num $x.Otros) | $($x.Valida ? 'sí' : 'no') |"
    }
    Write-Host "`nCambio al pasar a eficiencia (repeticiones válidas):"
    Write-Host "| Carga | Rep. | Potencia (%) | Grados (°C) | Trabajo propio (%) | Trabajo del otro (%) | Energía por trabajo (%) |"
    Write-Host '|---|---|---|---|---|---|---|'
    foreach ($p in $pares) { Write-Host "| $($p.Carga) | $($p.Rep) | $(Num $p.W) | $(Num $p.C) | $(Num $p.Propio) | $(Num $p.Otro) | $(Num $p.Energia) |" }
    foreach ($carga in 'media', 'llena') {
      $g = @($pares | Where-Object Carga -EQ $carga)
      Write-Host "| $carga | media | $(Num (Media $g.W)) | $(Num (Media $g.C)) | $(Num (Media $g.Propio)) | $(Num (Media $g.Otro)) | $(Num (Media $g.Energia)) |"
    }

    $m = @($pares | Where-Object Carga -EQ 'media'); $l = @($pares | Where-Object Carga -EQ 'llena')
    $todas = { param($grupo, $regla) $grupo.Count -ge $minimo -and @($grupo | Where-Object $regla).Count -eq $grupo.Count }
    $porPotencia = & $todas $m { $null -ne $_.W -and $_.W -le -15 }
    $porGrados = & $todas $m { $null -ne $_.C -and $_.C -le -5 }
    $porOtro = & $todas $l { $null -ne $_.Otro -and $_.Otro -ge 10 }
    $si = { param($x) $x ? 'sí' : 'no' }
    Write-Host "`nEn todas las repeticiones: potencia >= 15 % menor: $(& $si $porPotencia); >= 5 °C menos: $(& $si $porGrados); otro programa >= 10 % más rápido: $(& $si $porOtro)."
    if ($porPotencia -or $porGrados -or $porOtro) { Write-Host 'Veredicto: alcanza' }
    elseif ($m.Count -lt $minimo -or $l.Count -lt $minimo) { Write-Host 'Veredicto: no alcanza (sin repeticiones válidas suficientes: no es concluyente)'; $codigo = 3 }
    else { Write-Host 'Veredicto: no alcanza' }
  }
}
finally {
  foreach ($pr in $propios) { Terminar $pr; $pr.Dispose() }
  foreach ($c in $contadorPot) { $c.Dispose() }
  if ($contadorRend) { $contadorRend.Dispose() }
  for ($i = 0; $i -lt 10 -and (Test-Path $carpeta); $i++) { Remove-Item $carpeta -Recurse -Force -ErrorAction SilentlyContinue; if (Test-Path $carpeta) { Start-Sleep -Milliseconds 300 } }
}
exit $codigo
