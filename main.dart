// Réveil Arrêt — alarme qui sonne quand on approche d'une destination.
// Fonctionne écran éteint grâce au service de premier plan de geolocator.

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

final FlutterLocalNotificationsPlugin notifs = FlutterLocalNotificationsPlugin();
const int alarmId = 1;
// Couleurs reprises de la maquette Canva « Maquette mobile Réveil Arrêt »
const Color night = Color(0xFF120A2A);
const Color card = Color(0xFF1D1440);
const Color card2 = Color(0xFF271B52);
const Color line = Color(0xFF3A2B6E);
const Color ink = Color(0xFFF3EFFF);
const Color muted = Color(0xFFA99FD0);
const Color mint = Color(0xFF2FE3C0);
const Color lav = Color(0xFFB79CFF);
const Color lav2 = Color(0xFF8F6CF5);
const Color gold = Color(0xFFFFD23F);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await notifs.initialize(
    const InitializationSettings(
      android: AndroidInitializationSettings('@mipmap/ic_launcher'),
    ),
  );
  runApp(const ReveilArretApp());
}

class ReveilArretApp extends StatelessWidget {
  const ReveilArretApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Réveil Arrêt',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        scaffoldBackgroundColor: night,
        colorScheme: ColorScheme.fromSeed(
            seedColor: lav, brightness: Brightness.dark, surface: night, primary: mint),
        textTheme: GoogleFonts.nunitoTextTheme(ThemeData.dark().textTheme)
            .apply(bodyColor: ink, displayColor: ink),
        sliderTheme: const SliderThemeData(
            activeTrackColor: mint, thumbColor: mint, inactiveTrackColor: line),
      ),
      home: const HomePage(),
    );
  }
}

/// Un lieu enregistré par l'utilisateur.
class Place {
  final String name;
  final double lat, lng, radius;
  Place(this.name, this.lat, this.lng, this.radius);

  Map<String, dynamic> toJson() =>
      {'name': name, 'lat': lat, 'lng': lng, 'r': radius};
  factory Place.fromJson(Map<String, dynamic> j) => Place(
      j['name'] as String,
      (j['lat'] as num).toDouble(),
      (j['lng'] as num).toDouble(),
      (j['r'] as num).toDouble());
}

String fmt(double m) => m >= 1000
    ? '${(m / 1000).toStringAsFixed(1).replaceAll('.', ',')} km'
    : '${m.round()} m';

class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final mapController = MapController();
  final searchCtrl = TextEditingController();

  LatLng? dest;
  String destName = '';
  double radius = 500;
  LatLng? me;
  double? distance;
  bool fired = false;
  StreamSubscription<Position>? sub;
  List<Place> saved = [];
  List<Place> recents = [];
  bool preAlertOn = true; // petite alerte 1 km avant l'alarme
  bool preFired = false;
  bool follow = true; // la carte suit ta position
  double? startDist, speedMs;
  Position? lastPos;
  List<LatLng> trail = [];

  double get preDist => radius + 1000;

  bool get tracking => sub != null;

  @override
  void initState() {
    super.initState();
    _loadSaved();
  }

  @override
  void dispose() {
    sub?.cancel();
    searchCtrl.dispose();
    super.dispose();
  }

  void snack(String msg) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));

  void setDest(LatLng p, [String? name]) {
    setState(() {
      dest = p;
      destName = name ??
          '${p.latitude.toStringAsFixed(4)}, ${p.longitude.toStringAsFixed(4)}';
      fired = false;
    });
  }

  // ---------- Recherche d'adresse (OpenStreetMap Nominatim) ----------
  Future<void> search() async {
    final q = searchCtrl.text.trim();
    if (q.isEmpty) return;
    FocusScope.of(context).unfocus();
    try {
      final uri = Uri.https('nominatim.openstreetmap.org', '/search',
          {'q': q, 'format': 'json', 'limit': '1', 'accept-language': 'fr'});
      final res =
          await http.get(uri, headers: {'User-Agent': 'ReveilArret/1.0'});
      final data = jsonDecode(res.body) as List;
      if (data.isEmpty) {
        snack('Lieu introuvable. Touche la carte à la place.');
        return;
      }
      final p = LatLng(double.parse(data[0]['lat'] as String),
          double.parse(data[0]['lon'] as String));
      setDest(p, q);
      mapController.move(p, 15);
    } catch (_) {
      snack('Recherche impossible (pas de réseau ?)');
    }
  }

  // ---------- Lieux enregistrés ----------
  Future<void> _loadSaved() async {
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList('lieux') ?? [];
    final rec = prefs.getStringList('recents') ?? [];
    setState(() {
      saved = list
          .map((s) => Place.fromJson(jsonDecode(s) as Map<String, dynamic>))
          .toList();
      recents = rec
          .map((s) => Place.fromJson(jsonDecode(s) as Map<String, dynamic>))
          .toList();
      preAlertOn = prefs.getBool('preAlerte') ?? true;
      radius = prefs.getDouble('rayon') ?? 500;
    });
  }

  Future<void> _addRecent() async {
    recents.removeWhere((p) => p.name == destName);
    recents.insert(0, Place(destName, dest!.latitude, dest!.longitude, radius));
    if (recents.length > 5) recents = recents.sublist(0, 5);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
        'recents', recents.map((p) => jsonEncode(p.toJson())).toList());
    await prefs.setDouble('rayon', radius);
  }

  void _pick(Place p) {
    final pt = LatLng(p.lat, p.lng);
    setState(() => radius = p.radius);
    setDest(pt, p.name);
    mapController.move(pt, 15);
  }

  static String iconFor(String n) {
    final l = n.toLowerCase();
    if (l.contains('maison') || l.contains('home')) return '🏠';
    if (l.contains('travail') || l.contains('bureau')) return '💼';
    if (l.contains('gare') || l.contains('bus') || l.contains('tram') ||
        l.contains('arrêt')) return '🚉';
    return '★';
  }

  Future<void> _storeSaved() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
        'lieux', saved.map((p) => jsonEncode(p.toJson())).toList());
  }

  Future<void> savePlace() async {
    if (dest == null) {
      snack("Choisis d'abord une destination.");
      return;
    }
    final ctrl = TextEditingController(text: destName);
    final name = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Nom du lieu'),
        content: TextField(controller: ctrl, autofocus: true),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c), child: const Text('Annuler')),
          FilledButton(
              onPressed: () => Navigator.pop(c, ctrl.text.trim()),
              child: const Text('Enregistrer')),
        ],
      ),
    );
    if (name == null || name.isEmpty) return;
    setState(() {
      saved.removeWhere((p) => p.name == name);
      saved.add(Place(name, dest!.latitude, dest!.longitude, radius));
      destName = name;
    });
    _storeSaved();
  }

  // ---------- Permissions ----------
  Future<bool> ensurePermissions() async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      snack('Active la localisation (GPS) du téléphone.');
      await Geolocator.openLocationSettings();
      return false;
    }
    var perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied) {
      perm = await Geolocator.requestPermission();
    }
    if (perm == LocationPermission.denied ||
        perm == LocationPermission.deniedForever) {
      snack("Sans accès à la position, l'alarme ne peut pas marcher.");
      if (perm == LocationPermission.deniedForever) {
        await Geolocator.openAppSettings();
      }
      return false;
    }
    await notifs
        .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>()
        ?.requestNotificationsPermission();
    return true;
  }

  // ---------- Suivi GPS ----------
  Future<void> start() async {
    if (dest == null) {
      snack("Choisis d'abord une destination sur la carte.");
      return;
    }
    if (!await ensurePermissions()) return;

    final settings = AndroidSettings(
      accuracy: LocationAccuracy.high,
      distanceFilter: 10, // nouvelle position tous les 10 m
      intervalDuration: const Duration(seconds: 5),
      // Notification permanente = le suivi continue écran éteint
      foregroundNotificationConfig: const ForegroundNotificationConfig(
        notificationTitle: 'Réveil Arrêt est actif',
        notificationText: 'Je surveille ton trajet, tu peux dormir.',
        enableWakeLock: true,
      ),
    );

    setState(() {
      fired = false;
      preFired = false;
      follow = true;
      startDist = null;
      speedMs = null;
      lastPos = null;
      trail = [];
    });
    _addRecent();
    sub = Geolocator.getPositionStream(locationSettings: settings).listen(
      onPosition,
      onError: (_) => snack('Signal GPS perdu…'),
    );
    setState(() {});
  }

  void onPosition(Position p) {
    final here = LatLng(p.latitude, p.longitude);
    final d = Geolocator.distanceBetween(
        p.latitude, p.longitude, dest!.latitude, dest!.longitude);
    // Vitesse : celle du GPS, sinon calculée ; lissée et sans les sauts GPS
    double? v = p.speed >= 0 ? p.speed : null;
    if (v == null && lastPos != null) {
      final dt = p.timestamp.difference(lastPos!.timestamp).inMilliseconds / 1000;
      if (dt > 2) {
        v = Geolocator.distanceBetween(lastPos!.latitude, lastPos!.longitude,
                p.latitude, p.longitude) / dt;
      }
    }
    lastPos = p;
    setState(() {
      me = here;
      distance = d;
      startDist ??= d;
      trail = [...trail, here];
      if (v != null && v < 70) {
        speedMs = speedMs == null ? v : speedMs! * 0.6 + v * 0.4;
      }
    });
    if (follow) _fit();
    if (!fired && d <= radius) {
      fired = true;
      fireAlarm(d);
    } else if (!preFired && preAlertOn && d <= preDist) {
      preFired = true;
      preAlert();
    }
  }

  void _fit() {
    if (me == null || dest == null) return;
    mapController.fitCamera(CameraFit.bounds(
      bounds: LatLngBounds(me!, dest!),
      padding: const EdgeInsets.all(50),
      maxZoom: 16,
    ));
  }

  // Pré-alerte : notification courte avec vibration, 1 km avant l'alarme
  Future<void> preAlert() async {
    setState(() {});
    await notifs.show(
      2,
      'Tu approches',
      'Prépare tes affaires, $destName arrive bientôt.',
      NotificationDetails(
        android: AndroidNotificationDetails(
          'pre_alerte',
          'Pré-alerte',
          channelDescription: "Prévient 1 km avant l'alarme",
          importance: Importance.high,
          priority: Priority.high,
          enableVibration: true,
          vibrationPattern: Int64List.fromList([0, 300, 150, 300]),
        ),
      ),
    );
  }

  /// Texte « dans X min · HH:MM »
  String get etaText {
    if (speedMs == null || distance == null) return '—';
    if (speedMs! <= 1) return "à l'arrêt";
    final min = (distance! - radius).clamp(0, double.infinity) / speedMs! / 60;
    final t = DateTime.now().add(Duration(seconds: (min * 60).round()));
    final hh = t.hour.toString().padLeft(2, '0');
    final mm = t.minute.toString().padLeft(2, '0');
    return '${min < 1 ? '< 1' : min.round()} min · $hh:$mm';
  }

  double get progress {
    if (startDist == null || distance == null || startDist! <= radius) return 0;
    return ((startDist! - distance!) / (startDist! - radius)).clamp(0.0, 1.0);
  }

  Future<void> stop() async {
    await notifs.cancel(2);
    await sub?.cancel();
    setState(() => sub = null);
  }

  // ---------- Alarme ----------
  Future<void> fireAlarm(double d) async {
    final android = AndroidNotificationDetails(
      'alarme_arrivee',
      "Alarme d'arrivée",
      channelDescription: 'Sonne quand tu approches de ta destination',
      importance: Importance.max,
      priority: Priority.max,
      category: AndroidNotificationCategory.alarm,
      fullScreenIntent: true,
      audioAttributesUsage: AudioAttributesUsage.alarm, // passe même en mode silencieux "notifications"
      sound: const UriAndroidNotificationSound(
          'content://settings/system/alarm_alert'), // sonnerie de réveil du téléphone
      playSound: true,
      enableVibration: true,
      vibrationPattern: Int64List.fromList([0, 1000, 500, 1000, 500, 1000]),
      additionalFlags: Int32List.fromList([4]), // FLAG_INSISTENT : le son boucle
      ongoing: true,
      autoCancel: false,
      actions: const [
        AndroidNotificationAction('stop', "J'suis réveillé",
            cancelNotification: true, showsUserInterface: true),
      ],
    );
    await notifs.show(alarmId, 'Tu arrives !',
        'Plus que ${fmt(d)} avant $destName', NotificationDetails(android: android));

    if (!mounted) return;
    await Navigator.of(context).push(MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (_) => AlarmPage(place: destName, radius: radius),
    ));
    await notifs.cancel(alarmId);
    await stop();
  }

  // ---------- Interface ----------
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(
          gradient: RadialGradient(
            center: Alignment(0.8, -1),
            radius: 1.3,
            colors: [Color(0xFF2A1863), night],
          ),
        ),
        child: SafeArea(
          child: Column(children: [
            _header(),
            Expanded(child: _map()),
            ConstrainedBox(
              constraints: BoxConstraints(
                  maxHeight: MediaQuery.of(context).size.height * 0.55),
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(12, 14, 12, 16),
                child: tracking ? _trackView() : _setupView(),
              ),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _header() => Padding(
        padding: const EdgeInsets.fromLTRB(18, 10, 18, 10),
        child: Row(children: [
          const Icon(Icons.nightlight_round, color: gold, size: 30),
          const SizedBox(width: 10),
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text.rich(TextSpan(children: [
              const TextSpan(text: 'Réveil '),
              TextSpan(text: 'Arrêt', style: TextStyle(color: mint)),
            ]),
                style: GoogleFonts.nunito(
                    fontSize: 24, fontWeight: FontWeight.w900, color: ink)),
            const Text("L'alarme qui veille sur ton trajet",
                style: TextStyle(fontSize: 12, color: lav)),
          ]),
        ]),
      );

  Widget _map() => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(24),
          child: Stack(children: [
            FlutterMap(
              mapController: mapController,
              options: MapOptions(
                initialCenter: const LatLng(34.0209, -6.8416), // Rabat
                initialZoom: 13,
                backgroundColor: const Color(0xFF1A1236),
                onPositionChanged: (camera, hasGesture) {
                  if (hasGesture && tracking) follow = false;
                },
                onTap: (_, p) {
                  if (!tracking) setDest(p);
                },
              ),
              children: [
                // Carte sombre (style nuit, comme la maquette)
                TileLayer(
                  urlTemplate:
                      'https://{s}.basemaps.cartocdn.com/dark_all/{z}/{x}/{y}{r}.png',
                  subdomains: const ['a', 'b', 'c', 'd'],
                  retinaMode: RetinaMode.isHighDensity(context),
                  // si la carte sombre ne charge pas : OpenStreetMap classique
                  fallbackUrl: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                  userAgentPackageName: 'ma.radhi.reveil_arret',
                ),
                if (trail.length > 1)
                  PolylineLayer(polylines: [
                    Polyline(points: trail, color: mint, strokeWidth: 4),
                  ]),
                if (dest != null)
                  CircleLayer(circles: [
                    CircleMarker(
                      point: dest!,
                      radius: radius,
                      useRadiusInMeter: true,
                      color: lav2.withOpacity(0.2),
                      borderColor: lav,
                      borderStrokeWidth: 2,
                    ),
                  ]),
                MarkerLayer(markers: [
                  if (dest != null)
                    Marker(
                      point: dest!,
                      width: 44,
                      height: 44,
                      child: Container(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: const RadialGradient(colors: [lav, lav2]),
                          border: Border.all(color: ink, width: 3),
                          boxShadow: [
                            BoxShadow(
                                color: lav.withOpacity(0.6), blurRadius: 24)
                          ],
                        ),
                      ),
                    ),
                  if (me != null)
                    Marker(
                      point: me!,
                      width: 24,
                      height: 24,
                      child: Container(
                        decoration: BoxDecoration(
                          color: mint,
                          shape: BoxShape.circle,
                          border: Border.all(color: night, width: 3),
                        ),
                      ),
                    ),
                ]),
                const RichAttributionWidget(attributions: [
                  TextSourceAttribution('© OpenStreetMap © CARTO'),
                ]),
              ],
            ),
            if (tracking)
              Positioned(
                right: 12,
                bottom: 12,
                child: IconButton(
                  style: IconButton.styleFrom(backgroundColor: card2),
                  tooltip: 'Recentrer',
                  onPressed: () {
                    follow = true;
                    _fit();
                  },
                  icon: const Icon(Icons.center_focus_strong, color: ink),
                ),
              ),
            if (!tracking)
              Positioned(
                top: 12,
                left: 12,
                right: 12,
                child: Container(
                  padding: const EdgeInsets.fromLTRB(14, 4, 4, 4),
                  decoration: BoxDecoration(
                    color: card.withOpacity(0.94),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: line),
                  ),
                  child: Row(children: [
                    const Icon(Icons.search, color: muted),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: searchCtrl,
                        textInputAction: TextInputAction.search,
                        onSubmitted: (_) => search(),
                        style: const TextStyle(color: ink, fontSize: 16),
                        decoration: const InputDecoration(
                          hintText: 'Chercher un lieu',
                          hintStyle: TextStyle(color: muted),
                          border: InputBorder.none,
                        ),
                      ),
                    ),
                    IconButton(
                      style: IconButton.styleFrom(backgroundColor: card2),
                      onPressed: _centerOnMe,
                      icon: const Icon(Icons.my_location, color: ink),
                    ),
                  ]),
                ),
              ),
          ]),
        ),
      );

  Future<void> _centerOnMe() async {
    if (!await ensurePermissions()) return;
    final p = await Geolocator.getCurrentPosition();
    mapController.move(LatLng(p.latitude, p.longitude), 15);
  }

  BoxDecoration _box() => BoxDecoration(
        color: card,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: line),
      );

  Widget _bigButton(String text, List<Color> colors, Color textColor,
      VoidCallback onTap) {
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        gradient: LinearGradient(
            colors: colors,
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter),
        boxShadow: [
          BoxShadow(
              color: colors.first.withOpacity(0.5),
              blurRadius: 24,
              offset: const Offset(0, 8),
              spreadRadius: -8)
        ],
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: onTap,
          child: SizedBox(
            height: 56,
            child: Center(
              child: Text(text,
                  style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: textColor)),
            ),
          ),
        ),
      ),
    );
  }

  // Écran 1 : réglage
  Widget _setupView() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          dest == null
              ? 'Touche la carte pour choisir ta destination.'
              : 'Destination : $destName',
          style: const TextStyle(color: muted, fontSize: 14),
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
          decoration: _box(),
          child: Row(children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                  color: card2, borderRadius: BorderRadius.circular(12)),
              child: const Icon(Icons.notifications_active, color: mint),
            ),
            const SizedBox(width: 12),
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Sonner à',
                  style: TextStyle(color: muted, fontSize: 12)),
              Text(fmt(radius),
                  style: const TextStyle(
                      fontSize: 22, fontWeight: FontWeight.w900)),
            ]),
            Expanded(
              child: Slider(
                value: radius,
                min: 100,
                max: 3000,
                divisions: 29,
                onChanged: (v) => setState(() => radius = v),
                onChangeEnd: (v) async => (await SharedPreferences.getInstance())
                    .setDouble('rayon', v),
              ),
            ),
          ]),
        ),
        const SizedBox(height: 12),
        _bigButton("Démarrer l'alarme", const [mint, Color(0xFF16B89B)],
            const Color(0xFF06261F), start),
        if (recents.isNotEmpty) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: _box(),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Récents',
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                const SizedBox(height: 8),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: recents
                        .map((p) => Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: ActionChip(
                                backgroundColor: card2,
                                side: const BorderSide(color: line),
                                shape: const StadiumBorder(),
                                label: Text('${iconFor(p.name)} ${p.name}'),
                                onPressed: () => _pick(p),
                              ),
                            ))
                        .toList(),
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 12),
        Container(
          decoration: _box(),
          child: SwitchListTile(
            activeColor: mint,
            title: const Text('Pré-alerte',
                style: TextStyle(fontWeight: FontWeight.w800)),
            subtitle: const Text("Petite vibration 1 km avant l'alarme",
                style: TextStyle(color: muted, fontSize: 12)),
            value: preAlertOn,
            onChanged: (v) async {
              setState(() => preAlertOn = v);
              (await SharedPreferences.getInstance()).setBool('preAlerte', v);
            },
          ),
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: _box(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('Lieux favoris',
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
              const SizedBox(height: 8),
              if (saved.isEmpty)
                const Text("Aucun favori pour l'instant.",
                    style: TextStyle(color: muted, fontSize: 14)),
              ...saved.map((p) => Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Material(
                      color: card2,
                      borderRadius: BorderRadius.circular(14),
                      child: ListTile(
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14)),
                        leading: Container(
                          width: 32,
                          height: 32,
                          decoration: BoxDecoration(
                              color: lav2,
                              borderRadius: BorderRadius.circular(9)),
                          alignment: Alignment.center,
                          child: Text(iconFor(p.name)),
                        ),
                        title: Text(p.name,
                            style:
                                const TextStyle(fontWeight: FontWeight.w700)),
                        trailing: IconButton(
                          icon: const Icon(Icons.close, color: muted),
                          onPressed: () {
                            setState(() => saved.remove(p));
                            _storeSaved();
                          },
                        ),
                        onTap: () => _pick(p),
                      ),
                    ),
                  )),
              const SizedBox(height: 4),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: ink,
                  side: const BorderSide(color: line),
                  minimumSize: const Size.fromHeight(44),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14)),
                ),
                onPressed: savePlace,
                icon: const Icon(Icons.star_border),
                label: const Text('Enregistrer ce lieu'),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _stat(String label, String value) => Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: card,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: line),
        ),
        child: Column(children: [
          Text(label, style: const TextStyle(color: muted, fontSize: 12)),
          FittedBox(
            child: Text(value,
                style: const TextStyle(
                    fontSize: 20, fontWeight: FontWeight.w900)),
          ),
        ]),
      );

  // Écran 2 : suivi en cours
  Widget _trackView() {
    final parts = distance == null ? ['—', ''] : fmt(distance!).split(' ');
    return Column(children: [
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        decoration: BoxDecoration(
          color: mint.withOpacity(0.12),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: mint.withOpacity(0.35)),
        ),
        child: const Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.circle, size: 8, color: mint),
          SizedBox(width: 8),
          Text('Suivi en cours',
              style: TextStyle(color: mint, fontWeight: FontWeight.w800)),
        ]),
      ),
      const SizedBox(height: 10),
      const Text('Distance restante', style: TextStyle(color: muted)),
      Text.rich(
        TextSpan(children: [
          TextSpan(text: parts[0]),
          TextSpan(
              text: ' ${parts.length > 1 ? parts[1] : ''}',
              style: const TextStyle(fontSize: 28, color: lav)),
        ]),
        style: const TextStyle(
            fontSize: 72, fontWeight: FontWeight.w900, height: 1.1),
      ),
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
            color: card2, borderRadius: BorderRadius.circular(12)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.train, size: 18, color: lav),
          const SizedBox(width: 8),
          Flexible(
            child: Text(destName,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w800)),
          ),
        ]),
      ),
      const SizedBox(height: 14),
      ClipRRect(
        borderRadius: BorderRadius.circular(999),
        child: LinearProgressIndicator(
          value: progress,
          minHeight: 10,
          backgroundColor: card2,
          valueColor: const AlwaysStoppedAnimation(mint),
        ),
      ),
      const SizedBox(height: 12),
      Row(children: [
        Expanded(child: _stat('Arrivée estimée', etaText)),
        const SizedBox(width: 8),
        Expanded(
            child: _stat('Vitesse',
                speedMs == null ? '—' : '${(speedMs! * 3.6).round()} km/h')),
      ]),
      if (preFired) ...[
        const SizedBox(height: 12),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: gold.withOpacity(0.12),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: gold.withOpacity(0.45)),
          ),
          child: const Text('Tu approches ! Prépare tes affaires.',
              textAlign: TextAlign.center,
              style: TextStyle(color: gold, fontWeight: FontWeight.w800)),
        ),
      ],
      const SizedBox(height: 14),
      Container(
        padding: const EdgeInsets.all(14),
        decoration: _box(),
        child: const Row(children: [
          Icon(Icons.nightlight_round, color: gold, size: 48),
          SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Détends-toi',
                  style: TextStyle(color: mint, fontWeight: FontWeight.w800)),
              Text('On te réveille au bon moment.',
                  style: TextStyle(color: muted, fontSize: 14)),
            ]),
          ),
        ]),
      ),
      const SizedBox(height: 14),
      _bigButton('Arrêter le suivi', const [lav, lav2],
          const Color(0xFF1A0F3D), stop),
    ]);
  }
}

// Écran 3 : alarme plein écran
class AlarmPage extends StatefulWidget {
  final String place;
  final double radius;
  const AlarmPage({super.key, required this.place, required this.radius});
  @override
  State<AlarmPage> createState() => _AlarmPageState();
}

class _AlarmPageState extends State<AlarmPage>
    with SingleTickerProviderStateMixin {
  late final AnimationController glow = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 900))
    ..repeat(reverse: true);

  @override
  void dispose() {
    glow.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      child: Scaffold(
        body: Container(
          width: double.infinity,
          decoration: const BoxDecoration(
            gradient: RadialGradient(
              center: Alignment(0, -0.3),
              radius: 0.9,
              colors: [Color(0xFF2A1863), night],
            ),
          ),
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              AnimatedBuilder(
                animation: glow,
                builder: (_, child) => Container(
                  width: 170,
                  height: 170,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: gold, width: 4),
                    boxShadow: [
                      BoxShadow(
                        color: gold.withOpacity(0.4 + 0.4 * glow.value),
                        blurRadius: 40 + 30 * glow.value,
                        spreadRadius: 4 + 8 * glow.value,
                      ),
                    ],
                  ),
                  child: child,
                ),
                child: const Icon(Icons.notifications_active,
                    color: gold, size: 70),
              ),
              const SizedBox(height: 28),
              Text('Tu arrives !',
                  style: GoogleFonts.nunito(
                      fontSize: 46, fontWeight: FontWeight.w900, color: gold)),
              const SizedBox(height: 8),
              Text.rich(
                TextSpan(children: [
                  TextSpan(text: '${widget.place}\nest à '),
                  TextSpan(
                      text: fmt(widget.radius),
                      style: const TextStyle(color: gold)),
                ]),
                textAlign: TextAlign.center,
                style:
                    const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 32),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 340),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(18),
                    gradient: const LinearGradient(
                        colors: [gold, Color(0xFFFFB300)],
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter),
                    boxShadow: [
                      BoxShadow(
                          color: gold.withOpacity(0.6),
                          blurRadius: 30,
                          offset: const Offset(0, 10),
                          spreadRadius: -8)
                    ],
                  ),
                  child: Material(
                    type: MaterialType.transparency,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(18),
                      onTap: () => Navigator.pop(context),
                      child: const SizedBox(
                        height: 60,
                        width: double.infinity,
                        child: Center(
                          child: Text("J'suis réveillé",
                              style: TextStyle(
                                  fontSize: 20,
                                  fontWeight: FontWeight.w800,
                                  color: Color(0xFF2B1C00))),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
