import 'dart:async';
import 'dart:isolate';
import 'dart:ui';
import 'package:flutter/widgets.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'app_runtime.dart';
import '../core/services/item_notification_background.dart';

class AppScope extends StatefulWidget {
  final AppRuntime runtime;
  final Widget child;
  final bool ownsRuntime;
  final Future<void> Function()? disposeDependencies;
  const AppScope({
    super.key,
    required this.runtime,
    required this.child,
    this.ownsRuntime = false,
    this.disposeDependencies,
  });
  @override
  State<AppScope> createState() => _AppScopeState();
}

class _AppScopeState extends State<AppScope> with WidgetsBindingObserver {
  ReceivePort? _notificationChanges;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.runtime.setForeground(
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed,
    );
    // إشعارات الخلفية والمنفذ المحلي خاصان بالتطبيق الأصلي، وليس المتصفح.
    if (kIsWeb) return;
    final port = ReceivePort();
    if (IsolateNameServer.registerPortWithName(
      port.sendPort,
      notificationChangesPort,
    )) {
      _notificationChanges = port;
      port.listen((_) {
        if (WidgetsBinding.instance.lifecycleState ==
            AppLifecycleState.resumed) {
          widget.runtime.refresh.refresh();
        }
      });
    } else {
      port.close();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    widget.runtime.setForeground(state == AppLifecycleState.resumed);
    if (state == AppLifecycleState.resumed) widget.runtime.refresh.refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.runtime.setForeground(false);
    if (_notificationChanges != null) {
      IsolateNameServer.removePortNameMapping(notificationChangesPort);
      _notificationChanges!.close();
    }
    if (widget.ownsRuntime) {
      unawaited(
        widget.runtime.close().then((_) => widget.disposeDependencies?.call()),
      );
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final runtime = widget.runtime;
    return MultiRepositoryProvider(
      providers: [
        RepositoryProvider.value(value: runtime),
        RepositoryProvider.value(value: runtime.repositories.queries),
      ],
      child: MultiBlocProvider(
        providers: [
          BlocProvider.value(value: runtime.auth),
          BlocProvider.value(value: runtime.preparation),
          BlocProvider.value(value: runtime.locale),
          BlocProvider.value(value: runtime.theme),
          BlocProvider.value(value: runtime.selection),
          BlocProvider.value(value: runtime.lock),
          BlocProvider.value(value: runtime.refresh),
          BlocProvider.value(value: runtime.banks),
          BlocProvider.value(value: runtime.cards),
          BlocProvider.value(value: runtime.finance),
          BlocProvider.value(value: runtime.items),
          BlocProvider.value(value: runtime.recurringItems),
          BlocProvider.value(value: runtime.creditRepayments),
          BlocProvider.value(value: runtime.investments),
          BlocProvider.value(value: runtime.profile),
          BlocProvider.value(value: runtime.budgets),
          BlocProvider.value(value: runtime.analytics),
          BlocProvider.value(value: runtime.cash),
          BlocProvider.value(value: runtime.salary),
          BlocProvider.value(value: runtime.transactions),
          BlocProvider.value(value: runtime.sms),
          BlocProvider.value(value: runtime.mappings),
          BlocProvider.value(value: runtime.filter),
          BlocProvider.value(value: runtime.chat),
        ],
        child: widget.child,
      ),
    );
  }
}
