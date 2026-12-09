import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'aip_api.dart';

/// 앱 안에서만 도는 가짜 게이트웨이. spec/v0.2/registration.md 의 판정 규칙을 따릅니다.
/// 리워드 금액·한도·자동 승인 기준은 [policy] (fee-policy 의 operational 블록)에서 읽습니다.
class MockGateway extends ChangeNotifier implements AipApi {
  MockGateway() {
    reset();
  }

  static const spec = '0.2';

  /// examples/v0.2/fee-policy--launch.json 의 operational 과 같은 값
  static Json defaultPolicy() => {
        'reward': {
          'first_registration': {'amount': 150, 'currency': 'KRW'},
          'claim_bonus': {'amount': 300, 'currency': 'KRW'},
          'first_order_bonus': {'amount': 500, 'currency': 'KRW'},
          'daily_registration_limit': 20,
          'pending_days': 7,
        },
        'category_auto_approve_confidence': 0.85,
      };

  static const categoryLabel = {
    'beauty.skincare.cream': '화장품 › 크림',
    'appliance.cleaner.cordless': '소형가전 › 무선 청소기',
    'health.probiotics': '건강식품 › 유산균',
    'household.detergent.dish': '생활용품 › 주방세제',
    'etc.unknown': '분류 대기',
  };
  static const _defaultCycle = {'beauty': 60, 'health': 30, 'household': 30, 'food': 30};

  /// 데모 샘플 사진에 대해 서버가 읽어 낸다고 가정한 값 (실제는 바코드 DB + 비전 모델)
  static const samples = <String, Map<String, Object?>>{
    'cream': {'name': '수분 크림', 'hint': '새 상품, 바로 승인', 'title': '수분 크림 50ml', 'category': 'beauty.skincare.cream', 'confidence': 0.96, 'gtin': '8804444555566'},
    'vacuum': {'name': '무선 청소기', 'hint': '바코드 사진이 더 필요', 'title': '핸디 무선 청소기', 'category': 'appliance.cleaner.cordless', 'confidence': 0.91, 'gtin': null, 'gtin_from_barcode_photo': '8805555666677'},
    'probiotic': {'name': '유산균 통', 'hint': '분류가 애매해 검수', 'title': '유산균 60캡슐', 'category': 'health.probiotics', 'confidence': 0.62, 'gtin': '8806666777788'},
    'dish': {'name': '주방세제 리필', 'hint': '다른 사람이 먼저 등록', 'title': '주방세제 리필 1.2L', 'category': 'household.detergent.dish', 'confidence': 0.93, 'gtin': '8800000000048'},
  };
  static const _own = {'title': '내가 찍은 제품', 'category': 'etc.unknown', 'confidence': 0.4, 'gtin': null};

  late Json policy;
  late bool accountVerified;
  late int _dayOffset;
  late Map<String, Json> _catalog; // gtin → product
  late List<String> _fingerprints;
  late Map<String, _Rec> _regs;
  late List<Json> _ledger;
  late List<Json> _reorder;
  late Json _mandate;
  late List<Json> _confirmations;
  final Map<String, Json> _idem = {};
  final _rnd = Random();

  /// 앱이 부른 메서드 기록 (데모 도구 화면에서 봄)
  final List<String> callLog = [];

  void reset() {
    policy = defaultPolicy();
    accountVerified = false;
    _dayOffset = 0;
    _catalog = {
      '8800000000048': {'product_id': 'prd_seed000048', 'title': '주방세제 리필 1.2L', 'category': 'household.detergent.dish', 'owners': 41},
    };
    _fingerprints = [];
    _regs = {};
    _ledger = [];
    _reorder = [];
    _idem.clear();
    callLog.clear();
    _mandate = {
      'mandate_id': 'mdt_demo000001',
      'agent_id': 'agt_myassistant',
      'status': 'active',
      'per_order': {'amount': 50000, 'currency': 'KRW'},
      'monthly': {'amount': 200000, 'currency': 'KRW'},
      'allowed_categories': ['beauty', 'health', 'household'],
      'first_purchase_from_seller_requires_confirmation': true,
      'expires_at': '2027-06-09T00:00:00Z',
    };
    _confirmations = [
      {
        'confirmation_id': 'cnf_demo000001',
        'hold_id': 'hld_demo000001',
        'status': 'pending',
        'message': '지난번과 같은 유산균이에요. 2통 묶음이 한 통씩 사는 것보다 18% 싸서 2통으로 골랐어요.',
        'amount': {'amount': 58000, 'currency': 'KRW'},
        'product_title': '유산균 60캡슐 2통',
        'expires_at': '2026-12-31T00:00:00Z',
      }
    ];
    notifyListeners();
  }

  // ---------- 공통 ----------
  DateTime get now => DateTime.now().toUtc().add(Duration(days: _dayOffset));
  String _iso(DateTime d) => '${d.toIso8601String().split('.').first}Z';
  String _date(DateTime d) => d.toIso8601String().substring(0, 10);
  String _id(String p) => '${p}_${List.generate(10, (_) => 'abcdefghijklmnopqrstuvwxyz0123456789'[_rnd.nextInt(36)]).join()}';
  Json _copy(Json j) => jsonDecode(jsonEncode(j)) as Json;
  int _amount(String type) => (policy['reward'][type]['amount'] as num).toInt();
  int get pendingDays => (policy['reward']['pending_days'] as num).toInt();
  int get dailyLimit => (policy['reward']['daily_registration_limit'] as num).toInt();
  int rewardAmount(String type) => _amount(type);

  static const _reads = {'registration.list', 'reward.ledger', 'reorder.list', 'mandate.get', 'confirmation.list'};

  Json _call(String method, Json Function() fn, {String? idempotencyKey}) {
    final key = idempotencyKey == null ? null : '$method|$idempotencyKey';
    if (key != null && _idem.containsKey(key)) return _copy(_idem[key]!); // 성공 응답만 저장
    try {
      final res = {'spec_version': spec, ...fn()};
      if (key != null) _idem[key] = _copy(res);
      // 읽기는 화면을 그리는 중에도 불리므로 알림을 보내지 않음
      if (!_reads.contains(method)) {
        callLog.insert(0, '$method ✓');
        notifyListeners();
      }
      return _copy(res);
    } on RpcError catch (e) {
      callLog.insert(0, '$method ✗ ${e.reason}');
      notifyListeners();
      rethrow;
    }
  }

  // ---------- 본인인증 (app_only, v0.2 범위 밖) ----------
  void verifyAccount(String phone) {
    if (!RegExp(r'^01\d{8,9}$').hasMatch(phone)) throw RpcError('INVALID_REQUEST', '휴대폰 번호 형식이 아니에요.');
    accountVerified = true;
    callLog.insert(0, 'app_only.account.verify ✓');
    notifyListeners();
  }

  // ---------- 등록 ----------
  int get _regsToday => _regs.values.where((r) => (r.reg['created_at'] as String).startsWith(_date(now)) && r.reg['status'] != 'rejected').length;

  Map<String, Object?> _vision(_Rec r) => samples[r.sample] ?? _own;

  @override
  Json registrationCreate({required List<PhotoInput> images, String? barcode, required String repurchaseIntent, required String idempotencyKey}) =>
      _call('registration.create', idempotencyKey: idempotencyKey, () {
        if (!accountVerified) throw RpcError('INVALID_REQUEST', '본인인증 후에 등록할 수 있어요.');
        if (barcode != null && !RegExp(r'^\d{8,14}$').hasMatch(barcode)) throw RpcError('INVALID_REQUEST', '바코드는 숫자 8~14자리예요.');
        if (_regsToday >= dailyLimit) {
          throw RpcError('REGISTRATION_LIMIT_EXCEEDED', '오늘은 $dailyLimit개까지 등록할 수 있어요. 내일 다시 해 주세요.', retryable: true);
        }
        final front = images.first;
        final gtin = barcode ?? (samples[front.sampleId]?['gtin'] as String?);
        if (gtin != null && _regs.values.any((r) => r.reg['extracted']?['gtin'] == gtin && r.reg['status'] != 'rejected')) {
          throw RpcError('ALREADY_REGISTERED', '이미 등록한 제품이에요. 재구매 목록에서 볼 수 있어요.');
        }
        final t = _iso(now);
        final rec = _Rec(
          reg: {
            'registration_id': _id('reg'),
            'status': 'processing',
            'images': <Json>[for (final i in images) {'upload_ref': _id('upl'), 'kind': i.kind}],
            'repurchase_intent': repurchaseIntent,
            'reward': {'status': 'none'},
            'created_at': t,
            'updated_at': t,
          },
          sample: front.sampleId,
          fingerprint: front.fingerprint,
          barcode: barcode,
          hasBarcodePhoto: images.any((i) => i.kind == 'barcode'),
        );
        _regs[rec.reg['registration_id'] as String] = rec;
        _process(rec);
        _afterApproved(rec);
        return {'registration': rec.reg};
      });

  @override
  Json registrationAddPhotos({required String registrationId, required List<PhotoInput> images, required String idempotencyKey}) =>
      _call('registration.addPhotos', idempotencyKey: idempotencyKey, () {
        final rec = _regs[registrationId] ?? (throw RpcError('NOT_FOUND', '등록을 찾을 수 없어요.'));
        if (rec.reg['status'] != 'needs_photo') throw RpcError('INVALID_REQUEST', '사진을 더 받을 수 있는 상태가 아니에요.');
        (rec.reg['images'] as List<Json>).addAll(<Json>[for (final i in images) {'upload_ref': _id('upl'), 'kind': i.kind}]);
        if (images.any((i) => i.kind == 'barcode')) rec.hasBarcodePhoto = true;
        rec.reg['updated_at'] = _iso(now);
        _process(rec);
        _afterApproved(rec);
        return {'registration': rec.reg};
      });

  void _process(_Rec rec) {
    final reg = rec.reg;
    final v = _vision(rec);
    if (_fingerprints.contains(rec.fingerprint)) {
      reg['status'] = 'rejected';
      reg['rejection_reason'] = 'duplicate_photo';
      return;
    }
    // 바코드 사진에서 읽은 번호 (내 사진은 데모용으로 지문에서 만든 가짜 GTIN)
    final fromPhoto = (v['gtin_from_barcode_photo'] as String?) ??
        (rec.sample == null ? '880${(rec.fingerprint.hashCode.abs() % 10000000000).toString().padLeft(10, '0')}' : null);
    final gtin = rec.barcode ?? (v['gtin'] as String?) ?? (rec.hasBarcodePhoto ? fromPhoto : null);
    if (gtin == null) {
      reg['status'] = 'needs_photo';
      reg['requested_photos'] = ['barcode'];
      reg['extracted'] = {'title': v['title']};
      return;
    }
    reg.remove('requested_photos');
    final conf = (v['confidence'] as num).toDouble();
    reg['extracted'] = {
      'gtin': gtin,
      'title': v['title'],
      'category': {'internal': v['category'], 'confidence': conf},
    };
    _fingerprints.add(rec.fingerprint);
    final existing = _catalog[gtin];
    if (existing != null) {
      reg['status'] = 'approved';
      reg['product_id'] = existing['product_id'];
      reg['is_first_registrant'] = false;
      reg['extracted']['title'] = existing['title'];
      existing['owners'] = (existing['owners'] as int) + 1;
    } else if (conf >= (policy['category_auto_approve_confidence'] as num)) {
      _approve(rec);
    } else {
      reg['status'] = 'pending_review';
    }
  }

  void _approve(_Rec rec) {
    final reg = rec.reg;
    final gtin = reg['extracted']['gtin'] as String;
    final p = _catalog[gtin] = {'product_id': _id('prd'), 'title': reg['extracted']['title'], 'category': _vision(rec)['category'], 'owners': 1};
    reg['status'] = 'approved';
    reg['product_id'] = p['product_id'];
    reg['is_first_registrant'] = true;
    final e = _addReward('first_registration', rec);
    reg['reward'] = {'status': 'pending', 'amount': e['amount']};
  }

  Json _addReward(String type, _Rec rec) {
    final t = now;
    final e = <String, dynamic>{
      'entry_id': _id('rwd'),
      'type': type,
      'amount': {'amount': _amount(type), 'currency': 'KRW'},
      'status': 'pending',
      'registration_id': rec.reg['registration_id'],
      'product_id': rec.reg['product_id'],
      'available_at': _iso(t.add(Duration(days: pendingDays))),
      'created_at': _iso(t),
    };
    _ledger.insert(0, e);
    rec.titles[e['entry_id'] as String] = rec.reg['extracted']['title'] as String;
    return e;
  }

  void _afterApproved(_Rec rec) {
    final reg = rec.reg;
    if (reg['status'] != 'approved' || _reorder.any((i) => i['product_id'] == reg['product_id'])) return;
    final cat = (reg['extracted']['category']?['internal'] as String?) ?? 'etc.unknown';
    rec.category = cat;
    final cycle = reg['repurchase_intent'] == 'yes' ? _defaultCycle[cat.split('.').first] : null;
    final item = <String, dynamic>{'product_id': reg['product_id'], 'title': reg['extracted']['title'], 'source': 'user_registered', 'auto_order': false};
    if (cycle != null) {
      item['cycle_days'] = cycle;
      item['due_at'] = _date(now.add(Duration(days: cycle)));
    }
    _reorder.insert(0, item);
  }

  @override
  Json registrationList() => _call('registration.list', () => {
        'registrations': [for (final r in _regs.values.toList().reversed) r.reg],
        'next_cursor': null,
      });

  // ---------- 리워드 ----------
  @override
  Json rewardLedger() => _call('reward.ledger', () {
        int sum(String s) => _ledger.where((l) => l['status'] == s).fold(0, (a, l) => a + (l['amount']['amount'] as int));
        return {
          'balance': {'amount': sum('granted'), 'currency': 'KRW'},
          'pending': {'amount': sum('pending'), 'currency': 'KRW'},
          'entries': _ledger,
          'next_cursor': null,
        };
      });

  String titleOfEntry(Json entry) {
    for (final r in _regs.values) {
      final t = r.titles[entry['entry_id']];
      if (t != null) return t;
    }
    return '상품';
  }

  String? categoryOfProduct(String productId) {
    for (final r in _regs.values) {
      if (r.reg['product_id'] == productId) return r.category;
    }
    return null;
  }

  // ---------- 재구매 목록 ----------
  @override
  Json reorderList() => _call('reorder.list', () => {'items': _reorder});

  @override
  Json reorderSetAuto({required String productId, required bool autoOrder, int? cycleDays}) => _call('reorder.setAuto', () {
        final it = _reorder.firstWhere((i) => i['product_id'] == productId, orElse: () => throw RpcError('NOT_FOUND', '목록에 없는 상품이에요.'));
        it['auto_order'] = autoOrder;
        if (cycleDays != null) {
          it['cycle_days'] = cycleDays;
          it['due_at'] = _date(now.add(Duration(days: cycleDays)));
        } else {
          it.remove('cycle_days');
          it.remove('due_at');
          it['auto_order'] = false;
        }
        return {'items': _reorder};
      });

  // ---------- 비서 권한 ----------
  @override
  Json mandateGet() => _call('mandate.get', () => {'mandate': _mandate});

  @override
  Json mandateUpdate({int? perOrder, int? monthly, List<String>? allowedCategories, bool? firstPurchaseFromSellerRequiresConfirmation, required String idempotencyKey}) =>
      _call('mandate.update', idempotencyKey: idempotencyKey, () {
        if (_mandate['status'] != 'active') throw RpcError('MANDATE_INVALID', '권한을 끊은 비서예요. 비서 앱에서 다시 연결해 주세요.');
        if (perOrder != null) _mandate['per_order'] = {'amount': perOrder, 'currency': 'KRW'};
        if (monthly != null) _mandate['monthly'] = {'amount': monthly, 'currency': 'KRW'};
        if (allowedCategories != null) _mandate['allowed_categories'] = allowedCategories;
        if (firstPurchaseFromSellerRequiresConfirmation != null) {
          _mandate['first_purchase_from_seller_requires_confirmation'] = firstPurchaseFromSellerRequiresConfirmation;
        }
        return {'mandate': _mandate};
      });

  @override
  Json mandateRevoke() => _call('mandate.revoke', () {
        _mandate['status'] = 'revoked';
        return {'mandate': _mandate};
      });

  @override
  Json confirmationList() => _call('confirmation.list', () => {'confirmations': _confirmations});

  @override
  Json confirmationRespond({required String confirmationId, required bool approve, required String idempotencyKey}) =>
      _call('confirmation.respond', idempotencyKey: idempotencyKey, () {
        final c = _confirmations.firstWhere((x) => x['confirmation_id'] == confirmationId, orElse: () => throw RpcError('NOT_FOUND', '요청을 찾을 수 없어요.'));
        if (c['status'] == 'pending') c['status'] = approve ? 'approved' : 'rejected';
        return {'confirmation': c};
      });

  // ---------- 데모 도구 (운영자 동작 흉내) ----------
  void setPolicyNumber(String path, num value) {
    final p = path.split('.');
    Json o = policy;
    for (final k in p.sublist(0, p.length - 1)) {
      o = o[k] as Json;
    }
    final last = p.last;
    if (o[last] is Map) {
      (o[last] as Map)['amount'] = value.round();
    } else {
      o[last] = value;
    }
    notifyListeners();
  }

  num policyNumber(String path) {
    dynamic o = policy;
    for (final k in path.split('.')) {
      o = o[k];
    }
    return o is Map ? o['amount'] as num : o as num;
  }

  void advanceDays(int n) {
    _dayOffset += n;
    for (final l in _ledger) {
      if (l['status'] == 'pending' && DateTime.parse(l['available_at'] as String).isBefore(now.add(const Duration(seconds: 1)))) l['status'] = 'granted';
    }
    for (final r in _regs.values) {
      final granted = _ledger.any((l) => l['registration_id'] == r.reg['registration_id'] && l['type'] == 'first_registration' && l['status'] == 'granted');
      if (r.reg['reward']['status'] == 'pending' && granted) r.reg['reward']['status'] = 'granted';
    }
    notifyListeners();
  }

  /// 운영 검수 승인. 승인한 상품 이름을 돌려줌
  String? approveReview() {
    for (final r in _regs.values) {
      if (r.reg['status'] == 'pending_review') {
        _approve(r);
        _afterApproved(r);
        notifyListeners();
        return r.reg['extracted']['title'] as String;
      }
    }
    return null;
  }

  /// claim_bonus: 판매자가 판매 조건을 검 / first_order_bonus: 첫 거래
  String? productEvent(String type) {
    for (final r in _regs.values) {
      final ok = r.reg['is_first_registrant'] == true && r.reg['status'] == 'approved';
      final done = _ledger.any((l) => l['registration_id'] == r.reg['registration_id'] && l['type'] == type);
      if (ok && !done) {
        _addReward(type, r);
        notifyListeners();
        return r.reg['extracted']['title'] as String;
      }
    }
    return null;
  }
}

class _Rec {
  _Rec({required this.reg, required this.sample, required this.fingerprint, required this.barcode, required this.hasBarcodePhoto});
  final Json reg;
  final String? sample;
  final String fingerprint;
  final String? barcode;
  bool hasBarcodePhoto;
  String? category;
  final Map<String, String> titles = {};
}
