// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'cooked_recipe_log_dbo.dart';

// **************************************************************************
// TypeAdapterGenerator
// **************************************************************************

class CookedRecipeLogDBOAdapter extends TypeAdapter<CookedRecipeLogDBO> {
  @override
  final typeId = 25;

  @override
  CookedRecipeLogDBO read(BinaryReader reader) {
    final numOfFields = reader.readByte();
    final fields = <int, dynamic>{
      for (int i = 0; i < numOfFields; i++) reader.readByte(): reader.read(),
    };
    return CookedRecipeLogDBO(
      id: fields[0] as String,
      recipeId: fields[1] as String,
      recipeName: fields[2] as String,
      profileId: fields[3] as String,
      cookedAt: fields[4] as DateTime,
      portions: (fields[5] as num).toInt(),
      totalCostCents: (fields[6] as num?)?.toInt(),
      knownCostCents: (fields[7] as num).toInt(),
      costComplete: fields[8] as bool,
      pricesFetchedAt: fields[9] as DateTime?,
    );
  }

  @override
  void write(BinaryWriter writer, CookedRecipeLogDBO obj) {
    writer
      ..writeByte(10)
      ..writeByte(0)
      ..write(obj.id)
      ..writeByte(1)
      ..write(obj.recipeId)
      ..writeByte(2)
      ..write(obj.recipeName)
      ..writeByte(3)
      ..write(obj.profileId)
      ..writeByte(4)
      ..write(obj.cookedAt)
      ..writeByte(5)
      ..write(obj.portions)
      ..writeByte(6)
      ..write(obj.totalCostCents)
      ..writeByte(7)
      ..write(obj.knownCostCents)
      ..writeByte(8)
      ..write(obj.costComplete)
      ..writeByte(9)
      ..write(obj.pricesFetchedAt);
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CookedRecipeLogDBOAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}
