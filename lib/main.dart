import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_map/flutter_map.dart'; // Contains MapController
import 'package:latlong2/latlong.dart'; // Contains LatLngBounds
import 'package:geolocator/geolocator.dart';
import 'package:dio/dio.dart';
import 'package:pretty_dio_logger/pretty_dio_logger.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MaterialApp(debugShowCheckedModeBanner: false, home: MapWithRoute()));
}

class MapWithRoute extends StatefulWidget {
  const MapWithRoute({super.key});

  @override
  State<MapWithRoute> createState() => _MapWithRouteState();
}

class _MapWithRouteState extends State<MapWithRoute> {
  final MapController _mapController = MapController();
  final TextEditingController _fromController = TextEditingController();
  final TextEditingController _toController = TextEditingController();

  final FocusNode _fromFocus = FocusNode();
  final FocusNode _toFocus = FocusNode();

  final GlobalKey _fromKey = GlobalKey();
  final GlobalKey _toKey = GlobalKey();

  LatLng? _currentPosition;
  LatLng? _fromPosition;
  LatLng? _destination;
  List<LatLng> _routePoints = [];

  double? _routeDistanceKm;
  double? _routeDurationMin;

  List<Map<String, dynamic>> _fromSuggestions = [];
  List<Map<String, dynamic>> _toSuggestions = [];

  final String orsApiKey =
      'eyJvcmciOiI1YjNjZTM1OTc4NTExMTAwMDFjZjYyNDgiLCJpZCI6ImQyZDQ1N2RiOThkOTQzNTg5M2RkY2Y0YWQ5YjQ0ZTRlIiwiaCI6Im11cm11cjY0In0=';
  final String maptilerApiKey = "WJGg7xXkBCRWpINJxAjl";

  late Dio dio;

  Timer? _fromDebounce;
  Timer? _toDebounce;

  bool _isLoading = false; // ✅ loader flag

  @override
  void initState() {
    super.initState();
    _initDio();
    _determinePosition();

    _fromFocus.addListener(() => _clearSuggestionsOnFocusLoss(_fromFocus, true));
    _toFocus.addListener(() => _clearSuggestionsOnFocusLoss(_toFocus, false));
  }

  void _clearSuggestionsOnFocusLoss(FocusNode focusNode, bool isFromField) {
    if (!focusNode.hasFocus) {
      Future.delayed(const Duration(milliseconds: 150), () {
        if (mounted && !focusNode.hasFocus) {
          setState(() {
            if (isFromField) {
              _fromSuggestions = [];
            } else {
              _toSuggestions = [];
            }
          });
        }
      });
    }
  }

  @override
  void dispose() {
    _fromDebounce?.cancel();
    _toDebounce?.cancel();
    _fromController.dispose();
    _toController.dispose();
    _fromFocus.dispose();
    _toFocus.dispose();
    super.dispose();
  }

  void _initDio() {
    dio = Dio();
    dio.interceptors.add(
      PrettyDioLogger(requestHeader: true, requestBody: true, responseBody: true, responseHeader: false, compact: true),
    );
  }

  Future<void> _determinePosition() async {
    bool serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) {
      await Geolocator.openLocationSettings();
      return;
    }

    LocationPermission permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
      if (permission == LocationPermission.denied || permission == LocationPermission.deniedForever) return;
    }

    Position pos = await Geolocator.getCurrentPosition(desiredAccuracy: LocationAccuracy.bestForNavigation);

    setState(() {
      _currentPosition = LatLng(pos.latitude, pos.longitude);
      _fromController.text = "Current Location";
      _fromPosition = _currentPosition;
    });

    Future.delayed(const Duration(milliseconds: 300), () {
      if (mounted && _currentPosition != null) {
        _mapController.move(_currentPosition!, 13.0);
      }
    });
  }

  Future<List<Map<String, dynamic>>> getAddressSuggestions(String query) async {
    if (query.toLowerCase() == 'my location') return [];
    try {
      final response = await dio.get(
        'https://nominatim.openstreetmap.org/search',
        queryParameters: {'q': query, 'format': 'json', 'addressdetails': 1, 'limit': 15},
        options: Options(headers: {'User-Agent': 'flutter_map_route_app'}),
      );
      final data = response.data as List;
      return data.map((e) => e as Map<String, dynamic>).toList();
    } catch (e) {
      debugPrint("Error fetching suggestions: $e");
      return [];
    }
  }

  Future<List<LatLng>> getRoute(LatLng start, LatLng end) async {
    try {
      final response = await dio.get(
        'https://api.openrouteservice.org/v2/directions/driving-car',
        queryParameters: {
          'api_key': orsApiKey,
          'start': '${start.longitude},${start.latitude}',
          'end': '${end.longitude},${end.latitude}',
        },
      );

      final feature = response.data['features'][0];
      final coords = feature['geometry']['coordinates'] as List;

      final summary = feature['properties']['summary'];
      final distanceMeters = summary['distance'] as double;
      final durationSeconds = summary['duration'] as double;

      _routeDistanceKm = distanceMeters / 1000;
      _routeDurationMin = durationSeconds / 60;

      return coords.map((c) => LatLng(c[1] as double, c[0] as double)).toList();
    } catch (e) {
      debugPrint("Error fetching route: $e");
      return [];
    }
  }

  Future<void> _updateRoute() async {
    if (_fromPosition != null && _destination != null) {
      setState(() => _isLoading = true);

      final route = await getRoute(_fromPosition!, _destination!);

      setState(() {
        _routePoints = route;
        _isLoading = false;
      });

      if (_routePoints.isNotEmpty) {
        final allPoints = [_fromPosition!, _destination!, ..._routePoints];
        final bounds = LatLngBounds.fromPoints(allPoints);

        _mapController.fitCamera(
          CameraFit.bounds(bounds: bounds, padding: const EdgeInsets.fromLTRB(50, 200, 50, 100), minZoom: 5.0),
        );
      } else {
        LatLng center = LatLng(
          (_fromPosition!.latitude + _destination!.latitude) / 2,
          (_fromPosition!.longitude + _destination!.longitude) / 2,
        );
        _mapController.move(center, 10.0);
      }
    } else {
      setState(() => _routePoints = []);
    }
  }

  double _getWidgetTop(GlobalKey key) {
    final RenderBox? box = key.currentContext?.findRenderObject() as RenderBox?;
    if (box != null) {
      final pos = box.localToGlobal(Offset.zero);
      return pos.dy + box.size.height;
    }
    return 0;
  }

  Widget _buildSuggestionsList(List<Map<String, dynamic>> suggestions, GlobalKey key, bool isFromField) {
    if (!((isFromField ? _fromFocus : _toFocus).hasFocus && suggestions.isNotEmpty)) return const SizedBox.shrink();

    return Positioned(
      top: _getWidgetTop(key),
      left: 16,
      right: 16,
      child: Material(
        elevation: 4,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          constraints: const BoxConstraints(maxHeight: 200),
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12)),
          child: ListView.builder(
            padding: EdgeInsets.zero,
            shrinkWrap: true,
            itemCount: suggestions.length,
            itemBuilder: (context, index) {
              final item = suggestions[index];
              final displayName = item['display_name'] as String;

              return ListTile(
                title: Text(displayName, maxLines: 2, overflow: TextOverflow.ellipsis),
                onTap: () {
                  if (isFromField) {
                    _fromController.text = displayName;
                    _fromPosition = LatLng(double.parse(item['lat']), double.parse(item['lon']));
                    _fromSuggestions = [];
                  } else {
                    _toController.text = displayName;
                    _destination = LatLng(double.parse(item['lat']), double.parse(item['lon']));
                    _toSuggestions = [];
                  }
                  setState(() {});
                  (isFromField ? _fromFocus : _toFocus).unfocus();
                },
              );
            },
          ),
        ),
      ),
    );
  }

  void _showDirectionDetails() {
    if (_routePoints.isNotEmpty && _routeDistanceKm != null && _routeDurationMin != null) {
      showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        builder: (context) {
          return Container(
            height: MediaQuery.of(context).size.height * 0.4,
            padding: const EdgeInsets.all(20),
            decoration: const BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.vertical(top: Radius.circular(25)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 5,
                    margin: const EdgeInsets.only(bottom: 10),
                    decoration: BoxDecoration(color: Colors.grey[300], borderRadius: BorderRadius.circular(10)),
                  ),
                ),
                Text(
                  "Route Details",
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.bold),
                ),
                const Divider(),
                ListTile(
                  leading: const Icon(Icons.directions_car, color: Colors.blue),
                  title: const Text("Mode: Driving"),
                ),
                ListTile(
                  leading: const Icon(Icons.timeline, color: Colors.green),
                  title: Text("Distance: ${_routeDistanceKm!.toStringAsFixed(2)} km"),
                ),
                ListTile(
                  leading: const Icon(Icons.timer, color: Colors.orange),
                  title: Text("Estimated Time: ${_routeDurationMin!.toStringAsFixed(1)} minutes"),
                ),
                const Spacer(),
                ElevatedButton(
                  onPressed: () => Navigator.pop(context),
                  style: ElevatedButton.styleFrom(minimumSize: const Size(double.infinity, 45)),
                  child: const Text("Close"),
                ),
              ],
            ),
          );
        },
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final bool canGetDirections = _fromPosition != null && _destination != null;

    return Scaffold(
      body: Stack(
        children: [
          FlutterMap(
            mapController: _mapController,
            options: MapOptions(initialCenter: _currentPosition ?? LatLng(28.6139, 77.2090), initialZoom: 13.0),
            children: [
              TileLayer(
                urlTemplate: "https://api.maptiler.com/maps/streets/{z}/{x}/{y}.png?key=$maptilerApiKey",
                userAgentPackageName: "com.example.flutter_map_route_app",
              ),
              if (_routePoints.isNotEmpty)
                PolylineLayer(
                  polylines: [
                    Polyline(
                      points: _routePoints,
                      color: Colors.blue.shade700,
                      strokeWidth: 5.0,
                      borderStrokeWidth: 1.0,
                      borderColor: Colors.blue.shade900,
                    ),
                  ],
                ),
              MarkerLayer(
                markers: [
                  if (_fromPosition != null)
                    Marker(
                      point: _fromPosition!,
                      width: 60,
                      height: 60,
                      child: const Icon(Icons.my_location, color: Colors.green, size: 35),
                    ),
                  if (_destination != null)
                    Marker(
                      point: _destination!,
                      width: 60,
                      height: 60,
                      child: const Icon(Icons.location_pin, color: Colors.red, size: 40),
                    ),
                ],
              ),
            ],
          ),

          // Top address fields
          SafeArea(
            child: Container(
              margin: const EdgeInsets.all(16),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.95),
                borderRadius: BorderRadius.circular(16),
                boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 8, offset: Offset(0, 2))],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    key: _fromKey,
                    child: TextField(
                      focusNode: _fromFocus,
                      controller: _fromController,
                      decoration: InputDecoration(
                        hintText: "From",
                        prefixIcon: const Icon(Icons.my_location),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                      onChanged: (value) async {
                        if (_fromDebounce?.isActive ?? false) _fromDebounce!.cancel();
                        _fromDebounce = Timer(const Duration(milliseconds: 400), () async {
                          if (value.isNotEmpty && value.toLowerCase() != 'my location') {
                            _fromSuggestions = await getAddressSuggestions(value);
                          } else {
                            _fromSuggestions = [];
                          }
                          if (mounted) setState(() {});
                        });

                        if (value.toLowerCase() == 'my location' && _currentPosition != null) {
                          _fromPosition = _currentPosition;
                          setState(() {});
                        } else if (value.isEmpty) {
                          _fromPosition = null;
                          setState(() {});
                        }
                      },
                    ),
                  ),
                  const SizedBox(height: 10),
                  Container(
                    key: _toKey,
                    child: TextField(
                      focusNode: _toFocus,
                      controller: _toController,
                      decoration: InputDecoration(
                        hintText: "To",
                        prefixIcon: const Icon(Icons.location_pin),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                      onChanged: (value) async {
                        if (_toDebounce?.isActive ?? false) _toDebounce!.cancel();
                        _toDebounce = Timer(const Duration(milliseconds: 400), () async {
                          if (value.isNotEmpty) {
                            _toSuggestions = await getAddressSuggestions(value);
                          } else {
                            _toSuggestions = [];
                          }
                          if (mounted) setState(() {});
                        });
                        if (value.isEmpty) {
                          _destination = null;
                          setState(() {});
                        }
                      },
                    ),
                  ),
                  if (canGetDirections)
                    Padding(
                      padding: const EdgeInsets.only(top: 12.0),
                      child: ElevatedButton.icon(
                        onPressed: _isLoading
                            ? null
                            : () async {
                                setState(() => _isLoading = true);
                                await _updateRoute();
                                setState(() => _isLoading = false);
                                _showDirectionDetails();
                              },
                        icon: const Icon(Icons.alt_route),
                        label: _isLoading
                            ? const CupertinoActivityIndicator(color: Colors.white)
                            : const Text("Get Directions"),
                        style: ElevatedButton.styleFrom(minimumSize: const Size(double.infinity, 45)),
                      ),
                    ),
                ],
              ),
            ),
          ),

          // Loader overlay ✅ (non-blocking)
          if (_isLoading)
            Container(
              color: Colors.black45,
              child: const Center(child: CupertinoActivityIndicator(radius: 18)),
            ),

          _buildSuggestionsList(_fromSuggestions, _fromKey, true),
          _buildSuggestionsList(_toSuggestions, _toKey, false),
        ],
      ),

      floatingActionButton: FloatingActionButton.extended(
        onPressed: () {
          if (_currentPosition != null) {
            _mapController.move(_currentPosition!, 13.0);
          }
        },
        label: const Text("Recenter"),
        icon: const Icon(Icons.gps_fixed),
      ),
    );
  }
}
