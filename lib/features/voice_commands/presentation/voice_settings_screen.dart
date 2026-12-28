import 'package:flutter/material.dart';
import 'package:opennutritracker/core/domain/entity/intake_entity.dart';
import 'package:opennutritracker/core/domain/entity/intake_type_entity.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/features/add_meal/presentation/add_meal_type.dart';
import 'package:opennutritracker/features/voice_commands/data/voice_settings_data_source.dart';
import 'package:opennutritracker/features/voice_commands/domain/usual_meal_usecase.dart';
import 'package:opennutritracker/generated/l10n.dart';

/// Whether voice commands ask before logging, and what "übliches
/// Frühstück" and the like mean.
class VoiceSettingsScreen extends StatefulWidget {
  const VoiceSettingsScreen({super.key});

  @override
  State<VoiceSettingsScreen> createState() => _VoiceSettingsScreenState();
}

class _VoiceSettingsScreenState extends State<VoiceSettingsScreen> {
  final _settings = locator<VoiceSettingsDataSource>();
  final _usualMeals = locator<UsualMealUseCase>();
  Map<IntakeTypeEntity, List<List<IntakeEntity>>> _learned = {};

  @override
  void initState() {
    super.initState();
    _loadLearned();
  }

  Future<void> _loadLearned() async {
    final learned = {
      for (final type in IntakeTypeEntity.values)
        type: await _usualMeals.learned(type),
    };
    if (mounted) setState(() => _learned = learned);
  }

  static String _foods(List<IntakeEntity> meals) =>
      meals.map((m) => m.meal.name ?? '?').join(', ');

  String _subtitle(S s, IntakeTypeEntity type) {
    final set = _settings.usualMeal(type);
    if (set != null) return s.voiceCommandUsualSet(_foods(set));
    final learned = _learned[type]?.firstOrNull;
    return learned == null
        ? s.voiceCommandUsualNone
        : s.voiceCommandUsualLearned(_foods(learned));
  }

  Future<void> _pickUsual(IntakeTypeEntity type, String mealLabel) async {
    final s = S.of(context);
    // Null from the sheet is a dismissal; an empty list means "learn it".
    final picked = await showModalBottomSheet<List<IntakeEntity>>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              title: Text(
                s.voiceCommandUsualMeal(mealLabel),
                style: Theme.of(ctx).textTheme.titleMedium,
              ),
            ),
            Semantics(
              identifier: 'voice-settings-usual-automatic',
              child: ListTile(
                leading: const Icon(Icons.auto_graph_rounded),
                title: Text(s.voiceCommandUsualAutomatic),
                onTap: () => Navigator.of(ctx).pop(const <IntakeEntity>[]),
              ),
            ),
            for (final meals in (_learned[type] ?? const []).take(3))
              ListTile(
                leading: const Icon(Icons.push_pin_outlined),
                title: Text(_foods(meals)),
                onTap: () => Navigator.of(ctx).pop(meals),
              ),
          ],
        ),
      ),
    );
    if (picked == null) return;
    await _settings.setUsualMeal(type, picked.isEmpty ? null : picked);
    if (mounted) setState(() {});
  }

  Widget _usualTile(S s, IntakeTypeEntity type) {
    final label = AddMealExtension.fromIntakeTypeEntity(
      type,
    ).getTypeName(context);
    return Semantics(
      identifier: 'voice-settings-usual-${type.name}',
      child: ListTile(
        leading: Icon(type.getIconData()),
        title: Text(label),
        subtitle: Text(_subtitle(s, type)),
        onTap: () => _pickUsual(type, label),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(s.voiceCommandSettingsTitle)),
      body: ListView(
        children: [
          Semantics(
            identifier: 'voice-settings-immediate',
            child: SwitchListTile(
              title: Text(s.voiceCommandImmediateLabel),
              subtitle: Text(s.voiceCommandImmediateSubtitle),
              value: _settings.immediateLog,
              onChanged: (value) async {
                await _settings.setImmediateLog(value);
                if (mounted) setState(() {});
              },
            ),
          ),
          ListTile(
            title: Text(
              s.voiceCommandUsualMealsHeader,
              style: Theme.of(context).textTheme.titleSmall,
            ),
          ),
          for (final type in IntakeTypeEntity.values) _usualTile(s, type),
        ],
      ),
    );
  }
}
