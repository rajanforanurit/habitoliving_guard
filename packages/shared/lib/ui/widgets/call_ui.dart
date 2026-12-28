import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../services/app_services.dart';
import '../../services/auth_service.dart';
import '../../services/call_service.dart';
import '../../services/calls/call_readiness.dart';
import '../tokens.dart';
import 'authed_image.dart';
import 'call_setup_screen.dart';
import 'primitives.dart';

/// Mounted once above the signed-in shell (all three apps).
///
/// Opens [CallScreen] as a full-screen route on the root navigator whenever a
/// call starts (incoming or outgoing), so it shows above whatever screen the
/// user is on, and closes it when the call is over. Only one call screen is
/// ever open. CallService itself follows the app going to the background and
/// back (to switch between in-app and native ringing, and to re-check for a
/// ringing call).
class IncomingCallOverlay extends StatefulWidget {
  const IncomingCallOverlay({
    super.key,
    required this.child,
    this.runCallSetup = true,
  });
  final Widget child;

  /// Whether to show the app's own call setup screen on first launch (and the
  /// daily "Calls can't reach you" reminder). The guard app turns this off: it
  /// asks with Android's own permission dialogs instead and keeps the switches
  /// on its Profile page.
  final bool runCallSetup;

  @override
  State<IncomingCallOverlay> createState() => _IncomingCallOverlayState();
}

class _IncomingCallOverlayState extends State<IncomingCallOverlay> {
  bool _screenOpen = false;

  @override
  void initState() {
    super.initState();
    final calls = AppServices.instance.calls;
    calls.attach();
    calls.addListener(_onChange);
    // A call may already be ringing (app opened from the call notification).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _onChange();
      unawaited(_prepareForCalls());
    });
  }

  @override
  void dispose() {
    final calls = AppServices.instance.calls;
    calls.removeListener(_onChange);
    // Only drop the call on sign-out. The shell is also rebuilt when the
    // theme changes, and that must not hang up a call in progress.
    if (AppServices.instance.auth.status.value != AuthStatus.authenticated) {
      calls.reset();
    }
    super.dispose();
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

  /// First launch after sign-in: the call setup screen, which explains and
  /// then asks for everything a call needs while the app is closed
  /// (notifications, microphone, full screen, battery, auto-start). Later
  /// launches: only a reminder when something essential was turned off.
  Future<void> _prepareForCalls() async {
    if (!mounted || !widget.runCallSetup) return;
    await CallSetupFlow.runAfterSignIn(context);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// The call: who (name, photo, flat / role), its state, and the controls for
/// that state.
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
    // An answered call opens the app; show it over the lock screen instead of
    // waiting behind the PIN, for as long as this screen is up.
    unawaited(CallReadiness.instance.keepCallOverLockScreen(true));
    AppServices.instance.calls.addListener(_onChange);
    // The call may have failed before this screen was built.
    WidgetsBinding.instance.addPostFrameCallback((_) => _onChange());
  }

  @override
  void dispose() {
    _tick?.cancel();
    AppServices.instance.calls.removeListener(_onChange);
    unawaited(CallReadiness.instance.keepCallOverLockScreen(false));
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
    CallPhase.incoming => 'Incoming voice call',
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
                CallAvatar(
                  name: calls.peerName,
                  fileId: calls.peerAvatarFileId,
                  url: calls.peerAvatarUrl,
                  size: 112,
                  pulsing: phase == CallPhase.incoming,
                ),
                const SizedBox(height: Tokens.space6),
                Text(
                  calls.peerName,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.w500,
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

/// The other person's profile photo, or their initials when there is none.
/// [pulsing]: soft rings around it while the call is ringing.
class CallAvatar extends StatefulWidget {
  const CallAvatar({
    super.key,
    required this.name,
    this.fileId,
    this.url,
    this.size = 104,
    this.pulsing = false,
  });

  final String name;
  final String? fileId;
  final String? url;
  final double size;
  final bool pulsing;

  @override
  State<CallAvatar> createState() => _CallAvatarState();
}

class _CallAvatarState extends State<CallAvatar>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1600),
  );

  @override
  void initState() {
    super.initState();
    if (widget.pulsing) _pulse.repeat();
  }

  @override
  void didUpdateWidget(covariant CallAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.pulsing && !_pulse.isAnimating) {
      _pulse.repeat();
    } else if (!widget.pulsing && _pulse.isAnimating) {
      _pulse
        ..stop()
        ..value = 0;
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  Widget _photo() {
    final size = widget.size;
    final initials = InitialsAvatar(name: widget.name, size: size);
    final url = widget.url;
    if (url != null) {
      return ClipOval(
        child: Image.network(
          url,
          width: size,
          height: size,
          fit: BoxFit.cover,
          errorBuilder: (context, error, stackTrace) => initials,
        ),
      );
    }
    final fileId = widget.fileId;
    if (fileId != null) {
      return AuthedImage(
        fileId: fileId,
        width: size,
        height: size,
        borderRadius: BorderRadius.circular(size),
        fallback: initials,
      );
    }
    return initials;
  }

  @override
  Widget build(BuildContext context) {
    final size = widget.size;
    final extent = size * 1.6;
    return SizedBox(
      width: extent,
      height: extent,
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (widget.pulsing)
            AnimatedBuilder(
              animation: _pulse,
              builder: (context, _) {
                final t = _pulse.value;
                return Container(
                  width: size + (extent - size) * t,
                  height: size + (extent - size) * t,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.white.withValues(alpha: 0.12 * (1 - t)),
                  ),
                );
              },
            ),
          _photo(),
        ],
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
