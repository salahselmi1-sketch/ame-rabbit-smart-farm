import 'dart:convert';

import 'package:flutter/material.dart';

import 'repo.dart';
import 'security.dart';

/// Application-wide state: language, theme, active farm, signed-in user,
/// role-based permissions and enabled modules. Persisted in the settings table.
class AppState extends ChangeNotifier {
  Locale locale = const Locale('ar');
  ThemeMode themeMode = ThemeMode.system;
  int farmId = 1;
  String farmName = '';
  String currency = 'ILS';

  int? userId;
  String userName = '';
  String role = 'viewer'; // owner / manager / vet / worker / viewer
  bool loggedIn = false;
  Map<String, bool> modules = {};

  bool get isOwner => role == 'owner';
  bool get canManage => role == 'owner' || role == 'manager';
  bool get canEdit => role == 'owner' || role == 'manager' || role == 'worker' || role == 'vet';
  bool get canVet => role == 'owner' || role == 'vet';

  Future<void> load() async {
    final lang = await Repo.i.setting('language') ?? 'ar';
    locale = Locale(lang == 'en' ? 'en' : 'ar');
    final t = await Repo.i.setting('theme') ?? 'system';
    themeMode = t == 'dark' ? ThemeMode.dark : (t == 'light' ? ThemeMode.light : ThemeMode.system);
    farmId = int.tryParse(await Repo.i.setting('current_farm_id') ?? '') ?? farmId;
    var farm = await Repo.i.get('farms', farmId);
    if (farm == null) {
      final all = await Repo.i.query('farms', orderBy: 'id', limit: 1);
      if (all.isNotEmpty) {
        farm = all.first;
        farmId = farm['id'] as int;
      }
    }
    farmName = (farm?['name'] as String?) ?? '';
    currency = (farm?['currency'] as String?) ?? 'ILS';
    try {
      final m = jsonDecode(await Repo.i.setting('modules') ?? '{}') as Map;
      modules = m.map((k, v) => MapEntry(k.toString(), v == true));
    } catch (_) {
      modules = {};
    }
    notifyListeners();
  }

  Future<void> setLocale(String lang) async {
    locale = Locale(lang == 'en' ? 'en' : 'ar');
    await Repo.i.setSetting('language', locale.languageCode);
    notifyListeners();
  }

  Future<void> setTheme(ThemeMode m) async {
    themeMode = m;
    await Repo.i.setSetting('theme', m == ThemeMode.dark ? 'dark' : (m == ThemeMode.light ? 'light' : 'system'));
    notifyListeners();
  }

  Future<void> switchFarm(int id) async {
    await Repo.i.setSetting('current_farm_id', '$id');
    farmId = id;
    await load();
  }

  Future<void> setModule(String key, bool on) async {
    if (!isOwner) return;
    modules[key] = on;
    await Repo.i.setSetting('modules', jsonEncode(modules));
    notifyListeners();
  }

  Future<bool> hasOwner() async => await Repo.i.count('users', where: "role = 'owner' AND active = 1") > 0;

  Future<void> createOwner(String name, String pin, String farm, String cur) async {
    final now = DateTime.now().toIso8601String();
    final fid = await Repo.i.insert('farms', {'name': farm, 'currency': cur, 'created_at': now});
    final salt = Security.newSalt();
    final uid = await Repo.i.insert('users', {
      'name': name,
      'role': 'owner',
      'salt': salt,
      'pin_hash': Security.hashPin(pin, salt),
      'active': 1,
      'created_at': now,
    });
    await Repo.i.setSetting('current_farm_id', '$fid');
    farmId = fid;
    await load();
    _signIn(uid, name, 'owner');
  }

  Future<bool> login(int id, String pin) async {
    final u = await Repo.i.get('users', id);
    if (u == null || u['active'] != 1) return false;
    final salt = u['salt'] as String? ?? '';
    final hash = u['pin_hash'] as String? ?? '';
    if (!Security.verifyPin(pin, salt, hash)) return false;
    await load();
    _signIn(id, u['name'] as String? ?? '', u['role'] as String? ?? 'viewer');
    await Repo.i.insert('audit_log', {
      'ts': DateTime.now().toIso8601String(),
      'user': userName,
      'action': 'login',
      'table_name': 'users',
      'record_id': id,
    }, audit: false);
    return true;
  }

  void _signIn(int id, String name, String r) {
    userId = id;
    userName = name;
    role = r;
    loggedIn = true;
    Repo.i.currentUser = name;
    notifyListeners();
  }

  void logout() {
    loggedIn = false;
    userId = null;
    userName = '';
    role = 'viewer';
    Repo.i.currentUser = 'system';
    notifyListeners();
  }
}
