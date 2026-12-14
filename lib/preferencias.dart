// Preferencias del usuario: inicio con Windows, actualizaciones, tema, avisos y sensores.
// Todo vive en el registro de Windows (HKCU, sin administrador). Las funciones reciben un
// [AlmacenPref] opcional para poder probarlas en memoria.
import 'dart:io';

import 'incidentes_base.dart';
import 'nativo.dart';

/// Dónde se guardan las preferencias: pares nombre → texto.
abstract class AlmacenPref {
  String? leer(String nombre);
  bool escribir(String nombre, String valor);
  bool borrar(String nombre);
}

/// Un almacén respaldado por una clave de HKCU.
class AlmacenRegistro implements AlmacenPref {
  const AlmacenRegistro(this.clave);

  /// `HKCU\Software\MonitorDelSistema`: valores propios de la app.
  const AlmacenRegistro.app() : clave = r'Software\MonitorDelSistema';

  /// `HKCU\...\CurrentVersion\Run`: programas que arrancan con la sesión.
  const AlmacenRegistro.run() : clave = r'Software\Microsoft\Windows\CurrentVersion\Run';

  final String clave;

  @override
  String? leer(String nombre) => registro(clave, nombre, raiz: hkcu);

  @override
  bool escribir(String nombre, String valor) => escribirRegistro(clave, nombre, valor);

  @override
  bool borrar(String nombre) => borrarRegistro(clave, nombre);
}

/// Almacén en memoria, para pruebas y diagnósticos.
class AlmacenMemoria implements AlmacenPref {
  final _valores = <String, String>{};

  @override
  String? leer(String nombre) => _valores[nombre];

  @override
  bool escribir(String nombre, String valor) {
    _valores[nombre] = valor;
    return true;
  }

  @override
  bool borrar(String nombre) {
    _valores.remove(nombre);
    return true;
  }
}

const _almacenApp = AlmacenRegistro.app();
const _almacenRun = AlmacenRegistro.run();

// ---------- Inicio con Windows ----------

const _nombre = 'Monitor del sistema';

class Inicio {
  final bool activo, minimizada;
  const Inicio(this.activo, this.minimizada);
}

/// [run] es el almacén de la clave Run (por defecto, la de Windows).
Inicio leerInicio([AlmacenPref? run]) {
  final v = (run ?? _almacenRun).leer(_nombre);
  return Inicio(v != null, v?.contains('--minimizada') ?? false);
}

bool guardarInicio(Inicio i, [AlmacenPref? run]) {
  final a = run ?? _almacenRun;
  if (!i.activo) return a.borrar(_nombre);
  return a.escribir(_nombre, '"${Platform.resolvedExecutable}"${i.minimizada ? ' --minimizada' : ''}');
}

/// Si la app se movió de carpeta, la entrada de inicio apunta al ejecutable viejo: se corrige.
void corregirRuta([AlmacenPref? run]) {
  final v = (run ?? _almacenRun).leer(_nombre);
  if (v != null && !v.contains(Platform.resolvedExecutable)) guardarInicio(Inicio(true, v.contains('--minimizada')), run);
}

// ---------- Actualizaciones ----------

/// Buscar actualizaciones automáticamente (activado si nunca se tocó).
bool leerAutoActualizar([AlmacenPref? a]) => (a ?? _almacenApp).leer('ActualizarAuto') != '0';

bool guardarAutoActualizar(bool activo, [AlmacenPref? a]) =>
    (a ?? _almacenApp).escribir('ActualizarAuto', activo ? '1' : '0');

// ---------- Tema ----------

enum TemaElegido { sistema, claro, oscuro }

TemaElegido leerTema([AlmacenPref? a]) {
  final v = (a ?? _almacenApp).leer('Tema');
  return TemaElegido.values.where((t) => t.name == v).firstOrNull ?? TemaElegido.sistema;
}

bool guardarTema(TemaElegido t, [AlmacenPref? a]) => (a ?? _almacenApp).escribir('Tema', t.name);

// ---------- Aviso de cerrar ----------

/// Ya se avisó una vez que cerrar la ventana no cierra la app.
bool leerAvisoCerrar([AlmacenPref? a]) => (a ?? _almacenApp).leer('AvisoCerrar') == '1';

bool guardarAvisoCerrar(bool hecho, [AlmacenPref? a]) => (a ?? _almacenApp).escribir('AvisoCerrar', hecho ? '1' : '0');

// ---------- Sensores (PawnIO) ----------

/// El usuario activó la lectura con PawnIO desde Ajustes y el helper terminó bien (valor `Sensores`).
bool leerPawnioHabilitado([AlmacenPref? a]) => (a ?? _almacenApp).leer('Sensores') == '1';

bool guardarPawnioHabilitado(bool habilitado, [AlmacenPref? a]) => (a ?? _almacenApp).escribir('Sensores', habilitado ? '1' : '0');

// ---------- Avisos ----------

class PrefAvisos {
  final bool activos;

  /// Sólo se avisa de incidentes de este nivel o superior (advertencia o crítico).
  final Nivel minimo;
  final bool noMolestarPantallaCompleta;
  const PrefAvisos({this.activos = true, this.minimo = Nivel.advertencia, this.noMolestarPantallaCompleta = true});

  PrefAvisos copiar({bool? activos, Nivel? minimo, bool? noMolestarPantallaCompleta}) => PrefAvisos(
        activos: activos ?? this.activos,
        minimo: minimo ?? this.minimo,
        noMolestarPantallaCompleta: noMolestarPantallaCompleta ?? this.noMolestarPantallaCompleta,
      );
}

PrefAvisos leerAvisos([AlmacenPref? a]) {
  final r = a ?? _almacenApp;
  return PrefAvisos(
    activos: r.leer('Avisos') != '0',
    minimo: r.leer('AvisosNivel') == Nivel.critico.name ? Nivel.critico : Nivel.advertencia,
    noMolestarPantallaCompleta: r.leer('AvisosPantallaCompleta') != '0',
  );
}

bool guardarAvisos(PrefAvisos p, [AlmacenPref? a]) {
  final r = a ?? _almacenApp;
  final ok1 = r.escribir('Avisos', p.activos ? '1' : '0');
  final ok2 = r.escribir('AvisosNivel', p.minimo.name);
  final ok3 = r.escribir('AvisosPantallaCompleta', p.noMolestarPantallaCompleta ? '1' : '0');
  return ok1 && ok2 && ok3;
}

// ---------- Celular (API local) ----------

/// El usuario activó el acceso del celular (valor `Celular`). Apagado si nunca se tocó.
bool leerCelularActivo([AlmacenPref? a]) => (a ?? _almacenApp).leer('Celular') == '1';

bool guardarCelularActivo(bool activo, [AlmacenPref? a]) => (a ?? _almacenApp).escribir('Celular', activo ? '1' : '0');

/// Clave del vínculo (valor `CelularClave`); null si todavía no se creó.
String? leerCelularClave([AlmacenPref? a]) => (a ?? _almacenApp).leer('CelularClave');

bool guardarCelularClave(String clave, [AlmacenPref? a]) => (a ?? _almacenApp).escribir('CelularClave', clave);
