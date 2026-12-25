import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Phones stay in portrait and only reading screens may rotate; tablets rotate
/// everywhere.
abstract final class OrientationPolicy {
  static final Set<Object> _rotating = {};
  static final Set<Object> _immersive = {};
  static List<DeviceOrientation>? _applied;
  static bool _appliedImmersive = false;

  static bool isTablet(ui.FlutterView view) =>
      view.physicalSize.shortestSide / view.devicePixelRatio >= 600;

  static void apply() {
    final view = WidgetsBinding.instance.platformDispatcher.views.firstOrNull;
    final free = _rotating.isNotEmpty || (view != null && isTablet(view));
    final next = free
        ? DeviceOrientation.values
        : const [DeviceOrientation.portraitUp];
    if (_applied?.length != next.length) {
      _applied = next;
      SystemChrome.setPreferredOrientations(next);
    }
    final immersive = _immersive.isNotEmpty;
    if (immersive != _appliedImmersive) {
      _appliedImmersive = immersive;
      SystemChrome.setEnabledSystemUIMode(
        immersive ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
      );
    }
  }

  static void update(
    Object owner, {
    required bool rotate,
    required bool immersive,
  }) {
    rotate ? _rotating.add(owner) : _rotating.remove(owner);
    immersive ? _immersive.add(owner) : _immersive.remove(owner);
    apply();
  }
}

/// Lets [child] rotate while its route is on top, and optionally hides the
/// system bars.
class ReadingScope extends StatefulWidget {
  const ReadingScope({super.key, required this.child, this.immersive = false});

  final Widget child;
  final bool immersive;

  @override
  State<ReadingScope> createState() => _ReadingScopeState();
}

class _ReadingScopeState extends State<ReadingScope> {
  bool _current = true;

  void _sync() => OrientationPolicy.update(
    this,
    rotate: _current,
    immersive: _current && widget.immersive,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _current = ModalRoute.isCurrentOf(context) ?? true;
    _sync();
  }

  @override
  void didUpdateWidget(ReadingScope oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  @override
  void dispose() {
    OrientationPolicy.update(this, rotate: false, immersive: false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
