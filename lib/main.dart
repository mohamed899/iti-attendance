import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:geolocator/geolocator.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webview_flutter/webview_flutter.dart';

const hrBase = 'https://apps.iti.gov.eg/Managment/Employee/';
const loginUrl = 'https://apps.iti.gov.eg/ManagementSystem/intlogin.aspx';

final FlutterLocalNotificationsPlugin fln = FlutterLocalNotificationsPlugin();
final ValueNotifier<String?> incoming = ValueNotifier<String?>(null);

// ---------------------------------------------------------------- helpers
String two(int n) => n.toString().padLeft(2, '0');
String fmtDate(DateTime d) => '${two(d.day)}/${two(d.month)}/${d.year}';
String dayStamp(DateTime d) => '${d.year}-${two(d.month)}-${two(d.day)}';
bool isWorkday(DateTime d) =>
    d.weekday != DateTime.friday && d.weekday != DateTime.saturday;

// ---------------------------------------------------------------- store
class Branch {
  String name;
  double lat;
  double lng;
  double radius;
  Branch(this.name, this.lat, this.lng, this.radius);
  Map<String, dynamic> toJson() =>
      {'name': name, 'lat': lat, 'lng': lng, 'radius': radius};
  factory Branch.fromJson(Map<String, dynamic> j) => Branch(
        j['name'] as String,
        (j['lat'] as num).toDouble(),
        (j['lng'] as num).toDouble(),
        (j['radius'] as num).toDouble(),
      );
}

class Store {
  static late SharedPreferences p;
  static Future<void> init() async {
    p = await SharedPreferences.getInstance();
    if (!p.containsKey('branches')) {
      // تقريبي - عدّله من الإعدادات: "استخدم موقعي الحالي كفرع" وانت جوه المعهد.
      branches = [Branch('القرية الذكية', 30.0711, 31.0170, 1500)];
    }
  }

  static String get username => p.getString('username') ?? '';
  static set username(String v) => p.setString('username', v.trim());

  static String get jehha => p.getString('jehha') ?? 'مهارة تك';
  static set jehha(String v) => p.setString('jehha', v);

  static String get gharad =>
      p.getString('gharad') ?? 'انجاز مهام خاصه بمهارة تك';
  static set gharad(String v) => p.setString('gharad', v);

  static List<Branch> get branches {
    final raw = p.getString('branches');
    if (raw == null) return [];
    return (jsonDecode(raw) as List)
        .map((e) => Branch.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  static set branches(List<Branch> v) =>
      p.setString('branches', jsonEncode(v.map((e) => e.toJson()).toList()));

  static String get lastNotif => p.getString('lastNotif') ?? '';
  static set lastNotif(String v) => p.setString('lastNotif', v);

  static String get handledDay => p.getString('handledDay') ?? '';
  static set handledDay(String v) => p.setString('handledDay', v);

  static String get notifDay => p.getString('notifDay') ?? '';
  static set notifDay(String v) => p.setString('notifDay', v);

  static int get notifCount => p.getInt('notifCount') ?? 0;
  static set notifCount(int v) => p.setInt('notifCount', v);

  static String get lastNight => p.getString('lastNight') ?? '';
  static set lastNight(String v) => p.setString('lastNight', v);

  static String get plannedMission => p.getString('plannedMission') ?? '';
  static set plannedMission(String v) => p.setString('plannedMission', v);

  static String get plannedPrompted => p.getString('plannedPrompted') ?? '';
  static set plannedPrompted(String v) => p.setString('plannedPrompted', v);
}

// ---------------------------------------------------------------- notifications
Future<void> initNotifications() async {
  const init = InitializationSettings(
    android: AndroidInitializationSettings('@mipmap/ic_launcher'),
    iOS: DarwinInitializationSettings(),
  );
  await fln.initialize(
    init,
    onDidReceiveNotificationResponse: (r) {
      incoming.value = null;
      incoming.value = '${r.actionId ?? 'open'}|${r.payload ?? ''}';
    },
  );
  await fln
      .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>()
      ?.requestNotificationsPermission();
}

Future<void> notify(int id, String title, String body, String payload,
    List<AndroidNotificationAction> actions) async {
  await fln.show(
    id,
    title,
    body,
    NotificationDetails(
      android: AndroidNotificationDetails(
        'attendance',
        'تذكير الحضور',
        channelDescription: 'تنبيهات الحضور والمأموريات',
        importance: Importance.high,
        priority: Priority.high,
        actions: actions,
      ),
      iOS: const DarwinNotificationDetails(),
    ),
    payload: payload,
  );
}

const outActions = [
  AndroidNotificationAction('mission', 'مأمورية', showsUserInterface: true),
  AndroidNotificationAction('vacation', 'إجازة', showsUserInterface: true),
  AndroidNotificationAction('skip', 'مش هسجل', showsUserInterface: true),
];

const inActions = [
  AndroidNotificationAction('login', 'سجل دخول', showsUserInterface: true),
];

const nightActions = [
  AndroidNotificationAction('vacation', 'إجازة', showsUserInterface: true),
  AndroidNotificationAction('mission', 'مأمورية بكرة',
      showsUserInterface: true),
  AndroidNotificationAction('skip', 'في المقر', showsUserInterface: true),
];

// ---------------------------------------------------------------- location monitor
class Monitor {
  static StreamSubscription<Position>? _sub;
  static Timer? _timer;
  static final ValueNotifier<String> status = ValueNotifier('بدور على موقعك...');

  static Branch? insideBranch(Position p) {
    for (final b in Store.branches) {
      if (Geolocator.distanceBetween(p.latitude, p.longitude, b.lat, b.lng) <=
          b.radius) {
        return b;
      }
    }
    return null;
  }

  static Future<void> start() async {
    if (_sub != null) return;
    if (!await Geolocator.isLocationServiceEnabled()) {
      status.value = 'شغل الـ GPS من الموبايل';
      return;
    }
    LocationSettings s;
    if (Platform.isAndroid) {
      s = AndroidSettings(
        accuracy: LocationAccuracy.medium,
        distanceFilter: 50,
        intervalDuration: const Duration(minutes: 2),
        foregroundNotificationConfig: const ForegroundNotificationConfig(
          notificationTitle: 'تذكير الحضور شغال',
          notificationText: 'بتابع موقعك علشان أفكرك بالتسجيل',
          enableWakeLock: true,
        ),
      );
    } else if (Platform.isIOS) {
      s = AppleSettings(
        accuracy: LocationAccuracy.medium,
        distanceFilter: 100,
        pauseLocationUpdatesAutomatically: false,
        showBackgroundLocationIndicator: true,
        allowBackgroundLocationUpdates: true,
        activityType: ActivityType.other,
      );
    } else {
      s = const LocationSettings(distanceFilter: 100);
    }
    _sub = Geolocator.getPositionStream(locationSettings: s).listen(evaluate,
        onError: (_) => status.value = 'مفيش صلاحية للموقع');
    _timer = Timer.periodic(const Duration(minutes: 1), (_) => _tick());
    _tick();
  }

  static int _ticks = 0;

  static Future<void> _tick() async {
    _ticks++;
    final now = DateTime.now();
    // تذكير بالليل الساعة 10
    if (now.hour >= 22 &&
        now.weekday != DateTime.friday &&
        Store.lastNight != dayStamp(now)) {
      Store.lastNight = dayStamp(now);
      await notify(
          2,
          'Attia، بكرة إيه؟',
          'إجازة اعتيادي ولا مأمورية ولا في المقر؟',
          'night',
          nightActions);
    }
    // مأمورية مخططة لليوم
    if (Store.plannedMission == dayStamp(now) &&
        Store.plannedPrompted != dayStamp(now) &&
        now.hour >= 8) {
      Store.plannedPrompted = dayStamp(now);
      await notify(3, 'النهارده مأمورية', 'أسجلها دلوقتي؟', 'planned', [
        const AndroidNotificationAction('mission', 'سجل المأمورية',
            showsUserInterface: true),
        const AndroidNotificationAction('skip', 'لا',
            showsUserInterface: true),
      ]);
    }
    // احتياطي: قراءة الموقع كل 5 دقايق
    if (_ticks % 5 == 0) {
      try {
        final p = await Geolocator.getCurrentPosition(
            locationSettings:
                const LocationSettings(accuracy: LocationAccuracy.low));
        await evaluate(p);
      } catch (_) {}
    }
  }

  static Future<void> evaluate(Position p) async {
    final b = insideBranch(p);
    status.value = b != null ? 'إنت جوه ${b.name}' : 'إنت بره المعهد';
    final now = DateTime.now();
    // التنبيهات بس من 8:30 الصبح لحد 3:30 العصر، في أيام الشغل
    final mins = now.hour * 60 + now.minute;
    if (!isWorkday(now) || mins < 8 * 60 + 30 || mins >= 15 * 60 + 30) return;
    // لو اتنفذ أي إجراء النهارده (أو اخترت مش هسجل) نقفل خلاص
    if (Store.handledDay == dayStamp(now)) return;
    final key = '${dayStamp(now)}:${b != null ? 'in' : 'out'}';
    if (Store.lastNotif == key) return;
    // حد أقصى إشعارين في اليوم
    if (Store.notifDay != dayStamp(now)) {
      Store.notifDay = dayStamp(now);
      Store.notifCount = 0;
    }
    if (Store.notifCount >= 2) return;
    Store.notifCount = Store.notifCount + 1;
    Store.lastNotif = key;
    if (b != null) {
      await notify(1, 'إنت في ${b.name}',
          'متنساش تسجل دخول. دوس وأنا أفتحلك الصفحة.', 'in',
          inActions);
    } else {
      await notify(1, 'إنت بره المعهد',
          'سجل مأمورية أو إجازة، أو اختار مش هسجل.', 'out', outActions);
    }
  }
}

// ---------------------------------------------------------------- app
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Store.init();
  await initNotifications();
  runApp(const App());
}

class App extends StatelessWidget {
  const App({super.key});
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'حضور المعهد',
      debugShowCheckedModeBanner: false,
      locale: const Locale('ar'),
      builder: (c, w) => Directionality(textDirection: TextDirection.rtl, child: w!),
      theme: ThemeData(
        colorSchemeSeed: const Color(0xFF8B1A1A),
        useMaterial3: true,
      ),
      home: const Home(),
    );
  }
}

class Home extends StatefulWidget {
  const Home({super.key});
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> with WidgetsBindingObserver {
  late final WebViewController web;
  String? _job; // login | mission | vacation | sick
  DateTime _jobDate = DateTime.now();
  bool _redirected = false;
  bool _awaitResult = false;
  String _stage = '';
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    web = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(NavigationDelegate(
        onPageStarted: (_) {
          if (_failed && mounted) setState(() => _failed = false);
        },
        onWebResourceError: (e) {
          if (e.isForMainFrame != false && mounted) {
            setState(() => _failed = true);
          }
        },
        onPageFinished: _onPage,
      ))
      ..loadRequest(Uri.parse('${hrBase}EmployeeHomePage.aspx'));
    incoming.addListener(_onIncoming);
    WidgetsBinding.instance.addPostFrameCallback((_) => _setup());
  }

  @override
  void dispose() {
    incoming.removeListener(_onIncoming);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _setup() async {
    await Geolocator.requestPermission();
    await Permission.locationAlways.request();
    await Permission.notification.request();
    await Permission.ignoreBatteryOptimizations.request();
    await Monitor.start();
  }

  // ---- notification taps
  void _onIncoming() {
    final v = incoming.value;
    if (v == null) return;
    final parts = v.split('|');
    final action = parts[0];
    final payload = parts.length > 1 ? parts[1] : '';
    final fromNight = payload == 'night';
    switch (action) {
      case 'mission':
        _choose('mission', fromNight: fromNight);
        break;
      case 'vacation':
        _choose('vacation');
        break;
      case 'login':
        _choose('login');
        break;
      case 'skip':
        _choose('skip');
        break;
      default:
        if (payload == 'in') {
          _choose('login');
        } else {
          _showSheet(night: fromNight);
        }
    }
  }

  void _showSheet({bool night = false}) {
    showModalBottomSheet(
      context: context,
      builder: (_) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(title: Text(night ? 'بكرة إيه؟' : 'إنت بره المعهد، سجل إيه؟')),
          ListTile(
              leading: const Icon(Icons.business_center),
              title: Text(night ? 'مأمورية بكرة' : 'مأمورية'),
              onTap: () {
                Navigator.pop(context);
                _choose('mission', fromNight: night);
              }),
          ListTile(
              leading: const Icon(Icons.beach_access),
              title: const Text('إجازة اعتيادي (لبكرة)'),
              onTap: () {
                Navigator.pop(context);
                _choose('vacation');
              }),
          ListTile(
              leading: const Icon(Icons.local_hospital),
              title: const Text('مرضي (يفتح الصفحة بس)'),
              onTap: () {
                Navigator.pop(context);
                _choose('sick');
              }),
          ListTile(
              leading: const Icon(Icons.login),
              title: const Text('في المقر، سجل دخول'),
              onTap: () {
                Navigator.pop(context);
                _choose('login');
              }),
          ListTile(
              leading: const Icon(Icons.close),
              title: const Text('مش هسجل'),
              onTap: () {
                Navigator.pop(context);
                _choose('skip');
              }),
        ]),
      ),
    );
  }

  void _choose(String c, {bool fromNight = false}) {
    final now = DateTime.now();
    if (c == 'skip') {
      Store.handledDay = dayStamp(now);
      _toast('تمام، مش هسجل.');
      return;
    }
    if (c == 'mission' && fromNight) {
      final t = now.add(const Duration(days: 1));
      Store.plannedMission = dayStamp(t);
      _toast('تمام، بكرة الصبح هفكرك تسجل المأمورية.');
      return;
    }
    Store.handledDay = dayStamp(now);
    _job = c;
    _redirected = false;
    _awaitResult = false;
    _stage = '';
    _jobDate = (c == 'vacation') ? now.add(const Duration(days: 1)) : now;
    final target = switch (c) {
      'mission' => '${hrBase}AddMission.aspx',
      'vacation' || 'sick' => '${hrBase}AddVacation.aspx',
      _ => loginUrl,
    };
    web.loadRequest(Uri.parse(target));
  }

  // ---- page automation
  Future<void> _onPage(String url) async {
    final u = url.toLowerCase();
    // بعد اللوجين نفتح صفحة تقرير موقف الموظف كصفحة رئيسية
    if (_job == null && u.contains('application.aspx')) {
      web.loadRequest(Uri.parse('${hrBase}EmployeeHomePage.aspx'));
      return;
    }
    if (_job != null) {
      final isLogin = u.contains('intlogin') && !u.contains('appstart');
      if (isLogin) {
        // المستخدم بيسجل دخول بنفسه جوه الأبليكيشن (يوزر وباسورد السيستم).
        // الجلسة بتفضل محفوظة، فالطلب بيكمل لوحده بعد اللوجين.
        _toast('سجل دخول مرة وهكمل الطلب لوحدي.');
        return;
      }
      if (_job == 'login') {
        if (u.contains('application.aspx')) {
          _toast('تم تسجيل الدخول.');
          _job = null;
          web.loadRequest(Uri.parse('${hrBase}EmployeeHomePage.aspx'));
        }
        return;
      }
      final page = _job == 'mission' ? 'addmission.aspx' : 'addvacation.aspx';
      if (!u.contains(page)) {
        if (!_redirected) {
          _redirected = true;
          web.loadRequest(Uri.parse(
              '$hrBase${_job == 'mission' ? 'AddMission' : 'AddVacation'}.aspx'));
        }
        return;
      }
      final job = _job;
      if (job == 'mission') {
        if (_stage == '') {
          // اختيار "فتره" بيعمل postback وتحميل الصفحة تاني، فنستنى ونملا بعدها
          _stage = 'radio';
          await web.runJavaScript(_missionRadioJs);
          Future.delayed(const Duration(seconds: 6), () {
            if (_stage == 'radio' && _job == 'mission') _submitMission();
          });
          return;
        }
        await _submitMission();
        return;
      }
      _job = null;
      if (job == 'vacation') {
        _awaitResult = true;
        await web.runJavaScript(_vacationJs(_jobDate, submit: true));
      } else {
        await web.runJavaScript(_vacationJs(_jobDate, submit: false));
        _toast('فتحت صفحة الإجازة. اختار النوع وسجل بنفسك.');
      }
      return;
    }
    if (_awaitResult) {
      _awaitResult = false;
      final r = await web.runJavaScriptReturningResult(_resultJs);
      var msg = r.toString();
      if (msg.length > 1 && msg.startsWith('"')) {
        msg = jsonDecode(msg) as String;
      }
      if (!mounted) return;
      showDialog(
        context: context,
        builder: (_) => AlertDialog(
          title: const Text('نتيجة التسجيل'),
          content: Text(msg.isEmpty ? 'مظهرش رد واضح. راجع الصفحة تحت.' : msg),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('تمام'))
          ],
        ),
      );
    }
  }

  Future<void> _submitMission() async {
    _job = null;
    _stage = '';
    _awaitResult = true;
    await web.runJavaScript(_missionFillJs(_jobDate));
  }

  void _toast(String m) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: ValueListenableBuilder<String>(
          valueListenable: Monitor.status,
          builder: (_, s, __) => Text(s, style: const TextStyle(fontSize: 16)),
        ),
        actions: [
          IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: 'تحديث الصفحة',
              onPressed: _reload),
          PopupMenuButton<String>(
            icon: const Icon(Icons.menu),
            tooltip: 'صفحات المعهد',
            onSelected: (f) => web.loadRequest(Uri.parse('$hrBase$f')),
            itemBuilder: (_) => const [
              PopupMenuItem(
                  value: 'EmployeeHomePage.aspx', child: Text('الرئيسية')),
              PopupMenuItem(
                  value: 'ViewVacation.aspx', child: Text('الإجازات')),
              PopupMenuItem(
                  value: 'AddVacation.aspx', child: Text('إضافة إجازة')),
              PopupMenuItem(
                  value: 'ViewMission.aspx', child: Text('المأموريات')),
              PopupMenuItem(
                  value: 'AddMission.aspx', child: Text('إضافة مأمورية')),
              PopupMenuItem(
                  value: 'ViewTodayAttend.aspx', child: Text('حضور اليوم')),
            ],
          ),
          IconButton(
              icon: const Icon(Icons.edit_calendar),
              tooltip: 'تسجيل',
              onPressed: () => _showSheet()),
          IconButton(
              icon: const Icon(Icons.settings),
              onPressed: () => Navigator.push(context,
                  MaterialPageRoute(builder: (_) => const SettingsPage()))),
        ],
      ),
      body: Stack(children: [
        WebViewWidget(controller: web),
        if (_failed)
          Container(
            color: Colors.white,
            alignment: Alignment.center,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Text('موقع المعهد مش بيفتح دلوقتي',
                  style: TextStyle(fontSize: 18)),
              const SizedBox(height: 12),
              FilledButton.icon(
                  onPressed: _reload,
                  icon: const Icon(Icons.refresh),
                  label: const Text('جرّب تاني')),
            ]),
          ),
      ]),
    );
  }

  Future<void> _reload() async {
    if (_failed) setState(() => _failed = false);
    final u = await web.currentUrl();
    if (u == null || u.isEmpty || u.startsWith('data:') || u == 'about:blank') {
      await web.loadRequest(Uri.parse('${hrBase}EmployeeHomePage.aspx'));
    } else {
      await web.loadRequest(Uri.parse(u));
    }
  }
}

// ---------------------------------------------------------------- JS
String _q(String s) => jsonEncode(s);

const _missionRadioJs = '''
(function(){
  var r=document.querySelector('[id\$="RadioButtonList1_1"]');
  if(r&&!r.checked){r.click();}
})();
''';

String _missionFillJs(DateTime d) => '''
(function(){
  function q(s){return document.querySelector('[id\$="'+s+'"]');}
  var from=q('txt_Date');
  var all=[].slice.call(document.querySelectorAll('input[type=text]'));
  var to=all.filter(function(e){return /date/i.test(e.id)&&e!==from;})[0];
  from.value=${_q(fmtDate(d))};
  if(to) to.value=${_q(fmtDate(d))};
  q('TextBox1').value=${_q(Store.jehha)};
  q('TextBox2').value=${_q(Store.gharad)};
  setTimeout(function(){q('btn_AddMission').click();},500);
})();
''';

String _vacationJs(DateTime d, {required bool submit}) => '''
(function(){
  function q(s){return document.querySelector('[id\$="'+s+'"]');}
  var f=q('txt_FromDate'), t=q('txt_ToDate'), ty=q('ddl_Type');
  if(!f||!t) return;
  f.value=${_q(fmtDate(d))};
  t.value=${_q(fmtDate(d))};
  if(ty) ty.selectedIndex=0;
  ${submit ? "setTimeout(function(){q('btn_AddVaction').click();},600);" : ''}
})();
''';

const _resultJs = '''
(function(){
  var lines=document.body.innerText.split('\\n').map(function(s){return s.trim();});
  var m=lines.filter(function(s){
    return s && /(تم|بنجاح|خطأ|خطا|لا يمكن|غير مسموح|يجب|مسجل|رصيد)/.test(s);
  });
  return m.slice(0,4).join(' | ');
})();
''';

// ---------------------------------------------------------------- settings
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});
  @override
  State<SettingsPage> createState() => _SettingsState();
}

class _SettingsState extends State<SettingsPage> {
  final jehha = TextEditingController(text: Store.jehha);
  final gharad = TextEditingController(text: Store.gharad);
  List<Branch> branches = Store.branches;

  void _save() {
    Store.jehha = jehha.text;
    Store.gharad = gharad.text;
    Store.branches = branches;
  }

  Future<void> _addHere() async {
    final name = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('اسم الفرع'),
        content: TextField(
            controller: name,
            decoration: const InputDecoration(hintText: 'مثلا: فرع أسيوط')),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('إلغاء')),
          TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('احفظ')),
        ],
      ),
    );
    if (ok != true || name.text.trim().isEmpty) return;
    try {
      final p = await Geolocator.getCurrentPosition();
      setState(() => branches
          .add(Branch(name.text.trim(), p.latitude, p.longitude, 300)));
      _save();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('معرفتش أجيب موقعك. شغل الـ GPS وادي الصلاحية.')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      onPopInvokedWithResult: (_, __) => _save(),
      child: Scaffold(
        appBar: AppBar(title: const Text('الإعدادات')),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          const Text('الجهة في المأمورية'),
          TextField(controller: jehha, onChanged: (_) => _save()),
          const SizedBox(height: 16),
          const Text('الغرض في المأمورية'),
          TextField(controller: gharad, onChanged: (_) => _save()),
          const Divider(height: 32),
          const Text('فروع المعهد'),
          ...branches.map((b) => ListTile(
                title: Text(b.name),
                subtitle: Text(
                    '${b.lat.toStringAsFixed(4)}, ${b.lng.toStringAsFixed(4)}  -  ${b.radius.round()} متر'),
                trailing: IconButton(
                  icon: const Icon(Icons.delete),
                  onPressed: () {
                    setState(() => branches.remove(b));
                    _save();
                  },
                ),
              )),
          const SizedBox(height: 8),
          FilledButton.icon(
              onPressed: _addHere,
              icon: const Icon(Icons.my_location),
              label: const Text('استخدم موقعي الحالي كفرع للمعهد')),
        ]),
      ),
    );
  }
}
