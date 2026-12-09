import 'dart:convert';

import 'package:flutter/material.dart';

import '../api/admin_api.dart';
import '../ui/kit.dart';

/// 감사 로그: 관제에서 한 모든 쓰기 (누가, 언제, 무엇을, 왜).
class AuditPage extends StatelessWidget {
  const AuditPage({super.key, required this.api});
  final AdminApi api;

  @override
  Widget build(BuildContext context) {
    return Loaded(
      api: api,
      load: () => api.read('admin.audit.list', {'limit': 200}),
      builder: (context, d) {
        final items = [for (final i in d['items'] as List) i as Json];
        if (items.isEmpty) return const EmptyState('아직 기록이 없습니다.');
        return ListView(
          padding: const EdgeInsets.all(24),
          children: [
            Card(
              child: DataTable(
                columns: const [
                  DataColumn(label: Text('시각')),
                  DataColumn(label: Text('운영자')),
                  DataColumn(label: Text('작업')),
                  DataColumn(label: Text('대상')),
                  DataColumn(label: Text('사유')),
                  DataColumn(label: Text('내용')),
                ],
                rows: [
                  for (final a in items)
                    DataRow(
                      cells: [
                        DataCell(Text(when(a['at']))),
                        DataCell(Text('${a['operator_name']}')),
                        DataCell(Text('${a['action']}')),
                        DataCell(Text('${a['target_type']} ${a['target_id']}')),
                        DataCell(Text('${a['reason'] ?? ''}')),
                        DataCell(Text((a['detail'] as Map).isEmpty ? '' : jsonEncode(a['detail']), style: const TextStyle(fontSize: 12))),
                      ],
                    ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}
