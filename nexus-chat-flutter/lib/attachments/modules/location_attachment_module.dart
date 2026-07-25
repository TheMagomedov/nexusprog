import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../design_system/nexus_glass.dart';
import '../attachment_models.dart';
import '../attachment_module.dart';
import '../ui/attachment_module_widgets.dart';
import '../ui/nexus_attachment_map.dart';

@immutable
class ShareablePlace {
  const ShareablePlace({
    required this.id,
    required this.name,
    required this.latitude,
    required this.longitude,
    this.address,
    this.distanceMeters,
  });

  final String id;
  final String name;
  final double latitude;
  final double longitude;
  final String? address;
  final int? distanceMeters;

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'name': name,
    'latitude': latitude,
    'longitude': longitude,
    if (address != null) 'address': address,
    if (distanceMeters != null) 'distanceMeters': distanceMeters,
  };

  factory ShareablePlace.fromJson(Map<String, Object?> json) => ShareablePlace(
    id: json['id']?.toString() ?? '',
    name: json['name']?.toString() ?? '',
    latitude: (json['latitude'] as num?)?.toDouble() ?? 0,
    longitude: (json['longitude'] as num?)?.toDouble() ?? 0,
    address: json['address']?.toString(),
    distanceMeters: (json['distanceMeters'] as num?)?.toInt(),
  );
}

abstract interface class LocationAttachmentDelegate {
  Future<ShareablePlace?> currentLocation();
  Future<List<ShareablePlace>> nearbyPlaces();
  Future<List<ShareablePlace>> searchPlaces(String query);
}

class UnavailableLocationAttachmentDelegate
    implements LocationAttachmentDelegate {
  const UnavailableLocationAttachmentDelegate();

  @override
  Future<ShareablePlace?> currentLocation() async => null;

  @override
  Future<List<ShareablePlace>> nearbyPlaces() async => const <ShareablePlace>[];

  @override
  Future<List<ShareablePlace>> searchPlaces(String query) async =>
      const <ShareablePlace>[];
}

class LocationAttachmentModule extends AttachmentModuleController {
  LocationAttachmentModule({
    required super.dependencies,
    LocationAttachmentDelegate delegate =
        const UnavailableLocationAttachmentDelegate(),
  }) : _delegate = delegate,
       searchController = TextEditingController();

  final LocationAttachmentDelegate _delegate;
  final TextEditingController searchController;
  final List<ShareablePlace> _places = <ShareablePlace>[];
  Timer? _searchTimer;
  ShareablePlace? _selectedPlace;
  int? _liveDurationMinutes;
  AttachmentError? _error;
  late final String _preparedId = dependencies.createId();
  int _operationGeneration = 0;

  @override
  AttachmentCategory get category => AttachmentCategory.location;

  @override
  String get title => 'Location';

  @override
  IconData get icon => CupertinoIcons.location;

  List<ShareablePlace> get places => List<ShareablePlace>.unmodifiable(_places);
  ShareablePlace? get selectedPlace => _selectedPlace;
  int? get liveDurationMinutes => _liveDurationMinutes;
  AttachmentError? get error => _error;

  @override
  bool get canSend => _selectedPlace != null && !isLoading;

  @override
  List<PreparedAttachment> get preparedAttachments {
    final place = _selectedPlace;
    if (place == null) return const <PreparedAttachment>[];
    final isLive = _liveDurationMinutes != null;
    return <PreparedAttachment>[
      PreparedAttachment(
        id: _preparedId,
        category: category,
        preview: AttachmentPreview(
          kind: AttachmentPreviewKind.map,
          title: place.name,
          subtitle: place.address,
          data: <String, Object?>{
            'latitude': place.latitude,
            'longitude': place.longitude,
          },
        ),
        metadata: AttachmentMetadata(<String, Object?>{
          ...place.toJson(),
          if (isLive) 'liveDurationMinutes': _liveDurationMinutes,
        }),
        sendPayload: AttachmentSendPayload(
          type: isLive ? 'live_location' : 'location',
          data: <String, Object?>{
            'latitude': place.latitude,
            'longitude': place.longitude,
            'name': place.name,
            if (place.address != null) 'address': place.address,
            if (isLive) 'duration_minutes': _liveDurationMinutes,
          },
        ),
      ),
    ];
  }

  @override
  Future<void> load() async {
    if (_places.isNotEmpty || isLoading) return;
    final generation = ++_operationGeneration;
    setLoading(true);
    try {
      final places = await _delegate.nearbyPlaces();
      if (isDisposed || generation != _operationGeneration) return;
      _places
        ..clear()
        ..addAll(places);
    } catch (error) {
      if (isDisposed || generation != _operationGeneration) return;
      _error = AttachmentError(
        'nearby_places_failed',
        'Could not load nearby places',
        cause: error,
      );
    } finally {
      if (generation == _operationGeneration) setLoading(false);
    }
  }

  Future<void> selectCurrentLocation() async {
    if (isLoading) return;
    final generation = ++_operationGeneration;
    setLoading(true);
    _error = null;
    try {
      final status = await Permission.locationWhenInUse.request();
      if (isDisposed || generation != _operationGeneration) return;
      if (!status.isGranted && !status.isLimited) {
        _error = const AttachmentError(
          'location_permission_denied',
          'Location access is disabled. Open Settings to allow it.',
        );
        return;
      }
      final place = await _delegate.currentLocation();
      if (isDisposed || generation != _operationGeneration) return;
      if (place == null) {
        _error = const AttachmentError(
          'location_unavailable',
          'Current location is not available',
        );
        return;
      }
      selectPlace(place);
    } catch (error) {
      if (isDisposed || generation != _operationGeneration) return;
      _error = AttachmentError(
        'location_failed',
        'Could not determine current location',
        cause: error,
      );
    } finally {
      if (generation == _operationGeneration) setLoading(false);
    }
  }

  void updateSearch(String query) {
    _searchTimer?.cancel();
    final clean = query.trim();
    if (clean.isEmpty) {
      _operationGeneration += 1;
      setLoading(false);
      _places.clear();
      notifyModuleChanged();
      unawaited(load());
      return;
    }
    _searchTimer = Timer(const Duration(milliseconds: 300), () {
      unawaited(_performSearch(clean));
    });
  }

  Future<void> _performSearch(String query) async {
    final generation = ++_operationGeneration;
    setLoading(true);
    _error = null;
    try {
      final result = await _delegate.searchPlaces(query);
      if (isDisposed ||
          generation != _operationGeneration ||
          searchController.text.trim() != query) {
        return;
      }
      _places
        ..clear()
        ..addAll(result);
    } catch (error) {
      if (isDisposed || generation != _operationGeneration) return;
      _error = AttachmentError(
        'location_search_failed',
        'Could not search places',
        cause: error,
      );
    } finally {
      if (generation == _operationGeneration) setLoading(false);
    }
  }

  @override
  Future<void> suspend() async {
    _searchTimer?.cancel();
    _operationGeneration += 1;
    setLoading(false);
  }

  void selectPlace(ShareablePlace place) {
    _selectedPlace = place;
    notifyModuleChanged();
  }

  void setLiveDuration(int? minutes) {
    if (_liveDurationMinutes == minutes) return;
    _liveDurationMinutes = minutes;
    notifyModuleChanged();
  }

  @override
  Future<void> clearDraft() async {
    _searchTimer?.cancel();
    _operationGeneration += 1;
    setLoading(false);
    _selectedPlace = null;
    _liveDurationMinutes = null;
    searchController.clear();
    notifyModuleChanged();
  }

  @override
  Map<String, Object?> exportDraft() => <String, Object?>{
    if (_selectedPlace != null) 'selectedPlace': _selectedPlace!.toJson(),
    if (_liveDurationMinutes != null)
      'liveDurationMinutes': _liveDurationMinutes,
    if (searchController.text.trim().isNotEmpty)
      'query': searchController.text.trim(),
  };

  @override
  Future<void> restoreDraft(Map<String, Object?>? draft) async {
    final rawPlace = draft?['selectedPlace'];
    if (rawPlace is Map) {
      _selectedPlace = ShareablePlace.fromJson(
        rawPlace.map<String, Object?>(
          (key, value) => MapEntry(key.toString(), value),
        ),
      );
    }
    _liveDurationMinutes = (draft?['liveDurationMinutes'] as num?)?.toInt();
    searchController.text = draft?['query']?.toString() ?? '';
    notifyModuleChanged();
  }

  @override
  Widget buildView(
    BuildContext context,
    AttachmentModuleViewContext viewContext,
  ) {
    return LocationAttachmentModuleView(module: this, viewContext: viewContext);
  }

  @override
  void dispose() {
    _searchTimer?.cancel();
    _operationGeneration += 1;
    searchController.dispose();
    super.dispose();
  }
}

class LocationAttachmentModuleView extends StatelessWidget {
  const LocationAttachmentModuleView({
    super.key,
    required this.module,
    required this.viewContext,
  });

  final LocationAttachmentModule module;
  final AttachmentModuleViewContext viewContext;

  @override
  Widget build(BuildContext context) {
    final isRussian = viewContext.isRussian;
    return AnimatedBuilder(
      animation: module,
      builder: (context, _) {
        final selected = module.selectedPlace;
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(20),
                child: SizedBox(
                  height: 150,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      NexusAttachmentMap(
                        latitude: selected?.latitude,
                        longitude: selected?.longitude,
                        placeName: selected?.name,
                        isRussian: isRussian,
                      ),
                      Positioned(
                        right: 10,
                        top: 10,
                        child: NexusGlassIconButton(
                          icon: CupertinoIcons.location,
                          tooltip: isRussian
                              ? 'Текущая геопозиция'
                              : 'Current location',
                          onPressed: module.isLoading
                              ? null
                              : module.selectCurrentLocation,
                          size: 40,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: TextField(
                controller: module.searchController,
                onTap: viewContext.onRequestLargeDetent,
                onChanged: (value) {
                  viewContext.onSearchChanged(value.trim().isNotEmpty);
                  module.updateSearch(value);
                },
                style: const TextStyle(color: NexusGlassTokens.primaryText),
                decoration: InputDecoration(
                  hintText: isRussian ? 'Поиск места' : 'Search places',
                  hintStyle: const TextStyle(
                    color: NexusGlassTokens.secondaryText,
                  ),
                  prefixIcon: const Icon(CupertinoIcons.search),
                  suffixIcon: module.searchController.text.isEmpty
                      ? null
                      : IconButton(
                          onPressed: () {
                            module.searchController.clear();
                            module.updateSearch('');
                            viewContext.onSearchChanged(false);
                          },
                          icon: const Icon(CupertinoIcons.xmark_circle_fill),
                        ),
                  filled: true,
                  fillColor: NexusGlassTokens.groupedSurface,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(18),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),
            if (module.error case final error?)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 7, 16, 0),
                child: Text(
                  error.message,
                  style: const TextStyle(
                    color: NexusGlassTokens.destructive,
                    fontSize: 12,
                  ),
                ),
              ),
            if (selected != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
                child: AttachmentSourceAnchor(
                  attachmentId: module.preparedAttachments.first.id,
                  registry: viewContext.sourceGeometryRegistry,
                  child: AttachmentActionCard(
                    icon: CupertinoIcons.location_solid,
                    title: selected.name,
                    subtitle: selected.address,
                    onTap: () => viewContext.onPreview(
                      module.preparedAttachments.first.id,
                    ),
                    emphasized: true,
                    trailing: const Icon(
                      CupertinoIcons.checkmark_circle_fill,
                      color: NexusGlassTokens.success,
                    ),
                  ),
                ),
              ),
            if (selected != null)
              SizedBox(
                height: 44,
                child: ListView(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  scrollDirection: Axis.horizontal,
                  children: [
                    _LiveLocationChip(
                      label: isRussian ? 'Обычная' : 'Static',
                      selected: module.liveDurationMinutes == null,
                      onTap: () => module.setLiveDuration(null),
                    ),
                    for (final minutes in const <int>[15, 60, 480])
                      _LiveLocationChip(
                        label: minutes < 60
                            ? '$minutes min'
                            : '${minutes ~/ 60} h',
                        selected: module.liveDurationMinutes == minutes,
                        onTap: () => module.setLiveDuration(minutes),
                      ),
                  ],
                ),
              ),
            Expanded(
              child: module.isLoading && module.places.isEmpty
                  ? const Center(child: CircularProgressIndicator())
                  : module.places.isEmpty
                  ? AttachmentEmptyHint(
                      icon: CupertinoIcons.map,
                      title: isRussian ? 'Места не найдены' : 'No places yet',
                      message: isRussian
                          ? 'Приложение передаёт поиск и координаты через LocationAttachmentDelegate.'
                          : 'Search and coordinates are supplied by LocationAttachmentDelegate.',
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(14, 6, 14, 100),
                      itemCount: module.places.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 7),
                      itemBuilder: (context, index) {
                        final place = module.places[index];
                        return AttachmentActionCard(
                          icon: CupertinoIcons.placemark,
                          title: place.name,
                          subtitle: _placeSubtitle(place),
                          onTap: () => module.selectPlace(place),
                          trailing: selected?.id == place.id
                              ? const Icon(
                                  CupertinoIcons.checkmark_circle_fill,
                                  color: NexusGlassTokens.accent,
                                )
                              : null,
                        );
                      },
                    ),
            ),
          ],
        );
      },
    );
  }
}

class _LiveLocationChip extends StatelessWidget {
  const _LiveLocationChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 7, top: 7),
      child: ChoiceChip(
        label: Text(label),
        selected: selected,
        onSelected: (_) => onTap(),
      ),
    );
  }
}

String _placeSubtitle(ShareablePlace place) {
  final parts = <String>[];
  if (place.address?.isNotEmpty == true) parts.add(place.address!);
  if (place.distanceMeters != null) {
    final distance = place.distanceMeters! < 1000
        ? '${place.distanceMeters} m'
        : '${(place.distanceMeters! / 1000).toStringAsFixed(1)} km';
    parts.add(distance);
  }
  return parts.join(' · ');
}
