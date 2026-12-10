/// Navegación central: todas las pantallas nuevas se abren por aquí.
library;

import 'package:cupertino_ui/cupertino_ui.dart';

/// Abre [page] sobre toda la app (por encima de la barra de pestañas).
Future<void> pushPage(BuildContext context, Widget page) =>
    Navigator.of(context, rootNavigator: true).push(CupertinoPageRoute<void>(builder: (_) => page));
