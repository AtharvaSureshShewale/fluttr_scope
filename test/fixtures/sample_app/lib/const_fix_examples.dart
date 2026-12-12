// missing_const_constructor fixes whose arguments are already const:
// adding `const` outside makes the inner `const` redundant, so the fix
// removes it (otherwise `dart analyze` reports unnecessary_const).
import 'package:flutter/widgets.dart';

Widget innerConstChild() => Stack(children: [
      Positioned(
        bottom: -20,
        child: const SizedBox(width: 220, height: 40),
      ),
    ]);

Widget innerConstNested() => Center(
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: const ColoredBox(color: const Color(0xFFECC468)),
      ),
    );
