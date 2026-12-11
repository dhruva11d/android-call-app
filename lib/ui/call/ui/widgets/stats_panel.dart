import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';

import '../../cubit/media_cubit.dart';

/// A tap shows live WebRTC statistics, refreshed every second; another tap hides them.
class StatsPanel extends StatefulWidget {
  const StatsPanel({super.key});

  @override
  State<StatsPanel> createState() => _StatsPanelState();
}

class _StatsPanelState extends State<StatsPanel> {
  Timer? _timer;
  List<String> _lines = const [];

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _toggle() {
    if (_timer != null) {
      _timer!.cancel();
      setState(() {
        _timer = null;
        _lines = const [];
      });
      return;
    }
    final cubit = context.read<MediaCubit>();
    setState(() {
      _timer = Timer.periodic(const Duration(seconds: 1), (timer) async {
        final lines = await cubit.stats();
        if (!mounted || !timer.isActive) return;
        // Also to the phone's log, in release builds too, so a PC can record a test over adb. Numbers only.
        if (lines.isNotEmpty) debugPrint('STATS ${lines.join(' | ')}');
        setState(() => _lines = lines);
      });
    });
  }

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_lines.isNotEmpty)
            Container(
              color: Colors.black54,
              padding: EdgeInsets.all(8.r),
              child: Text(_lines.join('\n'), style: TextStyle(fontSize: 12.sp, fontFamily: 'monospace')),
            ),
          IconButton(
            tooltip: 'Statistics',
            color: Colors.white,
            icon: Icon(_timer == null ? Icons.query_stats : Icons.close),
            onPressed: _toggle,
          ),
        ],
      );
}
