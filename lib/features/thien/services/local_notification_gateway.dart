import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

class ScheduleNotificationResult {
  const ScheduleNotificationResult({
    required this.success,
    required this.permissionDenied,
    this.errorMessage,
  });

  final bool success;
  final bool permissionDenied;
  final String? errorMessage;
}

/// Cổng thông báo cục bộ tách biệt khỏi Flutter plugin để kiểm thử được.
abstract class LocalNotificationGateway {
  Future<void> initialize({void Function(String? payload)? onNotificationTap});
  Future<String?> getLaunchNotificationPayload();
  Future<bool> hasOrRequestPermission();
  Future<ScheduleNotificationResult> scheduleDepartureReminder({
    required int notificationId,
    required String title,
    required String body,
    required DateTime scheduledAtUtc,
    String? payload,
  });
  Future<bool> showImmediateNotification({
    required int notificationId,
    required String title,
    required String body,
    String? payload,
  });
  Future<void> cancelReminder(int notificationId);
}

class FlutterLocalNotificationGateway implements LocalNotificationGateway {
  FlutterLocalNotificationGateway({FlutterLocalNotificationsPlugin? plugin})
    : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  static const String _channelId = 'cmp177_departure_reminders';
  static const String _channelName = 'Nhắc lịch khởi hành';
  static const String _channelDesc =
      'Nhắc trước giờ khởi hành theo lịch trình đoàn đã đồng bộ';

  final FlutterLocalNotificationsPlugin _plugin;
  bool _initialized = false;
  void Function(String? payload)? _onNotificationTap;

  @override
  Future<void> initialize({
    void Function(String? payload)? onNotificationTap,
  }) async {
    if (onNotificationTap != null) {
      _onNotificationTap = onNotificationTap;
    }
    if (_initialized) return;
    tz_data.initializeTimeZones();

    const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
    const darwinInit = DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
    );
    const settings = InitializationSettings(
      android: androidInit,
      iOS: darwinInit,
    );

    await _plugin.initialize(
      settings,
      onDidReceiveNotificationResponse: (NotificationResponse response) {
        _onNotificationTap?.call(response.payload);
      },
    );
    _initialized = true;
  }

  @override
  Future<String?> getLaunchNotificationPayload() async {
    await initialize();
    final details = await _plugin.getNotificationAppLaunchDetails();
    if (details != null && details.didNotificationLaunchApp) {
      return details.notificationResponse?.payload;
    }
    return null;
  }

  @override
  Future<bool> hasOrRequestPermission() async {
    await initialize();
    final androidImpl = _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    if (androidImpl != null) {
      final enabled = await androidImpl.areNotificationsEnabled();
      if (enabled == true) {
        return true;
      }
      final granted = await androidImpl.requestNotificationsPermission();
      return granted ?? false;
    }
    return true;
  }

  @override
  Future<ScheduleNotificationResult> scheduleDepartureReminder({
    required int notificationId,
    required String title,
    required String body,
    required DateTime scheduledAtUtc,
    String? payload,
  }) async {
    final granted = await hasOrRequestPermission();
    if (!granted) {
      return const ScheduleNotificationResult(
        success: false,
        permissionDenied: true,
        errorMessage: 'Chưa có quyền thông báo trên thiết bị. Bạn vẫn có thể xem giờ nhắc trong ứng dụng.',
      );
    }

    try {
      final scheduledTz = tz.TZDateTime.from(scheduledAtUtc.toUtc(), tz.UTC);
      const androidDetails = AndroidNotificationDetails(
        _channelId,
        _channelName,
        channelDescription: _channelDesc,
        importance: Importance.high,
        priority: Priority.high,
      );
      const details = NotificationDetails(android: androidDetails);

      await _plugin.zonedSchedule(
        notificationId,
        title,
        body,
        scheduledTz,
        details,
        payload: payload,
        // Dùng inexactAllowWhileIdle để không đòi quyền SCHEDULE_EXACT_ALARM nhạy cảm trên Android 12+
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        uiLocalNotificationDateInterpretation:
            UILocalNotificationDateInterpretation.absoluteTime,
      );

      return const ScheduleNotificationResult(
        success: true,
        permissionDenied: false,
      );
    } catch (e) {
      return ScheduleNotificationResult(
        success: false,
        permissionDenied: false,
        errorMessage: 'Không thể đăng ký thông báo cục bộ: $e',
      );
    }
  }

  @override
  Future<bool> showImmediateNotification({
    required int notificationId,
    required String title,
    required String body,
    String? payload,
  }) async {
    final granted = await hasOrRequestPermission();
    if (!granted) return false;

    const androidDetails = AndroidNotificationDetails(
      _channelId,
      _channelName,
      channelDescription: _channelDesc,
      importance: Importance.high,
      priority: Priority.high,
    );
    const details = NotificationDetails(android: androidDetails);
    await _plugin.show(notificationId, title, body, details, payload: payload);
    return true;
  }

  @override
  Future<void> cancelReminder(int notificationId) async {
    await initialize();
    await _plugin.cancel(notificationId);
  }
}
