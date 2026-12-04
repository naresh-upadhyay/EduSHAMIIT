import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../services/api_service.dart';

/// Standard OpenStreetMap raster tile URL used across Admin and Academic apps.
const String kOsmTileUrlTemplate =
    'https://tile.openstreetmap.org/{z}/{x}/{y}.png';

class OsmCoord {
  final double lat;
  final double lng;

  const OsmCoord(this.lat, this.lng);
}

class OsmRouteOption {
  final List<OsmCoord> points;
  final double distanceKm;
  final int durationMins;
  final String summary;

  const OsmRouteOption({
    required this.points,
    required this.distanceKm,
    required this.durationMins,
    required this.summary,
  });
}

/// Shared OpenStreetMap / OSRM road-snapped polyline & routing helper.
class OsmRoutingHelper {
  OsmRoutingHelper._();

  static final Map<String, List<OsmCoord>> _polylineCache = {};

  static const List<String> _osrmHosts = [
    'https://router.project-osrm.org',
    'https://routing.openstreetmap.de/routed-car',
  ];

  /// Fetches an OSM road-snapped driving polyline across ordered [waypoints].
  /// Uses in-memory cache -> backend `/gis/route-geometry` (Redis cached) ->
  /// direct OSM OSRM mirrors, falling back to [waypoints] only if offline.
  static Future<List<OsmCoord>> fetchRoadPolyline(
    List<OsmCoord> waypoints, {
    String userAgent = 'EduSHAMIIT/1.0',
  }) async {
    final valid = waypoints
        .where((p) => p.lat != 0.0 && p.lng != 0.0)
        .toList();
    if (valid.length < 2) return valid;

    final coordsString = valid.map((c) => '${c.lng},${c.lat}').join(';');
    final cached = _polylineCache[coordsString];
    if (cached != null && cached.length > valid.length) {
      return cached;
    }

    // 1. Backend GIS proxy (Redis 24h cache + OSRM mirrors)
    try {
      final res = await ApiService().get(
        '/gis/route-geometry',
        query: {'waypoints': coordsString},
        useCache: true,
      );
      if (res['success'] == true && res['coordinates'] is List) {
        final rawCoords = res['coordinates'] as List;
        final pts = <OsmCoord>[];
        for (final item in rawCoords) {
          if (item is List && item.length >= 2) {
            final lng = (item[0] as num?)?.toDouble();
            final lat = (item[1] as num?)?.toDouble();
            if (lat != null && lng != null && lat != 0.0 && lng != 0.0) {
              pts.add(OsmCoord(lat, lng));
            }
          }
        }
        if (pts.length >= 2) {
          _polylineCache[coordsString] = pts;
          return pts;
        }
      }
    } catch (e) {
      debugPrint('[OSM Routing] Backend proxy notice: $e');
    }

    // 2. Direct OSRM OSM routing mirrors
    for (final host in _osrmHosts) {
      try {
        final uri = Uri.parse(
          '$host/route/v1/driving/$coordsString?overview=full&geometries=geojson',
        );
        final response = await http
            .get(uri, headers: {'User-Agent': userAgent})
            .timeout(const Duration(seconds: 8));
        if (response.statusCode == 200) {
          final data = jsonDecode(response.body);
          final routes = data['routes'] as List?;
          if (routes != null && routes.isNotEmpty) {
            final coords = routes[0]['geometry']?['coordinates'] as List?;
            if (coords != null && coords.isNotEmpty) {
              final pts = <OsmCoord>[];
              for (final c in coords) {
                if (c is List && c.length >= 2) {
                  final lng = (c[0] as num?)?.toDouble();
                  final lat = (c[1] as num?)?.toDouble();
                  if (lat != null && lng != null) {
                    pts.add(OsmCoord(lat, lng));
                  }
                }
              }
              if (pts.length >= 2) {
                _polylineCache[coordsString] = pts;
                return pts;
              }
            }
          }
        }
      } catch (e) {
        debugPrint('[OSM Routing] $host mirror notice: $e');
      }
    }

    if (cached != null && cached.isNotEmpty) {
      return cached;
    }
    return valid;
  }

  /// Fetches alternative OSRM OSM driving routes between [origin] and [destination].
  static Future<List<OsmRouteOption>> fetchAlternativeRoutes(
    OsmCoord origin,
    OsmCoord destination, {
    String userAgent = 'EduSHAMIIT/1.0',
  }) async {
    final coords = '${origin.lng},${origin.lat};${destination.lng},${destination.lat}';
    for (final host in _osrmHosts) {
      try {
        final uri = Uri.parse(
          '$host/route/v1/driving/$coords?overview=full&geometries=geojson&alternatives=true',
        );
        final res = await http
            .get(uri, headers: {'User-Agent': userAgent})
            .timeout(const Duration(seconds: 8));
        if (res.statusCode == 200) {
          final data = jsonDecode(res.body);
          final routes = data['routes'] as List? ?? [];
          if (routes.isNotEmpty) {
            final out = <OsmRouteOption>[];
            for (int i = 0; i < routes.length; i++) {
              final route = routes[i];
              final distMeters = (route['distance'] as num?)?.toDouble() ?? 0.0;
              final durSecs = (route['duration'] as num?)?.toDouble() ?? 0.0;
              final rawCoords = route['geometry']?['coordinates'] as List? ?? [];
              final pts = <OsmCoord>[];
              for (final c in rawCoords) {
                if (c is List && c.length >= 2) {
                  final lng = (c[0] as num?)?.toDouble();
                  final lat = (c[1] as num?)?.toDouble();
                  if (lat != null && lng != null) {
                    pts.add(OsmCoord(lat, lng));
                  }
                }
              }
              if (pts.length >= 2) {
                final legs = route['legs'];
                final summary = (legs is List && legs.isNotEmpty)
                    ? (legs[0]['summary']?.toString() ?? '')
                    : '';
                out.add(OsmRouteOption(
                  points: pts,
                  distanceKm: double.parse((distMeters / 1000.0).toStringAsFixed(1)),
                  durationMins: (durSecs / 60.0).round(),
                  summary: summary.isNotEmpty
                      ? summary
                      : (i == 0 ? 'Via Highway' : 'Via Local Corridor'),
                ));
              }
            }
            if (out.isNotEmpty) return out;
          }
        }
      } catch (e) {
        debugPrint('[OSM AltRouting] $host notice: $e');
      }
    }
    return const [];
  }
}
