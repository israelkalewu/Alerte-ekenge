import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:nearby_connections/nearby_connections.dart';
import 'package:shared_preferences/shared_preferences.dart';

const serviceId = 'com.redalert.proximite';
const strategy = Strategy.P2P_STAR;
const red = Color(0xFFE10600);

void main() => runApp(const RedAlertApp());

class RedAlertApp extends StatelessWidget {
  const RedAlertApp({super.key});
  @override
  Widget build(BuildContext c) => MaterialApp(
        title: 'RED ALERT',
        debugShowCheckedModeBanner: false,
        theme: ThemeData.dark(useMaterial3: true).copyWith(
            scaffoldBackgroundColor: const Color(0xFF0B0B0C),
            colorScheme: const ColorScheme.dark(primary: red)),
        home: const Home(),
      );
}

Future<void> askPermissions() async {
  await Nearby().askLocationPermission();
  await Nearby().askBluetoothPermission();
  await Nearby().enableLocationServices();
}

void toast(BuildContext c, String t) =>
    ScaffoldMessenger.of(c).showSnackBar(SnackBar(content: Text(t)));

Widget field(TextEditingController c, String label, {bool secret = false, TextInputType? type}) => Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextField(
          controller: c,
          obscureText: secret,
          keyboardType: type,
          decoration: InputDecoration(labelText: label, border: const OutlineInputBorder())),
    );

Widget bigBtn(String t, VoidCallback f, {bool filled = true}) => SizedBox(
    width: double.infinity,
    height: 52,
    child: filled
        ? FilledButton(style: FilledButton.styleFrom(backgroundColor: red), onPressed: f, child: Text(t))
        : OutlinedButton(onPressed: f, child: Text(t)));

// ---------------- ACCUEIL ----------------
class Home extends StatefulWidget {
  const Home({super.key});
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  final name = TextEditingController();
  final code = TextEditingController();
  SharedPreferences? p;

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((v) {
      p = v;
      name.text = v.getString('myName') ?? '';
      code.text = v.getString('teamCode') ?? '';
      setState(() {});
    });
  }

  @override
  Widget build(BuildContext c) {
    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(children: [
            const SizedBox(height: 40),
            const Text('RED ALERT', style: TextStyle(fontSize: 34, fontWeight: FontWeight.w900, letterSpacing: 3, color: red)),
            const Text('Une alerte. Une personne. Une réaction.', style: TextStyle(color: Colors.white54)),
            const SizedBox(height: 32),
            field(name, 'Votre nom'),
            field(code, 'Code d’équipe (le même pour tous)'),
            bigBtn('JE SUIS MEMBRE', () async {
              if (name.text.trim().isEmpty || code.text.trim().isEmpty) return toast(c, 'Nom et code d’équipe requis.');
              await p!.setString('myName', name.text.trim());
              await p!.setString('teamCode', code.text.trim());
              await askPermissions();
              if (c.mounted) Navigator.push(c, MaterialPageRoute(builder: (_) => MemberPage(name.text.trim(), code.text.trim())));
            }),
            const SizedBox(height: 12),
            bigBtn('ADMINISTRATEUR', () async {
              if (c.mounted) Navigator.push(c, MaterialPageRoute(builder: (_) => AdminGate(p!)));
            }, filled: false),
          ]),
        ),
      ),
    );
  }
}

// ---------------- ADMIN : code secret ----------------
class AdminGate extends StatefulWidget {
  final SharedPreferences p;
  const AdminGate(this.p, {super.key});
  @override
  State<AdminGate> createState() => _GateState();
}

class _GateState extends State<AdminGate> {
  final pin = TextEditingController();
  final team = TextEditingController();
  final nm = TextEditingController();

  @override
  Widget build(BuildContext c) {
    final first = widget.p.getString('adminPin') == null;
    return Scaffold(
      appBar: AppBar(title: Text(first ? 'Créer l’espace administrateur' : 'Administrateur'), backgroundColor: Colors.transparent),
      body: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(children: [
          if (first) field(nm, 'Votre nom'),
          if (first) field(team, 'Code d’équipe à donner aux membres'),
          field(pin, first ? 'Choisissez un code secret (4 chiffres ou plus)' : 'Code secret', secret: true, type: TextInputType.number),
          bigBtn(first ? 'CRÉER' : 'ENTRER', () async {
            final p = widget.p;
            if (first) {
              if (pin.text.length < 4 || team.text.trim().isEmpty || nm.text.trim().isEmpty) return toast(c, 'Tout remplir (code secret : 4 chiffres minimum).');
              await p.setString('adminPin', pin.text);
              await p.setString('teamCode', team.text.trim());
              await p.setString('myName', nm.text.trim());
            } else if (pin.text != p.getString('adminPin')) {
              return toast(c, 'Code secret incorrect.');
            }
            await askPermissions();
            if (c.mounted) Navigator.pushReplacement(c, MaterialPageRoute(builder: (_) => AdminPage(p)));
          }),
        ]),
      ),
    );
  }
}

// ---------------- ADMIN : liste enregistrée + alertes ----------------
class Reg {
  String name, phone;
  Reg(this.name, this.phone);
  Map<String, dynamic> toJson() => {'n': name, 'p': phone};
}

class AdminPage extends StatefulWidget {
  final SharedPreferences p;
  const AdminPage(this.p, {super.key});
  @override
  State<AdminPage> createState() => _AdminState();
}

class _AdminState extends State<AdminPage> {
  late String me = widget.p.getString('myName') ?? 'Admin';
  late String team = widget.p.getString('teamCode') ?? '';
  List<Reg> registered = [];
  final Map<String, String> found = {}; // endpointId -> nom
  final Map<String, String> linked = {}; // nom -> endpointId (connecté)
  final Map<String, String> status = {};
  final Map<String, DateTime> lastSent = {};
  final Set<String> selected = {};
  final List<String> history = [];

  @override
  void initState() {
    super.initState();
    final raw = widget.p.getString('members');
    if (raw != null) registered = (jsonDecode(raw) as List).map((e) => Reg(e['n'], e['p'])).toList();
    start();
  }

  void save() => widget.p.setString('members', jsonEncode(registered.map((e) => e.toJson()).toList()));
  bool isReg(String n) => registered.any((r) => r.name == n);

  void connect(String id, String n) {
    Nearby().requestConnection('$team|$me', id,
        onConnectionInitiated: (id, info) => Nearby().acceptConnection(id,
            onPayLoadRecieved: (id, p) {
              if (utf8.decode(p.bytes ?? Uint8List(0)) == 'SEEN') {
                final t = TimeOfDay.now().format(context);
                setState(() {
                  status[n] = 'Vu à $t';
                  history.insert(0, '$n a confirmé à $t');
                });
              }
            },
            onPayloadTransferUpdate: (a, b) {}),
        onConnectionResult: (id, st) {
          if (!mounted) return;
          setState(() => st == Status.CONNECTED ? linked[n] = id : linked.remove(n));
        },
        onDisconnected: (id) {
          if (mounted) setState(() => linked.remove(n));
        });
  }

  void start() async {
    await Nearby().startDiscovery('$team|$me', strategy, onEndpointFound: (id, raw, s) {
      final i = raw.indexOf('|');
      if (i < 0 || raw.substring(0, i) != team) return; // mauvais code d'équipe : ignoré
      final n = raw.substring(i + 1);
      found[id] = n;
      if (isReg(n)) connect(id, n);
      if (mounted) setState(() {});
    }, onEndpointLost: (id) {
      found.remove(id);
      if (mounted) setState(() {});
    }, serviceId: serviceId);
  }

  void accept(String id, String n) {
    registered.add(Reg(n, ''));
    save();
    connect(id, n);
    setState(() {});
  }

  void remove(Reg r) {
    final id = linked[r.name];
    if (id != null) Nearby().disconnectFromEndpoint(id);
    linked.remove(r.name);
    registered.remove(r);
    save();
    setState(() {});
  }

  void alert(String n) {
    final id = linked[n];
    if (id == null) return toast(context, '$n n’est pas connecté.');
    final now = DateTime.now();
    if (lastSent[n] != null && now.difference(lastSent[n]!).inSeconds < 10) return toast(context, 'Patientez 10 secondes avant de renvoyer.');
    lastSent[n] = now;
    Nearby().sendBytesPayload(id, Uint8List.fromList(utf8.encode('ALERT|$me')));
    final t = TimeOfDay.now().format(context);
    setState(() {
      status[n] = 'Envoyée à $t, en attente';
      history.insert(0, 'Alerte envoyée à $n à $t');
    });
  }

  void addDialog() {
    final n = TextEditingController(), ph = TextEditingController();
    showDialog(
        context: context,
        builder: (d) => AlertDialog(
              title: const Text('Ajouter un membre'),
              content: Column(mainAxisSize: MainAxisSize.min, children: [
                field(n, 'Nom (identique à celui saisi par le membre)'),
                field(ph, 'Numéro de téléphone', type: TextInputType.phone),
              ]),
              actions: [
                TextButton(onPressed: () => Navigator.pop(d), child: const Text('Annuler')),
                FilledButton(
                    onPressed: () {
                      final v = n.text.trim();
                      if (v.isEmpty || isReg(v)) return;
                      registered.add(Reg(v, ph.text.trim()));
                      save();
                      found.forEach((id, nm) {
                        if (nm == v) connect(id, nm);
                      });
                      Navigator.pop(d);
                      setState(() {});
                    },
                    child: const Text('Ajouter')),
              ],
            ));
  }

  @override
  void dispose() {
    Nearby().stopDiscovery();
    Nearby().stopAllEndpoints();
    super.dispose();
  }

  @override
  Widget build(BuildContext c) {
    final pending = found.entries.where((e) => !isReg(e.value)).toList();
    return Scaffold(
      appBar: AppBar(title: Text('RED ALERT · $me'), backgroundColor: Colors.transparent, actions: [
        IconButton(icon: const Icon(Icons.person_add), onPressed: addDialog),
      ]),
      body: ListView(children: [
        Padding(
            padding: const EdgeInsets.all(12),
            child: FilledButton(
              style: FilledButton.styleFrom(backgroundColor: red, minimumSize: const Size.fromHeight(48)),
              onPressed: selected.isEmpty ? null : () {
                for (final n in selected.toList()) alert(n);
                setState(selected.clear);
              },
              child: Text('ALERTER LA SÉLECTION (${selected.length})'),
            )),
        if (pending.isNotEmpty) const Padding(padding: EdgeInsets.all(12), child: Text('Demandes d’inscription')),
        for (final e in pending)
          ListTile(title: Text(e.value), subtitle: const Text('Veut rejoindre l’équipe'), trailing: FilledButton(onPressed: () => accept(e.key, e.value), child: const Text('Accepter'))),
        Padding(padding: const EdgeInsets.all(12), child: Text('Membres enregistrés (${registered.length})')),
        if (registered.isEmpty) const Padding(padding: EdgeInsets.all(12), child: Text('Aucun membre. Ajoutez-en avec le bouton en haut ou acceptez une demande.', style: TextStyle(color: Colors.white54))),
        for (final r in registered)
          ListTile(
            leading: Checkbox(value: selected.contains(r.name), onChanged: (v) => setState(() => v! ? selected.add(r.name) : selected.remove(r.name))),
            title: Text(r.name),
            subtitle: Text('${linked.containsKey(r.name) ? (status[r.name] ?? 'Connecté') : 'Hors de portée'}${r.phone.isEmpty ? '' : ' · ${r.phone}'}'),
            onLongPress: () => remove(r),
            trailing: FilledButton(style: FilledButton.styleFrom(backgroundColor: red), onPressed: linked.containsKey(r.name) ? () => alert(r.name) : null, child: const Text('ALERTER')),
          ),
        const Padding(padding: EdgeInsets.fromLTRB(12, 4, 12, 0), child: Text('Appui long sur un membre pour le supprimer.', style: TextStyle(color: Colors.white38, fontSize: 12))),
        const Divider(),
        const Padding(padding: EdgeInsets.all(12), child: Text('Historique')),
        for (final h in history) ListTile(dense: true, title: Text(h)),
      ]),
    );
  }
}

// ---------------- MEMBRE ----------------
class MemberPage extends StatefulWidget {
  final String name, team;
  const MemberPage(this.name, this.team, {super.key});
  @override
  State<MemberPage> createState() => _MemberState();
}

class _MemberState extends State<MemberPage> {
  String? adminId, from;
  Timer? timer;
  final List<String> history = [];
  String info = 'En attente de l’administrateur…';

  @override
  void initState() {
    super.initState();
    start();
  }

  void start() async {
    await Nearby().startAdvertising('${widget.team}|${widget.name}', strategy,
        onConnectionInitiated: (id, i) => Nearby().acceptConnection(id,
            onPayLoadRecieved: (id, p) {
              final msg = utf8.decode(p.bytes ?? Uint8List(0));
              if (msg.startsWith('ALERT')) ring(msg.split('|').last);
            },
            onPayloadTransferUpdate: (a, b) {}),
        onConnectionResult: (id, st) {
          if (!mounted) return;
          setState(() {
            adminId = st == Status.CONNECTED ? id : null;
            info = st == Status.CONNECTED ? 'Connecté à l’administrateur' : 'En attente de l’administrateur…';
          });
        },
        onDisconnected: (id) {
          if (mounted) setState(() { adminId = null; info = 'Déconnecté, en attente…'; });
        },
        serviceId: serviceId);
  }

  void ring(String sender) {
    timer?.cancel();
    setState(() => from = sender);
    timer = Timer.periodic(const Duration(seconds: 2), (_) {
      HapticFeedback.heavyImpact();
      SystemSound.play(SystemSoundType.alert);
    });
  }

  void seen() {
    timer?.cancel();
    if (adminId != null) Nearby().sendBytesPayload(adminId!, Uint8List.fromList(utf8.encode('SEEN')));
    setState(() {
      history.insert(0, 'Alerte de $from à ${TimeOfDay.now().format(context)}');
      from = null;
    });
  }

  @override
  void dispose() {
    timer?.cancel();
    Nearby().stopAdvertising();
    Nearby().stopAllEndpoints();
    super.dispose();
  }

  @override
  Widget build(BuildContext c) {
    if (from != null) {
      return Scaffold(
        backgroundColor: red,
        body: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('🚨 RED ALERT', style: TextStyle(fontSize: 40, fontWeight: FontWeight.w900, color: Colors.white)),
          const SizedBox(height: 12),
          Text('De : $from', style: const TextStyle(fontSize: 20, color: Colors.white)),
          const SizedBox(height: 40),
          FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: red, padding: const EdgeInsets.symmetric(horizontal: 48, vertical: 20)),
              onPressed: seen,
              child: const Text('J’AI VU', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900))),
        ])),
      );
    }
    return Scaffold(
      appBar: AppBar(title: Text('Bonjour ${widget.name}'), backgroundColor: Colors.transparent),
      body: Column(children: [
        Padding(padding: const EdgeInsets.all(16), child: Text(info, style: const TextStyle(color: Colors.white70))),
        Expanded(child: ListView(children: [for (final h in history) ListTile(title: Text(h))])),
      ]),
    );
  }
}
