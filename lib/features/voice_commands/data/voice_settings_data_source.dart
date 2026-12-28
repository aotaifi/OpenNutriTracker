import 'package:hive_ce_flutter/hive_flutter.dart';
import 'package:opennutritracker/core/data/dbo/intake_dbo.dart';
import 'package:opennutritracker/core/domain/entity/intake_entity.dart';
import 'package:opennutritracker/core/domain/entity/intake_type_entity.dart';
import 'package:opennutritracker/features/voice_commands/data/voice_settings_dbo.dart';

/// Voice command settings, one record per profile in a shared box.
class VoiceSettingsDataSource {
  final Box<VoiceSettingsDBO> _box;
  final String Function() _profileId;

  VoiceSettingsDataSource(this._box, this._profileId);

  VoiceSettingsDBO get _current =>
      _box.get(_profileId()) ??
      VoiceSettingsDBO(immediateLog: false, usualMeals: {});

  bool get immediateLog => _current.immediateLog;

  Future<void> setImmediateLog(bool value) => _box.put(
    _profileId(),
    VoiceSettingsDBO(immediateLog: value, usualMeals: _current.usualMeals),
  );

  /// The usual meal the user set for [type]; null when it is learned.
  List<IntakeEntity>? usualMeal(IntakeTypeEntity type) =>
      _current.usualMeals[type.name]?.map(IntakeEntity.fromIntakeDBO).toList();

  /// Sets the usual meal for [type]; null goes back to learning it.
  Future<void> setUsualMeal(
    IntakeTypeEntity type,
    List<IntakeEntity>? intakes,
  ) {
    final current = _current;
    final meals = Map.of(current.usualMeals);
    if (intakes == null) {
      meals.remove(type.name);
    } else {
      meals[type.name] = intakes.map(IntakeDBO.fromIntakeEntity).toList();
    }
    return _box.put(
      _profileId(),
      VoiceSettingsDBO(immediateLog: current.immediateLog, usualMeals: meals),
    );
  }
}
