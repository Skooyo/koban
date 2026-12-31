import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'tokens.dart';

/// The coin of the Koban logo (`docs/logo/koban.svg`), [height] high. Screen readers skip it.
class KobanCoin extends StatelessWidget {
  const KobanCoin({super.key, required this.height});

  final double height;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    // The factors keep the Align as small as the coin. A parent that forces a width, such as the
    // icon of a dialog, then widens the Align and not the coin.
    child: Align(
      widthFactor: 1,
      heightFactor: 1,
      child: SizedBox(
        width: height * 0.8,
        height: height,
        child: const CustomPaint(painter: _CoinPainter()),
      ),
    ),
  );
}

class _CoinPainter extends CustomPainter {
  const _CoinPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final h = size.height;
    // The logo oval is 44 by 60. Tilted, it is just under h high.
    final oval = Rect.fromCenter(
      center: Offset.zero,
      width: h * 0.7,
      height: h * 0.95,
    );
    canvas.translate(size.width / 2, h / 2);
    canvas.rotate(-14 * math.pi / 180);
    canvas.drawOval(oval, Paint()..color = Color(KobanColors.light.gold));
    // The darker edge keeps the coin visible on the light theme, where gold on white is 1.5:1.
    canvas.drawOval(
      oval,
      Paint()
        ..color = Color(KobanColors.light.coinShade)
        ..style = PaintingStyle.stroke
        ..strokeWidth = h * 0.04,
    );
  }

  @override
  bool shouldRepaint(_CoinPainter old) => false;
}
