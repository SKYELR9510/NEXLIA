/// Componentes visuales compartidos entre pantallas.
library;

import 'dart:typed_data';

import 'package:cupertino_ui/cupertino_ui.dart';

import '../../native.dart';
import 'theme.dart';
import 'tokens.dart';

Widget sectionLabel(BuildContext c, String text) => Text(
  text,
  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w400, letterSpacing: 0, color: secondaryColor(c)),
);

/// Botón tipo píldora para filtros y accesos.
class Pill extends StatelessWidget {
  const Pill(this.text, {super.key, required this.selected, required this.onTap});
  final String text;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
        decoration: BoxDecoration(
          gradient: selected ? brandGradient(context) : null,
          color: selected ? null : fillColor(context),
          borderRadius: BorderRadius.circular(22),
        ),
        child: Text(
          text,
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: selected ? Brand.white : labelColor(context),
          ),
        ),
      ),
    );
  }
}

/// Título de pantalla con acción opcional a la derecha.
class ScreenTitle extends StatelessWidget {
  const ScreenTitle(this.text, {super.key, this.trailing});
  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 10, 8, 6),
      child: Row(
        children: [
          Expanded(
            child: Text(
              text,
              style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700, color: labelColor(context)),
            ),
          ),
          if (trailing != null) trailing! else const SizedBox(height: 44),
        ],
      ),
    );
  }
}

/// Campo de búsqueda redondeado.
class SearchPill extends StatelessWidget {
  const SearchPill({super.key, required this.placeholder, required this.onChanged});
  final String placeholder;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
      child: CupertinoTextField(
        placeholder: placeholder,
        onChanged: onChanged,
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 12),
        prefix: Padding(
          padding: const EdgeInsets.only(left: 14),
          child: Icon(CupertinoIcons.search, size: 20, color: labelColor(context)),
        ),
        placeholderStyle: TextStyle(color: secondaryColor(context), fontSize: 16),
        style: TextStyle(color: labelColor(context), fontSize: 16),
        decoration: BoxDecoration(color: fillColor(context), borderRadius: BorderRadius.circular(24)),
      ),
    );
  }
}

String initials(String name) {
  final parts = name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
  if (parts.isEmpty) return '#';
  final a = parts.first.characters.first.toUpperCase();
  if (parts.length == 1) return a;
  return a + parts.last.characters.first.toUpperCase();
}

class Avatar extends StatelessWidget {
  const Avatar(this.name, {super.key, this.size = 40, this.contact});
  final String name;
  final double size;

  /// Si el contacto tiene foto en la agenda, se muestra en lugar de las iniciales.
  final Contact? contact;

  @override
  Widget build(BuildContext context) {
    final c = contact;
    if (c == null || !c.hasPhoto) return _initials(context);
    return FutureBuilder<Uint8List?>(
      future: Native.contactPhoto(c.id, big: size > 90),
      builder: (context, snap) {
        final bytes = snap.data;
        if (bytes == null || bytes.isEmpty) return _initials(context);
        return ClipOval(
          child: Image.memory(
            bytes,
            width: size,
            height: size,
            fit: BoxFit.cover,
            gaplessPlayback: true,
            errorBuilder: (context, _, _) => _initials(context),
          ),
        );
      },
    );
  }

  Widget _initials(BuildContext context) {
    final known = name.trim().isNotEmpty;
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [accentColor(context).withValues(alpha: 0.75), accentColor(context)],
        ),
      ),
      child: known
          ? Text(
              initials(name),
              style: TextStyle(color: CupertinoColors.white, fontSize: size * 0.4, fontWeight: FontWeight.w600),
            )
          : Icon(CupertinoIcons.person_fill, color: CupertinoColors.white, size: size * 0.55),
    );
  }
}
