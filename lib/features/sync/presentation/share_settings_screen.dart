import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/styles/dimens.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/features/settings/presentation/widgets/settings_rows.dart';
import 'package:opennutritracker/features/sync/data/nextcloud_share_sync_backend.dart';
import 'package:opennutritracker/features/sync/data/share_sync_store.dart';
import 'package:opennutritracker/features/sync/domain/entity/share_members.dart';
import 'package:opennutritracker/features/sync/presentation/share_sync_cubit.dart';
import 'package:opennutritracker/generated/l10n.dart';

/// The Settings row for sharing, showing the last sync.
class ShareSyncSettingsTile extends StatelessWidget {
  final AppPalette palette;

  const ShareSyncSettingsTile({super.key, required this.palette});

  @override
  Widget build(BuildContext context) =>
      BlocBuilder<ShareSyncCubit, ShareSyncStatus>(
        bloc: locator<ShareSyncCubit>(),
        builder: (context, status) => SettingsTile(
          identifier: 'settings-share-sync',
          palette: palette,
          icon: Icons.group_outlined,
          title: S.of(context).shareSyncTitle,
          subtitle: shareSyncStatusText(context, status),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => const ShareSettingsScreen(),
            ),
          ),
        ),
      );
}

/// One line: the error if the last sync failed, else when it last ran.
String shareSyncStatusText(BuildContext context, ShareSyncStatus status) {
  final s = S.of(context);
  if (!status.configured) return s.shareSyncOffLabel;
  final error = switch (status.error) {
    ShareSyncError.auth => s.shareSyncErrorAuth,
    ShareSyncError.network => s.shareSyncErrorNetwork,
    ShareSyncError.skipped => s.shareSyncErrorSkipped,
    ShareSyncError.unknown => s.shareSyncErrorUnknown,
    null => null,
  };
  if (error != null) return error;
  final at = status.lastSyncAt;
  return at == null
      ? s.shareSyncNeverLabel
      : s.shareSyncLastLabel(
          DateFormat.yMd(
            Localizations.localeOf(context).toString(),
          ).add_Hm().format(at),
        );
}

/// Share link, who is who, and who cooks on which day.
class ShareSettingsScreen extends StatefulWidget {
  const ShareSettingsScreen({super.key});

  @override
  State<ShareSettingsScreen> createState() => _ShareSettingsScreenState();
}

class _ShareSettingsScreenState extends State<ShareSettingsScreen> {
  final _store = locator<ShareSyncStore>();
  final _sync = locator<ShareSyncCubit>();
  final _link = TextEditingController();
  final _password = TextEditingController();
  late final _names = [
    for (final name in _store.members.names) TextEditingController(text: name),
  ];
  late ShareMembers _members = _store.members;
  bool _linkInvalid = false;

  @override
  void initState() {
    super.initState();
    _loadLink();
  }

  Future<void> _loadLink() async {
    final link = await _store.readLink();
    final password = await _store.readPassword();
    if (!mounted) return;
    _link.text = link ?? '';
    _password.text = password ?? '';
  }

  @override
  void dispose() {
    _link.dispose();
    _password.dispose();
    for (final c in _names) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    final link = _link.text.trim();
    final invalid =
        link.isNotEmpty && NextcloudShareConfig.tryParse(link) == null;
    setState(() => _linkInvalid = invalid);
    if (invalid) return;
    await _store.writeLink(link, _password.text);
    await _store.setMembers(
      _members.copyWith(names: [for (final c in _names) c.text.trim()]),
    );
    unawaited(_sync.sync());
    if (mounted) Navigator.of(context).pop();
  }

  void _setCook(int weekday, int? person) => setState(() {
    final cooks = Map<int, int>.from(_members.cooks);
    if (person == null) {
      cooks.remove(weekday);
    } else {
      cooks[weekday] = person;
    }
    _members = _members.copyWith(cooks: cooks);
  });

  String _name(int index) {
    final name = _names[index].text.trim();
    return name.isEmpty ? S.of(context).shareSyncPersonLabel(index + 1) : name;
  }

  static Widget _label(String text) =>
      Text(text, maxLines: 1, overflow: TextOverflow.ellipsis);

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final theme = Theme.of(context);
    final weekday = DateFormat.E(Localizations.localeOf(context).toString());
    const compact = ButtonStyle(
      visualDensity: VisualDensity.compact,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
    Widget header(String text) => Padding(
      padding: const EdgeInsets.only(
        top: Dimens.spacing20,
        bottom: Dimens.spacing8,
      ),
      child: Text(text, style: theme.textTheme.titleSmall),
    );
    return Scaffold(
      appBar: AppBar(
        title: Text(s.shareSyncTitle),
        actions: [
          Semantics(
            identifier: 'share-sync-save',
            child: TextButton(onPressed: _save, child: Text(s.buttonSaveLabel)),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(Dimens.spacing16),
        children: [
          Semantics(
            identifier: 'share-sync-link',
            child: TextField(
              controller: _link,
              keyboardType: TextInputType.url,
              autocorrect: false,
              decoration: InputDecoration(
                labelText: s.shareSyncLinkLabel,
                errorText: _linkInvalid ? s.shareSyncLinkInvalid : null,
              ),
            ),
          ),
          const SizedBox(height: Dimens.spacing12),
          Semantics(
            identifier: 'share-sync-password',
            child: TextField(
              controller: _password,
              obscureText: true,
              autocorrect: false,
              decoration: InputDecoration(labelText: s.shareSyncPasswordLabel),
            ),
          ),
          const SizedBox(height: Dimens.spacing12),
          Row(
            children: [
              for (final i in [0, 1]) ...[
                if (i == 1) const SizedBox(width: Dimens.spacing12),
                Expanded(
                  child: Semantics(
                    identifier: 'share-sync-name-${i + 1}',
                    child: TextField(
                      controller: _names[i],
                      textCapitalization: TextCapitalization.words,
                      decoration: InputDecoration(
                        labelText: s.shareSyncPersonLabel(i + 1),
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                ),
              ],
            ],
          ),
          header(s.shareSyncIAmLabel),
          Semantics(
            identifier: 'share-sync-me',
            child: SegmentedButton<int>(
              style: compact,
              segments: [
                for (final i in [0, 1])
                  ButtonSegment(value: i, label: _label(_name(i))),
              ],
              selected: {_members.me},
              onSelectionChanged: (v) =>
                  setState(() => _members = _members.copyWith(me: v.single)),
            ),
          ),
          header(s.shareSyncCookDaysLabel),
          for (var day = DateTime.monday; day <= DateTime.sunday; day++)
            Padding(
              padding: const EdgeInsets.only(bottom: Dimens.spacing8),
              child: Row(
                children: [
                  SizedBox(
                    width: 40,
                    child: Text(
                      // 2024-01-01 was a Monday.
                      weekday.format(DateTime(2024, 1, day)),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  // Expanded so that long names shrink the segments
                  // instead of overflowing the row on small phones.
                  Expanded(
                    child: Semantics(
                      identifier: 'share-sync-day-$day',
                      container: true,
                      child: SegmentedButton<int>(
                        style: compact,
                        showSelectedIcon: false,
                        segments: [
                          for (final i in [0, 1])
                            ButtonSegment(value: i, label: _label(_name(i))),
                          ButtonSegment(
                            value: -1,
                            label: _label(s.shareSyncFreeDayLabel),
                          ),
                        ],
                        selected: {_members.cooks[day] ?? -1},
                        onSelectionChanged: (v) =>
                            _setCook(day, v.single < 0 ? null : v.single),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: Dimens.spacing12),
          BlocBuilder<ShareSyncCubit, ShareSyncStatus>(
            bloc: _sync,
            builder: (context, status) => ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(shareSyncStatusText(context, status)),
              subtitle:
                  status.error == ShareSyncError.skipped &&
                      status.errorDetail != null
                  ? Text(status.errorDetail!)
                  : null,
              trailing: Semantics(
                identifier: 'share-sync-now',
                child: IconButton(
                  tooltip: s.shareSyncNowLabel,
                  onPressed: status.running ? null : _sync.sync,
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
