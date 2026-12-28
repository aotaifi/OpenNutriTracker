// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'store_product_dbo.dart';

// **************************************************************************
// TypeAdapterGenerator
// **************************************************************************

class StoreProductDBOAdapter extends TypeAdapter<StoreProductDBO> {
  @override
  final typeId = 24;

  @override
  StoreProductDBO read(BinaryReader reader) {
    final numOfFields = reader.readByte();
    final fields = <int, dynamic>{
      for (int i = 0; i < numOfFields; i++) reader.readByte(): reader.read(),
    };
    return StoreProductDBO(
      store: fields[0] as String,
      productId: fields[1] as String,
      name: fields[2] as String,
      brand: fields[3] as String?,
      sellingSizeText: fields[4] as String?,
      priceCents: (fields[5] as num?)?.toInt(),
      comparisonPriceText: fields[6] as String?,
      comparisonPriceCents: (fields[7] as num?)?.toInt(),
      availability: fields[8] as String,
      availableFrom: fields[9] as DateTime?,
      fetchedAt: fields[10] as DateTime,
    );
  }

  @override
  void write(BinaryWriter writer, StoreProductDBO obj) {
    writer
      ..writeByte(11)
      ..writeByte(0)
      ..write(obj.store)
      ..writeByte(1)
      ..write(obj.productId)
      ..writeByte(2)
      ..write(obj.name)
      ..writeByte(3)
      ..write(obj.brand)
      ..writeByte(4)
      ..write(obj.sellingSizeText)
      ..writeByte(5)
      ..write(obj.priceCents)
      ..writeByte(6)
      ..write(obj.comparisonPriceText)
      ..writeByte(7)
      ..write(obj.comparisonPriceCents)
      ..writeByte(8)
      ..write(obj.availability)
      ..writeByte(9)
      ..write(obj.availableFrom)
      ..writeByte(10)
      ..write(obj.fetchedAt);
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is StoreProductDBOAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}
