import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Secure storage in memory, for tests.
class MemorySecureStorage implements FlutterSecureStorage {
  final values = <String, String>{};

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final key = invocation.namedArguments[#key] as String;
    if (invocation.memberName == #write) {
      values[key] = invocation.namedArguments[#value] as String;
      return Future<void>.value();
    }
    return Future<String?>.value(values[key]);
  }
}
