// Inicio con Windows: entrada del usuario en HKCU\...\Run (no requiere administrador).
import 'dart:io';

import 'nativo.dart';

const _run = r'Software\Microsoft\Windows\CurrentVersion\Run';
const _nombre = 'Monitor del sistema';

class Inicio {
  final bool activo, minimizada;
  const Inicio(this.activo, this.minimizada);
}

Inicio leerInicio() {
  final v = registro(_run, _nombre, raiz: hkcu);
  return Inicio(v != null, v?.contains('--minimizada') ?? false);
}

bool guardarInicio(Inicio i) {
  if (!i.activo) return borrarRegistro(_run, _nombre);
  return escribirRegistro(_run, _nombre, '"${Platform.resolvedExecutable}"${i.minimizada ? ' --minimizada' : ''}');
}

const _claveApp = r'Software\MonitorDelSistema';

/// Buscar actualizaciones automáticamente (activado si nunca se tocó).
bool leerAutoActualizar() => registro(_claveApp, 'ActualizarAuto', raiz: hkcu) != '0';

bool guardarAutoActualizar(bool activo) => escribirRegistro(_claveApp, 'ActualizarAuto', activo ? '1' : '0');

/// Si la app se movió de carpeta, la entrada de inicio apunta al ejecutable viejo: se corrige.
void corregirRuta() {
  final v = registro(_run, _nombre, raiz: hkcu);
  if (v != null && !v.contains(Platform.resolvedExecutable)) guardarInicio(Inicio(true, v.contains('--minimizada')));
}
