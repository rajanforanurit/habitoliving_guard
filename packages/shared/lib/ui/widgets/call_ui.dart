import 'dart:async';

import 'package:flutter/material.dart';

import '../../services/app_services.dart';
import '../../services/call_service.dart';
import '../tokens.dart';
import 'primitives.dart';

/// Mounted once above the signed-in shell (all three apps).
///
/// Opens [CallScreen] as a full-screen route on the root navigator whenever a
/// call starts (incoming or outgoing), so it shows above whatever screen the
/// user is on, and closes it when the call is over. Also re-checks for a
/// ringing call when the app comes back to the foreground.
class IncomingCallOverlay extends StatefulWidget {
  const IncomingCallOverlay({super.key, required this.child});
  final Widget child;

  @override
  State<IncomingCallOverlay> createState() => _IncomingCallOverlayState();
}

class _IncomingCallOverlayState extends State<IncomingCallOverlay>
    with WidgetsBindingObserver {
  bool _screenOpen = false;

  @override
  void initState() {
    super.initState();
    final calls = AppServices.instance.calls;
    calls.attach();
    calls.addListener(_onChange);
    WidgetsBinding.instance.addObserver(this);
    // A call may already be ringing (app opened from the call notification).
    WidgetsBinding.instance.addPostFrameCallback((_) => _onChange());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    final calls = AppServices.instance.calls;
    calls.removeListener(_onChange);
    calls.reset();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // Android often drops the socket in the background; reopen it.
      AppServices.instance.socket.reconnectIfDown();
      unawaited(AppServices.instance.calls.syncActive());
    }
  }

  void _onChange() {
    if (!mounted) return;
    final phase = AppServices.instance.calls.phase;
    final live = phase != CallPhase.idle && phase != CallPhase.ended;
    if (live && !_screenOpen) {
      _screenOpen = true;
      Navigator.of(context, rootNavigator: true)
          .push(
            MaterialPageRoute<void>(
              builder: (_) => const CallScreen(),
              fullscreenDialog: true,
            ),
          )
          .whenComplete(() => _screenOpen = false);
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// The call: who, its state, and the controls for that state.
///
/// Incoming: Decline / Answer. Outgoing, connecting and connected: Mute, End,
/// Speaker. Closes itself once the call is over.
class CallScreen extends StatefulWidget {
  const CallScreen({super.key});

  @override
  State<CallScreen> createState() => _CallScreenState();
}

class _CallScreenState extends State<CallScreen> {
  Timer? _tick;
  bool _popped = false;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
    AppServices.instance.calls.addListener(_onChange);
    // The call may have failed before this screen was built.
    WidgetsBinding.instance.addPostFrameCallback((_) => _onChange());
  }

  @override
  void dispose() {
    _tick?.cancel();
    AppServices.instance.calls.removeListener(_onChange);
    super.dispose();
  }

  void _onChange() {
    if (!mounted) return;
    if (AppServices.instance.calls.phase == CallPhase.idle) {
      if (_popped) return;
      _popped = true;
      Navigator.of(context).maybePop();
    } else {
      setState(() {});
    }
  }

  String _status(CallService calls) => switch (calls.phase) {
    CallPhase.outgoing => calls.call == null ? 'Calling…' : 'Ringing…',
    CallPhase.incoming => 'Incoming call…',
    CallPhase.connecting => 'Connecting…',
    CallPhase.connected => _elapsed(calls.connectedAt),
    CallPhase.ended => calls.endReason ?? 'Call ended',
    CallPhase.idle => '',
  };

  static String _elapsed(DateTime? since) {
    if (since == null) return 'Connected';
    final d = DateTime.now().difference(since);
    final m = d.inMinutes.toString().padLeft(2, '0');
    final s = (d.inSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  Future<void> _run(Future<void> Function() action) async {
    try {
      await action();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text('$e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final calls = AppServices.instance.calls;
    final phase = calls.phase;
    final live = phase == CallPhase.connected;
    final over = phase == CallPhase.idle || phase == CallPhase.ended;
    return PopScope(
      canPop: over,
      child: Scaffold(
        backgroundColor: const Color(0xFF101418),
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(Tokens.space6),
            child: Column(
              children: [
                const SizedBox(height: Tokens.space4),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: const [
                    Icon(Icons.lock_outline, size: 14, color: Colors.white54),
                    SizedBox(width: 6),
                    Text(
                      'Habito Living call · over the internet',
                      style: TextStyle(fontSize: 12, color: Colors.white54),
                    ),
                  ],
                ),
                const Spacer(),
                InitialsAvatar(name: calls.peerName, size: 104),
                const SizedBox(height: Tokens.space6),
                Text(
                  calls.peerName,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.w600,
                    color: Colors.white,
                  ),
                ),
                if (calls.peerLabel != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      calls.peerLabel!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white70),
                    ),
                  ),
                const SizedBox(height: Tokens.space3),
                Text(
                  _status(calls),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 15,
                    color: phase == CallPhase.ended
                        ? const Color(0xFFFFB4A9)
                        : Colors.white70,
                  ),
                ),
                const Spacer(),
                if (phase == CallPhase.incoming)
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      CallRoundButton(
                        icon: Icons.call_end,
                        label: 'Decline',
                        color: Tokens.danger,
                        onTap: () => _run(calls.reject),
                      ),
                      CallRoundButton(
                        icon: Icons.call,
                        label: 'Answer',
                        color: Tokens.positive,
                        onTap: () => _run(calls.accept),
                      ),
                    ],
                  )
                else if (!over)
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      CallRoundButton(
                        icon: calls.muted ? Icons.mic_off : Icons.mic,
                        label: calls.muted ? 'Unmute' : 'Mute',
                        active: calls.muted,
                        onTap: live ? () => _run(calls.toggleMute) : null,
                      ),
                      CallRoundButton(
                        icon: Icons.call_end,
                        label: phase == CallPhase.outgoing ? 'Cancel' : 'End',
                        color: Tokens.danger,
                        onTap: () => _run(calls.hangUp),
                      ),
                      CallRoundButton(
                        icon: calls.speaker ? Icons.volume_up : Icons.volume_down,
                        label: 'Speaker',
                        active: calls.speaker,
                        onTap: (live || phase == CallPhase.connecting)
                            ? () => _run(calls.toggleSpeaker)
                            : null,
                      ),
                    ],
                  )
                else
                  TextButton(
                    onPressed: () => Navigator.of(context).maybePop(),
                    child: const Text(
                      'Close',
                      style: TextStyle(color: Colors.white70),
                    ),
                  ),
                const SizedBox(height: Tokens.space6),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Round call-control button (mute, end, speaker, answer, decline).
class CallRoundButton extends StatelessWidget {
  const CallRoundButton({
    super.key,
    required this.icon,
    required this.label,
    this.onTap,
    this.color,
    this.active = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final Color? color;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Material(
          color: color ?? (active ? Colors.white : Colors.white24),
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: SizedBox(
              width: 68,
              height: 68,
              child: Icon(
                icon,
                color: color != null
                    ? Colors.white
                    : (active
                          ? Colors.black
                          : (enabled ? Colors.white : Colors.white38)),
                size: 28,
              ),
            ),
          ),
        ),
        const SizedBox(height: Tokens.space2),
        Text(
          label,
          style: const TextStyle(fontSize: 12, color: Colors.white70),
        ),
      ],
    );
  }
}
