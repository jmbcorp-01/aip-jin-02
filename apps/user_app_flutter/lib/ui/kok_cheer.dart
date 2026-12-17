import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:nod_ui/nod_ui.dart';

import '../api/aip_api.dart';
import '../main.dart';
import 'jelly.dart';

/// 모은 리워드를 받을 수 있게 되면(출금 스위치가 켜져 있고 최소 금액을 넘으면)
/// 앱을 열 때 콕이 위에서 토스트로 나와 3초 동안 축하 춤을 춘다. 앱을 켤 때마다 한 번.
/// 누르면 리워드 탭으로 간다.
class KokCheer {
  KokCheer._();

  /// 이번 실행에서 이미 보여 줬는지
  static bool shown = false;

  /// 춤추는 시간
  static const dance = Duration(seconds: 3);

  /// 받을 수 있는 금액. 못 받으면 null
  static int? withdrawable(Json ledger) {
    final payout = ((ledger['program'] as Map?)?['payout'] as Map?) ?? gateway.reward('payout');
    if (payout['bank_withdraw'] != true && payout['in_app_spend'] != true) return null;
    final balance = (((ledger['balance'] as Map?)?['amount'] as num?) ?? 0).toInt();
    final min = ((payout['min_withdraw'] as num?) ?? 0).toInt();
    return balance > 0 && balance >= min ? balance : null;
  }

  /// 리워드 원장을 보고, 받을 수 있으면 토스트를 띄운다
  static Future<void> maybeShow(BuildContext context, {required VoidCallback onOpen}) async {
    if (shown) return;
    final Json ledger;
    try {
      ledger = await gateway.rewardLedger();
    } catch (_) {
      return; // 축하는 덤이다: 못 불러오면 조용히 넘어간다
    }
    final amount = withdrawable(ledger);
    if (amount == null || !context.mounted) return;
    shown = true;
    final overlay = Overlay.of(context);
    late final OverlayEntry entry;
    entry = OverlayEntry(
      builder: (_) => _CheerToast(
        amount: amount,
        onTap: () {
          if (entry.mounted) entry.remove();
          onOpen();
        },
        onDone: () {
          if (entry.mounted) entry.remove();
        },
      ),
    );
    overlay.insert(entry);
  }
}

class _CheerToast extends StatefulWidget {
  const _CheerToast({required this.amount, required this.onTap, required this.onDone});
  final int amount;
  final VoidCallback onTap;
  final VoidCallback onDone;
  @override
  State<_CheerToast> createState() => _CheerToastState();
}

class _CheerToastState extends State<_CheerToast> with SingleTickerProviderStateMixin {
  // 들어오기(0.3초) + 춤(3초) + 나가기(0.3초)
  late final AnimationController _c = AnimationController(vsync: this, duration: KokCheer.dance + const Duration(milliseconds: 600));

  @override
  void initState() {
    super.initState();
    _c.forward().whenComplete(() {
      if (mounted) widget.onDone();
    });
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final nod = context.nod;
    final cs = Theme.of(context).colorScheme;
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final total = _c.duration!.inMilliseconds;
    const edge = 300;
    return Positioned(
      left: 16,
      right: 16,
      top: MediaQuery.paddingOf(context).top + 12,
      child: AnimatedBuilder(
        animation: _c,
        builder: (context, child) {
          final ms = _c.value * total;
          // 위에서 내려왔다가 끝에 올라간다
          final show = (ms < edge ? ms / edge : (ms > total - edge ? (total - ms) / edge : 1.0)).clamp(0.0, 1.0);
          // 춤: 좌우로 흔들고 통통 튄다 (초당 약 2.5번)
          final t = ((ms - edge) / 1000).clamp(0.0, KokCheer.dance.inMilliseconds / 1000);
          final beat = still ? 0.0 : math.sin(t * math.pi * 5);
          return Opacity(
            opacity: show,
            child: Transform.translate(
              offset: Offset(0, (1 - show) * -40),
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  key: const Key('kok-cheer'),
                  borderRadius: BorderRadius.circular(NodRadius.panel),
                  onTap: widget.onTap,
                  child: Ink(
                    padding: const EdgeInsets.fromLTRB(12, 10, 18, 10),
                    decoration: BoxDecoration(color: nod.ink, borderRadius: BorderRadius.circular(NodRadius.panel)),
                    child: Row(children: [
                      Transform.translate(
                        offset: Offset(0, -6 * beat.abs()),
                        child: Transform.rotate(
                          angle: 0.22 * beat,
                          child: const SizedBox(width: 56, height: 56, child: FittedBox(child: Jelly(JellyPose.reward, size: 56))),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                          Text('축하해요!', style: TextStyle(fontSize: 13, color: cs.surface.withValues(alpha: 0.7))),
                          const SizedBox(height: 2),
                          Text(
                            '${won(widget.amount)} 받을 수 있어요',
                            style: TextStyle(fontSize: 16, fontWeight: NodType.strong, color: cs.surface, fontFeatures: NodType.tabular),
                          ),
                        ]),
                      ),
                      Text('받기 ›', style: TextStyle(fontSize: 13, color: cs.surface.withValues(alpha: 0.8))),
                    ]),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
