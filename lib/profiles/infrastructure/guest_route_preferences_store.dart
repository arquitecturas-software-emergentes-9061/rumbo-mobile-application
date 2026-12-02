import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../domain/route_preferences.dart';

class GuestRoutePreferencesStore {
  const GuestRoutePreferencesStore(this.storage);

  static const _key = 'rumbo.guest.route-preferences';
  final FlutterSecureStorage storage;

  Future<RoutePreferences> read() async {
    final raw = await storage.read(key: _key);
    if (raw == null) return const RoutePreferences();
    try {
      return RoutePreferences.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return const RoutePreferences();
    }
  }

  Future<RoutePreferences> save(RoutePreferences value) async {
    final data = {...value.toJson(), 'configured': true};
    await storage.write(key: _key, value: jsonEncode(data));
    return RoutePreferences.fromJson(data);
  }
}
