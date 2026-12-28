import 'package:hive_ce_flutter/hive_flutter.dart';
import 'package:opennutritracker/core/data/dbo/intake_dbo.dart';

part 'voice_settings_dbo.g.dart';

/// One profile's voice command settings.
@HiveType(typeId: 30)
class VoiceSettingsDBO extends HiveObject {
  /// Log a recognized command without asking first.
  @HiveField(0)
  final bool immediateLog;

  /// The meal the user set as their usual one, by `IntakeTypeEntity.name`.
  /// A slot missing here is learned from the diary instead.
  @HiveField(1)
  final Map<String, List<IntakeDBO>> usualMeals;

  VoiceSettingsDBO({required this.immediateLog, required this.usualMeals});
}
