import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../catalog_ui/catalog_scope.dart';
import '../data/models.dart';
import '../theme/app_theme.dart';
import '../ui/history_screen.dart';
import '../ui/plan_screen.dart';
import '../ui/profile_screen.dart';
import '../ui/progress_screen.dart';
import '../ui/today_screen.dart';
import '../session/session_manager.dart';
import '../theme/motion.dart';
import '../theme/workout_canvas.dart';
import '../util/timing_log.dart';
import '../widgets/settle.dart';
import '../widgets/w_toast.dart';
import 'back_dispatch.dart';
import 'session_launcher.dart' as launcher;
import 'session_indicator.dart';
import 'w_tab_bar.dart';

/// The five destination shell. Today remains the home index so Android Back
/// and the Plan editor guard retain their existing priority.
class AppShell extends StatefulWidget {
  const AppShell({super.key, this.onLogout, this.auth});

  /// Called (awaited) when the user logs out via the Profile screen.
  final Future<void> Function()? onLogout;

  /// The authenticated user store — forwarded to ProfileScreen for email display.
  final Object? auth;

  /// The current time Today, Progress and History read for their calendar
  /// day, weeks and windows; null reads [DateTime.now]. Tests fix it so a
  /// run cannot cross midnight or a week boundary.
  @visibleForTesting
  static DateTime Function()? clock;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell>
    with SingleTickerProviderStateMixin {
  /// The current tab. Only what shows the selection listens to it, so a tab
  /// switch rebuilds neither the shell nor the mounted tabs.
  final _tab = ValueNotifier<int>(0);

  /// The marker's position and the content's settle for a tab change, one
  /// clock for both. Its ticker runs only while a change moves.
  late final _settle = SettleClock(vsync: this, slot: WTabBar.slotOf(0));
  late final List<_TabVisible> _visible = [
    for (var i = 0; i < 5; i++) _TabVisible(_tab, i),
  ];
  bool _profileOpened = false;
  bool _planEditorOpen = false;

  /// How strong the waves behind the tabs are: Today and Plan have the most.
  final _waves = ValueNotifier<WaveLevel>(WaveLevel.home);

  /// The tabs whose page scrolls from the top of the screen and has left its
  /// resting place, so its content runs under the status bar.
  final _scrolledTabs = ValueNotifier<Set<int>>(const {});

  /// Whether the shown tab covers the whole canvas with its opaque fill, so
  /// the canvas is neither painted nor stepped: Plan while its day view or an
  /// editor is open (its header and body are then both opaque), at rest.
  /// While a change settles the content is shifted and the canvas shows at
  /// one edge; with a workout away the room above the content shows it too.
  final _canvasCovered = ValueNotifier<bool>(false);

  SessionManager? _manager;

  /// Whether a workout runs with its screen closed, as the shell shows it:
  /// the indicator and the room kept for it on the tabs other than Today.
  /// It changes only while the workout route covers the shell
  /// ([CoveredValue]).
  CoveredValue<bool>? _away;

  /// What the tab content's top inset follows.
  Listenable? _inset;

  /// What the status bar's strip follows.
  Listenable? _strip;

  /// From a Start tap until the workout's screen has opened, or the start
  /// has ended without one: Today's Start control shows it is busy and a
  /// second start is ignored.
  final _starting = ValueNotifier<bool>(false);

  /// A start that returns to Today once its screen covers the shell.
  bool _homeWhenOpen = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final manager = Provider.of<SessionManager>(context, listen: false);
    if (identical(manager, _manager)) return;
    _manager?.routeState.removeListener(_routeChanged);
    _away?.dispose();
    _manager = manager..routeState.addListener(_routeChanged);
    final away = _away = CoveredValue<bool>(
      manager,
      (m) => m.active != null && m.routeState.value != WorkoutRouteState.open,
    )..addListener(_syncCanvasCovered);
    _inset = Listenable.merge([_tab, away]);
    _strip = Listenable.merge([_tab, away, _scrolledTabs]);
    _syncCanvasCovered();
  }

  void _syncCanvasCovered() {
    final index = _tab.value;
    _canvasCovered.value =
        index == 3 &&
        _planEditorOpen &&
        !_settle.moving &&
        !(_away?.value ?? true);
  }

  void _routeChanged() {
    if (_manager?.routeState.value != WorkoutRouteState.open) return;
    _starting.value = false;
    if (_homeWhenOpen) {
      _homeWhenOpen = false;
      _selectTab(0);
    }
  }

  @override
  void initState() {
    super.initState();
    _tab.addListener(_syncWaves);
    _tab.addListener(_syncCanvasCovered);
    // The clock notifies in every frame of a settle; the value changes only
    // as it starts and as it comes to rest.
    _settle.addListener(_syncCanvasCovered);
    // After Today's first frame the catalog's search index for the language
    // in use is built when nothing animates, so the exercise picker's first
    // frame finds it ready. Reading the scope without depending on it keeps
    // the shell from rebuilding when the catalog state notifies.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      context
          .getInheritedWidgetOfExactType<CatalogScope>()
          ?.notifier
          ?.buildIndexWhenIdle(Localizations.localeOf(context).languageCode);
    });
  }

  void _syncWaves() => _waves.value = switch (_tab.value) {
    0 || 3 => WaveLevel.home,
    _ => WaveLevel.page,
  };

  /// Follows whether [tab]'s page is scrolled away from its top. A list
  /// below a fixed header never reaches the status bar and does not count.
  bool _onPageMetrics(int tab, ScrollMetrics metrics, BuildContext? page) {
    if (metrics.axis != Axis.vertical) return false;
    final box = page?.findRenderObject();
    final frame = _tabContent.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.attached || frame == null) return false;
    if (box.localToGlobal(Offset.zero, ancestor: frame).dy >=
        MediaQuery.paddingOf(context).top) {
      return false;
    }
    final scrolled = metrics.extentBefore > 0;
    final tabs = _scrolledTabs.value;
    if (tabs.contains(tab) != scrolled) {
      _scrolledTabs.value = {
        for (final other in tabs)
          if (other != tab) other,
        if (scrolled) tab,
      };
    }
    return false;
  }

  Widget _tabPage(int tab, Widget child) =>
      NotificationListener<ScrollMetricsNotification>(
        onNotification: (n) => _onPageMetrics(tab, n.metrics, n.context),
        child: NotificationListener<ScrollUpdateNotification>(
          onNotification: (n) => _onPageMetrics(tab, n.metrics, n.context),
          child: child,
        ),
      );

  final _tabContent = GlobalKey();

  final _planKey = GlobalKey<PlanScreenState>();
  final _progressKey = GlobalKey<ProgressScreenState>();

  /// The tab screens, built once (and again only when the shell's own
  /// arguments change), so the IndexedStack keeps identical children.
  List<Widget>? _tabs;

  @override
  void didUpdateWidget(AppShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.auth, widget.auth) ||
        oldWidget.onLogout != widget.onLogout) {
      _tabs = null;
    }
  }

  @override
  void dispose() {
    for (final visible in _visible) {
      visible.dispose();
    }
    _tab.removeListener(_syncWaves);
    _tab.removeListener(_syncCanvasCovered);
    _tab.dispose();
    _settle.removeListener(_syncCanvasCovered);
    _settle.dispose();
    _waves.dispose();
    _scrolledTabs.dispose();
    _canvasCovered.dispose();
    _manager?.routeState.removeListener(_routeChanged);
    _away?.dispose();
    _starting.dispose();
    super.dispose();
  }

  List<Widget> _buildTabs() => [
    for (final (tab, page) in _tabPages().indexed) _tabPage(tab, page),
  ];

  List<Widget> _tabPages() => [
    TodayScreen(
      visibility: _visible[0],
      clock: AppShell.clock,
      onStart: _start,
      onOpenPlan: _openPlan,
      onOpenExercise: _openExercise,
      onOpenProfile: _openProfile,
      onResume: _resume,
      starting: _starting,
      auth: widget.auth,
    ),
    ProgressScreen(
      key: _progressKey,
      visibility: _visible[1],
      clock: AppShell.clock,
    ),
    HistoryScreen(visibility: _visible[2], clock: AppShell.clock),
    PlanScreen(
      key: _planKey,
      onStartDay: _start,
      onEditorChanged: _planEditorChanged,
    ),
    if (_profileOpened)
      ProfileScreen(
        onClose: _openToday,
        onLogout: widget.onLogout,
        auth: widget.auth,
      )
    else
      const SizedBox.shrink(),
  ];

  /// Today hero Start button: start the given (or custom) session; return to
  /// Today, under the workout's screen once it covers the shell, or after a
  /// start that opened none.
  Future<void> _start(DayTemplate? day) async {
    if (_starting.value) return;
    _starting.value = true;
    _homeWhenOpen = true;
    var openPlan = false;
    try {
      await launcher.startSession(
        context,
        template: day,
        onOpenPlan: () => openPlan = true,
      );
    } finally {
      _homeWhenOpen = false;
      if (mounted) _starting.value = false;
    }
    if (mounted) {
      _selectTab(openPlan ? 3 : 0);
    }
  }

  void _resume() {
    final m = context.read<SessionManager>();
    launcher.openActiveSession(context, m);
  }

  void _planEditorChanged(bool open) {
    _planEditorOpen = open;
    _syncCanvasCovered();
  }

  /// Switches to the Progress tab with the given exercise or bodyweight target.
  void _openExercise(String exId) {
    _progressKey.currentState?.openTarget(exId);
    _selectTab(1);
  }

  void _openToday() => _selectTab(0);

  void _openPlan() => _selectTab(3);

  /// The avatar and bottom destination share the same Profile tab.
  void _openProfile() => _selectTab(4);

  /// The tabs' names in the timing log, by index.
  static const _tabNames = ['today', 'progress', 'history', 'plan', 'profile'];

  void _selectTab(int index) {
    if (index == 4 && !_profileOpened) {
      // Profile is built on its first visit; the other tabs keep theirs.
      setState(() {
        _profileOpened = true;
        _tabs = null;
      });
    }
    if (index != _tab.value) {
      // A tab changed under the workout's screen shows at once, and is not
      // moving when the screen leaves.
      final seen = _manager!.routeState.value == WorkoutRouteState.closed;
      if (timingLogEnabled) markTimingNavigation('tab-${_tabNames[index]}');
      _settle.moveTo(
        WTabBar.slotOf(index),
        duration: seen ? Motion.of(context, Motion.fast) : Duration.zero,
      );
    }
    _tab.value = index;
  }

  /// Back on Today while a Plan editor holds unsaved edits: shows the
  /// editor and asks, and finishes the exit only if the edits are discarded.
  Future<void> _confirmExit() async {
    _selectTab(3);
    final closed = await _planKey.currentState?.requestClose() ?? false;
    if (!mounted) {
      return;
    }
    if (closed) {
      SystemNavigator.pop();
    }
  }

  void _onPop(bool didPop, Object? _) {
    if (didPop) {
      return;
    }
    final index = _tab.value;
    final tabHandled =
        index == 3 && (_planKey.currentState?.handleBack() ?? false);
    switch (decideBack(
      tabHandled: tabHandled,
      tabIndex: index,
      // The hidden tab's typed values are already committed: it lost
      // focus when it was left.
      planEditsAtRisk: _planKey.currentState?.hasUnsavedEdits ?? false,
    )) {
      case BackAction.none:
        break;
      case BackAction.goHome:
        _selectTab(0);
      case BackAction.confirmExit:
        unawaited(_confirmExit());
      case BackAction.exit:
        SystemNavigator.pop();
    }
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  // Toasts this Scaffold shows float above the tab bar.
  @override
  Widget build(BuildContext context) =>
      ToastTabBarClearance(child: _buildShell(context));

  Widget _buildShell(BuildContext context) {
    final away = _away!;
    final tabs = _tabs ??= _buildTabs();
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: _onPop,
      child: Scaffold(
        extendBody: true,
        // Each part that shows the current tab listens to it on its own, so
        // a tab switch rebuilds only those parts.
        body: ValueListenableBuilder<WaveLevel>(
          valueListenable: _waves,
          builder: (context, level, child) => WorkoutCanvas(
            level: level,
            covered: _canvasCovered,
            moving: () => _settle.moving,
            child: child!,
          ),
          child: Stack(
            children: [
              ListenableBuilder(
                listenable: _inset!,
                builder: (context, _) {
                  final index = _tab.value;
                  // The tabs read the clock too: the character body holds
                  // its native update while a change moves.
                  return SettleScope(
                    clock: _settle,
                    child: SettleTransform(
                      clock: _settle,
                      child: Padding(
                        padding: EdgeInsets.only(
                          top: away.value && index != 0 ? 60 : 0,
                        ),
                        child: IndexedStack(
                          key: _tabContent,
                          index: index,
                          children: tabs,
                        ),
                      ),
                    ),
                  );
                },
              ),
              // A strip under the status bar, so scrolled content doesn't run
              // behind the clock and icons. At the top of a page nothing is
              // under it and the waves reach the screen's edge; a workout
              // away moves every page but Today's below it.
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                height: MediaQuery.paddingOf(context).top,
                child: ListenableBuilder(
                  listenable: _strip!,
                  builder: (context, _) {
                    final tab = _tab.value;
                    return Visibility(
                      visible:
                          _scrolledTabs.value.contains(tab) &&
                          !(away.value && tab != 0),
                      child: IgnorePointer(
                        child: ColoredBox(
                          key: const Key('status-bar-scrim'),
                          color: context.tokens.bg,
                        ),
                      ),
                    );
                  },
                ),
              ),
              // Workout-in-progress indicator: compact, top-right, on every
              // tab EXCEPT Today (index 0), where the resume hero covers it.
              ListenableBuilder(
                listenable: _inset!,
                builder: (context, _) {
                  if (!away.value || _tab.value == 0) {
                    return const SizedBox.shrink();
                  }
                  return Builder(
                    builder: (context) {
                      final manager = context.watch<SessionManager>();
                      final c = manager.active;
                      if (c == null) {
                        return const SizedBox.shrink();
                      }
                      return Positioned(
                        top: MediaQuery.paddingOf(context).top + 8,
                        right: 16,
                        child: SessionIndicator(
                          startedAt: c.draft.startedAt,
                          restStart: c.restStart,
                          restTotal: c.restTotal,
                          onTap: () =>
                              launcher.openActiveSession(context, manager),
                        ),
                      );
                    },
                  );
                },
              ),
              Align(
                alignment: Alignment.bottomCenter,
                child: ValueListenableBuilder<int>(
                  valueListenable: _tab,
                  builder: (context, index, _) => WTabBar(
                    currentIndex: index,
                    onTab: _selectTab,
                    position: _settle,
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

/// Whether one tab is the current one: notifies only when that changes.
class _TabVisible extends ChangeNotifier implements ValueListenable<bool> {
  _TabVisible(this._tab, this._index) : _value = _tab.value == _index {
    _tab.addListener(_changed);
  }

  final ValueListenable<int> _tab;
  final int _index;
  bool _value;

  @override
  bool get value => _value;

  void _changed() {
    final value = _tab.value == _index;
    if (value == _value) return;
    _value = value;
    notifyListeners();
  }

  @override
  void dispose() {
    _tab.removeListener(_changed);
    super.dispose();
  }
}
