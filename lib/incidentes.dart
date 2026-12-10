import 'package:material_ui/material_ui.dart';

import 'incidentes_base.dart';
import 'paleta.dart';

export 'incidentes_base.dart';

Color colorDeNivel(Paleta p, Nivel? n) => switch (n) {
      Nivel.critico => p.crit,
      Nivel.advertencia => p.warn,
      Nivel.info || null => p.t2,
    };
