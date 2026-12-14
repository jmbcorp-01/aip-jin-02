part of 'maker.dart';

/// 입점 제안 보내기·따라가기 (`admin.maker.offer.*`). 제안서는 서버가 자동으로 쓰고, 운영자가 받는 곳을 확인하고 눌러야 나간다.

const offerStages = {
  'sent': '안 열림',
  'opened': '열림',
  'joining': '가입 중',
  'joined': '가입 완료',
  'selling': '판매 중',
  'expired': '기간 지남',
  'opted_out': '수신 거부',
};

String offerDate(Object? epoch) {
  if (epoch == null) return '—';
  final d = DateTime.fromMillisecondsSinceEpoch(((epoch as num) * 1000).round());
  String two(int v) => v.toString().padLeft(2, '0');
  return '${two(d.month)}-${two(d.day)} ${two(d.hour)}:${two(d.minute)}';
}

Widget offerStagePill(String stage) => switch (stage) {
  'selling' || 'joined' => Pill.ok(offerStages[stage]!),
  'opened' || 'joining' => Pill(offerStages[stage]!, tone: NodTagTone.neutral),
  'opted_out' => Pill.warn(offerStages[stage]!),
  _ => Pill.mute(offerStages[stage] ?? stage),
};

/// 보낸 제안 목록: 보낸 때 · 방법 · 링크 · 가입 · 판매 · 지난 날
class OffersView extends StatelessWidget {
  const OffersView({super.key, required this.api, required this.data});
  final AdminApi api;
  final Json data;

  @override
  Widget build(BuildContext context) {
    final p = context.nod;
    final items = [for (final i in data['items'] as List) i as Json];
    final m = data['this_month'] as Json;
    final num = TextStyle(fontFeatures: NodType.tabular, color: p.ink, fontWeight: NodType.strong);
    String join(Json o) => switch (o['stage']) {
      'joining' => '가입 중',
      'joined' => o['seller_status'] == 'pending_review' ? '가입 완료 · 관제 확인 대기' : '가입 완료',
      'selling' => '가입 완료',
      _ => '—',
    };
    String sell(Json o) => o['selling'] == true ? '판매 중 · 제품 ${o['offers'] ?? 0}' : '—';
    return ListView(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 14, 24, 10),
          child: Text.rich(
            TextSpan(
              style: TextStyle(color: p.mute),
              children: [
                const TextSpan(text: '이번 달 보냄 '),
                TextSpan(text: '${m['sent']}', style: num),
                const TextSpan(text: ' · 열림 '),
                TextSpan(text: '${m['opened']}', style: num),
                const TextSpan(text: ' · 가입 '),
                TextSpan(text: '${m['joined']}', style: num),
                const TextSpan(text: ' · 판매 '),
                TextSpan(text: '${m['selling']}', style: num),
              ],
            ),
          ),
        ),
        if (items.isEmpty)
          const EmptyState('보낸 제안이 없습니다. 확정한 회사에서 제안서를 보내세요.')
        else
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTable(
              key: const Key('offer-table'),
              headingRowHeight: 32,
              dataRowMinHeight: 40,
              dataRowMaxHeight: 44,
              columns: const [
                DataColumn(label: Text('회사')),
                DataColumn(label: Text('방법')),
                DataColumn(label: Text('보낸 때')),
                DataColumn(label: Text('링크')),
                DataColumn(label: Text('가입')),
                DataColumn(label: Text('판매')),
                DataColumn(label: Text('지난 날'), numeric: true),
                DataColumn(label: Text('')),
              ],
              rows: [
                for (final o in items)
                  DataRow(
                    key: ValueKey('offer-${o['offer_id']}'),
                    cells: [
                      DataCell(Text('${o['company']}', style: const TextStyle(fontWeight: NodType.medium))),
                      DataCell(Text(o['channel'] == 'email' ? '메일' : '전화+문자')),
                      DataCell(Text(offerDate(o['sent_at']), style: const TextStyle(fontFeatures: NodType.tabular))),
                      DataCell(offerStagePill(o['stage'] as String)),
                      DataCell(Text(join(o))),
                      DataCell(Text(sell(o))),
                      DataCell(Text('${o['days']}일', style: const TextStyle(fontFeatures: NodType.tabular))),
                      DataCell(
                        o['can_resend'] == true
                            ? OutlinedButton(
                                key: Key('offer-resend-${o['offer_id']}'),
                                onPressed: () => Navigator.of(context).push(
                                  MaterialPageRoute<void>(
                                    builder: (_) => OfferSendPage(api: api, groupKey: o['group_key'] as String),
                                  ),
                                ),
                                child: const Text('다시 보내기'),
                              )
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
          child: Text(
            '열림은 제안 링크를 연 것만 셉니다(메일 열람 추적 없음). 7일 동안 안 열면 한 번 더 보낼 수 있고, '
            '수신 거부한 회사에는 다시 보낼 수 없습니다. 링크는 30일 뒤 닫히고, 그 뒤 다시 보내면 숫자도 그때 값으로 바뀝니다.',
            style: TextStyle(color: p.mute, fontSize: 12, height: 1.6),
          ),
        ),
      ],
    );
  }
}

/// 제안서 미리보기와 보내기. 왼쪽: 받는 쪽에 보이는 메일, 오른쪽: 보낼 방법·확인·보내기.
class OfferSendPage extends StatelessWidget {
  const OfferSendPage({super.key, required this.api, required this.groupKey});
  final AdminApi api;
  final String groupKey;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('입점 제안 보내기')),
      body: Loaded(
        api: api,
        load: () => api.read('admin.maker.offer.preview', {'group_key': groupKey}),
        builder: (context, d) => _OfferSend(api: api, d: d),
      ),
    );
  }
}

class _OfferSend extends StatefulWidget {
  const _OfferSend({required this.api, required this.d});
  final AdminApi api;
  final Json d;

  @override
  State<_OfferSend> createState() => _OfferSendState();
}

class _OfferSendState extends State<_OfferSend> {
  late final emails = [for (final e in widget.d['emails'] as List) '$e'];
  late final phones = [for (final e in widget.d['phones'] as List) '$e'];
  late String channel = emails.isNotEmpty || phones.isEmpty ? 'email' : 'manual';
  late final to = TextEditingController(text: emails.isNotEmpty ? emails.first : '');
  bool checked = false;

  @override
  void dispose() {
    to.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    Json? out;
    final target = channel == 'email' ? to.text.trim() : (phones.isNotEmpty ? phones.first : to.text.trim());
    final ok = await runAction(
      context,
      () async => out = await widget.api.write('admin.maker.offer.send', {
        'group_key': widget.d['group_key'],
        'channel': channel,
        if (target.isNotEmpty) 'to': target,
      }),
      done: channel == 'email' ? '${widget.d['company']}에 제안 메일을 보냈습니다' : null,
    );
    if (!ok || !mounted) return;
    if (channel == 'manual' && out != null) await _manualDialog(out!);
    if (mounted) Navigator.of(context).pop();
  }

  /// 전화+문자: 링크는 이때 한 번만 보인다. 통화 안내문과 문자 문구를 복사해 쓴다.
  Future<void> _manualDialog(Json out) => showDialog<void>(
    context: context,
    builder: (context) {
      Widget copyable(String label, String text, Key key) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text(label, style: TextStyle(color: context.nod.mute, fontSize: 12))),
              TextButton(onPressed: () => Clipboard.setData(ClipboardData(text: text)), child: const Text('복사')),
            ],
          ),
          SelectableText(text, key: key),
          const SizedBox(height: 12),
        ],
      );
      return AlertDialog(
        title: Text('${widget.d['company']} · 전화로 안내하고 문자로 링크'),
        content: SizedBox(
          width: 560,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('"보낸 제안"에 기록했습니다. 링크는 이 창을 닫으면 다시 볼 수 없습니다. 문자는 운영자 업무폰에서 보내세요.'),
                const SizedBox(height: 12),
                copyable('통화 안내문', '${out['call_script']}', const Key('offer-call')),
                copyable('문자 문구', '${out['sms']}', const Key('offer-sms')),
                copyable('제안 링크 (30일)', '${out['invite_url']}', const Key('offer-link')),
              ],
            ),
          ),
        ),
        actions: [FilledButton(onPressed: () => Navigator.pop(context), child: const Text('닫기'))],
      );
    },
  );

  @override
  Widget build(BuildContext context) {
    final p = context.nod;
    final d = widget.d;
    final canSend = d['can_send'] == true;
    final mailReady = d['mail_ready'] == true;
    final label = TextStyle(fontSize: 11, color: p.mute, letterSpacing: .4, fontWeight: NodType.medium);
    Widget block(List<Widget> children) => Container(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: p.line))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
    );
    Widget radio(String value, String title, String sub) => InkWell(
      key: Key('offer-channel-$value'),
      onTap: () => setState(() => channel = value),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(channel == value ? Icons.radio_button_checked : Icons.radio_button_off, size: 18, color: p.ink),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: const TextStyle(fontWeight: NodType.medium)),
                  Text(sub, style: TextStyle(color: p.mute, fontSize: 12)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    Widget check(bool on, String text) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Icon(on ? Icons.check_box_outlined : Icons.close, size: 16, color: on ? p.ink : p.red),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: TextStyle(color: on ? p.ink : p.red))),
        ],
      ),
    );

    final mail = Container(
      color: p.fill,
      padding: const EdgeInsets.all(24),
      child: Align(
        alignment: Alignment.topLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('받는 쪽에 보이는 메일 (자동 작성 · 숫자는 보내는 순간 값, 링크는 보낼 때 만듦)', style: label),
              const SizedBox(height: 10),
              Container(
                decoration: BoxDecoration(color: Theme.of(context).colorScheme.surface, border: Border.all(color: p.line)),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
                      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: p.line))),
                      child: Text('${d['subject']}', key: const Key('offer-subject'), style: const TextStyle(fontWeight: NodType.medium)),
                    ),
                    Padding(
                      padding: const EdgeInsets.all(20),
                      child: SelectableText('${d['body']}', key: const Key('offer-body'), style: const TextStyle(height: 1.7)),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );

    final side = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        block([
          Text('${d['company']}', style: const TextStyle(fontSize: 17, fontWeight: NodType.strong)),
          if ((d['history'] as List).isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              '이전 제안 ${(d['history'] as List).length}번 · 마지막 ${offerDate(((d['history'] as List).last as Json)['sent_at'])}',
              style: TextStyle(color: p.mute),
            ),
          ],
        ]),
        block([
          Text('보낼 방법', style: label),
          const SizedBox(height: 8),
          radio('email', '메일', emails.isEmpty ? '연락처에 메일이 없습니다. 아래에 주소를 적어 주세요.' : '연락처: ${emails.join(', ')}'),
          radio('manual', '전화로 안내하고 문자로 링크', phones.isEmpty ? '연락처에 전화번호가 없습니다.' : '연락처: ${phones.join(', ')} · 통화 안내문·문자 문구를 드립니다'),
          if (channel == 'email') ...[
            const SizedBox(height: 8),
            TextField(
              key: const Key('offer-to'),
              controller: to,
              decoration: const InputDecoration(labelText: '받는 메일 주소 (입점 문의 주소, 담당자 명함 등)'),
              onChanged: (_) => setState(() {}),
            ),
          ],
        ]),
        block([
          Text('보내기 전 확인', style: label),
          const SizedBox(height: 6),
          check(canSend, canSend ? '수신 거부·다시 보내기 규칙 통과' : '${d['blocked_reason']}'),
          if (channel == 'email') check(mailReady, mailReady ? '메일 발송 준비됨' : '서버에 메일 발송이 설정되지 않았습니다'),
          check(true, d['ad_label'] == true ? '제목에 (광고) 표시' : '제목에 (광고) 표시 안 함 (설정)'),
          InkWell(
            key: const Key('offer-checked'),
            onTap: () => setState(() => checked = !checked),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                children: [
                  Icon(checked ? Icons.check_box : Icons.check_box_outline_blank, size: 16, color: p.ink),
                  const SizedBox(width: 8),
                  const Expanded(child: Text('회사와 받는 곳이 맞는지 확인했습니다')),
                ],
              ),
            ),
          ),
        ]),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              guarded(
                widget.api,
                'reviewer',
                (ok) => Align(
                  alignment: Alignment.centerLeft,
                  child: FilledButton(
                    key: const Key('offer-send'),
                    onPressed: ok && canSend && checked && (channel == 'manual' || (mailReady && to.text.trim().contains('@')))
                        ? _send
                        : null,
                    child: Text(channel == 'email' ? '메일 보내기' : '보냄으로 기록하고 링크 받기'),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Text(
                '보내면 "보낸 제안"에서 링크를 열었는지·가입했는지·판매를 켰는지 따라갑니다. 메일 열람 추적은 하지 않습니다.',
                style: TextStyle(color: p.mute, fontSize: 12, height: 1.6),
              ),
            ],
          ),
        ),
      ],
    );

    return LayoutBuilder(
      builder: (context, c) => c.maxWidth < 980
          ? ListView(children: [side, mail])
          : Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: SingleChildScrollView(child: mail)),
                VerticalDivider(width: 1, color: p.line),
                SizedBox(width: 420, child: SingleChildScrollView(child: side)),
              ],
            ),
    );
  }
}
