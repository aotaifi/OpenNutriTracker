import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:opennutritracker/features/pantry/domain/receipt_import.dart';
import 'package:opennutritracker/features/pantry/domain/receipt_matcher.dart';
import 'package:opennutritracker/generated/l10n.dart';

/// The lines read from a receipt: tick, correct and count, then add them
/// to the pantry.
class ReceiptReviewScreen extends StatefulWidget {
  final ReceiptDraft draft;
  final ReceiptMatcher matcher;

  /// Adds the ticked rows; null when the receipt was imported before.
  final Future<int?> Function(ReceiptDraft draft) onApply;

  const ReceiptReviewScreen({
    super.key,
    required this.draft,
    required this.matcher,
    required this.onApply,
  });

  @override
  State<ReceiptReviewScreen> createState() => _ReceiptReviewScreenState();
}

class _ReceiptReviewScreenState extends State<ReceiptReviewScreen> {
  late bool _duplicate = widget.draft.duplicate;
  bool _applying = false;

  Future<void> _apply() async {
    setState(() => _applying = true);
    final added = await widget.onApply(widget.draft);
    if (!mounted) return;
    if (added == null) {
      setState(() {
        _duplicate = true;
        _applying = false;
      });
      return;
    }
    Navigator.of(context).pop(added);
  }

  Future<void> _correct(ReceiptRow row) async {
    final picked = await showDialog<ProductMatch>(
      context: context,
      builder: (_) => _ProductSearchDialog(
        initial: ReceiptMatcher.searchQuery(row.item.name),
        search: (q) => widget.matcher.search(q, widget.draft.store),
      ),
    );
    if (picked == null) return;
    setState(() {
      row
        ..match = picked
        ..corrected = true
        ..checked = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final draft = widget.draft;
    final at = draft.receipt.purchasedAt;
    final locale = Localizations.localeOf(context).toString();
    final money = NumberFormat.simpleCurrency(locale: locale, name: 'EUR');
    final total = draft.receipt.totalCents;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(
          [
            if (draft.store != 'other') draft.store.toUpperCase(),
            if (at != null) DateFormat.yMd(locale).format(at),
            if (total != null) money.format(total / 100),
          ].join(' · '),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          Semantics(
            identifier: 'receipt-apply',
            child: TextButton(
              onPressed:
                  _duplicate || _applying || !draft.rows.any((r) => r.checked)
                  ? null
                  : _apply,
              child: Text(s.receiptApplyLabel),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          if (_duplicate || draft.receipt.isUncertain)
            ListTile(
              leading: Icon(
                _duplicate ? Icons.block : Icons.warning_amber_rounded,
                color: theme.colorScheme.error,
              ),
              title: Text(
                _duplicate ? s.receiptDuplicateLabel : s.receiptUncertainLabel,
              ),
            ),
          Expanded(
            child: Semantics(
              identifier: 'receipt-rows',
              child: draft.rows.isEmpty
                  ? Center(child: Text(s.receiptEmptyLabel))
                  : ListView.builder(
                      itemCount: draft.rows.length,
                      itemBuilder: (context, i) => _row(draft.rows[i]),
                    ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _row(ReceiptRow row) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return ListTile(
      contentPadding: const EdgeInsetsDirectional.only(start: 4, end: 8),
      leading: Checkbox(
        value: row.checked,
        onChanged: (v) => setState(() => row.checked = v ?? false),
      ),
      title: Text(row.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: row.match == null
          ? null
          : Text(
              row.item.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: muted),
            ),
      onTap: () => _correct(row),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.remove),
            onPressed: row.quantity > 1
                ? () => setState(() => row.quantity--)
                : null,
          ),
          Text('${row.quantity}'),
          IconButton(
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.add),
            onPressed: () => setState(() => row.quantity++),
          ),
        ],
      ),
    );
  }
}

/// Search a product by name; or keep the typed name as it is.
class _ProductSearchDialog extends StatefulWidget {
  final String initial;
  final Future<List<ProductMatch>> Function(String query) search;

  const _ProductSearchDialog({required this.initial, required this.search});

  @override
  State<_ProductSearchDialog> createState() => _ProductSearchDialogState();
}

class _ProductSearchDialogState extends State<_ProductSearchDialog> {
  late final _query = TextEditingController(text: widget.initial);
  List<ProductMatch>? _hits;
  bool _searching = false;

  @override
  void initState() {
    super.initState();
    _run();
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _run() async {
    final q = _query.text.trim();
    if (q.isEmpty) return;
    setState(() => _searching = true);
    final hits = await widget.search(q);
    if (mounted) {
      setState(() {
        _hits = hits;
        _searching = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final name = _query.text.trim();
    return AlertDialog(
      contentPadding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      content: SizedBox(
        width: double.maxFinite,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Semantics(
              identifier: 'receipt-search-field',
              child: TextField(
                controller: _query,
                autofocus: true,
                textInputAction: TextInputAction.search,
                onChanged: (_) => setState(() {}),
                onSubmitted: (_) => _run(),
                decoration: InputDecoration(
                  suffixIcon: _searching
                      ? const Padding(
                          padding: EdgeInsets.all(12),
                          child: SizedBox.square(
                            dimension: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        )
                      : IconButton(
                          icon: const Icon(Icons.search),
                          onPressed: _run,
                        ),
                ),
              ),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final hit in _hits ?? const <ProductMatch>[])
                    ListTile(
                      title: Text(
                        hit.product.name ?? hit.key,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      onTap: () => Navigator.of(context).pop(hit),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: name.isEmpty
              ? null
              : () => Navigator.of(context).pop(ProductMatch.named(name)),
          child: Text(s.receiptKeepNameLabel),
        ),
      ],
    );
  }
}
