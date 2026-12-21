import 'package:material_ui/material_ui.dart';

import '../rules/currencies.dart';
import 'kit.dart';
import 'sheets.dart';

/// Lists every currency except [hidden], with a search. Gives the picked code, or null.
Future<String?> showCurrencySheet(
  BuildContext context, {
  Set<String> hidden = const {},
}) => showKobanSheet<String>(
  context: context,
  builder: (_) => _CurrencyList(hidden),
);

class _CurrencyList extends StatefulWidget {
  const _CurrencyList(this.hidden);

  final Set<String> hidden;

  @override
  State<_CurrencyList> createState() => _CurrencyListState();
}

class _CurrencyListState extends State<_CurrencyList> {
  static final _all = [
    ...commonCurrencies,
    ...currencyNames.keys.where((c) => !commonCurrencies.contains(c)).toList()
      ..sort((a, b) => currencyNames[a]!.compareTo(currencyNames[b]!)),
  ];
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final q = _query.trim().toLowerCase();
    final shown = [
      for (final c in _all)
        if (!widget.hidden.contains(c) &&
            '$c ${currencyName(c)}'.toLowerCase().contains(q))
          c,
    ];
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.6,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: DialogTextField(
                value: _query,
                label: 'Search currency',
                onChanged: (v) => setState(() => _query = v),
              ),
            ),
            Expanded(
              child: shown.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text('No currency matches "${_query.trim()}".'),
                    )
                  : ListView.builder(
                      itemCount: shown.length,
                      itemBuilder: (context, i) => KobanRow(
                        title: currencyName(shown[i]),
                        subtitle: shown[i],
                        onTap: () => Navigator.pop(context, shown[i]),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
