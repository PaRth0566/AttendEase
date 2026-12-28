import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// The SVKM portal credentials, held only on this device.
class PortalCredentials {
  const PortalCredentials(this.username, this.password);
  final String username;
  final String password;
}

/// Stores the SVKM id + password in the platform keystore (Android Keystore /
/// iOS Keychain), encrypted at rest. They never leave the device: the on-device
/// scraper reads them to sign in to the portal, and nothing is ever sent to a
/// AttendEase server. Disconnecting SAP Portal wipes them.
class PortalCredentialsStore {
  const PortalCredentialsStore();

  static const _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );
  static const _userKey = 'svkm_portal_username';
  static const _passKey = 'svkm_portal_password';

  Future<void> write(String username, String password) async {
    try {
      await _writeBoth(username, password);
    } on PlatformException catch (error) {
      // What is there was locked with a key the phone no longer has, and would
      // refuse every login saved over it. Start clean.
      debugPrint('Saved login could not be replaced: ${error.code}');
      await _storage.deleteAll();
      await _writeBoth(username, password);
    }
  }

  Future<void> _writeBoth(String username, String password) async {
    await _storage.write(key: _userKey, value: username);
    await _storage.write(key: _passKey, value: password);
  }

  /// The saved login, or null if there is none.
  ///
  /// Some phones lose the key it was locked with, after a change of screen lock
  /// or a system update. That is the same as having none: the student is asked
  /// to connect again, where it used to be an error on every screen that looked.
  Future<PortalCredentials?> read() async {
    final u = await _value(_userKey);
    final p = await _value(_passKey);
    if (u == null || p == null) return null;
    return PortalCredentials(u, p);
  }

  Future<bool> has() async => (await _value(_userKey)) != null;

  Future<String?> _value(String key) async {
    try {
      return await _storage.read(key: key);
    } on PlatformException catch (error) {
      debugPrint('Saved login could not be read: ${error.code}');
      return null;
    }
  }

  Future<void> delete() async {
    await _storage.delete(key: _userKey);
    await _storage.delete(key: _passKey);
  }

  /// Erases everything this app keeps in the keystore, not just the two keys
  /// above, so nothing added here later survives a sign-out. Used on logout.
  Future<void> wipe() => _storage.deleteAll();
}
