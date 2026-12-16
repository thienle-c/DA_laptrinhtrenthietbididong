import 'dart:async';

import 'package:flutter_map/flutter_map.dart';
import 'package:intl/intl.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../../thien/contracts/thien_integrations.dart';
import '../../thien/services/chat_websocket_client.dart';
import '../../thien/services/thien_api_config.dart';
import '../../../ui_preview/widgets/preview_widgets.dart' show StatusPill;
import '../controllers/group_locations_controller.dart';
import '../controllers/location_sharing_controller.dart';
import '../controllers/personal_map_controller.dart';
import '../models/group_member_location.dart';
import '../models/personal_location.dart';
import '../services/location_api_service.dart';
import '../services/pending_revoke_store.dart';
import '../services/personal_gps_service.dart';
import '../widgets/group_map_widgets.dart';
import '../widgets/location_sharing_panel.dart';
import '../widgets/member_location_sheet.dart';

/// Màn hình bản đồ OpenStreetMap: định vị GPS cá nhân, chia sẻ vị trí và theo dõi đoàn (Giai đoạn 1, 4 & 5).
class PersonalMapScreen extends StatefulWidget {
  const PersonalMapScreen({
    super.key,
    this.groupId,
    this.groupName,
    this.gpsService,
    this.tileProvider,
    this.autoLocateOnStart = true,
    this.isVisible = true,
    this.sharingController,
    this.groupLocationsController,
    this.apiConfig,
    this.authProvider,
    this.onSessionExpired,
  });

  static const String osmTileUrl =
      'https://tile.openstreetmap.org/{z}/{x}/{y}.png';
  static const String osmUserAgentPackageName = 'com.example.android_project1';
  static const LatLng defaultCenter = LatLng(10.8017, 106.7145);
  static const double defaultZoom = 15.0;
  static const double focusedZoom = 16.5;
  static const double minZoom = 3.0;
  static const double maxZoom = 19.0;

  final int? groupId;
  final String? groupName;
  final PersonalGpsService? gpsService;
  final TileProvider? tileProvider;
  final bool autoLocateOnStart;
  final bool isVisible;
  final LocationSharingController? sharingController;
  final GroupLocationsController? groupLocationsController;
  final ThienApiConfig? apiConfig;
  final AuthSessionProvider? authProvider;
  final VoidCallback? onSessionExpired;

  @override
  State<PersonalMapScreen> createState() => _PersonalMapScreenState();
}

class _PersonalMapScreenState extends State<PersonalMapScreen>
    with WidgetsBindingObserver {
  late final PersonalGpsService _gpsService;
  late final PersonalMapController _controller;
  late final MapController _mapController;
  LocationSharingController? _sharingController;
  GroupLocationsController? _groupLocationsController;
  HttpLocationApiService? _ownedApiService;
  ChatWebSocketClient? _ownedRealtimeTransport;
  SqlitePendingRevokeStore? _ownedRevokeStore;
  bool _ownsSharingController = false;
  bool _ownsGroupLocationsController = false;
  int _tileReloadVersion = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _gpsService = widget.gpsService ?? const GeolocatorPersonalGpsService();
    _controller = PersonalMapController(gpsService: _gpsService);
    _mapController = MapController();

    HttpLocationApiService? ensureOwnedApi() {
      if (_ownedApiService != null) return _ownedApiService;
      if (widget.apiConfig == null || widget.authProvider == null) return null;
      _ownedApiService = HttpLocationApiService(
        config: widget.apiConfig!,
        authProvider: widget.authProvider!,
      );
      return _ownedApiService;
    }

    if (widget.sharingController != null) {
      _sharingController = widget.sharingController;
    } else if (widget.apiConfig != null && widget.authProvider != null) {
      final api = ensureOwnedApi()!;
      _ownedRevokeStore = SqlitePendingRevokeStore();
      _sharingController = LocationSharingController(
        authProvider: widget.authProvider!,
        apiService: api,
        gpsService: _gpsService,
        pendingRevokeStore: _ownedRevokeStore,
        initialGroupId: widget.groupId,
        onSessionExpired: widget.onSessionExpired,
      );
      _ownsSharingController = true;
    }

    if (widget.groupLocationsController != null) {
      _groupLocationsController = widget.groupLocationsController;
    } else if (widget.apiConfig != null && widget.authProvider != null) {
      final api = ensureOwnedApi()!;
      if (widget.apiConfig!.wsUrl.trim().isNotEmpty) {
        _ownedRealtimeTransport = ChatWebSocketClient(
          wsUrl: widget.apiConfig!.wsUrl,
        );
      }
      _groupLocationsController = GroupLocationsController(
        authProvider: widget.authProvider!,
        apiService: api,
        realtimeTransport: _ownedRealtimeTransport,
        initialGroupId: widget.groupId,
        onSessionExpired: widget.onSessionExpired,
      );
      _ownsGroupLocationsController = true;
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (widget.autoLocateOnStart) {
        unawaited(_locateAndCenter());
      }
      if (_ownsSharingController && _sharingController != null) {
        unawaited(_sharingController!.initialize());
      }
      if (_groupLocationsController != null && widget.isVisible) {
        unawaited(_groupLocationsController!.startPolling());
      }
    });
  }

  @override
  void didUpdateWidget(covariant PersonalMapScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    final groupCtrl = _groupLocationsController;
    if (groupCtrl != null) {
      if (oldWidget.groupId != widget.groupId) {
        unawaited(groupCtrl.switchGroup(widget.groupId));
      }
      if (oldWidget.isVisible != widget.isVisible) {
        if (widget.isVisible) {
          unawaited(groupCtrl.onAppResumed());
        } else {
          groupCtrl.stopPolling();
        }
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final sharing = _sharingController;
    final groupCtrl = _groupLocationsController;
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.detached) {
      if (sharing != null && _ownsSharingController) {
        sharing.onAppPaused();
      }
      groupCtrl?.onAppPaused();
    } else if (state == AppLifecycleState.resumed) {
      if (sharing != null && _ownsSharingController) {
        unawaited(sharing.onAppResumed());
      }
      if (groupCtrl != null && widget.isVisible) {
        unawaited(groupCtrl.onAppResumed());
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _groupLocationsController?.stopPolling();
    if (_ownsGroupLocationsController) {
      _groupLocationsController?.dispose();
    }
    if (_ownedRealtimeTransport != null) {
      unawaited(_ownedRealtimeTransport!.dispose());
    }
    if (_ownsSharingController) {
      _sharingController?.dispose();
    }
    _ownedApiService?.close();
    if (_ownedRevokeStore != null) {
      unawaited(_ownedRevokeStore!.close());
    }
    _controller.dispose();
    _mapController.dispose();
    super.dispose();
  }

  Future<void> _locateAndCenter() async {
    final location = await _controller.fetchCurrentLocation();
    if (!mounted || location == null) return;
    _moveMap(location.latLng, PersonalMapScreen.focusedZoom);
  }

  Future<void> _centerOnCurrentLocation() async {
    final existing = _controller.currentLocation;
    if (existing != null) {
      _moveMap(existing.latLng, PersonalMapScreen.focusedZoom);
    }
    await _locateAndCenter();
  }

  void _moveMap(LatLng target, double zoom) {
    final clampedZoom = zoom.clamp(
      PersonalMapScreen.minZoom,
      PersonalMapScreen.maxZoom,
    );
    try {
      _mapController.move(target, clampedZoom);
    } catch (_) {
      // Bỏ qua nếu MapController chưa sẵn sàng gắn vào cây widget.
    }
  }

  void _zoomBy(double delta) {
    try {
      final camera = _mapController.camera;
      _moveMap(camera.center, camera.zoom + delta);
    } catch (_) {
      // Bỏ qua nếu MapController chưa sẵn sàng.
    }
  }

  void _retryTiles() {
    _controller.clearTileLoadError();
    setState(() {
      _tileReloadVersion++;
    });
  }

  Future<void> _handleOpenLocationSettings() async {
    final opened = await _controller.openLocationSettings();
    if (!mounted || opened) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Không thể mở Cài đặt vị trí trên thiết bị này.'),
      ),
    );
  }

  Future<void> _handleOpenAppSettings() async {
    final opened = await _controller.openAppSettings();
    if (!mounted || opened) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Không thể mở Cài đặt ứng dụng trên thiết bị này.'),
      ),
    );
  }

  Future<void> _handleManualRefresh() async {
    final futures = <Future<void>>[
      _locateAndCenter(),
      if (_groupLocationsController != null)
        _groupLocationsController!.refresh(),
    ];
    await Future.wait(futures);
  }

  void _focusOnLeader(GroupMemberLocation leader) {
    _moveMap(leader.latLng, PersonalMapScreen.focusedZoom);
  }

  void _fitAllValidLocations(
    PersonalLocation? personalLocation,
    List<GroupMemberLocation> remoteMembers,
  ) {
    final points = <LatLng>[
      if (personalLocation != null) personalLocation.latLng,
      for (final m in remoteMembers) m.latLng,
    ];
    if (points.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Chưa có vị trí hợp lệ nào để hiển thị trên bản đồ.'),
        ),
      );
      return;
    }
    if (points.length == 1) {
      _moveMap(points.first, PersonalMapScreen.focusedZoom);
      return;
    }
    try {
      final bounds = LatLngBounds.fromPoints(points);
      _mapController.fitCamera(
        CameraFit.bounds(
          bounds: bounds,
          padding: const EdgeInsets.all(56),
          maxZoom: PersonalMapScreen.focusedZoom,
        ),
      );
    } catch (_) {
      _moveMap(points.first, PersonalMapScreen.defaultZoom);
    }
  }

  void _openMemberSheet(GroupMemberLocation member) {
    final groupCtrl = _groupLocationsController;
    if (groupCtrl == null) return;
    showModalBottomSheet<void>(
      context: context,
      builder: (_) => MemberLocationSheet(
        controller: groupCtrl,
        userId: member.userId,
        initialMember: member,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final groupCtrl = _groupLocationsController;
    final isGroupMode = widget.groupId != null || groupCtrl != null;
    final listenables = <Listenable>[
      _controller,
      ?groupCtrl,
      ?_sharingController,
    ];

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(isGroupMode ? 'Bản đồ đoàn' : 'Bản đồ GPS cá nhân'),
            if (widget.groupName != null && widget.groupName!.trim().isNotEmpty)
              Text(
                widget.groupName!,
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: colorScheme.onSurfaceVariant),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: isGroupMode
                ? 'Làm mới vị trí đoàn & GPS'
                : 'Cập nhật vị trí GPS',
            onPressed:
                _controller.isLoading && (groupCtrl?.isRefreshing ?? false)
                ? null
                : _handleManualRefresh,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        child: ListenableBuilder(
          listenable: Listenable.merge(listenables),
          builder: (context, _) {
            final location = _controller.currentLocation;
            final selfUserId = groupCtrl?.currentUserId;
            // Ưu tiên marker GPS cá nhân cho bản thân, tuyệt đối không hiển thị trùng 2 marker bản thân.
            final remoteMembers = groupCtrl == null
                ? const <GroupMemberLocation>[]
                : (location != null
                      ? groupCtrl.remoteLocationsExcluding(selfUserId)
                      : groupCtrl.locations);
            final leader = groupCtrl?.leaderLocation;
            final showTopProgress =
                _controller.isLoading || (groupCtrl?.isLoading ?? false);

            final screenHeight = MediaQuery.sizeOf(context).height;
            final topMaxHeight = (screenHeight * 0.28).clamp(110.0, 240.0);
            final bottomMaxHeight = (screenHeight * 0.36).clamp(140.0, 320.0);

            return Column(
              children: [
                if (showTopProgress) const LinearProgressIndicator(),
                if (groupCtrl != null ||
                    _controller.hasTileError ||
                    _controller.hasLocationError)
                  ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: topMaxHeight),
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (groupCtrl != null)
                            GroupMapStatusBar(
                              controller: groupCtrl,
                              onManualRefresh: () =>
                                  unawaited(groupCtrl.refresh()),
                            ),
                          if (_controller.hasTileError)
                            _buildTileErrorBanner(context),
                          if (_controller.hasLocationError)
                            _buildLocationErrorBanner(context),
                        ],
                      ),
                    ),
                  ),
                Expanded(
                  child: Stack(
                    children: [
                      FlutterMap(
                        mapController: _mapController,
                        options: const MapOptions(
                          initialCenter: PersonalMapScreen.defaultCenter,
                          initialZoom: PersonalMapScreen.defaultZoom,
                          minZoom: PersonalMapScreen.minZoom,
                          maxZoom: PersonalMapScreen.maxZoom,
                          interactionOptions: InteractionOptions(
                            flags:
                                InteractiveFlag.all & ~InteractiveFlag.rotate,
                          ),
                        ),
                        children: [
                          TileLayer(
                            key: ValueKey(_tileReloadVersion),
                            urlTemplate: PersonalMapScreen.osmTileUrl,
                            userAgentPackageName:
                                PersonalMapScreen.osmUserAgentPackageName,
                            tileProvider: widget.tileProvider,
                            errorTileCallback: (tile, error, stackTrace) {
                              _controller.reportTileLoadError();
                            },
                          ),
                          if (location != null)
                            CircleLayer(
                              circles: [
                                CircleMarker(
                                  point: location.latLng,
                                  radius: location.accuracyMeters.clamp(5, 300),
                                  useRadiusInMeter: true,
                                  color: colorScheme.primary.withValues(
                                    alpha: 0.16,
                                  ),
                                  borderColor: colorScheme.primary.withValues(
                                    alpha: 0.45,
                                  ),
                                  borderStrokeWidth: 1.5,
                                ),
                              ],
                            ),
                          MarkerLayer(
                            markers: [
                              for (final member in remoteMembers)
                                Marker(
                                  key: ValueKey(
                                    'member_marker_${member.userId}',
                                  ),
                                  point: member.latLng,
                                  width: 112,
                                  height: 58,
                                  alignment: Alignment.topCenter,
                                  child: GroupMemberMarkerWidget(
                                    member: member,
                                    onTap: () => _openMemberSheet(member),
                                  ),
                                ),
                              if (location != null)
                                Marker(
                                  key: const ValueKey('personal_self_marker'),
                                  point: location.latLng,
                                  width: 48,
                                  height: 48,
                                  child: _PersonalLocationMarker(
                                    color: colorScheme.primary,
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ),
                      Positioned(
                        left: 12,
                        bottom: 12,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: colorScheme.surface.withValues(alpha: 0.9),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: colorScheme.outlineVariant.withValues(
                                alpha: 0.6,
                              ),
                            ),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                            child: Text(
                              '© OpenStreetMap contributors',
                              style: Theme.of(context).textTheme.labelSmall,
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        right: 12,
                        bottom: 16,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _MapControlButton(
                              tooltip: 'Phóng to bản đồ',
                              icon: Icons.add,
                              onPressed: () => _zoomBy(1),
                            ),
                            const SizedBox(height: 6),
                            _MapControlButton(
                              tooltip: 'Thu nhỏ bản đồ',
                              icon: Icons.remove,
                              onPressed: () => _zoomBy(-1),
                            ),
                            if (groupCtrl != null) ...[
                              const SizedBox(height: 8),
                              _MapControlButton(
                                tooltip: 'Hiển thị toàn bộ vị trí hợp lệ',
                                icon: Icons.fit_screen_rounded,
                                onPressed: () => _fitAllValidLocations(
                                  location,
                                  remoteMembers,
                                ),
                              ),
                              const SizedBox(height: 6),
                              _MapControlButton(
                                tooltip: leader != null
                                    ? 'Tìm trưởng đoàn (${leader.displayName})'
                                    : 'Trưởng đoàn chưa chia sẻ vị trí',
                                icon: Icons.flag_rounded,
                                iconColor: leader != null
                                    ? const Color(0xFFD97706)
                                    : null,
                                onPressed: leader != null
                                    ? () => _focusOnLeader(leader)
                                    : null,
                              ),
                            ],
                            const SizedBox(height: 10),
                            FloatingActionButton.small(
                              heroTag: 'personal_map_my_location',
                              tooltip: 'Về vị trí hiện tại',
                              onPressed: _controller.isLoading
                                  ? null
                                  : _centerOnCurrentLocation,
                              child: _controller.isLoading
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(Icons.my_location),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: bottomMaxHeight),
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (_sharingController case final sharing?)
                          LocationSharingPanel(
                            controller: sharing,
                            groupName: widget.groupName,
                          ),
                        _buildBottomStatusCard(context, location),
                      ],
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildTileErrorBanner(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Material(
      color: colorScheme.errorContainer,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          children: [
            Icon(
              Icons.wifi_off_outlined,
              color: colorScheme.onErrorContainer,
              size: 20,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Không thể tải mảnh bản đồ OpenStreetMap. Vui lòng kiểm tra kết nối Internet.',
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: colorScheme.onErrorContainer),
              ),
            ),
            TextButton(onPressed: _retryTiles, child: const Text('Thử lại')),
          ],
        ),
      ),
    );
  }

  Widget _buildLocationErrorBanner(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final errorType = _controller.errorType;
    return Container(
      width: double.infinity,
      color: colorScheme.surfaceContainerHighest,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                errorType == LocationErrorType.serviceDisabled
                    ? Icons.gps_off
                    : Icons.location_disabled_outlined,
                color: colorScheme.error,
                size: 20,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _controller.errorMessage ?? '',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (errorType == LocationErrorType.serviceDisabled)
                OutlinedButton.icon(
                  onPressed: _handleOpenLocationSettings,
                  icon: const Icon(Icons.settings_outlined, size: 18),
                  label: const Text('Mở cài đặt GPS'),
                ),
              if (errorType == LocationErrorType.permissionDeniedForever)
                OutlinedButton.icon(
                  onPressed: _handleOpenAppSettings,
                  icon: const Icon(Icons.app_settings_alt_outlined, size: 18),
                  label: const Text('Mở cài đặt ứng dụng'),
                ),
              FilledButton.tonalIcon(
                onPressed: _controller.isLoading ? null : _locateAndCenter,
                icon: const Icon(Icons.my_location, size: 18),
                label: Text(
                  errorType == LocationErrorType.permissionDenied
                      ? 'Cấp quyền lại'
                      : 'Thử lại',
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildBottomStatusCard(
    BuildContext context,
    PersonalLocation? location,
  ) {
    final colorScheme = Theme.of(context).colorScheme;
    final timeFormat = DateFormat('HH:mm:ss');

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: colorScheme.surface,
        border: Border(
          top: BorderSide(
            color: colorScheme.outlineVariant.withValues(alpha: 0.6),
          ),
        ),
      ),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (_controller.isLoading)
                const StatusPill('Đang lấy vị trí GPS...')
              else if (location != null)
                const StatusPill('Đã định vị GPS', color: Color(0xFF16A34A))
              else
                StatusPill('Chưa có vị trí', color: colorScheme.error),
              Text(
                _sharingController?.isServerSharingEnabled == true
                    ? 'Đang chia sẻ vị trí với đoàn'
                    : 'Chỉ hiển thị cục bộ trên thiết bị',
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: colorScheme.onSurfaceVariant),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (location != null)
            Wrap(
              spacing: 16,
              runSpacing: 4,
              children: [
                Text(
                  'Vĩ độ: ${location.latitude.toStringAsFixed(6)}',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
                Text(
                  'Kinh độ: ${location.longitude.toStringAsFixed(6)}',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
                Text(
                  'Độ chính xác: ±${location.accuracyMeters.toStringAsFixed(1)} m',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
                Text(
                  'Lúc: ${timeFormat.format(location.capturedAt.toLocal())}',
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(color: colorScheme.onSurfaceVariant),
                ),
              ],
            )
          else
            Text(
              _controller.isLoading
                  ? 'Đang kiểm tra GPS và quyền truy cập vị trí...'
                  : 'Nhấn nút định vị để lấy kinh độ, vĩ độ và độ chính xác GPS.',
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: colorScheme.onSurfaceVariant),
            ),
        ],
      ),
    );
  }
}

class _PersonalLocationMarker extends StatelessWidget {
  const _PersonalLocationMarker({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'Vị trí hiện tại của bạn',
      child: Center(
        child: Container(
          width: 24,
          height: 24,
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white, width: 3),
            boxShadow: const [
              BoxShadow(
                color: Color(0x55000000),
                blurRadius: 6,
                offset: Offset(0, 2),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MapControlButton extends StatelessWidget {
  const _MapControlButton({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
    this.iconColor,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback? onPressed;
  final Color? iconColor;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final enabled = onPressed != null;
    return Material(
      color: enabled
          ? colorScheme.surface
          : colorScheme.surfaceContainerHighest.withValues(alpha: 0.75),
      elevation: enabled ? 2 : 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: colorScheme.outlineVariant.withValues(alpha: 0.6),
        ),
      ),
      child: IconButton(
        tooltip: tooltip,
        onPressed: onPressed,
        icon: Icon(
          icon,
          color: enabled
              ? (iconColor ?? colorScheme.onSurface)
              : colorScheme.onSurface.withValues(alpha: 0.35),
        ),
      ),
    );
  }
}
