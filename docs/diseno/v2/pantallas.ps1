$d = $PSScriptRoot  # genera las pantallas con Edge headless a partir de plantilla.html
$tpl = Get-Content "$d\plantilla.html" -Raw -Encoding utf8
$tpl = $tpl.Replace('grid-template-rows:auto auto 1fr}', 'grid-template-rows:auto auto minmax(0,1fr)}')
$extra = @'
.w{height:600px}
.g2 .card,.col{display:flex;flex-direction:column;overflow:hidden;min-height:0}
.chart{flex:1;min-height:0;margin-top:6px} .chart svg *{vector-effect:non-scaling-stroke}
.hdr{display:flex;align-items:center;gap:10px}
.hdr h1{font-size:17px;margin:0;font-weight:600}
.muted{color:var(--t2)} .tiny{font-size:11px;color:var(--t3)}
.ct2{flex:1;padding:12px;display:flex;flex-direction:column;gap:10px;min-width:0;min-height:0}
.grid{display:grid;gap:10px;min-height:0}
.kv{display:flex;justify-content:space-between;padding:4px 0;color:var(--t2)} .kv b{color:var(--tx);font-weight:500;font-variant-numeric:tabular-nums}
.btn2{background:transparent;border:1px solid var(--ln);color:var(--tx);border-radius:7px;padding:5px 10px;font-weight:500;font-size:11px;display:inline-flex;gap:6px;align-items:center}
.btn2 .ms{font-size:15px;width:auto}
.btnP{background:var(--ac);color:var(--acTx);border-radius:7px;padding:5px 12px;font-weight:600;font-size:11px;display:inline-flex;gap:6px;align-items:center}
.btnD{border-color:color-mix(in srgb,var(--crit) 50%,var(--ln));color:var(--crit)}
.acts{display:flex;gap:8px;align-items:center;flex-wrap:wrap}
table{width:100%;border-collapse:collapse;font-variant-numeric:tabular-nums}
th{font-size:10px;letter-spacing:.8px;text-transform:uppercase;color:var(--t3);font-weight:600;text-align:left;padding:4px 6px;border-bottom:1px solid var(--ln)}
td{padding:6px;border-bottom:1px solid var(--ln);color:var(--t2)} td b{color:var(--tx);font-weight:500}
td.r,th.r{text-align:right}
.tag{border-radius:99px;padding:0 7px;font-size:10px;font-weight:600;background:var(--s2);color:var(--t2)}
.tag.tw{background:color-mix(in srgb,var(--warn) 18%,transparent);color:var(--warn)}
.seg{display:inline-flex;border:1px solid var(--ln);border-radius:8px;padding:2px;gap:2px}
.seg span{padding:3px 10px;border-radius:6px;color:var(--t2);font-size:11px} .seg span.on{background:var(--s2);color:var(--tx)}
.dots{display:flex;gap:3px;align-items:flex-end;height:34px;margin-top:6px}
.dots i{width:7px;border-radius:50%;background:var(--t3);display:block}
.barh{height:8px;border-radius:4px;background:var(--s2);overflow:hidden;display:flex}
.barh i{display:block;height:100%}
.chk{width:13px;height:13px;border:1.5px solid var(--t3);border-radius:3px;display:inline-block;vertical-align:-2px;margin-right:8px}
.chk.on{background:var(--ac);border-color:var(--ac)}
'@
$tpl = $tpl.Replace('</style>', "$extra</style>")

function Marco($activa, $cuerpo) {
  $items = @(@('space_dashboard','Resumen',''),@('speed','Rendimiento',"<span class='badge'>1</span>"),@('hard_drive','Disco',''),@('history','Historial',''))
  $nav = ($items | ForEach-Object { $on = if ($_[1] -eq $activa) { ' on' } else { '' }; "<div class='ni$on'><span class='ms'>$($_[0])</span>$($_[1]) $($_[2])</div>" }) -join ''
  "<div class='w ad'><div class='tb'><b>Mi equipo</b> Notebook · i5 12.ª gen · 32 GB <span style='margin-left:auto'><span class='dot'></span> En tiempo real</span></div><div class='main'><div class='side'>$nav<div style='flex:1'></div><div class='ni'><span class='ms'>settings</span>Ajustes</div></div>$cuerpo</div><div class='sb'><span class='it'>CPU <span class='v'>18 %</span></span><span class='sep'></span><span class='it warn'>RAM <span class='v'>86 %</span></span><span class='sep'></span><span class='it'><span class='v'>61 °C</span></span><span class='sep'></span><span class='it crit'>C: <span class='v'>15 GB libres</span></span><span class='sep'></span><span class='it'>Batería <span class='v'>82 %</span></span><span class='end'><span class='dot'></span>08:42:16</span></div></div>"
}

# ---------- Rendimiento: detalle del incidente ----------
$chartMem = "<svg viewBox='0 0 300 100' preserveAspectRatio='none'><g stroke='var(--ln)' stroke-width='.5'><line x1='0' y1='25' x2='300' y2='25'/><line x1='0' y1='50' x2='300' y2='50'/><line x1='0' y1='75' x2='300' y2='75'/></g><line x1='0' y1='12' x2='300' y2='12' stroke='var(--crit)' stroke-dasharray='3 3' stroke-width='.8'/><rect x='150' y='0' width='150' height='100' fill='var(--warn)' opacity='.06'/><path d='M0 70 L30 69 L60 70 L90 68 L120 67 L150 62 L180 55 L210 47 L240 40 L270 33 L300 27' fill='none' stroke='var(--warn)' stroke-width='1.5'/><path d='M0 78 L60 77 L120 78 L180 76 L240 77 L300 76' fill='none' stroke='var(--chart)' stroke-width='1' opacity='.7'/></svg>"
$rend = "<div class='ct2'>
<div class='hdr'><span class='chip'>Advertencia</span><h1>Uso de memoria alto</h1><span class='muted'>desde 08:22 · 20 min</span><span class='tiny' style='margin-left:auto'>Confianza: alta</span></div>
<div class='grid' style='grid-template-columns:1.3fr 1fr;flex:0 0 auto'>
 <div class='card'><div class='lab'>Causa probable</div>
  <div style='display:flex;align-items:baseline;gap:10px;margin-top:6px'><span style='font-size:18px;font-weight:600'>Chrome</span><span class='muted'>12 procesos</span><span style='margin-left:auto;font-size:18px;font-weight:600;color:var(--warn)'>6,2 GB</span></div>
  <div class='kv'>Aumento <b style='color:var(--warn)'>+2,1 GB en 20 min</b></div>
  <div class='kv'>Parte del aumento total <b>58 %</b></div>
  <div class='kv'>Sin Chrome, la memoria estaría en <b>≈ 66 %</b></div>
  <div class='kv'>Empezó <b>30 s antes que el resto</b></div>
 </div>
 <div class='card'><div class='lab'>Acciones</div>
  <div class='acts' style='margin-top:8px'><span class='btnP'><span class='ms' style='font-size:15px;width:auto;color:inherit'>eco</span>Modo eficiencia</span><span class='btn2'><span class='ms'>pause</span>Pausar</span></div>
  <div class='acts' style='margin-top:8px'><span class='btn2'><span class='ms'>notifications_paused</span>Ignorar 1 h</span><span class='btn2 btnD' style='margin-left:auto'><span class='ms'>close</span>Cerrar Chrome</span></div>
  <div class='tiny' style='margin-top:8px'>Modo eficiencia y Pausar se pueden deshacer. Cerrar pide confirmación.</div>
 </div>
</div>
<div class='grid' style='grid-template-columns:1.3fr 1fr;flex:1'>
 <div class='card col'><div class='lab'>Memoria comprometida · última hora</div><div class='tiny' style='margin-top:4px'><span style='color:var(--crit)'>- - límite de memoria</span> · <span style='color:var(--warn)'>— uso actual, sube desde las 08:22</span> · — promedio de esta hora</div><div class='chart'>$chartMem</div></div>
 <div class='card col'><div class='lab'>Procesos involucrados</div>
  <table><tr><th>Proceso</th><th class='r'>Memoria</th><th>Papel</th></tr>
  <tr><td><b>Chrome</b></td><td class='r'>6,2 GB</td><td><span class='tag tw'>causa</span></td></tr>
  <tr><td><b>Teams</b></td><td class='r'>1,1 GB</td><td><span class='tag'>afectado</span></td></tr>
  <tr><td><b>Visual Studio Code</b></td><td class='r'>1,8 GB</td><td><span class='tag'>estable</span></td></tr>
  <tr><td><b>Windows Update</b></td><td class='r'>0,4 GB</td><td><span class='tag'>esperado</span></td></tr></table>
 </div>
</div></div>"

# ---------- Historial y proyecciones ----------
$chartH = "<svg viewBox='0 0 300 100' preserveAspectRatio='none'><g stroke='var(--ln)' stroke-width='.5'><line x1='0' y1='25' x2='300' y2='25'/><line x1='0' y1='50' x2='300' y2='50'/><line x1='0' y1='75' x2='300' y2='75'/></g><path d='M0 80 L15 78 L30 79 L45 76 L60 77 L75 74 L90 75 L105 72 L120 73 L135 70 L150 71 L165 68 L180 69 L195 66 L210 67' fill='none' stroke='var(--chart)' stroke-width='1.3'/><path d='M210 67 L300 40 L300 58 L210 67 Z' fill='var(--ac)' opacity='.12'/><path d='M210 67 L300 49' fill='none' stroke='var(--ac)' stroke-width='1.2' stroke-dasharray='4 3'/><line x1='0' y1='10' x2='300' y2='10' stroke='var(--crit)' stroke-dasharray='3 3' stroke-width='.8'/></svg>"
$dots = ((1..20) | ForEach-Object { $h = [int](6 + 26 * [math]::Exp(-[math]::Pow(($_ - 9) / 4.5, 2))); "<i style='height:7px;margin-bottom:$($h-7)px'></i>" }) -join ''
$hist = "<div class='ct2'>
<div class='hdr'><h1>Historial</h1><span class='seg' style='margin-left:12px'><span>1 h</span><span>24 h</span><span class='on'>7 días</span><span>30 días</span></span><span class='tiny' style='margin-left:auto'>Aprendiendo lo normal de este equipo · día 2 de 3</span></div>
<div class='grid' style='grid-template-columns:1.5fr 1fr;flex:1'>
 <div class='card col'><div class='lab'>Espacio usado en C: · 7 días y proyección</div><div class='tiny' style='margin-top:4px'>— real · <span style='color:var(--ac)'>- - proyección y rango probable</span> · <span style='color:var(--crit)'>- - disco lleno</span></div><div class='chart'>$chartH</div></div>
 <div class='col' style='gap:10px;display:flex'>
  <div class='card'><div class='lab'>Disco C: se llena</div><div style='font-size:18px;font-weight:600;margin-top:4px'>entre 12 y 20 días</div><div class='dots'>$dots</div><div class='tiny'>cada punto: 5 % de probabilidad · más probable: 15 días</div></div>
  <div class='card'><div class='lab'>Otras proyecciones</div>
   <div class='kv'>Posible fuga · Teams <b style='color:var(--warn)'>+40 MB/h</b></div>
   <div class='kv'>Vida del SSD al ritmo actual <b>≈ 6 años</b></div>
   <div class='kv'>Salud de la batería <b>60 % · −1 %/mes</b></div>
   <div class='kv'>Freno por temperatura <b>sin riesgo</b></div>
  </div>
 </div>
</div></div>"

# ---------- Disco ----------
$disco = "<div class='ct2'>
<div class='hdr'><h1>Disco</h1><span class='muted'>C: · NVMe 512 GB</span><span class='btn2' style='margin-left:auto'><span class='ms'>shield_person</span>Analizar como administrador</span></div>
<div class='grid' style='grid-template-columns:repeat(4,1fr);flex:0 0 auto'>
 <div class='card'><div class='lab'>Libre</div><div class='big' style='color:var(--crit)'>15<small> GB</small></div><div class='tiny'>de 476 GB · 97 % usado</div></div>
 <div class='card'><div class='lab'>Actividad</div><div class='big'>12<small> %</small></div><div class='tiny'>tiempo ocupado</div></div>
 <div class='card'><div class='lab'>Latencia</div><div class='big'>0,4<small> ms</small></div><div class='tiny'>normal para NVMe</div></div>
 <div class='card'><div class='lab'>Salud</div><div class='big'>98<small> %</small></div><div class='tiny'>46 °C · 41,7 TB escritos</div></div>
</div>
<div class='grid' style='grid-template-columns:1fr 1.15fr;flex:1'>
 <div class='card col'><div class='lab'>En qué se usa el espacio</div>
  <div class='barh' style='margin:10px 0 8px'><i style='width:34%;background:#8B9098'></i><i style='width:22%;background:#6B7079'></i><i style='width:18%;background:#50545B'></i><i style='width:12%;background:#3C3F45'></i><i style='width:11%;background:var(--ac)'></i></div>
  <div class='kv'>Programas <b>162 GB</b></div><div class='kv'>Usuarios <b>104 GB</b></div><div class='kv'>Windows <b>86 GB</b></div><div class='kv'>Discos virtuales (WSL) <b>58 GB</b></div><div class='kv' style='color:var(--ac)'>Se puede liberar <b style='color:var(--ac)'>52 GB</b></div>
 </div>
 <div class='card col'><div class='lab'>Se puede liberar</div>
  <table><tr><th>Categoría</th><th class='r'>Tamaño</th><th>Seguridad</th></tr>
  <tr><td><span class='chk on'></span><b>Archivos temporales</b></td><td class='r'>6,8 GB</td><td><span class='tag'>alta</span></td></tr>
  <tr><td><span class='chk on'></span><b>Cachés de desarrollo</b></td><td class='r'>14,2 GB</td><td><span class='tag'>alta</span></td></tr>
  <tr><td><span class='chk on'></span><b>Caché de Windows Update</b></td><td class='r'>3,1 GB</td><td><span class='tag'>alta · admin</span></td></tr>
  <tr><td><span class='chk'></span><b>Descargas de más de 90 días</b></td><td class='r'>18,6 GB</td><td><span class='tag tw'>revisar</span></td></tr>
  <tr><td><span class='chk'></span><b>Papelera de reciclaje</b></td><td class='r'>9,4 GB</td><td><span class='tag tw'>sin vuelta atrás</span></td></tr></table>
  <div class='acts' style='margin-top:auto;padding-top:8px'><span class='tiny'>Va a la Papelera cuando se puede.</span><span class='btn2' style='margin-left:auto'>Vista previa</span><span class='btnP'>Liberar 24,1 GB</span></div>
 </div>
</div></div>"

$edge = 'C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe'
$pant = @(
 @('rendimiento', 'Rendimiento · detalle de un incidente', 'Qué pasa, la causa probable con su explicación y confianza, quién se ve afectado y las acciones de menor a mayor riesgo. Las acciones llegan en la tanda 2.', (Marco 'Rendimiento' $rend)),
 @('historial', 'Historial · proyecciones', 'La curva real en gris, la proyección en amarillo con su rango, y la probabilidad en puntos. Si una proyección no es confiable, no se muestra.', (Marco 'Historial' $hist)),
 @('disco', 'Disco', 'Métricas reales del disco, en qué se usa el espacio y qué se puede liberar con su nivel de seguridad. Nada se borra sin vista previa.', (Marco 'Disco' $disco))
)
foreach ($p in $pant) {
  $html = $tpl.Replace('@CONTENIDO@', "<h3>$($p[1])</h3><p class='d'>$($p[2])</p>$($p[3])")
  $f = "$d\$($p[0]).html"
  [IO.File]::WriteAllText($f, $html, [Text.UTF8Encoding]::new($false))
  & $edge --headless=new --disable-gpu --hide-scrollbars --virtual-time-budget=8000 --force-device-scale-factor=1.5 --window-size=1100,720 "--screenshot=$d\$($p[0]).png" "file:///$($f -replace '\\','/')" 2>$null
}
Start-Sleep 4
