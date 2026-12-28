// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'voice_settings_dbo.dart';

// **************************************************************************
// TypeAdapterGenerator
// **************************************************************************

class VoiceSettingsDBOAdapter extends TypeAdapter<VoiceSettingsDBO> {
  @override
  final typeId = 30;

  @override
  VoiceSettingsDBO read(BinaryReader reader) {
    final numOfFields = reader.readByte();
    final fields = <int, dynamic>{
      for (int i = 0; i < numOfFields; i++) reader.readByte(): reader.read(),
    };
    return VoiceSettingsDBO(
      immediateLog: fields[0] as bool,
      usualMeals: (fields[1] as Map).map(
        (dynamic k, dynamic v) =>
            MapEntry(k as String, (v as List).cast<IntakeDBO>()),
      ),
    );
  }

  @override
  void write(BinaryWriter writer, VoiceSettingsDBO obj) {
    writer
      ..writeByte(2)
      ..writeByte(0)
      ..write(obj.immediateLog)
      ..writeByte(1)
      ..write(obj.usualMeals);
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is VoiceSettingsDBOAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}
