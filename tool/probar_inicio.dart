// ignore_for_file: avoid_print
// Prueba de la entrada de inicio: activa, lee, cambia y deja todo como estaba.
import 'package:monitor_sistema/preferencias.dart';
import 'package:monitor_sistema/nativo.dart';

void main() {
  const run = r'Software\Microsoft\Windows\CurrentVersion\Run';
  final antes = registro(run, 'Monitor del sistema', raiz: hkcu);
  print('antes: $antes');
  print('activar minimizada: ${guardarInicio(const Inicio(true, true))} -> ${registro(run, 'Monitor del sistema', raiz: hkcu)}');
  final l = leerInicio();
  print('leído: activo=${l.activo} minimizada=${l.minimizada}');
  print('sin minimizar: ${guardarInicio(const Inicio(true, false))} -> minimizada=${leerInicio().minimizada}');
  print('desactivar: ${guardarInicio(const Inicio(false, false))} -> activo=${leerInicio().activo}');
  if (antes != null) escribirRegistro(run, 'Monitor del sistema', antes);
  print('final: ${registro(run, 'Monitor del sistema', raiz: hkcu)}');
}
