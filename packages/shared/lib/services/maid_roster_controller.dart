import 'package:flutter/widgets.dart';

import '../models/maid.dart';
import 'api/maids_api.dart';
import 'socket_service.dart';

class MaidRosterController extends ChangeNotifier with WidgetsBindingObserver {
  MaidRosterController(this.api, this._socket) {
    WidgetsBinding.instance.addObserver(this);
    _stopListening = _socket.on(
      Events.domesticHelpRosterChanged,
      (_) => reload(),
    );
    _stopListeningForReconnect = _socket.on(Events.ready, (_) => reload());
    reload();
  }

  final MaidsApi api;
  final SocketService _socket;
  late final VoidCallback _stopListening;
  late final VoidCallback _stopListeningForReconnect;
  MaidRoster? roster;
  Object? error;
  Future<void>? _inFlight;
  bool _reloadPending = false;
  bool _disposed = false;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) reload();
  }

  Future<void> reload() {
    _reloadPending = true;
    return _inFlight ??= _load();
  }

  Future<void> _load() async {
    do {
      _reloadPending = false;
      try {
        final result = await api.roster();
        if (_disposed) return;
        roster = result;
        error = null;
      } catch (failure) {
        if (_disposed) return;
        error = failure;
      }
      notifyListeners();
    } while (_reloadPending && !_disposed);
    _inFlight = null;
  }

  @override
  void dispose() {
    _disposed = true;
    _stopListening();
    _stopListeningForReconnect();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}
