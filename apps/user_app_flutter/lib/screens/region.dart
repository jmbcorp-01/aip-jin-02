import 'package:flutter/material.dart';
import 'package:nod_ui/nod_ui.dart';

import '../api/aip_api.dart';
import '../main.dart';
import '../track.dart';
import '../ui/kit.dart';

/// 내 동네: 시·도와 시·군·구만 직접 고른다 (선택). GPS는 쓰지 않는다.
/// 지역별 통계(사람 5명 이상 모인 칸만)에 쓰이고, 다른 사람이나 AI 비서에게 주지 않는다.
class RegionPage extends StatefulWidget {
  const RegionPage({super.key});
  @override
  State<RegionPage> createState() => _RegionPageState();
}

class _RegionPageState extends State<RegionPage> {
  String? _sido;
  final _gu = TextEditingController();
  List<String> _list = const [];
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    gateway.regionGet().then((r) {
      if (!mounted) return;
      final reg = r['region'] as Json?;
      setState(() {
        _list = (r['sido_list'] as List).cast<String>();
        _sido = reg?['sido'] as String?;
        _gu.text = (reg?['sigungu'] as String?) ?? '';
        _loaded = true;
      });
    }, onError: (_) => setState(() => _loaded = true));
  }

  @override
  void dispose() {
    _gu.dispose();
    super.dispose();
  }

  Future<void> _save({bool clear = false}) async {
    final gu = _gu.text.trim();
    final r = await run(context, () => gateway.regionSet(sido: clear ? null : _sido, sigungu: clear ? null : gu));
    if (r == null || !mounted) return;
    track.event('region_set', {'level': clear || _sido == null ? 'none' : (gu.isEmpty ? 'sido' : 'sigungu')});
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final mute = TextStyle(fontSize: 14, color: context.nod.mute);
    return Scaffold(
      appBar: AppBar(title: const Text('내 동네')),
      body: !_loaded
          ? const Center(child: CircularProgressIndicator())
          : ListView(padding: const EdgeInsets.fromLTRB(24, 8, 24, 32), children: [
              Text('어느 지역에 어떤 제품이 많은지 알아보는 통계에만 써요. 시·구까지만 받고, 위치(GPS)는 쓰지 않아요. '
                  '5명보다 적게 모인 지역은 통계에서도 숨겨요. 안 골라도 앱은 그대로 쓸 수 있어요.', style: mute),
              const SizedBox(height: 24),
              DropdownButtonFormField<String>(
                key: const Key('region-sido'),
                initialValue: _sido,
                decoration: const InputDecoration(labelText: '시·도'),
                items: [for (final s in _list) DropdownMenuItem(value: s, child: Text(s))],
                onChanged: (v) => setState(() => _sido = v),
              ),
              const SizedBox(height: 16),
              TextField(
                key: const Key('region-gu'),
                controller: _gu,
                decoration: const InputDecoration(labelText: '시·군·구 (선택)', hintText: '예: 강남구, 고양시 일산동구'),
              ),
              const SizedBox(height: 28),
              FilledButton(
                key: const Key('region-save'),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                onPressed: _sido == null ? null : _save,
                child: const Text('저장'),
              ),
              TextButton(key: const Key('region-clear'), onPressed: () => _save(clear: true), child: Text('지우기', style: mute)),
            ]),
    );
  }
}
