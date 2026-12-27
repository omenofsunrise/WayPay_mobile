import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:waypay_mobile/core/config/api_config.dart';
import 'package:waypay_mobile/core/di/dependency_injection.dart';
import 'package:waypay_mobile/core/notifications/push_notification_service.dart';

class TokenStorage {
  static const _accessKey = 'access_token';
  static const _refreshKey = 'refresh_token';
  static const _accessExpiryKey = 'access_token_expiry';
  static const _isAuthenticatedKey = 'is_authenticated';
  static const _pinCodeKey = 'pin_code';
  static const _privacyAcceptedKey = 'privacy_policy_accepted';

  static const Duration _defaultAccessTtl = Duration(minutes: 5);

  Future<void> saveTokens({
    required String accessToken,
    required String refreshToken,
    Duration? accessTtl,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final ttl = accessTtl ?? _defaultAccessTtl;
    await prefs.setString(_accessKey, accessToken);
    await prefs.setString(_refreshKey, refreshToken);
    await prefs.setString(
      _accessExpiryKey,
      DateTime.now().add(ttl).toIso8601String(),
    );
  }

  Future<String?> getAccessToken({
    Duration skew = const Duration(seconds: 30),
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final access = prefs.getString(_accessKey);
    final expiryStr = prefs.getString(_accessExpiryKey);
    if (access == null || expiryStr == null) {
      if (access != null) {
        return await _refreshAccessToken();
      }
      return null;
    }

    final expiry = DateTime.tryParse(expiryStr);
    final now = DateTime.now();

    if (expiry == null) {
      return await _refreshAccessToken();
    }

    if (now.isAfter(expiry.subtract(skew))) {
      return await _refreshAccessToken();
    }
    return access;
  }

  /// Быстрая локальная проверка для маршрутизации. Не обновляет токен по сети:
  /// это сделает Dio-перехватчик при первом API-запросе.
  Future<bool> hasStoredAccessToken() async {
    final prefs = await SharedPreferences.getInstance();
    return (prefs.getString(_accessKey) ?? '').isNotEmpty;
  }

  Future<String?> refreshNow() => _refreshAccessToken();

  Future<void> debugExpireAccessTokenNow() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _accessExpiryKey,
      DateTime.now().subtract(const Duration(seconds: 1)).toIso8601String(),
    );
  }

  Future<void> debugSetAccessTtl(Duration ttl) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _accessExpiryKey,
      DateTime.now().add(ttl).toIso8601String(),
    );
  }

  Future<void> setAuthenticated(bool isAuthenticated) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_isAuthenticatedKey, isAuthenticated);
  }

  Future<void> setPrivacyAccepted(bool accepted) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_privacyAcceptedKey, accepted);
  }

  Future<bool> isPrivacyAccepted() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_privacyAcceptedKey) ?? false;
  }

  Future<bool> isAuthenticated() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_isAuthenticatedKey) ?? false;
  }

  Future<void> savePinCode(String pinCode) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_pinCodeKey, pinCode);
  }

  Future<String?> getPinCode() async {
    final prefs = await SharedPreferences.getInstance();
    final pin = prefs.getString(_pinCodeKey);
    if (pin == null) {}
    return pin;
  }

  /// PIN привязан к конкретной серверной сессии (refresh token), а не только
  /// к устройству. После новой авторизации сервер создаёт новую сессию без
  /// PIN, поэтому старое локальное значение использовать нельзя.
  Future<void> clearPinCode() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_pinCodeKey);
  }

  Future<void> clearAll() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_accessKey);
    await prefs.remove(_refreshKey);
    await prefs.remove(_accessExpiryKey);
    await prefs.remove(_isAuthenticatedKey);
    await prefs.remove(_pinCodeKey);
    await prefs.remove(_privacyAcceptedKey);
  }

  Future<String?> _refreshAccessToken() async {
    final prefs = await SharedPreferences.getInstance();
    final refresh = prefs.getString(_refreshKey);
    final access = prefs.getString(_accessKey);
    final pin = prefs.getString(_pinCodeKey);

    if (refresh == null || access == null) {
      return null;
    }

    // Токен устройства сервер запоминает только при входе. Между входами он
    // успевает смениться — при переустановке, переносе на другой телефон,
    // иногда сам по себе, — и пуши уходят по старому адресу, в пустоту.
    // Прикладываем текущий к каждому обновлению: своего запроса это не
    // требует, а сервер получает шанс поправить запись.
    final deviceId = _currentDeviceToken();

    final body = <String, dynamic>{
      'accessToken': access,
      'refreshToken': refresh,
      if (pin != null) 'pinCode': pin,
      if (deviceId != null) 'deviceId': deviceId,
    };

    try {
      final resp = await http.post(
        Uri.parse('${ApiConfig.apiBaseUrl}/Auth/refresh'),
        headers: {'Content-Type': 'application/json', 'X-Environment': 'dev'},
        body: jsonEncode(body),
      );

      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body) as Map<String, dynamic>;
        final newAccess = data['accessToken'] as String?;
        final newRefresh = (data['refreshToken'] as String?) ?? refresh;

        if (newAccess != null) {
          await saveTokens(
            accessToken: newAccess,
            refreshToken: newRefresh,
            accessTtl: _defaultAccessTtl,
          );
          return newAccess;
        } else {
          return null;
        }
      } else {
        await clearAll();
        return null;
      }
    } catch (e) {
      await clearAll();
      return null;
    }
  }

  /// Токен устройства, если пуш-сервис успел его получить. Отсутствие токена
  /// не должно мешать обновлению сессии, поэтому любая ошибка гасится.
  static String? _currentDeviceToken() {
    try {
      if (!getIt.isRegistered<PushNotificationService>()) return null;
      return getIt<PushNotificationService>().token;
    } catch (_) {
      return null;
    }
  }
}
