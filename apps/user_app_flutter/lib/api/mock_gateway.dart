import 'dart:convert';
import 'dart:math';

import 'aip_api.dart';

/// 서버 없이 앱 안에서 도는 가짜 게이트웨이.
/// 판정 규칙(spec/v0.2/registration.md)과 데모 바코드는 데모 서버(demo/mcp-server/aip_demo/seed.py)와 같게 맞췄습니다.
class MockGateway extends AipApi {
  MockGateway() {
    reset();
  }

  static const spec = '0.2';

  /// 데모 서버 seed.BARCODE_DB 와 같은 새 상품 (바코드 DB에는 있지만 카탈로그엔 아직 없음)
  static const _barcodeDb = <String, Map<String, Object>>{
    '8804444555566': {'title': '예시 핸드크림 50ml', 'category': 'beauty/body/handcream', 'confidence': 0.91},
    '8805555666677': {'title': '예시 주방세제 1L', 'category': 'household/kitchen/detergent', 'confidence': 0.88},
    '8806666777788': {'title': '예시 유산균 30포', 'category': 'health/supplement/probiotics', 'confidence': 0.62},
  };

  /// 데모 서버 seed.PRODUCTS 중 다른 사람이 먼저 등록한 상품
  static Map<String, Json> _seedCatalog() => {
        '8802222333344': {'product_id': 'prd_HUMIDIFIER01', 'title': '예시 미니 가습기 2L', 'category': 'appliance/humidifier'},
        '8803333444455': {'product_id': 'prd_EARBUDS0001', 'title': '예시 무선 이어폰', 'category': 'electronics/audio/earbuds'},
      };
  static const _defaultCycle = {'beauty': 45, 'household': 60, 'health': 90, 'appliance': 365, 'electronics': 730};

  late Map<String, Json> _catalog;
  late List<String> _fingerprints;
  late Map<String, Json> _regs;
  late Map<String, String?> _barcodes; // registration_id → 바코드
  late List<Json> _ledger;
  late List<Json> _reorder;
  late Json _mandate;
  late List<Json> _confirmations;
  int _dayOffset = 0;
  final Map<String, Json> _idem = {};
  final _rnd = Random();

  @override
  final List<String> callLog = [];

  @override
  String get modeLabel => '앱 안 데모 (서버 없음)';

  @override
  bool get canEditPolicy => true;

  /// 데모: 로그아웃하면 처음 화면으로 (등록한 데이터는 그대로)
  @override
  Future<void> logout() async {
    accountVerified = false;
    notifyListeners();
  }

  void reset() {
    policy = defaultPolicy();
    accountVerified = false;
    _dayOffset = 0;
    _catalog = _seedCatalog();
    _fingerprints = [];
    _regs = {};
    _barcodes = {};
    _ledger = [];
    _reorder = [];
    _idem.clear();
    callLog.clear();
    _mandate = {
      'mandate_id': 'mdt_DEMOMANDATE1',
      'agent_id': 'agt_DEMOAGENT01',
      'status': 'active',
      'per_order': {'amount': 50000, 'currency': 'KRW'},
      'monthly': {'amount': 300000, 'currency': 'KRW'},
      'allowed_categories': ['beauty', 'household', 'health', 'appliance'],
      'first_purchase_from_seller_requires_confirmation': false,
      'expires_at': '2027-03-09T11:00:00+09:00',
    };
    _confirmations = [];
    _inbox.clear();
    _sentKeys.clear();
    _region = null;
    _approved = 0;
    _approvedLog.clear();
    _celebrateSeenCount = 0;
    _celebrateSeenLevel = 1;
    _celebrateFullDay = null;
    _reviews.clear();
    _referredBy = null;
    _family.clear();
    _familyItems.clear();
    final t = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    _agents = [
      {
        'grant_id': 'agr_DEMOCLAUDE1', 'client_name': 'Claude', 'client_host': 'claude.ai',
        'connected_at': t - 86400 * 12, 'last_used_at': t - 3600 * 2,
        'limits': {'per_order': 30000, 'monthly': 100000, 'categories': ['household', 'health']},
        'spent_this_month': 12900, 'orders': 1,
        'share': {'reorder': false, 'reviews': false, 'changed_at': t - 86400 * 12},
      },
    ];
    notifyListeners();
  }

  List<Json> _agents = [];
  Json? _region;

  // ---------- 새 리워드 구성 · 가족·친구 초대 (서버 aip_demo/referral.py와 같은 규칙) ----------
  int _approved = 0; // 승인된 내 등록 수
  String? _referredBy;
  final List<Json> _family = [];
  final Map<String, List<Json>> _familyItems = {};
  static const _myCode = 'NOD7K2';

  Json _program() {
    final r = policy['reward'] as Map;
    return {
      'starter_bonus': reward('starter_bonus'),
      'first_registration': rewardAmount('first_registration'),
      'extra_registration': reward('extra_registration'),
      'referral_bonus': {'amount': reward('referral_bonus')['amount']},
      'sale_share_bps': r['sale_share_bps'] ?? 50,
      'sale_share_confirmed': r['sale_share_confirmed'] == true,
      'payout': reward('payout'),
    };
  }

  void _countApproved(Json reg, String pid) {
    _approved++;
    _approvedLog.add(reg['registration_id'] as String);
    final st = reward('starter_bonus'), ex = reward('extra_registration');
    final id = reg['registration_id'] as String;
    if (_approved == (st['count'] as num).toInt()) {
      _addReward('starter_bonus', pid, id, amount: (st['amount'] as num).toInt());
    } else if (_approved >= (ex['from'] as num) && _approved <= (ex['to'] as num)) {
      _addReward('extra_registration', pid, id, amount: (ex['amount'] as num).toInt());
    }
  }

  // ---------- 미션·레벨과 사용기 (서버 aip_demo/missions.py와 같은 규칙, 데모는 켜 둠) ----------
  final Map<String, Json> _reviews = {}; // product_id -> 사용기
  static const _whyTags = ['가격', '성분·원료', '브랜드 믿음', '늘 쓰던 것', '추천·후기', '용량', '디자인', '행사·할인'];
  static const _lackTags = ['가격', '양', '향·맛', '효과', '포장·용기', '구하기 어려움', '없음'];
  Map<String, dynamic> get _missionCfg => {
        'enabled': true, 'base_slots': 20, 'review_amount': 500, 'slots_per_review': 5,
        'level3_reviews': 20, 'level3_slots': 100, 'min_chars': 10,
        ...((((policy['reward'] as Map?)?['missions']) as Map?)?.cast<String, dynamic>() ?? const {}),
      };

  List<String> _approvedPids() => [
        for (final r in _regs.values)
          if (r['status'] == 'approved' && r['product_id'] != null) r['product_id'] as String,
      ];

  Json _mission() {
    final c = _missionCfg;
    final used = _regs.values.where((r) => const {'approved', 'pending_review', 'processing', 'needs_photo'}.contains(r['status'])).length;
    if (c['enabled'] != true) return {'enabled': false, 'used': used, 'approved': _approved};
    final base = (c['base_slots'] as num).toInt();
    final eligible = _approvedPids().take(base).toList();
    final done = eligible.where(_reviews.containsKey).length;
    final need = (c['level3_reviews'] as num).toInt();
    final level = _approved < base ? 1 : (done < need ? 2 : 3);
    final slots = base + (done >= need ? (c['level3_slots'] as num).toInt() : done * (c['slots_per_review'] as num).toInt());
    final toWrite = level >= 2 ? (level == 2 ? eligible : _approvedPids()).where((p) => !_reviews.containsKey(p)).toList() : <String>[];
    return {
      'enabled': true, 'level': level, 'level_name': const {1: '우리 집 시작', 2: '연구 파트너', 3: '우리 집 연구원'}[level],
      'approved': _approved, 'used': used, 'slots': slots, 'remaining': (slots - used).clamp(0, 1 << 30),
      'base_slots': base, 'reviews_done': done, 'reviews_needed': need, 'reviews_pending': 0,
      'review_amount': {'amount': level <= 2 ? c['review_amount'] : 0, 'currency': 'KRW'},
      'slots_per_review': level <= 2 ? c['slots_per_review'] : 0, 'level3_slots': c['level3_slots'],
      'to_write': toWrite, 'to_write_count': toWrite.length,
      'guide': {
        'base_slots': base, 'slots_per_review': c['slots_per_review'], 'level3_reviews': need,
        'level3_slots': c['level3_slots'], 'review_amount': {'amount': c['review_amount'], 'currency': 'KRW'},
        'after_level3_amount': {'amount': c['after_level3_amount'] ?? 0, 'currency': 'KRW'},
        'daily_reviews': c['daily_reviews'] ?? 10,
      },
    };
  }

  @override
  Future<Json> missionGet() => _call('mission.get', () => {'mission': _mission()});

  @override
  Future<Json> reviewList() => _call('review.list', () => {
        'items': [
          for (final e in _reviews.entries) {'product_id': e.key, ...e.value},
        ],
        'mission': _mission(),
        'tags': {'why': _whyTags, 'lacking': _lackTags},
        'min_chars': _missionCfg['min_chars'],
      });

  @override
  Future<Json> reviewCreate({required String productId, required Json answers, required String idempotencyKey}) =>
      _call('review.create', idempotencyKey: idempotencyKey, () {
        final before = _mission();
        if (before['enabled'] != true || (before['level'] as int) < 2) {
          throw RpcError('NOT_AVAILABLE', '처음 ${_missionCfg['base_slots']}개 등록이 확인되면 사용기를 쓸 수 있어요.');
        }
        if (_reviews.containsKey(productId)) throw RpcError('ALREADY_REVIEWED', '이 제품은 이미 사용기를 썼어요.');
        final min = (_missionCfg['min_chars'] as num).toInt();
        for (final k in const ['why', 'lacking', 'wish']) {
          final t = ((answers[k] as String?) ?? '').replaceAll(' ', '');
          if (t.length < min) throw RpcError('INVALID_REQUEST', '한 줄을 $min자 이상 적어 주세요.');
          if (RegExp(r'^(좋아요|괜찮아요|없어요|그냥)+$').hasMatch(t)) {
            throw RpcError('REVIEW_TOO_WEAK', '이 제품을 쓰면서 느낀 점을 내 말로 조금 더 구체적으로 적어 주세요.');
          }
        }
        final level2 = before['level'] == 2;
        final amount = level2 ? (_missionCfg['review_amount'] as num).toInt() : 0;
        final reg = _regs.values.firstWhere((r) => r['product_id'] == productId, orElse: () => throw RpcError('NOT_FOUND', '내가 등록한 제품이 아니에요.'));
        Json reward = {'status': 'none'};
        if (amount > 0) {
          final e = _addReward('research_thanks', productId, reg['registration_id'] as String, amount: amount);
          reward = {'status': 'pending', 'amount': e['amount'], 'available_at': e['available_at']};
        }
        _reviews[productId] = {
          'review_id': _id('rvw'), 'status': 'approved', 'answers': answers, 'reward': reward,
          'product_title': (reg['extracted']?['title'] as String?) ?? '제품', 'created_at': _iso(now),
        };
        final after = _mission();
        final opened = (after['slots'] as int) - (before['slots'] as int);
        notifyListeners();
        return {
          'review': {..._reviews[productId]!, 'product_id': productId, 'slots_opened': opened},
          'mission': after,
          'message': [
            if (after['level'] == 3 && before['level'] == 2) '레벨 3 달성! 등록 칸 ${after['level3_slots']}개가 열렸어요.'
            else if (opened > 0) '등록 칸 $opened개가 열렸어요.',
            if (amount > 0) '연구 감사 리워드 ${won(amount)}은 확인 기간 뒤 모은 리워드로 들어가요.',
          ].join(' '),
        };
      });

  @override
  Future<Json> inviteGet() => _call('invite.get', () => {
        'code': _myCode,
        'link': 'https://app.noddot.app/i/$_myCode',
        'amount': reward('referral_bonus')['amount'],
        'starter_count': reward('starter_bonus')['count'],
        'remaining': reward('referral_bonus')['max_referrals'],
        'invited': [for (final f in _family.where((f) => f['i_invited'] == true)) {'name': f['name'], 'approved': 3, 'rewarded': false, 'blocked': null}],
        'referred_by': _referredBy,
        'entry_open': _referredBy == null,
        'entry_until': _iso(now.add(const Duration(days: 7))),
      });

  @override
  Future<Json> inviteApply(String code, {String mode = 'reward_only', bool share = true}) => _call('invite.apply', () {
        final c = code.trim().toUpperCase().replaceAll('-', '');
        if (_referredBy != null) throw RpcError('ALREADY_REGISTERED', '이미 추천인이 있어요.');
        if (c == _myCode) throw RpcError('INVALID_REQUEST', '내 번호는 넣을 수 없어요.');
        if (!RegExp(r'^[A-Z2-9]{6}$').hasMatch(c)) throw RpcError('NOT_FOUND', '초대 번호를 찾을 수 없어요.');
        _referredBy = '진호';
        return {'referred_by': _referredBy, 'entry_open': false};
      });

  @override
  Future<Json> invitePeek(String code) async {
    if (!RegExp(r'^[A-Za-z2-9]{6}$').hasMatch(code)) throw RpcError('NOT_FOUND', '초대 번호를 찾을 수 없어요.');
    return {'name': '진호', 'amount': reward('referral_bonus')['amount'], 'starter_count': reward('starter_bonus')['count']};
  }

  @override
  Future<Json> familyList() => _call('family.list', () => {
        'items': [
          for (final f in _family) {...f, 'count': f['they_share'] == true ? _familyItems[f['link_id']]!.length : null},
        ],
      });

  Json _link(String id) => _family.firstWhere((f) => f['link_id'] == id, orElse: () => throw RpcError('NOT_FOUND', '연결된 가족이 아니에요.'));

  @override
  Future<Json> familyItems(String linkId) => _call('family.items', () {
        final f = _link(linkId);
        if (f['they_share'] != true) throw RpcError('PERMISSION_DENIED', '${f['name']} 님이 목록을 보여주지 않았어요.');
        return {'link_id': linkId, 'name': f['name'], 'items': _familyItems[linkId]};
      });

  @override
  Future<Json> familySetShare(String linkId, bool share) => _call('family.setShare', () {
        _link(linkId)['i_share'] = share;
        return {'items': _family};
      });

  @override
  Future<Json> familyRemove(String linkId) => _call('family.remove', () {
        _link(linkId);
        _family.removeWhere((f) => f['link_id'] == linkId);
        return {'items': _family};
      });

  @override
  Future<Json> familyNudge(String linkId, String productId) => _call('family.nudge', () => {'sent': true, 'to': _link(linkId)['name']});

  @override
  Future<String> demoInviteFamily() async {
    if (_family.isEmpty) {
      const id = 'fam_DEMOMOM0001';
      _family.add({'link_id': id, 'name': '엄마', 'mode': 'parents', 'i_invited': true, 'they_share': true, 'i_share': false});
      _familyItems[id] = [
        {'product_id': 'prd_MOMBLEACH01', 'title': '유한락스 레귤러 2L', 'cycle_days': 30, 'due_at': _date(now.add(const Duration(days: 2)))},
        {'product_id': 'prd_MOMGINSENG1', 'title': '정관장 홍삼정 에브리타임', 'cycle_days': 30, 'due_at': _date(now.add(const Duration(days: 4)))},
        {'product_id': 'prd_MOMDETERG01', 'title': 'LG 테크 세탁세제 3L', 'cycle_days': 90, 'due_at': _date(now.add(const Duration(days: 13)))},
      ];
    }
    callLog.insert(0, 'demo.inviteFamily ✓');
    notifyListeners();
    return '엄마가 초대로 가입했어요';
  }
  final Json _prefs = {'reorder_due': true, 'auto_order_heads_up': true, 'rewards': true, 'orders': true, 'marketing': false, 'marketing_agreed_at': null, 'hour': 9};
  final List<Json> _inbox = [];
  final Set<String> _sentKeys = {};

  @override
  Future<Json> notifyPrefs() => _call('notify.prefs.get', () => {
        'prefs': _copy(_prefs),
        'hours': [for (var h = 8; h < 21; h++) h],
        'quiet': {'from': 21, 'until': 8},
        'push': {'devices': _pushDevices.length, 'enabled': false},
      });

  final Set<String> _pushDevices = {};

  @override
  Future<Json> deviceRegister({required String token, required String platform}) => _call('notify.device.register', () {
        if (!{'ios', 'android', 'web'}.contains(platform)) throw RpcError('INVALID_REQUEST', 'platform은 ios, android, web 중 하나입니다.');
        _pushDevices.add(token);
        return {'registered': true, 'devices': _pushDevices.length};
      });

  @override
  Future<Json> notifyPrefsUpdate(Json changes) => _call('notify.prefs.update', () {
        for (final e in changes.entries) {
          if (e.key == 'marketing' && e.value != _prefs['marketing']) _prefs['marketing_agreed_at'] = e.value == true ? _iso(now) : null;
          _prefs[e.key] = e.value;
        }
        return {'prefs': _copy(_prefs), 'hours': [for (var h = 8; h < 21; h++) h], 'quiet': {'from': 21, 'until': 8}, 'push': {'devices': 0, 'enabled': false}};
      });

  Json _inboxView() => {'items': [for (final i in _inbox.reversed) _copy(i)], 'unread': _inbox.where((i) => i['read_at'] == null).length};

  @override
  Future<Json> inboxList() => _call('notify.inbox.list', _inboxView);

  @override
  Future<Json> inboxRead([List<String>? ids]) => _call('notify.inbox.read', () {
        for (final i in _inbox) {
          if (i['read_at'] == null && (ids == null || ids.contains(i['notification_id']))) i['read_at'] = _iso(now);
        }
        return _inboxView();
      });

  // ---------- 안내 글 (서버 aip_demo/content.py 의 기본값과 같게) ----------
  final List<Json> _notices = [
    {'notice_id': 'ntc_2', 'title': '개인정보처리방침 표기 보완 안내', 'created_at': '2026-12-11T09:00:00+09:00', 'pinned': false,
     'body': '회원가입 때 받는 정보를 가입 방법(카카오·네이버·애플·구글)별로 목적, 필수/선택, 보유 기간과 함께 표로 정리했어요. 받는 정보는 바뀌지 않았어요.'},
    {'notice_id': 'ntc_1', 'title': 'nod. 서비스를 시작해요', 'created_at': '2026-12-10T09:00:00+09:00', 'pinned': false,
     'body': '집에 있는 제품을 찍어 등록하면 리워드를 드리고, 떨어질 때쯤 다시 살 수 있게 챙겨 드려요.'},
  ];
  final List<Json> _legalPending = [];

  /// 데모·테스트: 개인정보처리방침을 개정하고 알림을 켠 것처럼
  void demoLegalRevision({String doc = 'privacy', String summary = '수집 항목 표를 다시 정리'}) {
    final title = doc == 'terms' ? '이용약관' : '개인정보처리방침';
    final eff = _iso(now.add(const Duration(days: 7)));
    _legalPending.add({'doc': doc, 'title': title, 'version': 2, 'effective_at': eff, 'published_at': _iso(now),
        'summary': summary, 'url': 'https://noddot.app/$doc'});
    _notices.insert(0, {'notice_id': _id('ntc'), 'title': '$title 개정 안내', 'created_at': _iso(now), 'pinned': true,
        'body': '$title이 바뀌어요.\n\n바뀌는 내용: $summary'});
    notifyListeners();
  }

  @override
  Future<Json> contentGet() => _call('content.get', () {
        final st = reward('starter_bonus');
        return {
          'faq': [
            {'faq_id': 'faq_1', 'q': '리워드는 언제 들어오나요?',
             'a': '제품을 등록하면 확인을 거쳐 $pendingDays일 뒤 적립돼요. 확인 중인 등록은 홈의 "할 일"에서 볼 수 있어요. '
                 '처음 ${st['count']}개를 등록하면 ${won(st['amount'] as num)}을 드려요.'},
            {'faq_id': 'faq_2', 'q': '같은 제품을 여러 번 찍어도 되나요?', 'a': '같은 사진이나 이미 등록한 제품은 리워드가 다시 쌓이지 않아요.'},
            {'faq_id': 'faq_slots', 'q': '등록 칸이 다 찼다고 나와요.',
             'a': '처음 ${_missionCfg['base_slots']}개를 등록하면 사용기 미션이 열려요. 등록한 제품의 사용기를 1개 쓸 때마다 '
                 '${won(_missionCfg['review_amount'] as num)}과 등록 칸 ${_missionCfg['slots_per_review']}개를 드리고, '
                 '${_missionCfg['base_slots']}개를 모두 쓰면 칸 ${_missionCfg['level3_slots']}개가 한 번에 열려요. '
                 '사용기는 이름 없이 모아 제조사와 AI 비서에게 전해지고, 원문은 내가 켠 내 AI 비서에게만 가요.'},
            {'faq_id': 'faq_3', 'q': '탈퇴하면 어떻게 되나요?',
             'a': '계정 정보와 올린 사진은 바로 지워지고, 남은 리워드는 사라져요. 부정 재가입을 막으려고 휴대폰 번호 해시값만 6개월 보관해요.'},
          ],
          'notices': [for (final n in _notices) _copy(n)],
          'company': [
            {'key': 'name', 'label': '상호', 'value': '주식회사 제이엠비코퍼레이션'},
            {'key': 'ceo', 'label': '대표자', 'value': '서진호'},
            {'key': 'biz_no', 'label': '사업자등록번호', 'value': '109-87-02378'},
            {'key': 'mail_order_no', 'label': '통신판매업 신고', 'value': '2022-고양일산동-1250'},
            {'key': 'address', 'label': '주소', 'value': '경기도 고양시 일산동구 중앙로1275번길 60-30, 401-104호(장항동, 라페스타B)'},
            {'key': 'email', 'label': '문의', 'value': 'help@noddot.app'},
          ],
          'docs': {
            for (final d in ['terms', 'privacy'])
              d: {'doc': d, 'title': d == 'terms' ? '이용약관' : '개인정보처리방침', 'version': 1,
                  'effective_at': '2026-12-10T00:00:00+09:00', 'summary': '처음 시행', 'url': 'https://noddot.app/$d'},
          },
        };
      });

  // ---------- 승인 축하 (서버 aip_demo/celebrate.py와 같은 모양) ----------
  final List<String> _approvedLog = []; // 승인된 순서대로 등록 id
  int _celebrateSeenCount = 0;
  int _celebrateSeenLevel = 1;
  String? _celebrateFullDay;

  /// 데모·테스트: 전체 화면 축하를 오늘 이미 본 것처럼 (다음은 토스트)
  void demoCelebrateFullUsed() => _celebrateFullDay = _date(now);

  Json _celebrateView() {
    final regs = [for (final id in _approvedLog.skip(_celebrateSeenCount)) _regs[id]].whereType<Json>().toList();
    final ids = {for (final r in regs) r['registration_id']};
    final entries = _ledger.where((e) => ids.contains(e['registration_id'])).toList();
    int amt(Json e) => ((e['amount'] as Map)['amount'] as num).toInt();
    final starter = entries.where((e) => e['type'] == 'starter_bonus').firstOrNull;
    final m = _mission();
    final level = m['enabled'] == true ? (m['level'] as int) : 0;
    final levelUp = level >= 2 && level > _celebrateSeenLevel
        ? {'level': level, 'level_name': m['level_name'], 'slots_per_review': m['slots_per_review']}
        : null;
    final big = starter != null || levelUp != null;
    final kind = big ? 'big' : regs.length >= 2 ? 'many' : regs.length == 1 ? 'one' : null;
    final items = [
      for (final r in regs.length > 20 ? regs.sublist(regs.length - 20) : regs)
        {
          'registration_id': r['registration_id'], 'product_id': r['product_id'],
          'title': (r['extracted'] as Map?)?['title'] ?? '등록한 제품',
          'category': ((r['extracted'] as Map?)?['category'] as Map?)?['internal'],
          'first': r['is_first_registrant'] == true,
          'amount': {
            'amount': entries
                .where((e) => e['registration_id'] == r['registration_id'] && e['type'] != 'starter_bonus')
                .fold<int>(0, (a, e) => a + amt(e)),
            'currency': 'KRW'
          },
        },
    ];
    final waiting = entries.where((e) => e['status'] == 'pending').map((e) => e['available_at'] as String).toList()..sort();
    return {
      'enabled': true, 'show': kind != null, 'kind': kind,
      'full': big || _celebrateFullDay != _date(now),
      'count': regs.length, 'first_count': regs.where((r) => r['is_first_registrant'] == true).length,
      'items': items, 'more': regs.length > 20 ? regs.length - 20 : 0,
      'total': {'amount': entries.fold<int>(0, (a, e) => a + amt(e)), 'currency': 'KRW'},
      'available_from': waiting.isEmpty ? null : waiting.first,
      'bonus': starter == null ? null : {'amount': starter['amount'], 'count': reward('starter_bonus')['count']},
      'level_up': levelUp,
      'as_of': '${_approvedLog.length}',
    };
  }

  // ---- 우리 집 3D 공간 (서버 aip_demo/space.py와 같은 기본값) ----
  static const _spaceBase = {
    'home': [['study', '서재', 0, 0, 1], ['bath', '욕실', 1, 0, 1], ['laundry', '세탁실', 2, 0, 1], ['living', '거실', 0, 1, 2], ['kitchen', '주방', 2, 1, 1]],
    'office': [['meeting', '회의실', 0, 0, 1], ['restroom', '화장실', 1, 0, 1], ['storage', '창고', 2, 0, 1], ['desk', '사무 공간', 0, 1, 2], ['pantry', '탕비실', 2, 1, 1]],
  };
  static const spaceMap = {
    'home': {'beauty': 'bath', 'household/bath': 'bath', 'household/oral': 'bath', 'household/kitchen': 'kitchen', 'food': 'kitchen', 'health': 'kitchen',
        'household/laundry': 'laundry', 'household': 'living', 'appliance': 'living', 'electronics': 'study', 'office': 'study'},
    'office': {'beauty': 'restroom', 'household/bath': 'restroom', 'household/oral': 'restroom', 'household/kitchen': 'pantry', 'food': 'pantry', 'health': 'pantry',
        'household/laundry': 'storage', 'household': 'storage', 'appliance': 'storage', 'electronics': 'desk', 'office': 'desk'},
  };
  Json? _space;
  Json _spaceView() {
    Json fresh(String p) => {
          'rooms': [for (final r in _spaceBase[p]!) {'type': r[0], 'name': r[1], 'c': r[2], 'r': r[3], 'w': r[4]}],
          'moves': <String, dynamic>{},
        };
    _space ??= {'preset': 'home', 'home': fresh('home'), 'office': fresh('office')};
    return {'space': jsonDecode(jsonEncode(_space)), 'map': spaceMap, 'fallback': {'home': 'living', 'office': 'storage'}};
  }

  @override
  Future<Json> spaceGet() => _call('space.get', _spaceView);

  @override
  Future<Json> spaceSet(Json space) => _call('space.set', () {
        _spaceView();
        if (space['preset'] != null && !const {'home', 'office'}.contains(space['preset'])) throw RpcError('INVALID_REQUEST', '공간은 집 또는 사무실이에요.');
        for (final k in ['preset', 'home', 'office']) {
          if (space.containsKey(k)) _space![k] = jsonDecode(jsonEncode(space[k]));
        }
        return _spaceView();
      });

  @override
  Future<Json> celebratePending() => _call('celebrate.pending', _celebrateView);

  @override
  Future<Json> celebrateSeen(String? asOf, {bool full = true}) => _call('celebrate.seen', () {
        final n = int.tryParse(asOf ?? '') ?? _approvedLog.length;
        _celebrateSeenCount = n.clamp(_celebrateSeenCount, _approvedLog.length);
        final m = _mission();
        if (m['enabled'] == true) _celebrateSeenLevel = m['level'] as int;
        if (full) _celebrateFullDay = _date(now);
        return {'seen': true};
      });

  @override
  Future<Json> legalPending() => _call('legal.pending', () => {'items': [for (final i in _legalPending) _copy(i)]});

  @override
  Future<Json> legalAck(String doc, int version) => _call('legal.ack', () {
        _legalPending.removeWhere((i) => i['doc'] == doc && (i['version'] as int) <= version);
        return {'acked': true, 'doc': doc, 'version': version};
      });

  Json _reorderItem(String productId) =>
      _reorder.firstWhere((i) => i['product_id'] == productId, orElse: () => throw RpcError('NOT_FOUND', '목록에 없는 상품이에요.'));

  @override
  Future<Json> reorderSnooze(String productId, {int days = 7}) => _call('reorder.snooze', () {
        final it = _reorderItem(productId);
        final until = _date(now.add(Duration(days: days)));
        if (it['due_at'] == null || (it['due_at'] as String).compareTo(until) < 0) it['due_at'] = until;
        return {'items': _reorder};
      });

  @override
  Future<Json> reorderSkipNext(String productId) => _call('reorder.skipNext', () {
        final it = _reorderItem(productId);
        if (it['due_at'] == null) throw RpcError('INVALID_REQUEST', '주기가 없는 제품이에요.');
        it['due_at'] = _date(DateTime.parse(it['due_at'] as String).add(Duration(days: it['cycle_days'] as int)));
        return {'items': _reorder};
      });

  @override
  Future<Json> reorderStop(String productId) => _call('reorder.stop', () {
        _reorderItem(productId);
        _reorder.removeWhere((i) => i['product_id'] == productId);
        return {'items': _reorder};
      });

  @override
  Future<String> demoRunNotifications() async {
    final today = DateTime.parse(_date(now));
    var n = 0;
    for (final it in _reorder) {
      final due = it['due_at'] as String?;
      if (due == null) continue;
      final left = DateTime.parse(due).difference(today).inDays;
      final auto = it['auto_order'] == true;
      final key = '${auto ? 'auto' : 'due'}:${it['product_id']}:$due';
      if (_sentKeys.contains(key)) continue;
      if (auto ? (_prefs['auto_order_heads_up'] == true && left == 1) : (_prefs['reorder_due'] == true && left <= 3)) {
        _sentKeys.add(key);
        n++;
        _inbox.add({
          'notification_id': _id('ntf'),
          'kind': auto ? 'auto_order_heads_up' : 'reorder_due',
          'product_id': it['product_id'],
          'due_at': due,
          'title': auto ? '내일 비서가 주문해요 · ${it['title']}' : '곧 떨어져요 · ${it['title']}',
          'body': auto ? '비서가 내일 주문해요. 그만두려면 눌러 주세요.' : '다시 살까요?',
          'created_at': _iso(now),
          'read_at': null,
        });
      }
    }
    callLog.insert(0, 'demo.runNotifications ✓');
    notifyListeners();
    return n == 0 ? '새로 보낼 알림이 없어요' : '알림 $n개를 보냈어요';
  }

  @override
  Future<Json> agentsList() => _call('auth.agents.list', () => {'items': [for (final a in _agents) _copy(a)]});

  @override
  Future<Json> agentsRevoke(String grantId) => _call('auth.agents.revoke', () {
        _agents.removeWhere((a) => a['grant_id'] == grantId);
        return {'grant_id': grantId, 'revoked': true};
      });

  @override
  Future<Json> agentsShare(String grantId, Json changes) => _call('auth.agents.share', () {
        final a = _agents.firstWhere((a) => a['grant_id'] == grantId, orElse: () => throw RpcError('NOT_FOUND', '그런 연결이 없습니다.'));
        a['share'] = {...(a['share'] as Json), ...changes, 'changed_at': DateTime.now().millisecondsSinceEpoch ~/ 1000};
        return {'grant_id': grantId, 'share': _copy(a['share'] as Json)};
      });

  @override
  Future<Json> agentsLimits(String grantId, {int? perOrder, int? monthly, List<String>? categories}) => _call('auth.agents.limits', () {
        final a = _agents.firstWhere((a) => a['grant_id'] == grantId, orElse: () => throw RpcError('NOT_FOUND', '그런 연결이 없습니다.'));
        final l = a['limits'] as Json;
        final p = perOrder ?? l['per_order'] as int, m = monthly ?? l['monthly'] as int;
        final c = categories ?? (l['categories'] as List).cast<String>();
        if (!agentPerOrderChoices.contains(p) || !agentMonthlyChoices.contains(m)) throw RpcError('INVALID_REQUEST', '정해진 금액 중에서 골라 주세요.');
        if (p > m) throw RpcError('INVALID_REQUEST', '한 번에 쓸 금액이 한 달 한도보다 클 수 없어요.');
        if (c.isEmpty) throw RpcError('INVALID_REQUEST', '살 수 있는 것을 하나 이상 골라 주세요.');
        a['limits'] = {'per_order': p, 'monthly': m, 'categories': c};
        return {'agent': _copy(a)};
      });

  static const sidoList = ['서울특별시', '부산광역시', '대구광역시', '인천광역시', '광주광역시', '대전광역시', '울산광역시', '세종특별자치시', '경기도', '강원특별자치도', '충청북도', '충청남도', '전북특별자치도', '전라남도', '경상북도', '경상남도', '제주특별자치도'];

  @override
  Future<Json> regionGet() => _call('profile.region.get', () => {'region': _region, 'sido_list': sidoList});

  @override
  Future<Json> regionSet({String? sido, String? sigungu}) => _call('profile.region.set', () {
        if (sido == null || sido.isEmpty) {
          _region = null;
        } else {
          if (!sidoList.contains(sido)) throw RpcError('INVALID_REQUEST', '시·도를 목록에서 골라 주세요.');
          if (sigungu != null && sigungu.isNotEmpty && !RegExp(r'^[가-힣]{1,8}(시|군|구)( [가-힣]{1,8}구)?$').hasMatch(sigungu)) {
            throw RpcError('INVALID_REQUEST', '시·군·구 이름만 적어 주세요 (예: 강남구, 고양시 일산동구).');
          }
          _region = {'sido': sido, 'sigungu': (sigungu == null || sigungu.isEmpty) ? null : sigungu};
        }
        return {'region': _region, 'sido_list': sidoList};
      });

  // ---------- 공통 ----------
  DateTime get now => DateTime.now().toUtc().add(Duration(days: _dayOffset));
  String _iso(DateTime d) => '${d.toIso8601String().split('.').first}Z';
  String _date(DateTime d) => d.toIso8601String().substring(0, 10);
  String _id(String p) => '${p}_${List.generate(10, (_) => 'ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789'[_rnd.nextInt(36)]).join()}';
  Json _copy(Object o) => jsonDecode(jsonEncode(o)) as Json;
  int get _dailyLimit => ((policy['reward'] as Map)['daily_registration_limit'] as num).toInt();

  static const _reads = {'registration.list', 'reward.ledger', 'reorder.list', 'mandate.get', 'confirmation.list', 'auth.agents.list', 'notify.prefs.get', 'notify.inbox.list', 'invite.get', 'mission.get', 'review.list', 'family.list', 'family.items', 'profile.region.get', 'content.get', 'legal.pending', 'celebrate.pending', 'space.get', 'space.set'}; // space.set: 다른 화면은 안 바뀐다

  Future<Json> _call(String method, Json Function() fn, {String? idempotencyKey}) async {
    final key = idempotencyKey == null ? null : '$method|$idempotencyKey';
    if (key != null && _idem.containsKey(key)) return _copy(_idem[key]!); // 성공 응답만 저장
    try {
      final res = <String, dynamic>{'spec_version': spec, ...fn()};
      if (key != null) _idem[key] = _copy(res);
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

  // ---------- 등록 ----------
  int get _regsToday => _regs.values.where((r) => (r['created_at'] as String).startsWith(_date(now))).length;

  @override
  Future<Json> registrationCreate({required List<PhotoInput> images, String? barcode, required String repurchaseIntent, required String idempotencyKey}) =>
      _call('registration.create', idempotencyKey: idempotencyKey, () {
        if (images.isEmpty || images.length > 6) throw RpcError('INVALID_REQUEST', '사진은 1~6장이에요.');
        if (barcode != null && !RegExp(r'^\d{8,14}$').hasMatch(barcode)) throw RpcError('INVALID_REQUEST', '바코드는 숫자 8~14자리예요.');
        final m = _mission();
        if (m['enabled'] == true && (m['used'] as int) >= (m['slots'] as int)) {
          throw RpcError('REGISTRATION_SLOTS_FULL', '등록 칸이 다 찼어요. 사용기 1개를 쓰면 ${_missionCfg['slots_per_review']}칸이 열려요.');
        }
        if (_regsToday >= _dailyLimit) {
          throw RpcError('REGISTRATION_LIMIT_EXCEEDED', '오늘은 $_dailyLimit개까지 등록할 수 있어요. 내일 다시 해 주세요.', retryable: true);
        }
        if (barcode != null && _regs.values.any((r) => _barcodes[r['registration_id']] == barcode && r['status'] != 'rejected')) {
          throw RpcError('ALREADY_REGISTERED', '이미 등록한 제품이에요. 재구매 목록에서 볼 수 있어요.');
        }
        final t = _iso(now);
        final reg = <String, dynamic>{
          'registration_id': _id('reg'),
          'status': 'processing',
          'images': <Json>[for (final i in images) i.toJson()],
          'repurchase_intent': repurchaseIntent,
          'reward': {'status': 'none'},
          'created_at': t,
          'updated_at': t,
        };
        final id = reg['registration_id'] as String;
        _regs[id] = reg;
        _barcodes[id] = barcode;
        _process(reg, images.first.fingerprint);
        return {'registration': reg};
      });

  @override
  Future<Json> registrationAddPhotos({required String registrationId, required List<PhotoInput> images, String? barcode, required String idempotencyKey}) =>
      _call('registration.addPhotos', idempotencyKey: idempotencyKey, () {
        final reg = _regs[registrationId] ?? (throw RpcError('NOT_FOUND', '등록을 찾을 수 없어요.'));
        final waiting = reg['status'] == 'pending_review' && _barcodes[registrationId] == null;
        if (reg['status'] != 'needs_photo' && !waiting) throw RpcError('INVALID_REQUEST', '사진을 더 받을 수 있는 상태가 아니에요.');
        if (barcode != null &&
            _regs.values.any((r) => r['registration_id'] != registrationId && _barcodes[r['registration_id']] == barcode && r['status'] != 'rejected')) {
          throw RpcError('ALREADY_REGISTERED', '이미 등록한 제품이에요. 재구매 목록에서 볼 수 있어요.');
        }
        (reg['images'] as List<Json>).addAll([for (final i in images) i.toJson()]);
        if (barcode != null) _barcodes[registrationId] = barcode;
        reg['updated_at'] = _iso(now);
        reg.remove('requested_photos');
        _process(reg, null);
        return {'registration': reg};
      });

  @override
  Future<Json> registrationSetIntent({required String registrationId, required String repurchaseIntent, required String idempotencyKey}) =>
      _call('registration.setIntent', idempotencyKey: idempotencyKey, () {
        if (!const {'yes', 'no', 'unknown'}.contains(repurchaseIntent)) throw RpcError('INVALID_REQUEST', '다시 살지는 예·아니요 중에 골라 주세요.');
        final reg = _regs[registrationId] ?? (throw RpcError('NOT_FOUND', '등록을 찾을 수 없어요.'));
        if (reg['status'] == 'rejected') throw RpcError('INVALID_REQUEST', '등록하지 못한 제품은 바꿀 수 없어요.');
        reg['repurchase_intent'] = repurchaseIntent;
        reg['updated_at'] = _iso(now);
        return {'registration': reg};
      });

  /// 처리한 뒤 "처음 보는 제품인지"를 서버(registration_view)와 같은 말로 붙인다
  void _process(Json reg, String? frontFingerprint) {
    _process0(reg, frontFingerprint);
    reg.remove('novelty');
    reg.remove('expected_reward');
    switch (reg['status']) {
      case 'approved':
        reg['novelty'] = reg['is_first_registrant'] == true ? 'first' : 'known';
      case 'pending_review':
        final gtin = _barcodes[reg['registration_id']];
        if (gtin != null && _catalog.containsKey(gtin)) {
          reg['novelty'] = 'known';
        } else {
          reg['novelty'] = 'likely_first';
          reg['expected_reward'] = {'amount': rewardAmount('first_registration'), 'currency': 'KRW'};
        }
    }
  }

  /// 중복 사진 → 바코드 없음(앞면 있으면 검수) → 기존 상품 → 바코드 DB(신뢰도) → 검수
  void _process0(Json reg, String? frontFingerprint) {
    if (frontFingerprint != null) {
      if (_fingerprints.contains(frontFingerprint)) {
        reg['status'] = 'rejected';
        reg['rejection_reason'] = 'duplicate_photo';
        reg['notice'] = 'photo_seen'; // 서버와 같음: 찍은 직후 콕 안내
        return;
      }
      _fingerprints.add(frontFingerprint);
    }
    final gtin = _barcodes[reg['registration_id']];
    if (gtin == null) {
      // 바코드는 선택: 앞면 사진이 있으면 사람이 사진으로 확인 (서버와 같음, 자동 승인 안 함)
      final front = (reg['images'] as List).any((i) => (i as Json)['kind'] == 'front');
      if (front) {
        reg['status'] = 'pending_review';
      } else {
        reg['status'] = 'needs_photo';
        reg['requested_photos'] = ['front'];
      }
      return;
    }
    final existing = _catalog[gtin];
    if (existing != null) {
      reg['extracted'] = {'gtin': gtin, 'title': existing['title'], 'category': {'internal': existing['category'], 'confidence': 0.98}};
      _approve(reg, existing['product_id'] as String, first: false);
      return;
    }
    final info = _barcodeDb[gtin];
    if (info == null) {
      reg['extracted'] = {'gtin': gtin};
      reg['status'] = 'pending_review';
      return;
    }
    reg['extracted'] = {'gtin': gtin, 'title': info['title'], 'category': {'internal': info['category'], 'confidence': info['confidence']}};
    if ((info['confidence'] as num) >= (policy['category_auto_approve_confidence'] as num)) {
      _createProduct(reg);
    } else {
      reg['status'] = 'pending_review';
    }
  }

  void _createProduct(Json reg) {
    final ex = reg['extracted'] as Json;
    final pid = _id('prd');
    _catalog[ex['gtin'] as String] = {'product_id': pid, 'title': ex['title'], 'category': ex['category']['internal'], 'first_registrant': true};
    _approve(reg, pid, first: true);
  }

  void _approve(Json reg, String pid, {required bool first}) {
    reg['status'] = 'approved';
    reg['product_id'] = pid;
    reg['is_first_registrant'] = first;
    reg['updated_at'] = _iso(now);
    if (first) {
      final e = _addReward('first_registration', pid, reg['registration_id'] as String);
      reg['reward'] = {'status': 'pending', 'amount': e['amount']};
    }
    _countApproved(reg, pid);
    if (!_reorder.any((i) => i['product_id'] == pid)) {
      final cat = (reg['extracted']['category']?['internal'] as String?) ?? '';
      final cycle = reg['repurchase_intent'] == 'yes' ? _defaultCycle[cat.split('/').first] : null;
      final item = <String, dynamic>{'product_id': pid, 'title': reg['extracted']['title'], 'category': cat, 'source': 'user_registered', 'last_purchased_at': _iso(now), 'auto_order': false};
      if (cycle != null) {
        item['cycle_days'] = cycle;
        item['due_at'] = _date(now.add(Duration(days: cycle)));
      }
      _reorder.insert(0, item);
    }
  }

  /// 데모·테스트: 승인된 등록 [n]개를 한 번에 (미션·레벨 화면 미리보기용)
  void demoFillRegistrations(int n, {int first = 0}) {
    const names = ['주방세제 1L', '섬유유연제 2.5L', '키친타월 6롤', '물티슈 100매', '샴푸 500ml', '바디워시 900ml', '치약 120g', '세탁세제 3L',
      '두루마리 휴지 30롤', '종량제 봉투 20L', '식기세척기 세제', '고무장갑 M', '수세미 3입', '랩 30m', '지퍼백 대', '핸드워시 리필',
      '유아 로션 300ml', '기저귀 4단계', '분유 800g', '보리차 티백', '김 도시락 16봉', '참기름 320ml', '간장 1.8L', '두유 24팩'];
    for (var i = 0; i < n; i++) {
      final id = _id('reg');
      final pid = 'prd_DEMO${(_regs.length + 1).toString().padLeft(6, '0')}';
      final reg = <String, dynamic>{
        'registration_id': id, 'status': 'processing', 'images': <Json>[], 'repurchase_intent': 'yes',
        'reward': {'status': 'none'}, 'created_at': _iso(now), 'updated_at': _iso(now),
        'extracted': {'title': names[i % names.length], 'category': {'internal': 'household/kitchen/detergent', 'confidence': 0.9}},
      };
      _regs[id] = reg;
      _approve(reg, pid, first: i < first);
    }
    notifyListeners();
  }

  /// 데모·테스트: 검수 결과 알림 한 건 (서버 notify.registration_decided 와 같은 모양)
  void demoRegistrationNotice({required bool approved, String title = '예시 섬유유연제'}) {
    _inbox.add({
      'notification_id': _id('ntf'),
      'kind': 'registration',
      'registration_id': _id('reg'),
      'status': approved ? 'approved' : 'rejected',
      'title': approved ? '확인됐어요 · $title' : '등록하지 못했어요 · $title',
      'body': approved
          ? '처음 올린 제품이라 ${rewardAmount('first_registration')}원이 쌓였어요. $pendingDays일 뒤 쓸 수 있어요.'
          : '사진으로 제품을 확인하지 못했어요. 제품 앞면이 잘 보이게 다시 찍어 주세요.',
      'created_at': _iso(now),
      'read_at': null,
    });
    notifyListeners();
  }

  /// 데모·테스트: 쓸 수 있는 리워드 [amount]원을 바로 넣는다
  /// 미리보기·시험용 리워드. [pending]이면 승인됐지만 확인 기간 중인 리워드
  void demoGrant(int amount, {bool pending = false}) {
    _ledger.insert(0, {
      'entry_id': _id('rwd'),
      'type': pending ? 'first_registration' : 'starter_bonus',
      'amount': {'amount': amount, 'currency': 'KRW'},
      'status': pending ? 'pending' : 'granted',
      'available_at': _iso(pending ? now.add(Duration(days: pendingDays)) : now),
      'created_at': _iso(now),
    });
    notifyListeners();
  }

  Json _addReward(String type, String productId, String registrationId, {int? amount}) {
    final t = now;
    final e = <String, dynamic>{
      'entry_id': _id('rwd'),
      'type': type,
      'amount': {'amount': amount ?? rewardAmount(type), 'currency': 'KRW'},
      'status': 'pending',
      'registration_id': registrationId,
      'product_id': productId,
      'available_at': _iso(t.add(Duration(days: pendingDays))),
      'created_at': _iso(t),
    };
    _ledger.insert(0, e);
    return e;
  }

  @override
  Future<Json> registrationList() => _call('registration.list', () => {
        'registrations': _regs.values.toList().reversed.toList(),
        'next_cursor': null,
      });

  // ---------- 리워드 ----------
  @override
  Future<Json> rewardLedger() => _call('reward.ledger', () {
        int sum(String s) => _ledger.where((l) => l['status'] == s).fold(0, (a, l) => a + (l['amount']['amount'] as int));
        return {
          'balance': {'amount': sum('granted'), 'currency': 'KRW'},
          'pending': {'amount': sum('pending'), 'currency': 'KRW'},
          'entries': _ledger,
          'next_cursor': null,
          'program': _program(),
          'mission': _mission(),
          'progress': {
            'approved': _approved,
            'pending_review': _regs.values.where((r) => r['status'] == 'pending_review').length,
            'starter_count': reward('starter_bonus')['count'],
            'extra_until': reward('extra_registration')['to'],
          },
        };
      });

  // ---------- 재구매 목록 ----------
  @override
  Future<Json> reorderList() => _call('reorder.list', () => {'items': _reorder});

  @override
  Future<Json> reorderSetAuto({required String productId, required bool autoOrder, int? cycleDays}) => _call('reorder.setAuto', () {
        final it = _reorder.firstWhere((i) => i['product_id'] == productId, orElse: () => throw RpcError('NOT_FOUND', '목록에 없는 상품이에요.'));
        it['auto_order'] = autoOrder;
        if (cycleDays != null) {
          it['cycle_days'] = cycleDays;
          it['due_at'] = _date(DateTime.parse(it['last_purchased_at'] as String).add(Duration(days: cycleDays)));
        }
        return {'items': _reorder};
      });

  // ---------- 비서 권한 ----------
  @override
  Future<Json> mandateGet() => _call('mandate.get', () => {'mandate': _mandate});

  @override
  Future<Json> mandateUpdate({int? perOrder, int? monthly, List<String>? allowedCategories, bool? firstPurchaseFromSellerRequiresConfirmation, required String idempotencyKey}) =>
      _call('mandate.update', idempotencyKey: idempotencyKey, () {
        if (perOrder != null) _mandate['per_order'] = {'amount': perOrder, 'currency': 'KRW'};
        if (monthly != null) _mandate['monthly'] = {'amount': monthly, 'currency': 'KRW'};
        if (allowedCategories != null) _mandate['allowed_categories'] = allowedCategories;
        if (firstPurchaseFromSellerRequiresConfirmation != null) {
          _mandate['first_purchase_from_seller_requires_confirmation'] = firstPurchaseFromSellerRequiresConfirmation;
        }
        _mandate['status'] = 'active'; // 데모 서버와 같이, 고치면 다시 활성
        return {'mandate': _mandate};
      });

  @override
  Future<Json> mandateRevoke() => _call('mandate.revoke', () {
        _mandate['status'] = 'revoked';
        return {'mandate': _mandate};
      });

  @override
  Future<Json> confirmationList() => _call('confirmation.list', () => {'confirmations': _confirmations.where((c) => c['status'] == 'pending').toList()});

  @override
  Future<Json> confirmationRespond({required String confirmationId, required bool approve, required String idempotencyKey}) =>
      _call('confirmation.respond', idempotencyKey: idempotencyKey, () {
        final c = _confirmations.firstWhere((x) => x['confirmation_id'] == confirmationId, orElse: () => throw RpcError('NOT_FOUND', '요청을 찾을 수 없어요.'));
        if (c['status'] != 'pending') throw RpcError('INVALID_REQUEST', '이미 처리된 요청이에요.');
        c['status'] = approve ? 'approved' : 'rejected';
        return {'confirmation': c};
      });

  // ---------- 데모 도구 ----------
  @override
  void setPolicyNumber(String path, num value) {
    final p = path.split('.');
    Json o = policy;
    for (final k in p.sublist(0, p.length - 1)) {
      o = o[k] as Json;
    }
    if (o[p.last] is Map) {
      (o[p.last] as Map)['amount'] = value.round();
    } else {
      o[p.last] = value;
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

  @override
  Future<String> demoAdvanceDays(int days) async {
    _dayOffset += days;
    for (final l in _ledger) {
      if (l['status'] == 'pending' && !DateTime.parse(l['available_at'] as String).isAfter(now)) l['status'] = 'granted';
    }
    for (final r in _regs.values) {
      final granted = _ledger.any((l) => l['registration_id'] == r['registration_id'] && l['type'] == 'first_registration' && l['status'] == 'granted');
      if (r['reward']['status'] == 'pending' && granted) r['reward']['status'] = 'granted';
    }
    notifyListeners();
    return '$days일이 지났어요';
  }

  @override
  Future<String> demoReview() async {
    for (final r in _regs.values) {
      if (r['status'] == 'pending_review') {
        final ex = r['extracted'] as Json;
        ex['title'] ??= '검수에서 이름 붙인 상품';
        ex['category'] ??= {'internal': 'etc/unknown', 'confidence': 1.0};
        _createProduct(r);
        notifyListeners();
        return '${ex['title']}: 검수 승인';
      }
    }
    throw RpcError('INVALID_REQUEST', '검수 대기 중인 등록이 없어요. 유산균 샘플로 해 보세요.');
  }

  Future<String> _event(String type, String done) async {
    for (final r in _regs.values) {
      final ok = r['is_first_registrant'] == true && r['status'] == 'approved';
      final has = _ledger.any((l) => l['registration_id'] == r['registration_id'] && l['type'] == type);
      if (ok && !has) {
        _addReward(type, r['product_id'] as String, r['registration_id'] as String);
        notifyListeners();
        return '${r['extracted']['title']}: $done';
      }
    }
    throw RpcError('INVALID_REQUEST', '처음 등록한 상품이 없거나 이미 받았어요.');
  }

  @override
  Future<String> demoSellerClaim() => _event('claim_bonus', '판매자 연결 보너스 적립');
  @override
  Future<String> demoFirstOrder() => _event('first_order_bonus', '첫 거래 보너스 적립');

  @override
  Future<String> demoAgentAsks() async {
    _confirmations.add({
      'confirmation_id': _id('cnf'),
      'hold_id': _id('hld'),
      'status': 'pending',
      'message': '지난번과 같은 크림이에요. 3개 묶음이 하나씩 사는 것보다 싸서 3개로 골랐어요.',
      'amount': {'amount': 58500, 'currency': 'KRW'},
      'product_title': '예시 브랜드 수분 크림 50ml',
      'expires_at': _iso(now.add(const Duration(minutes: 15))),
    });
    notifyListeners();
    return '비서가 구매 확인을 요청했어요';
  }
}
