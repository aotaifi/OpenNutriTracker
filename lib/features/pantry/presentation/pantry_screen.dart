import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/core/utils/navigation_options.dart';
import 'package:opennutritracker/features/add_meal/domain/entity/meal_entity.dart';
import 'package:opennutritracker/features/pantry/domain/pantry_inventory.dart';
import 'package:opennutritracker/features/pantry/domain/receipt_import.dart';
import 'package:opennutritracker/features/pantry/presentation/pantry_cubit.dart';
import 'package:opennutritracker/features/pantry/presentation/receipt_review_screen.dart';
import 'package:opennutritracker/features/scanner/scanner_screen.dart';
import 'package:opennutritracker/generated/l10n.dart';

/// My pantry: one row per product with the packs left.
class PantryScreen extends StatefulWidget {
  const PantryScreen({super.key});

  @override
  State<PantryScreen> createState() => _PantryScreenState();
}

class _PantryScreenState extends State<PantryScreen> {
  final _cubit = locator<PantryCubit>();
  bool _reading = false;

  @override
  void initState() {
    super.initState();
    unawaited(_cubit.sync());
  }

  Future<void> _add() async {
    final meal = await Navigator.of(context).pushNamed(
      NavigationOptions.scannerRoute,
      arguments: ScannerScreenArguments.pick(),
    );
    if (meal is MealEntity) await _cubit.addScanned(meal);
  }

  Future<void> _receipt() async {
    final s = S.of(context);
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Semantics(
              identifier: 'pantry-receipt-camera',
              child: ListTile(
                leading: const Icon(Icons.photo_camera_outlined),
                title: Text(s.mealImageTakePhoto),
                onTap: () => Navigator.of(ctx).pop(ImageSource.camera),
              ),
            ),
            Semantics(
              identifier: 'pantry-receipt-gallery',
              child: ListTile(
                leading: const Icon(Icons.photo_library_outlined),
                title: Text(s.mealImagePickFromGallery),
                onTap: () => Navigator.of(ctx).pop(ImageSource.gallery),
              ),
            ),
          ],
        ),
      ),
    );
    if (source == null) return;
    final photo = await ImagePicker().pickImage(source: source);
    if (photo == null || !mounted) return;
    setState(() => _reading = true);
    ReceiptDraft? draft;
    try {
      draft = await _cubit.readReceipt(photo.path);
    } catch (_) {
      // OCR failed; shown like a photo without items.
    }
    if (!mounted) return;
    setState(() => _reading = false);
    if (draft == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(s.receiptEmptyLabel)));
      return;
    }
    final added = await Navigator.of(context).push<int>(
      MaterialPageRoute(
        builder: (_) => ReceiptReviewScreen(
          draft: draft!,
          matcher: _cubit.receipts.matcher,
          onApply: _cubit.applyReceipt,
        ),
      ),
    );
    if (added != null && mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(s.pantryReceiptAdded(added))));
    }
  }

  /// Debug builds only: a scan as the kitchen scanner would send it.
  Future<void> _simulateScan(List<PantryItem> items) => _cubit.record(
    items.isEmpty ? '4000417025005' : items.first.barcode,
    add: true,
    device: 'sim',
  );

  Future<void> _rename(PantryItem item, String current) async {
    final controller = TextEditingController(text: current);
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        content: Semantics(
          identifier: 'pantry-rename-field',
          child: TextField(controller: controller, autofocus: true),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text.trim()),
            child: Text(S.of(ctx).buttonSaveLabel),
          ),
        ],
      ),
    );
    controller.dispose();
    if (name != null && name.isNotEmpty) {
      await _cubit.rename(item.barcode, name);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final number = NumberFormat.decimalPattern(
      Localizations.localeOf(context).toString(),
    )..maximumFractionDigits = 1;
    return BlocBuilder<PantryCubit, PantryState>(
      bloc: _cubit,
      builder: (context, state) => Scaffold(
        appBar: AppBar(
          title: Text(s.pantryTitle),
          actions: [
            if (kDebugMode)
              Semantics(
                identifier: 'pantry-simulate-scan',
                child: IconButton(
                  tooltip: s.pantrySimulateScan,
                  icon: const Icon(Icons.bug_report_outlined),
                  onPressed: () => _simulateScan(state.items),
                ),
              ),
            Semantics(
              identifier: 'pantry-receipt',
              child: IconButton(
                tooltip: s.pantryReceiptLabel,
                icon: const Icon(Icons.receipt_long_outlined),
                onPressed: _reading ? null : _receipt,
              ),
            ),
            Semantics(
              identifier: 'pantry-add',
              child: IconButton(
                tooltip: s.addLabel,
                icon: const Icon(Icons.qr_code_scanner),
                onPressed: _add,
              ),
            ),
          ],
          bottom: state.running || _reading
              ? const PreferredSize(
                  preferredSize: Size.fromHeight(2),
                  child: LinearProgressIndicator(minHeight: 2),
                )
              : null,
        ),
        body: RefreshIndicator(
          onRefresh: () => _cubit.sync(full: true),
          child: Semantics(
            identifier: 'pantry-list',
            child: state.items.isEmpty
                ? ListView(
                    children: [
                      ListTile(title: Center(child: Text(s.pantryEmpty))),
                    ],
                  )
                : ListView.builder(
                    itemCount: state.items.length,
                    itemBuilder: (context, i) {
                      final item = state.items[i];
                      final name =
                          item.name ?? s.pantryUnknownProduct(item.barcode);
                      final grams = item.product?.packGrams;
                      return ListTile(
                        title: Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: grams == null
                            ? null
                            : Text('${number.format(grams)} g'),
                        onTap: () => _rename(item, name),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              s.pantryPacksLabel(number.format(item.amount)),
                            ),
                            IconButton(
                              tooltip: s.pantryUsedUpLabel,
                              icon: const Icon(Icons.remove_circle_outline),
                              onPressed: () =>
                                  _cubit.record(item.barcode, add: false),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ),
      ),
    );
  }
}
