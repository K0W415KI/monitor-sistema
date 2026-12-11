// Aplica las acciones sobre un programa, las extiende a sus procesos nuevos y garantiza el «Deshacer» (§6 del diseño).
// Corre en el isolate de acciones. Todo es sincrónico: entre anotar y cambiar no se mete otro pedido.
import '../registro_local.dart';
import 'diario.dart';
import 'modelo.dart';
import 'procesos.dart';

const EstadoEco _eficiente = (control: 1, estado: 1);

/// Veces que se prueba la acción sobre un mismo proceso nuevo antes de dejarlo como está.
const _intentos = 3;

/// Espera entre reintentos de algo que falló: se duplica hasta un minuto.
class _Espera {
  static const _primera = Duration(seconds: 2), _tope = Duration(minutes: 1);
  Duration _paso = _primera;
  DateTime? _desde;

  void fallo(DateTime t) {
    if (_desde != null) _paso = _paso * 2 < _tope ? _paso * 2 : _tope;
    _desde = t;
  }

  /// Ya se puede volver a intentar. También si el reloj del equipo se atrasó.
  bool vencida(DateTime t) {
    final d = _desde;
    return d == null || t.isBefore(d) || t.difference(d) >= _paso;
  }
}

class Ejecutor {
  Ejecutor(this.procesos, this.diario, {DateTime Function()? reloj, this.alCambiarPausa}) : _reloj = reloj ?? DateTime.now {
    // Desde la hora, y en [adoptar] desde la última: no se repite si el isolate se relanza.
    _accion = _reloj().millisecondsSinceEpoch;
  }

  final ControlProcesos procesos;
  final Diario diario;
  final DateTime Function() _reloj;

  /// Se llama apenas se abre una pausa y apenas se suelta: si este isolate termina en el medio de un pedido, la interfaz
  /// igual sabe qué handles hay.
  final void Function(String clave, Pausa p, {required bool abierta})? alCambiarPausa;

  /// Lo que está en curso. Una entrada del diario cuyo programa no está acá en modo eficiencia quedó sin deshacer:
  /// [extender] la vuelve a intentar.
  final EstadoEjecutor _curso = {};
  int _accion = 0;

  /// Programas que salieron de [_curso] en modo eficiencia: pueden tener algo sin deshacer. Ver [pendientes].
  final _porDeshacer = <String>{};

  /// NTSTATUS de la primera falla desde que se puso en null. Lo lee quien contesta el pedido.
  int? codigo;

  /// Intentos fallidos por programa en curso y proceso.
  final _fallas = <String, Map<IdProceso, int>>{};

  /// El diario en memoria tiene cambios que no llegaron al archivo.
  bool _sucio = false;

  /// Las de [extender]; lo que pide el dueño no espera.
  _Espera _escritura = _Espera();
  final _deshacer = <IdProceso, _Espera>{};

  /// Copia de lo que está en curso, para que la conserve la interfaz por si este isolate termina.
  EstadoEjecutor get estado => {for (final MapEntry(:key, :value) in _curso.entries) key: (tipo: value.tipo, accion: value.accion, pausas: [...value.pausas])};

  /// Programas que ya no están en curso pero siguen con algún proceso en modo eficiencia, o no se sabe. Los de una sesión
  /// anterior no figuran: de ésos el archivo sólo tiene la huella.
  Set<String> get pendientes {
    _porDeshacer.removeWhere((c) => diario.leido && _entradas(c).isEmpty);
    return {
      for (final c in _porDeshacer)
        if (_curso[c]?.tipo != TipoAccion.eficiencia) c
    };
  }

  /// Al relanzar el isolate con la app abierta: sigue con lo que estaba en curso. No cambia ningún proceso.
  /// Un handle que ya no es de una pausa se descarta sin cerrarlo: el isolate anterior lo soltó y no llegó a contarlo. Si
  /// no queda ninguno, ese programa ya se había reanudado.
  void adoptar(EstadoEjecutor previo, {Set<String> pendientes = const {}}) {
    diario.cargar();
    _curso.clear();
    _porDeshacer
      ..clear()
      ..addAll(pendientes);
    final vistos = <int>{};
    for (final MapEntry(key: clave, value: (:tipo, :accion, :pausas)) in previo.entries) {
      if (accion > _accion) _accion = accion;
      final valen = <Pausa>[];
      for (final x in pausas) {
        if (vistos.add(x.handle) && procesos.esPausa(x.handle)) {
          valen.add(x);
        } else {
          alCambiarPausa?.call(clave, x, abierta: false);
        }
      }
      if (tipo == TipoAccion.eficiencia || valen.isNotEmpty) _curso[clave] = (tipo: tipo, accion: accion, pausas: valen);
    }
  }

  /// Al arrancar la app: revierte lo que dejó anotado una sesión que no terminó bien. Devuelve cuántos procesos restauró.
  /// Los que fallan siguen anotados. Si el archivo no se pudo leer da 0, y lo hace [extender] cuando se pueda.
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
  Tocable evaluar(String clave) => examinar(clave)?.$1 ?? Tocable.nunca;

  /// [evaluar] y, si da `si`, los procesos vivos sobre los que actuar. null si no se pudo leer la lista.
  (Tocable, List<IdProceso> vivos)? examinar(String clave) {
    final ids = procesos.deClave(clave);
    if (ids == null) return null;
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
    final examen = examinar(clave);
    if (examen == null) return Resultado.fallo;
    final (tocable, vivos) = examen;
    switch (tocable) {
      case Tocable.nunca:
        return Resultado.nunca;
      case Tocable.requiereAdmin:
        return Resultado.requiereAdmin;
      case Tocable.terminado:
        return Resultado.terminado;
      case Tocable.si:
    }
    // Sin saber qué hay anotado se podría tomar como estado original el que puso la app.
    if (!_alDia()) return Resultado.noSePudoAnotar;
    // Lo de la otra acción, aunque sea un resto que no se había podido deshacer.
    if (_curso[clave]?.tipo != t) {
      for (final x in _quitarDelCurso(clave)) {
        _soltar(clave, x);
      }
    }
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
  /// no se pudo deshacer. Mientras no se pueda leer el diario no hace nada.
  void extender() {
    if (!_alDia()) return;
    final porClave = _curso.isEmpty ? null : procesos.deClaves({..._curso.keys});
    for (final clave in [..._curso.keys]) {
      final ids = porClave?[clave];
      if (ids == null) continue; // no se pudo leer la lista: no dice nada del programa
      final (:tipo, accion: _, :pausas) = _curso[clave]!;
      // Que falte en la lista no prueba que terminó: puede no haberse leído su ruta.
      bool termino(IdProceso p) => !ids.contains(p) && procesos.evaluar(p) == Tocable.terminado;

      pausas.removeWhere((x) {
        if (!termino(x.id)) return false;
        _soltar(clave, x);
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
      final puede = tipo == TipoAccion.pausa || _escritura.vencida(_reloj());
      if (nuevos.isNotEmpty && puede) _actuar(clave, tipo, nuevos);
      if (!_tieneAlgo(clave) && !ids.any(porProbar)) _quitarDelCurso(clave);
    }
    final enEficiencia = {
      for (final MapEntry(:key, :value) in _curso.entries)
        if (value.tipo == TipoAccion.eficiencia) huellaDe(key)
    };
    _restaurar([
      for (final e in diario.procesos)
        if (!enEficiencia.contains(e.huella) && (_deshacer[e.id]?.vencida(_reloj()) ?? true)) e
    ]);
    if (_escritura.vencida(_reloj())) _guardarSiHaceFalta();
  }

  /// Deja el programa como estaba. Con `parcial` o `fallo`, el programa igual sale de [estado]: no se frena ningún
  /// proceso más, y los que faltan se vuelven a intentar en [extender], con otro [revertir] o al abrir la app. Sin poder
  /// leer el diario, el modo eficiencia da `fallo` y se deshace en cuanto se pueda.
  /// Con [accion], sólo si la que está en curso es ésa: si ya es otra, no toca nada y da `terminado`.
  Resultado revertir(String clave, {int? accion}) {
    final actual = _curso[clave];
    if (accion != null && actual != null && actual.accion != accion) return Resultado.terminado;
    final enPausa = actual?.tipo == TipoAccion.pausa;
    var bien = 0;
    for (final x in _quitarDelCurso(clave)) {
      if (procesos.evaluar(x.id) != Tocable.terminado) bien++;
      _soltar(clave, x);
    }
    if (!_alDia() && !enPausa) return Resultado.fallo;
    final r = _restaurar(_entradas(clave));
    _guardarSiHaceFalta();
    _avisarPendientes(r.quedan);
    return _resultado(bien + r.restaurados + r.respetados, r.quedan);
  }

  /// Lo de todos los programas, con una sola escritura: lo usa la salida, que tiene poco tiempo. Lo que no se pudo queda en
  /// [pendientes].
  void revertirTodo() {
    for (final clave in [..._curso.keys]) {
      for (final x in _quitarDelCurso(clave)) {
        _soltar(clave, x);
      }
    }
    _alDia(); // si no se puede leer, lo anotado queda para el próximo arranque
    final r = _restaurar(diario.procesos);
    _guardarSiHaceFalta();
    _avisarPendientes(r.quedan);
  }

  /// «Borrar historial»: ver [Diario.olvidar]. Si no se puede leer o escribir, lo completa [extender].
  void olvidar() {
    diario.olvidar();
    _guardar();
  }

  // ---------- Piezas ----------

  /// Se sabe qué hay en el diario; si la lectura había fallado, lo vuelve a intentar.
  bool _alDia() => diario.leido || diario.cargar();

  static Resultado _resultado(int bien, int mal) => switch ((bien, mal)) {
        (0, 0) => Resultado.terminado,
        (_, 0) => Resultado.bien,
        (0, _) => Resultado.fallo,
        _ => Resultado.parcial,
      };

  /// Actúa sobre procesos ya evaluados y deja el programa en curso. null si no se pudo anotar; entonces no cambió nada.
  /// Los que terminaron en el medio no cuentan como falla.
  ({int bien, int mal})? _actuar(String clave, TipoAccion t, List<IdProceso> ps) {
    final fallidos = <IdProceso, int?>{}; // con su código
    if (t == TipoAccion.eficiencia) {
      if (!_frenar(clave, ps, fallidos)) return null;
      _curso[clave] ??= (tipo: t, accion: ++_accion, pausas: []);
    } else {
      final pausas = (_curso[clave] ??= (tipo: t, accion: ++_accion, pausas: [])).pausas;
      for (final p in ps) {
        if (pausas.any((x) => x.id == p)) continue;
        final h = procesos.pausar(p);
        if (h == null) {
          fallidos[p] = procesos.ultimoError;
          continue;
        }
        final x = (id: p, handle: h);
        pausas.add(x);
        alCambiarPausa?.call(clave, x, abierta: true);
      }
    }
    final mal = fallidos.keys.where((p) => procesos.evaluar(p) != Tocable.terminado).toList();
    for (final p in mal) {
      anotarCodigo(fallidos[p]);
      _anotarFalla(clave, p);
    }
    return (bien: ps.length - fallidos.length, mal: mal.length);
  }

  /// Anota cómo está cada proceso, lo asegura en el disco y recién entonces los pone en modo eficiencia.
  bool _frenar(String clave, List<IdProceso> ps, Map<IdProceso, int?> fallidos) {
    final nuevas = <EntradaDiario>[];
    for (final p in ps) {
      final antes = procesos.leerEco(p);
      if (antes == null) {
        fallidos[p] = procesos.ultimoError; // sin saber cómo estaba no habría cómo deshacerlo
      } else if (!diario.procesos.any((e) => e.id == p && e.puso == antes)) {
        nuevas.add(EntradaDiario(id: p, huella: huellaDe(clave), antes: antes, puso: _eficiente));
      } // si no, sigue como lo dejó la app: vale lo que ya está anotado
    }
    if (nuevas.isEmpty) return true;
    final previo = diario.procesos, sucio = _sucio, ids = {for (final e in nuevas) e.id};
    diario.procesos = [
      for (final e in previo)
        if (!ids.contains(e.id)) e,
      ...nuevas
    ];
    if (!_guardar()) {
      diario.procesos = previo;
      _sucio = sucio;
      return false;
    }
    for (final e in nuevas) {
      // Al que ya estaba así por su cuenta no hace falta tocarlo, ni al aplicar ni al deshacer.
      if (e.antes == e.puso || procesos.ponerEco(e.id, e.puso)) continue;
      fallidos[e.id] = procesos.ultimoError;
      _borrar(e);
    }
    _guardarSiHaceFalta();
    return true;
  }

  /// Devuelve a cada proceso el estado que tenía, sólo si sigue como lo dejó la app. Una entrada sale del diario cuando
  /// ya no hay nada que deshacer; si el proceso vive y no se pudo, queda. No guarda.
  /// Se intenta aunque ahora el proceso sea de los que no se tocan: el cambio lo hizo la app. [ControlProcesos.ponerEco]
  /// comprueba que sea el mismo.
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
      } else if (ahora != null && procesos.ponerEco(e.id, e.antes)) {
        restaurados++;
        _borrar(e);
      } else if (procesos.evaluar(e.id) == Tocable.terminado) {
        _borrar(e); // terminó en el medio
      } else {
        quedan++;
        anotarCodigo(procesos.ultimoError); // de leer o de poner, lo último que se intentó
        (_deshacer[e.id] ??= _Espera()).fallo(_reloj());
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
    final a = _curso.remove(clave);
    if (a?.tipo == TipoAccion.eficiencia) _porDeshacer.add(clave);
    return a?.pausas ?? const [];
  }

  void _soltar(String clave, Pausa x) {
    procesos.soltar(x.handle);
    alCambiarPausa?.call(clave, x, abierta: false);
  }

  /// Guarda el de la primera falla del pedido.
  void anotarCodigo(int? c) {
    if (c != null && c != 0) codigo ??= c;
  }

  void _anotarFalla(String clave, IdProceso p) => (_fallas[clave] ??= {}).update(p, (n) => n + 1, ifAbsent: () => 1);

  void _borrar(EntradaDiario e) {
    diario.procesos = [
      for (final x in diario.procesos)
        if (!identical(x, e)) x
    ];
    _deshacer.remove(e.id);
    _sucio = true;
  }

  bool _guardar() {
    final ok = diario.guardar();
    _sucio = !ok;
    ok ? _escritura = _Espera() : _escritura.fallo(_reloj());
    return ok;
  }

  void _guardarSiHaceFalta() {
    if (_sucio) _guardar();
  }

  void _avisarPendientes(int n) {
    if (n > 0) anotar('No se pudo quitar el modo eficiencia de $n procesos (${textoCodigo(codigo)}): se vuelve a intentar', name: 'acciones');
  }
}
