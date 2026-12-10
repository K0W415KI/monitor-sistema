// Aplica las acciones sobre un programa, las extiende a sus procesos nuevos y garantiza el «Deshacer» (§6 del diseño).
// Corre en el isolate de acciones. Todo es sincrónico: entre anotar y cambiar no se mete otro pedido.
import '../registro_local.dart';
import 'diario.dart';
import 'modelo.dart';
import 'procesos.dart';

const EstadoEco _eficiente = (control: 1, estado: 1);

/// Veces que se prueba la acción sobre un mismo proceso nuevo antes de dejarlo como está.
const _intentos = 3;

class Ejecutor {
  Ejecutor(this.procesos, this.diario);

  final ControlProcesos procesos;
  final Diario diario;

  /// Lo que está en curso. Una entrada del diario cuyo programa no está acá en modo eficiencia quedó sin deshacer:
  /// [extender] la vuelve a intentar.
  final _curso = <String, ({TipoAccion tipo, List<Pausa> pausas})>{};

  /// Intentos fallidos por programa en curso y proceso.
  final _fallas = <String, Map<IdProceso, int>>{};

  /// El diario en memoria tiene cambios que no llegaron al archivo.
  bool _sucio = false;

  /// Copia de lo que está en curso, para que la conserve la interfaz por si este isolate termina.
  EstadoEjecutor get estado => {for (final MapEntry(:key, :value) in _curso.entries) key: (tipo: value.tipo, pausas: [...value.pausas])};

  /// Al relanzar el isolate con la app abierta: sigue con lo que estaba en curso. No cambia ningún proceso.
  void adoptar(EstadoEjecutor previo) {
    diario.cargar();
    _curso
      ..clear()
      ..addAll({for (final MapEntry(:key, :value) in previo.entries) key: (tipo: value.tipo, pausas: [...value.pausas])});
  }

  /// Al arrancar la app: revierte lo que dejó anotado una sesión que no terminó bien. Devuelve cuántos procesos restauró.
  /// Los que fallan siguen anotados.
  int recuperar() {
    diario.cargar();
    final r = _restaurar(diario.procesos);
    _guardarSiHaceFalta();
    if (r.restaurados > 0) anotar('Se quitó el modo eficiencia que había dejado la sesión anterior en ${r.restaurados} procesos', name: 'acciones');
    _avisarPendientes(r.quedan);
    return r.restaurados;
  }

  /// nunca si algún proceso lo es; si no, requiereAdmin si alguno lo es. También nunca si no se pudo leer la lista de
  /// procesos: no se sabe, y puede ser pasajero.
  Tocable evaluar(String clave) {
    final ids = procesos.deClave(clave);
    return ids == null ? Tocable.nunca : _evaluar(clave, ids).$1;
  }

  (Tocable, List<IdProceso> vivos) _evaluar(String clave, List<IdProceso> ids) {
    if (claveIntocable(clave)) return (Tocable.nunca, const []);
    final vivos = <IdProceso>[];
    var admin = false;
    for (final p in ids) {
      switch (procesos.evaluar(p)) {
        case Tocable.nunca:
          return (Tocable.nunca, const []);
        case Tocable.requiereAdmin:
          admin = true;
        case Tocable.si:
          vivos.add(p);
        case Tocable.terminado:
      }
    }
    if (admin) return (Tocable.requiereAdmin, const []);
    return (vivos.isEmpty ? Tocable.terminado : Tocable.si, vivos);
  }

  /// Aplica la acción a todos los procesos del programa; si tenía la otra, antes la revierte.
  Resultado aplicar(String clave, TipoAccion t) {
    if (t == TipoAccion.pausa && !procesos.puedePausar) return Resultado.fallo;
    final ids = procesos.deClave(clave);
    if (ids == null) return Resultado.fallo;
    final (tocable, vivos) = _evaluar(clave, ids);
    switch (tocable) {
      case Tocable.nunca:
        return Resultado.nunca;
      case Tocable.requiereAdmin:
        return Resultado.requiereAdmin;
      case Tocable.terminado:
        return Resultado.terminado;
      case Tocable.si:
    }
    // Lo de la otra acción, aunque sea un resto que no se había podido deshacer.
    if (_curso[clave]?.tipo != t) _curso.remove(clave)?.pausas.forEach(_soltar);
    if (t == TipoAccion.pausa) {
      final r = _restaurar(_entradas(clave));
      _guardarSiHaceFalta();
      _avisarPendientes(r.quedan);
      if (r.quedan > 0) return Resultado.fallo; // no se suma una acción a otra
    }
    _fallas.remove(clave);
    final r = _actuar(clave, t, vivos);
    if (r == null) return Resultado.noSePudoAnotar;
    if (!_tieneAlgo(clave)) _quitarDelCurso(clave);
    return _resultado(r.bien, r.mal);
  }

  /// En cada lectura: suma los procesos nuevos de los programas en curso, quita los terminados y vuelve a intentar lo que
  /// no se pudo deshacer.
  void extender() {
    for (final clave in [..._curso.keys]) {
      final ids = procesos.deClave(clave);
      if (ids == null) continue; // no se pudo leer: no dice nada del programa
      final (:tipo, :pausas) = _curso[clave]!;
      // Que falte en la lista no prueba que terminó: puede no haberse leído su ruta.
      bool termino(IdProceso p) => !ids.contains(p) && procesos.evaluar(p) == Tocable.terminado;

      pausas.removeWhere((x) {
        if (!termino(x.id)) return false;
        _soltar(x);
        return true;
      });
      for (final e in _entradas(clave)) {
        if (termino(e.id)) _borrar(e);
      }
      final fallas = _fallas[clave]?..removeWhere((p, _) => !ids.contains(p));
      bool porProbar(IdProceso p) => !_alcanzado(clave, p) && (fallas?[p] ?? 0) < _intentos;

      final nuevos = <IdProceso>[];
      for (final p in ids.where(porProbar).toList()) {
        switch (procesos.evaluar(p)) {
          case Tocable.si:
            nuevos.add(p);
          case Tocable.terminado:
            break;
          case Tocable.nunca || Tocable.requiereAdmin:
            _anotarFalla(clave, p);
        }
      }
      if (nuevos.isNotEmpty) _actuar(clave, tipo, nuevos);
      if (!_tieneAlgo(clave) && !ids.any(porProbar)) _quitarDelCurso(clave);
    }
    final enEficiencia = {
      for (final MapEntry(:key, :value) in _curso.entries)
        if (value.tipo == TipoAccion.eficiencia) huellaDe(key)
    };
    _restaurar([
      for (final e in diario.procesos)
        if (!enEficiencia.contains(e.huella)) e
    ]);
    _guardarSiHaceFalta();
  }

  /// Deja el programa como estaba. Con `parcial` o `fallo`, el programa igual sale de [estado]: no se frena ningún
  /// proceso más, y los que faltan se vuelven a intentar en cada [extender], con otro [revertir] o al abrir la app.
  Resultado revertir(String clave) {
    var bien = 0;
    for (final x in _quitarDelCurso(clave)) {
      if (procesos.evaluar(x.id) != Tocable.terminado) bien++;
      _soltar(x);
    }
    final r = _restaurar(_entradas(clave));
    _guardarSiHaceFalta();
    _avisarPendientes(r.quedan);
    return _resultado(bien + r.restaurados + r.respetados, r.quedan);
  }

  /// Lo de todos los programas, con una sola escritura: lo usa la salida, que tiene poco tiempo.
  void revertirTodo() {
    for (final clave in [..._curso.keys]) {
      _quitarDelCurso(clave).forEach(_soltar);
    }
    final r = _restaurar(diario.procesos);
    _guardarSiHaceFalta();
    _avisarPendientes(r.quedan);
  }

  // ---------- Piezas ----------

  static Resultado _resultado(int bien, int mal) => switch ((bien, mal)) {
        (0, 0) => Resultado.terminado,
        (_, 0) => Resultado.bien,
        (0, _) => Resultado.fallo,
        _ => Resultado.parcial,
      };

  /// Actúa sobre procesos ya evaluados y deja el programa en curso. null si no se pudo anotar; entonces no cambió nada.
  /// Los que terminaron en el medio no cuentan como falla.
  ({int bien, int mal})? _actuar(String clave, TipoAccion t, List<IdProceso> ps) {
    final fallidos = <IdProceso>[];
    if (t == TipoAccion.eficiencia) {
      if (!_frenar(clave, ps, fallidos)) return null;
      _curso[clave] ??= (tipo: t, pausas: []);
    } else {
      final pausas = (_curso[clave] ??= (tipo: t, pausas: [])).pausas;
      for (final p in ps) {
        if (pausas.any((x) => x.id == p)) continue;
        final h = procesos.pausar(p);
        h == null ? fallidos.add(p) : pausas.add((id: p, handle: h));
      }
    }
    final mal = fallidos.where((p) => procesos.evaluar(p) != Tocable.terminado).toList();
    for (final p in mal) {
      _anotarFalla(clave, p);
    }
    return (bien: ps.length - fallidos.length, mal: mal.length);
  }

  /// Anota cómo está cada proceso, lo asegura en el disco y recién entonces los pone en modo eficiencia.
  bool _frenar(String clave, List<IdProceso> ps, List<IdProceso> fallidos) {
    final nuevas = <EntradaDiario>[];
    for (final p in ps) {
      final antes = procesos.leerEco(p);
      if (antes == null) {
        fallidos.add(p); // sin saber cómo estaba no habría cómo deshacerlo
      } else if (!diario.procesos.any((e) => e.id == p && e.puso == antes)) {
        nuevas.add(EntradaDiario(id: p, huella: huellaDe(clave), antes: antes, puso: _eficiente));
      } // si no, sigue como lo dejó la app: vale lo que ya está anotado
    }
    if (nuevas.isEmpty) return true;
    final previo = diario.procesos, ids = {for (final e in nuevas) e.id};
    diario.procesos = [
      for (final e in previo)
        if (!ids.contains(e.id)) e,
      ...nuevas
    ];
    if (!_guardar()) {
      diario.procesos = previo;
      return false;
    }
    for (final e in nuevas) {
      // Al que ya estaba así por su cuenta no hace falta tocarlo, ni al aplicar ni al deshacer.
      if (e.antes == e.puso || procesos.ponerEco(e.id, e.puso)) continue;
      fallidos.add(e.id);
      _borrar(e);
    }
    _guardarSiHaceFalta();
    return true;
  }

  /// Devuelve a cada proceso el estado que tenía, sólo si sigue como lo dejó la app. Una entrada sale del diario cuando
  /// ya no hay nada que deshacer; si el proceso vive y no se pudo, queda. No guarda.
  ({int restaurados, int respetados, int quedan}) _restaurar(List<EntradaDiario> entradas) {
    var restaurados = 0, respetados = 0, quedan = 0;
    for (final e in [...entradas]) {
      final tocable = procesos.evaluar(e.id);
      final ahora = tocable == Tocable.terminado ? null : procesos.leerEco(e.id);
      if (tocable == Tocable.terminado) {
        _borrar(e);
      } else if (e.antes == e.puso || (ahora != null && ahora != e.puso)) {
        respetados++;
        _borrar(e);
      } else if (ahora != null && tocable == Tocable.si && procesos.ponerEco(e.id, e.antes)) {
        restaurados++;
        _borrar(e);
      } else if (procesos.evaluar(e.id) == Tocable.terminado) {
        _borrar(e); // terminó en el medio
      } else {
        quedan++;
      }
    }
    return (restaurados: restaurados, respetados: respetados, quedan: quedan);
  }

  List<EntradaDiario> _entradas(String clave) {
    final h = huellaDe(clave);
    return [
      for (final e in diario.procesos)
        if (e.huella == h) e
    ];
  }

  /// La acción en curso ya se aplicó a ese proceso (aunque después otro lo haya cambiado: se respeta).
  bool _alcanzado(String clave, IdProceso p) =>
      _curso[clave]!.tipo == TipoAccion.pausa ? _curso[clave]!.pausas.any((x) => x.id == p) : diario.procesos.any((e) => e.id == p);

  /// Queda algún proceso alcanzado por la acción en curso.
  bool _tieneAlgo(String clave) => _curso[clave]!.tipo == TipoAccion.pausa ? _curso[clave]!.pausas.isNotEmpty : _entradas(clave).isNotEmpty;

  /// Devuelve las pausas que tenía, que quien llama tiene que soltar.
  List<Pausa> _quitarDelCurso(String clave) {
    _fallas.remove(clave);
    return _curso.remove(clave)?.pausas ?? const [];
  }

  void _soltar(Pausa x) => procesos.soltar(x.handle);

  void _anotarFalla(String clave, IdProceso p) => (_fallas[clave] ??= {}).update(p, (n) => n + 1, ifAbsent: () => 1);

  void _borrar(EntradaDiario e) {
    diario.procesos = [
      for (final x in diario.procesos)
        if (!identical(x, e)) x
    ];
    _sucio = true;
  }

  bool _guardar() {
    final ok = diario.guardar();
    _sucio = !ok;
    return ok;
  }

  void _guardarSiHaceFalta() {
    if (_sucio) _guardar();
  }

  void _avisarPendientes(int n) {
    if (n > 0) anotar('No se pudo quitar el modo eficiencia de $n procesos: se vuelve a intentar', name: 'acciones');
  }
}
