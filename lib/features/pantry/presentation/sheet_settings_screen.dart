import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/styles/dimens.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/features/pantry/data/pantry_store.dart';
import 'package:opennutritracker/features/pantry/data/sheet_client.dart';
import 'package:opennutritracker/features/pantry/presentation/pantry_cubit.dart';
import 'package:opennutritracker/features/settings/presentation/widgets/settings_rows.dart';
import 'package:opennutritracker/generated/l10n.dart';

/// The Settings row for the Google Sheet, showing the last sync.
class SheetSettingsTile extends StatelessWidget {
  final AppPalette palette;

  const SheetSettingsTile({super.key, required this.palette});

  @override
  Widget build(BuildContext context) => BlocBuilder<PantryCubit, PantryState>(
    bloc: locator<PantryCubit>(),
    builder: (context, state) => SettingsTile(
      identifier: 'settings-google-sheet',
      palette: palette,
      icon: Icons.table_chart_outlined,
      title: S.of(context).sheetTitle,
      subtitle: _status(context, state),
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => const SheetSettingsScreen()),
      ),
    ),
  );
}

String _status(BuildContext context, PantryState state) {
  final s = S.of(context);
  if (!state.configured) return s.shareSyncOffLabel;
  switch (state.error) {
    case SheetError.auth:
      return s.shareSyncErrorAuth;
    case SheetError.network:
      return s.shareSyncErrorNetwork;
    case SheetError.format:
      return s.shareSyncErrorUnknown;
    case null:
  }
  final at = state.lastSyncAt;
  return at == null
      ? s.shareSyncNeverLabel
      : s.shareSyncLastLabel(
          DateFormat.yMd(
            Localizations.localeOf(context).toString(),
          ).add_Hm().format(at),
        );
}

/// Apps Script URL and token of the private sheet.
class SheetSettingsScreen extends StatefulWidget {
  const SheetSettingsScreen({super.key});

  @override
  State<SheetSettingsScreen> createState() => _SheetSettingsScreenState();
}

class _SheetSettingsScreenState extends State<SheetSettingsScreen> {
  final _store = locator<PantryStore>();
  final _cubit = locator<PantryCubit>();
  final _url = TextEditingController();
  final _token = TextEditingController();
  bool _urlInvalid = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final sheet = await _store.readSheet();
    if (!mounted || sheet == null) return;
    _url.text = sheet.url;
    _token.text = sheet.token;
  }

  @override
  void dispose() {
    _url.dispose();
    _token.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final url = _url.text.trim();
    final invalid = url.isNotEmpty && SheetClient.parseUrl(url) == null;
    setState(() => _urlInvalid = invalid);
    if (invalid) return;
    await _store.writeSheet(url, _token.text);
    unawaited(_cubit.sync(full: true));
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(s.sheetTitle),
        actions: [
          Semantics(
            identifier: 'sheet-save',
            child: TextButton(onPressed: _save, child: Text(s.buttonSaveLabel)),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(Dimens.spacing16),
        children: [
          Semantics(
            identifier: 'sheet-url',
            child: TextField(
              controller: _url,
              keyboardType: TextInputType.url,
              autocorrect: false,
              decoration: InputDecoration(
                labelText: s.sheetUrlLabel,
                errorText: _urlInvalid ? s.sheetUrlInvalid : null,
              ),
            ),
          ),
          const SizedBox(height: Dimens.spacing12),
          Semantics(
            identifier: 'sheet-token',
            child: TextField(
              controller: _token,
              obscureText: true,
              autocorrect: false,
              decoration: InputDecoration(labelText: s.sheetTokenLabel),
            ),
          ),
          const SizedBox(height: Dimens.spacing12),
          BlocBuilder<PantryCubit, PantryState>(
            bloc: _cubit,
            builder: (context, state) => ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(_status(context, state)),
              trailing: Semantics(
                identifier: 'sheet-sync-now',
                child: IconButton(
                  tooltip: s.shareSyncNowLabel,
                  onPressed: state.running
                      ? null
                      : () => _cubit.sync(full: true),
                  icon: const Icon(Icons.sync),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
