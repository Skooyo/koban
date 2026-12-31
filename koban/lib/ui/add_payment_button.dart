import 'dart:developer' as developer;

import 'package:material_ui/material_ui.dart';

import '../app/app_services.dart';
import '../app/routes.dart';
import '../screens/payment/payment_view_model.dart';
import '../theme/tokens.dart';
import 'kit.dart';
import 'undo_snack_bar.dart';

/// Shows the message that the payment page gives back.
Future<void> showPaymentResult(
  BuildContext context,
  Future<PaymentResult?> page,
) async {
  final messenger = ScaffoldMessenger.of(context);
  final result = await page;
  if (result is PaymentClosed && result.message != null) {
    showUndoSnackBar(messenger, result.message!, undo: result.undo);
  }
}

enum _AddWay {
  scan(Icons.receipt, 'Scan a receipt'),
  type(Icons.edit, 'Type it');

  const _AddWay(this.icon, this.label);

  final IconData icon;
  final String label;
}

const _size = 64.0;

/// The round gold add button of Home and Activity. A tap opens the ways to add a payment
/// above it, and the button becomes the close button in the same place.
class AddPaymentButton extends StatelessWidget {
  const AddPaymentButton({super.key});

  Future<void> _open(BuildContext context) async {
    final box = context.findRenderObject()! as RenderBox;
    final corner = box.localToGlobal(box.size.bottomRight(Offset.zero));
    final screen = MediaQuery.sizeOf(context);
    final way = await Navigator.of(context).push(
      _AddMenuRoute(
        right: screen.width - corner.dx,
        bottom: screen.height - corner.dy,
        animate: !MediaQuery.disableAnimationsOf(context),
      ),
    );
    if (way == null || !context.mounted) return;
    switch (way) {
      case _AddWay.type:
        await showPaymentResult(context, openPaymentNew(context));
      case _AddWay.scan:
        await _scan(context);
    }
  }

  Future<void> _scan(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final String? photo;
    try {
      photo = await AppScope.of(context).receiptPhotos.scan();
    } catch (e) {
      developer.log(
        'Receipt scan failed: ${e.runtimeType}',
        name: 'AddPaymentButton',
      );
      messenger.showSnackBar(
        const SnackBar(
          content: Text('Could not open the camera. Type the payment instead.'),
        ),
      );
      return;
    }
    if (photo == null || !context.mounted) return;
    await showPaymentResult(context, openPaymentNew(context, receipt: photo));
  }

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: _size,
    child: FloatingActionButton(
      heroTag: null,
      onPressed: () => _open(context),
      tooltip: 'Add payment',
      child: const Icon(Icons.add, size: 28),
    ),
  );
}

/// The open list. Back, the close button and a tap outside close it.
class _AddMenuRoute extends PopupRoute<_AddWay> {
  _AddMenuRoute({
    required this.right,
    required this.bottom,
    required this.animate,
  });

  /// How far the button is from the right and the bottom of the screen.
  final double right;
  final double bottom;
  final bool animate;

  @override
  Color get barrierColor => const Color(0x8C0C121E);

  @override
  bool get barrierDismissible => true;

  @override
  String get barrierLabel => 'Close';

  @override
  Duration get transitionDuration =>
      animate ? const Duration(milliseconds: 200) : Duration.zero;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final eased = CurveTween(curve: Curves.easeOut).animate(animation);
    return Stack(
      children: [
        Positioned(
          right: right,
          bottom: bottom + _size + KobanSpace.s12,
          child: FadeTransition(
            opacity: eased,
            child: ScaleTransition(
              scale: eased.drive(Tween(begin: 0.9, end: 1)),
              alignment: Alignment.bottomRight,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minWidth: 240,
                  maxWidth: MediaQuery.sizeOf(context).width - 32,
                ),
                child: IntrinsicWidth(
                  child: Material(
                    color: scheme.surfaceContainer,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(KobanRadius.r24),
                      side: BorderSide(color: scheme.outlineVariant),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(KobanSpace.s8),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: KobanSpace.s8,
                        children: [
                          for (final way in _AddWay.values)
                            _AddRow(way, () => Navigator.pop(context, way)),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        Positioned(
          right: right,
          bottom: bottom,
          child: SizedBox.square(
            dimension: _size,
            child: FloatingActionButton(
              heroTag: null,
              onPressed: () => Navigator.pop(context),
              tooltip: 'Close',
              child: RotationTransition(
                turns: eased.drive(Tween(begin: 0, end: 0.125)),
                child: const Icon(Icons.add, size: 28),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// One way to add a payment. Every row has the same size and look.
class _AddRow extends StatelessWidget {
  const _AddRow(this.way, this.onTap);

  final _AddWay way;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return MergeSemantics(
      child: Semantics(
        button: true,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(KobanRadius.r16),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 12, 8),
              child: Row(
                children: [
                  CircleAvatar(
                    radius: 20,
                    backgroundColor: scheme.primaryContainer,
                    child: Icon(
                      way.icon,
                      size: 22,
                      color: scheme.onPrimaryContainer,
                    ),
                  ),
                  const SizedBox(width: KobanSpace.s12),
                  Flexible(
                    child: Text(
                      way.label,
                      style: weighted(
                        theme.textTheme.titleMedium!,
                        700,
                      ).copyWith(color: scheme.onSurface),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
