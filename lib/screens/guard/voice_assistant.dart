import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:habitoliving_shared/services/app_services.dart';
import 'package:habitoliving_shared/services/media_service.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'tower_flat_selector.dart';
import 'visitor_camera_screen.dart';

class VoiceAssistant extends StatefulWidget {
  const VoiceAssistant({
    super.key,
    required this.hindi,
    required this.onChanged,
  });
  final bool hindi;
  final VoidCallback onChanged;
  @override
  State<VoiceAssistant> createState() => _VoiceAssistantState();
}

class _VoiceAssistantState extends State<VoiceAssistant>
    with WidgetsBindingObserver {
  static const root = '/guard/assistant';
  final api = AppServices.instance.api;
  final recorder = AudioRecorder();
  final player = AudioPlayer();
  final local = FlutterTts();
  final input = TextEditingController();
  Map<String, dynamic> draft = {};
  String? error;
  bool recording = false, busy = false, uncertain = false;
  int playback = 0, seconds = 0;
  double level = 0;
  StreamSubscription<Amplitude>? meter;
  Timer? limit;
  String t(String en, String hi) => widget.hindi ? hi : en;
  String get action => draft['action'] ?? '';
  String get state => draft['status'] ?? '';
  String get question => draft['question'] ?? '';
  String get message =>
      draft['message'] ??
      t('What would you like to do?', 'बताइए, क्या करना है?');
  bool get locked => uncertain || state == 'executing';
  Map<String, String> get meta => {
    'language': widget.hindi ? 'hi' : 'en',
    if (draft['id'] != null) ...{
      'id': draft['id'],
      'revision': '${draft['revision']}',
    },
  };
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) speak();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.paused) {
      silence();
      if (recording) {
        stopMeter();
        recorder.cancel();
        setState(() => recording = false);
      }
    }
  }

  void stopMeter() {
    limit?.cancel();
    meter?.cancel();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    playback++;
    stopMeter();
    input.dispose();
    if (recording) recorder.cancel();
    recorder.dispose();
    player.dispose();
    local.stop();
    if (draft['id'] != null && !locked && state != 'done') {
      api.delete('$root/${draft['id']}').catchError((_) {
        return null;
      });
    }
    super.dispose();
  }

  Future<void> silence() async {
    playback++;
    await Future.wait([player.stop(), local.stop()]);
  }

  Future<void> speak() async {
    final token = ++playback;
    try {
      await player.stop();
      await local.stop();
      final result = await api
          .post('$root/speech', body: meta)
          .timeout(const Duration(seconds: 5));
      if (!mounted || token != playback) return;
      if (result['audio'] != null) {
        await player.play(
          BytesSource(base64Decode(result['audio']), mimeType: 'audio/mpeg'),
        );
        return;
      }
    } catch (_) {}
    if (!mounted || token != playback) return;
    try {
      await local.setLanguage(widget.hindi ? 'hi-IN' : 'en-IN');
      if (mounted && token == playback) await local.speak(message);
    } catch (_) {}
  }

  Future<void> run(Future<void> Function() operation) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await silence();
      if (mounted) await operation();
    } catch (_) {
      if (mounted) {
        setState(
          () => error = locked
              ? t(
                  'Check the result before trying again.',
                  'पहले अनुरोध की स्थिति जाँचें।',
                )
              : t(
                  'Could not continue. Retry or use the form.',
                  'फिर कोशिश करें या फ़ॉर्म खोलें।',
                ),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> start() async {
    if (!await recorder.hasPermission()) {
      if (mounted) {
        setState(
          () => error = t(
            'Allow microphone access in Settings.',
            'सेटिंग्स में माइक्रोफ़ोन की अनुमति दें।',
          ),
        );
      }
      return;
    }
    final dir = await getTemporaryDirectory();
    if (!mounted) return;
    await recorder.start(
      const RecordConfig(
        encoder: AudioEncoder.wav,
        numChannels: 1,
        sampleRate: 16000,
      ),
      path: '${dir.path}/guard-voice.wav',
    );
    if (!mounted) {
      await recorder.cancel();
      return;
    }
    HapticFeedback.lightImpact();
    setState(() {
      recording = true;
      seconds = 0;
      level = 0;
    });
    int quiet = 0, heard = 0;
    meter = recorder
        .onAmplitudeChanged(const Duration(milliseconds: 150))
        .listen((v) {
          if (!mounted || !recording || busy) return;
          setState(() => level = ((v.current + 60) / 60).clamp(0, 1));
          if (v.current > -38) {
            heard++;
            quiet = 0;
          } else {
            quiet++;
          }
          if (heard >= 3 && quiet >= 15) run(stop);
        });
    limit = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || !recording) return;
      setState(() => seconds++);
      if (seconds >= 30) run(stop);
    });
  }

  Future<void> stop() async {
    stopMeter();
    setState(() => recording = false);
    final path = await recorder.stop();
    HapticFeedback.lightImpact();
    if (path == null) throw StateError('Recording lost');
    final file = File(path);
    final bytes = await file.readAsBytes().whenComplete(() => file.delete());
    if (!mounted) return;
    if (bytes.length < 5000) {
      setState(() => error = t('Please speak again.', 'फिर से बोलें।'));
      return;
    }
    if (state == 'confirm') uncertain = true;
    accept(
      await api.upload(
        '$root/turn',
        bytes: bytes,
        fileName: 'speech.wav',
        fieldName: 'audio',
        mimeType: 'audio/wav',
        extra: meta,
      ),
    );
  }

  void accept(dynamic result) {
    if (!mounted) return;
    setState(() {
      draft = Map<String, dynamic>.from(result);
      uncertain = false;
      input.clear();
    });
    if (state == 'done') widget.onChanged();
    if (state == 'cancelled') {
      Navigator.pop(context);
      return;
    }
    speak();
  }

  Future<void> send(String command, {String? value, String? field}) async {
    if (command == 'confirm') uncertain = true;
    accept(
      await api.post(
        '$root/turn',
        body: {...meta, 'command': command, 'value': ?value, 'field': ?field},
      ),
    );
  }

  Future<void> photo() async {
    final file = await Navigator.push<PickedFile>(
      context,
      MaterialPageRoute(
        builder: (_) =>
            VisitorCameraScreen(deliveryPhoto: action == 'delivery'),
      ),
    );
    if (file == null || !mounted) return;
    final id = await AppServices.instance.media.upload(
      file,
      purpose: UploadPurpose.visitor,
      visibility: action == 'delivery' ? 'PRIVATE' : 'SOCIETY',
    );
    if (mounted) await send('edit', field: 'photo', value: id);
  }

  String label(String key) => switch (key) {
    'mobile' => t('Mobile', 'मोबाइल'),
    'name' => t('Name', 'नाम'),
    'flat' => t('Flat', 'फ़्लैट'),
    'tower' => t('Tower', 'टावर'),
    'company' => t('Company', 'कंपनी'),
    'vehicle' => t('Vehicle', 'गाड़ी'),
    'photo' => t('Photo', 'फ़ोटो'),
    'type' => t('Purpose', 'उद्देश्य'),
    'role' => t('Work', 'काम'),
    'presence' => t('Status', 'स्थिति'),
    'brand' => t('Delivery service', 'डिलीवरी सेवा'),
    'delivery' => t('Delivery', 'डिलीवरी'),
    'visitor' => t('Visitor', 'आगंतुक'),
    'pass' => t('Verify pass', 'पास जाँचें'),
    'help' || 'attendance' => t('Daily Help', 'डेली हेल्प'),
    _ => t('Voice assistant', 'वॉइस असिस्टेंट'),
  };
  Future<void> edit(String key, String current) async {
    final ctrl = TextEditingController(text: current);
    final value = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(label(key)),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          keyboardType: key == 'mobile'
              ? TextInputType.phone
              : TextInputType.text,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(t('Cancel', 'रद्द करें')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: Text(t('Save', 'सहेजें')),
          ),
        ],
      ),
    );
    if (mounted && value != null) {
      await run(() => send('edit', field: key, value: value));
    }
  }

  @override
  Widget build(BuildContext context) {
    final fields = Map<String, dynamic>.from(draft['fields'] ?? {});
    final done = state == 'done',
        handoff = state == 'handoff',
        confirm = state == 'confirm';
    // Older servers may include the rejected answer in the draft.
    if (state == 'input') fields.remove(question);
    final verification = action == 'pass' || action == 'help';
    final confirmation = switch (action) {
      'pass' => t('Verify pass', 'पास जाँचें'),
      'help' =>
        draft['operation'] == 'out'
            ? t('Check out', 'चेक आउट करें')
            : t('Check in', 'चेक इन करें'),
      'attendance' => t('Mark attendance', 'उपस्थिति दर्ज करें'),
      _ => t('Send for approval', 'अनुमति के लिए भेजें'),
    };
    final disabled = busy || recording;
    final green = GateStyle.green;
    return PopScope(
      canPop: !busy,
      child: SafeArea(
        child: Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Icon(Icons.graphic_eq_rounded, color: green),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        label(action),
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ),
                    IconButton(
                      tooltip: t('Repeat', 'दोहराएँ'),
                      onPressed: disabled ? null : speak,
                      icon: const Icon(Icons.volume_up_rounded),
                    ),
                    IconButton(
                      tooltip: t('Close', 'बंद करें'),
                      onPressed: busy ? null : () => Navigator.pop(context),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
                const Divider(),
                if (done)
                  AssistantReceipt(
                    hindi: widget.hindi,
                    message: message,
                    status: draft['result'] ?? '',
                    destination: draft['destination'] ?? '',
                    name: fields['name'] ?? '',
                    company: fields['company'] ?? '',
                  )
                else
                  for (final entry in fields.entries)
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(Icons.check_circle_outline, color: green),
                      title: Text(label(entry.key)),
                      trailing: Text(
                        '${entry.value}',
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      onTap:
                          disabled ||
                              locked ||
                              done ||
                              verification ||
                              entry.key == 'brand' ||
                              entry.key == 'photo'
                          ? null
                          : () => edit(entry.key, entry.value.toString()),
                    ),
                if (!done)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    child: Text(
                      busy && confirm
                          ? t('Checking your request…', 'अनुरोध जाँच रहे हैं…')
                          : recording
                          ? t(
                              'Listening…  ${seconds}s',
                              'सुन रहा हूँ…  ${seconds}s',
                            )
                          : message,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                if (error != null)
                  Text(error!, style: TextStyle(color: GateStyle.red)),
                if (busy)
                  const LinearProgressIndicator()
                else if (locked)
                  FilledButton(
                    onPressed: () => run(
                      () async => accept(await api.get('$root/${draft['id']}')),
                    ),
                    child: Text(t('Check status', 'स्थिति जाँचें')),
                  )
                else if (done || handoff)
                  FilledButton(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(56),
                      backgroundColor: green,
                      foregroundColor: Colors.white,
                    ),
                    onPressed: () =>
                        Navigator.pop(context, handoff ? action : null),
                    child: Text(done ? t('Done', 'हो गया') : label(action)),
                  )
                else ...[
                  if (confirm && !recording)
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(56),
                        backgroundColor: green,
                        foregroundColor: Colors.white,
                      ),
                      onPressed: () => run(() => send('confirm')),
                      icon: const Icon(Icons.check_circle_outline),
                      label: Text(confirmation),
                    ),
                  if (recording)
                    LinearProgressIndicator(value: level, color: GateStyle.red),
                  const SizedBox(height: 14),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: recording ? GateStyle.red : green,
                      foregroundColor: Colors.white,
                      minimumSize: const Size(210, 62),
                    ),
                    onPressed: () => run(recording ? stop : start),
                    icon: Icon(
                      recording ? Icons.stop_rounded : Icons.mic_rounded,
                      size: 32,
                    ),
                    label: Text(
                      recording ? t('Stop', 'रोकें') : t('Speak', 'बोलें'),
                      style: const TextStyle(fontSize: 19),
                    ),
                  ),
                  if (!recording) ...[
                    if (verification && confirm)
                      TextButton.icon(
                        onPressed: () => run(() => send('changeCode')),
                        icon: const Icon(Icons.refresh_rounded),
                        label: Text(t('Use another code', 'दूसरा कोड डालें')),
                      ),
                    if (action == 'delivery' || action == 'visitor')
                      TextButton.icon(
                        onPressed: () => run(photo),
                        icon: const Icon(Icons.camera_alt_outlined),
                        label: Text(t('Take photo', 'फ़ोटो लें')),
                      ),
                    if (!confirm && question != 'photo')
                      TextField(
                        controller: input,
                        obscureText: question == 'code',
                        enableSuggestions: question != 'code',
                        autocorrect: question != 'code',
                        keyboardType: question == 'mobile' || question == 'code'
                            ? TextInputType.phone
                            : TextInputType.text,
                        decoration: InputDecoration(
                          hintText: question == 'code'
                              ? t('Or enter six digits', 'या छह अंक डालें')
                              : t('Or type an answer', 'या यहाँ लिखें'),
                          suffixIcon: IconButton(
                            icon: const Icon(Icons.send),
                            onPressed: () {
                              if (input.text.trim().isNotEmpty) {
                                run(
                                  () =>
                                      send('answer', value: input.text.trim()),
                                );
                              }
                            },
                          ),
                        ),
                      ),
                    if (action.isNotEmpty)
                      TextButton(
                        onPressed: () => Navigator.pop(context, action),
                        child: Text(
                          action == 'pass'
                              ? t(
                                  'Scan QR or enter code',
                                  'क्यू आर स्कैन करें या कोड डालें',
                                )
                              : t('Open manual form', 'फ़ॉर्म खोलें'),
                        ),
                      )
                    else
                      Wrap(
                        children: [
                          for (final a in [
                            'visitor',
                            'delivery',
                            'pass',
                            'attendance',
                          ])
                            TextButton(
                              onPressed: () => Navigator.pop(context, a),
                              child: Text(label(a)),
                            ),
                        ],
                      ),
                  ],
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class AssistantReceipt extends StatelessWidget {
  const AssistantReceipt({
    super.key,
    required this.hindi,
    required this.message,
    required this.status,
    required this.destination,
    required this.name,
    required this.company,
  });
  final bool hindi;
  final String message, status, destination, name, company;

  @override
  Widget build(BuildContext context) {
    String t(String en, String hi) => hindi ? hi : en;
    final green = GateStyle.green;
    final pending = status == 'PENDING_APPROVAL';
    final details = [
      company,
      name,
      destination,
    ].where((item) => item.isNotEmpty).join(' • ');
    return Semantics(
      liveRegion: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 24),
        child: Column(
          children: [
            CircleAvatar(
              radius: 38,
              backgroundColor: green.withValues(alpha: 0.12),
              child: Icon(Icons.check_rounded, size: 48, color: green),
            ),
            const SizedBox(height: 16),
            Text(
              pending ? t('Request sent', 'अनुरोध भेज दिया गया') : message,
              textAlign: TextAlign.center,
              style: Theme.of(
                context,
              ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
            ),
            if (details.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(
                  details,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 16),
                ),
              ),
            if (pending)
              Padding(
                padding: const EdgeInsets.only(top: 18),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(Icons.schedule_rounded, size: 20),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        t(
                          'Waiting for resident approval',
                          'निवासी की अनुमति का इंतज़ार है',
                        ),
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
