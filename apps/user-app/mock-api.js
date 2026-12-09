/*
 * 사용자 앱 목업 API (브라우저 안에서만 동작하는 가짜 게이트웨이).
 * 메서드 이름, 입력, 응답 봉투, 오류 모양은 스펙 v0.2 (spec/v0.2/methods.md "사용자 앱 메서드",
 * spec/v0.2/registration.md, schemas/v0.2/*)를 따릅니다.
 * 실제 서버에 붙일 때는 call()을 JSON-RPC POST /rpc 로 바꾸면 화면 코드는 그대로 씁니다.
 * 리워드 금액·한도·자동 승인 기준은 정책 설정값(operational)에서 읽습니다.
 * 스펙 밖 메서드는 이름 앞에 app_only 를 붙였습니다 (본인인증, 데모 조작).
 */
window.AipMock = (() => {
  const KEY = 'aip-user-app-v2';
  const SPEC = '0.2';

  // examples/v0.2/fee-policy--launch.json 의 operational 블록과 같은 값
  const DEFAULT_POLICY = {
    reward: {
      first_registration: { amount: 150, currency: 'KRW' },
      claim_bonus: { amount: 300, currency: 'KRW' },
      first_order_bonus: { amount: 500, currency: 'KRW' },
      daily_registration_limit: 20,
      pending_days: 7
    },
    category_auto_approve_confidence: 0.85,
    idempotency_ttl_hours: 24
  };

  // 카테고리 이름 (서버 내부 분류 → 화면 표시)
  const CATEGORY_LABEL = {
    'beauty.skincare.cream': '화장품 › 스킨케어 › 크림',
    'appliance.cleaner.cordless': '소형가전 › 청소기 › 무선',
    'health.probiotics': '건강식품 › 유산균',
    'household.detergent.dish': '생활용품 › 세제 › 주방세제',
    'etc.unknown': '분류 대기'
  };
  const DEFAULT_CYCLE = { beauty: 60, health: 30, household: 30, food: 30 }; // 소형가전은 소모품이 아님

  // 이미 승인된 카탈로그 (다른 사람이 먼저 등록)
  const SEED_CATALOG = {
    '8800000000048': { product_id: 'prd_seed000048', title: '주방세제 리필 1.2L', category: 'household.detergent.dish', owners: 41 }
  };
  // 서버가 사진·바코드를 보고 뽑는 값의 목업 (실제로는 바코드 DB + 비전 모델)
  const VISION = {
    cream: { title: '수분 크림 50ml', brand: '샘플브랜드', category: 'beauty.skincare.cream', confidence: 0.96, gtin: '8804444555566' },
    vacuum: { title: '핸디 무선 청소기', brand: '샘플가전', category: 'appliance.cleaner.cordless', confidence: 0.91, gtin: null, gtin_from_barcode_photo: '8805555666677' },
    probiotic: { title: '유산균 60캡슐', brand: '샘플헬스', category: 'health.probiotics', confidence: 0.62, gtin: '8806666777788' },
    dish: { title: '주방세제 리필 1.2L', brand: '샘플리빙', category: 'household.detergent.dish', confidence: 0.93, gtin: '8800000000048' },
    own: { title: '내가 찍은 제품', brand: null, category: 'etc.unknown', confidence: 0.4, gtin: null }
  };

  let state;
  const now = () => new Date(Date.now() + state.clock_offset_days * 864e5);
  const iso = d => d.toISOString().replace(/\.\d{3}Z$/, 'Z');
  const rid = p => p + '_' + Math.random().toString(36).slice(2, 12);
  const clone = v => JSON.parse(JSON.stringify(v ?? null));

  function fresh() {
    return {
      policy: clone(DEFAULT_POLICY),
      clock_offset_days: 0,
      account: { verified: false },
      catalog: clone(SEED_CATALOG),       // gtin → product
      photo_fingerprints: [],             // 전체 사용자 사진 지문 (서버 측)
      registrations: {},                  // registration_id → { reg, 서버 내부 값 }
      ledger: [],
      reorder: [],
      idem: {},                           // (method, key) → 저장된 성공 응답
      mandate: {
        mandate_id: 'mdt_demo000001', agent_id: 'agt_myassistant', status: 'active',
        per_order: { amount: 50000, currency: 'KRW' }, monthly: { amount: 200000, currency: 'KRW' },
        allowed_categories: ['beauty', 'health', 'household'],
        first_purchase_from_seller_requires_confirmation: true,
        expires_at: '2027-06-09T00:00:00Z'
      },
      confirmations: [{
        confirmation_id: 'cnf_demo000001', hold_id: 'hld_demo000001', status: 'pending',
        message: '지난번과 같은 유산균이에요. 2통 묶음이 한 통씩 사는 것보다 18% 싸서 2통으로 골랐어요.',
        amount: { amount: 58000, currency: 'KRW' }, product_title: '유산균 60캡슐 2통',
        expires_at: '2026-12-31T00:00:00Z'
      }]
    };
  }
  function load() {
    try { state = JSON.parse(localStorage.getItem(KEY)) || fresh(); } catch (e) { state = fresh(); }
  }
  function save() { try { localStorage.setItem(KEY, JSON.stringify(state)); } catch (e) { /* 저장 불가 환경 */ } }
  load();

  // ---- 호출 로그와 JSON-RPC 흉내 ----
  const log = [];
  const listeners = [];
  const emit = () => listeners.forEach(l => l());
  const READS = ['registration.get', 'registration.list', 'reward.ledger', 'reorder.list', 'mandate.get', 'confirmation.list'];

  function rpcError(reason, message, retryable = false, next_actions) {
    const e = new Error(message);
    e.rpc = { code: -32000, message, data: Object.assign({ reason, retryable, message }, next_actions ? { next_actions } : {}) };
    return e;
  }
  function call(method, params, fn) {
    const idemKey = params && params.idempotency_key ? method + '|' + params.idempotency_key : null;
    let result, error = null;
    if (idemKey && state.idem[idemKey]) result = state.idem[idemKey]; // 성공 응답만 저장, 그대로 돌려줌
    else {
      try { result = Object.assign({ spec_version: SPEC }, fn()); if (idemKey) state.idem[idemKey] = clone(result); }
      catch (e) { error = e.rpc || { code: -32603, message: String(e) }; }
    }
    if (READS.includes(method)) { const i = log.findIndex(l => l.method === method); if (i >= 0) log.splice(i, 1); }
    log.unshift({ at: new Date(), method, params: clone(params), result: clone(result), error });
    if (log.length > 40) log.pop();
    save(); emit();
    if (error) { const e = new Error(error.message); e.rpc = error; throw e; }
    return clone(result);
  }

  const top = c => c.split('.')[0];
  const regsToday = () => {
    const d = iso(now()).slice(0, 10);
    return Object.values(state.registrations).filter(r => r.reg.created_at.slice(0, 10) === d && r.reg.status !== 'rejected').length;
  };
  const findReg = id => { const r = state.registrations[id]; if (!r) throw rpcError('NOT_FOUND', '등록을 찾을 수 없어요.'); return r; };

  function addReward(type, rec) {
    const reg = rec.reg, t = now();
    const e = {
      entry_id: rid('rwd'), type, amount: clone(state.policy.reward[type]), status: 'pending',
      registration_id: reg.registration_id, product_id: reg.product_id,
      available_at: iso(new Date(+t + state.policy.reward.pending_days * 864e5)), created_at: iso(t)
    };
    state.ledger.unshift(e);
    rec.titles[e.entry_id] = reg.extracted.title;
    return e;
  }

  // 서버 처리: processing → approved / needs_photo / pending_review / rejected
  function process(rec) {
    const reg = rec.reg;
    const v = VISION[rec.sample] || VISION.own;
    if (state.photo_fingerprints.includes(rec.fp)) { reg.status = 'rejected'; reg.rejection_reason = 'duplicate_photo'; return; }
    // 바코드 사진에서 읽은 번호 (내 사진은 데모용으로 지문에서 만든 가짜 GTIN)
    const fromPhoto = v.gtin_from_barcode_photo || (rec.sample ? null : '880' + String(parseInt(rec.fp.slice(-8), 16)).padStart(10, '0').slice(0, 10));
    const gtin = rec.barcode || v.gtin || (rec.hasBarcodePhoto ? fromPhoto : null);
    if (!gtin) { reg.status = 'needs_photo'; reg.requested_photos = ['barcode']; reg.extracted = { title: v.title }; return; }
    delete reg.requested_photos;
    reg.extracted = { gtin, title: v.title, category: { internal: v.category, confidence: v.confidence } };
    if (v.brand) reg.extracted.brand = v.brand;
    state.photo_fingerprints.push(rec.fp);
    const existing = state.catalog[gtin];
    if (existing) {
      reg.status = 'approved'; reg.product_id = existing.product_id; reg.is_first_registrant = false;
      reg.extracted.title = existing.title; existing.owners = (existing.owners || 0) + 1;
    } else if (v.confidence >= state.policy.category_auto_approve_confidence) approve(rec);
    else reg.status = 'pending_review';
  }
  function approve(rec) {
    const reg = rec.reg;
    const v = VISION[rec.sample] || VISION.own;
    const p = state.catalog[reg.extracted.gtin] = { product_id: rid('prd'), title: reg.extracted.title, category: v.category, owners: 1 };
    reg.status = 'approved'; reg.product_id = p.product_id; reg.is_first_registrant = true;
    const e = addReward('first_registration', rec);
    reg.reward = { status: 'pending', amount: e.amount };
  }
  function afterApproved(rec) {
    const reg = rec.reg;
    if (reg.status !== 'approved' || state.reorder.some(i => i.product_id === reg.product_id)) return;
    const cat = (reg.extracted.category || {}).internal || 'etc.unknown';
    rec.category = cat;
    const cycle = reg.repurchase_intent === 'yes' ? DEFAULT_CYCLE[top(cat)] : undefined;
    const item = { product_id: reg.product_id, title: reg.extracted.title, source: 'user_registered', auto_order: false };
    if (cycle) { item.cycle_days = cycle; item.due_at = iso(new Date(+now() + cycle * 864e5)).slice(0, 10); }
    state.reorder.unshift(item);
  }

  const api = {
    onChange: fn => listeners.push(fn),
    log,
    categoryLabel: id => CATEGORY_LABEL[id] || id,
    get policy() { return state.policy; },
    get account() { return { verified: !!state.account.verified }; },
    titleOf: entry => { for (const r of Object.values(state.registrations)) if (r.titles[entry.entry_id]) return r.titles[entry.entry_id]; return '상품'; },
    categoryOf: pid => { const r = Object.values(state.registrations).find(x => x.reg.product_id === pid); return r && r.category; },
    intentOf: pid => { const r = Object.values(state.registrations).find(x => x.reg.product_id === pid); return r ? r.reg.repurchase_intent : 'unknown'; },

    // app_only: 1인 1계정 본인인증. v0.2 범위 밖 (본인확인기관 CI 연동 예정)
    'app_only.account.verify': ({ phone }) => call('app_only.account.verify', { phone: phone.replace(/\d(?=\d{4})/g, '*') }, () => {
      if (!/^01\d{8,9}$/.test(phone)) throw rpcError('INVALID_REQUEST', '휴대폰 번호 형식이 아니에요.');
      state.account = { verified: true };
      return { account: { verified: true } };
    }),

    // 사진 + (선택) 바코드 + 재구매 의향을 한 번에 보냄
    'registration.create': ({ images, barcode, repurchase_intent, idempotency_key }, local) =>
      call('registration.create', { images, barcode, repurchase_intent, idempotency_key }, () => {
        if (!state.account.verified) throw rpcError('INVALID_REQUEST', '본인인증 후에 등록할 수 있어요.');
        if (barcode && !/^\d{8,14}$/.test(barcode)) throw rpcError('INVALID_REQUEST', '바코드는 숫자 8~14자리예요.');
        const limit = state.policy.reward.daily_registration_limit;
        if (regsToday() >= limit)
          throw rpcError('REGISTRATION_LIMIT_EXCEEDED', `오늘은 ${limit}개까지 등록할 수 있어요. 내일 다시 해 주세요.`, true, [{ type: 'retry_after', seconds: 3600 }]);
        const v = VISION[local.sample] || VISION.own;
        const gtin = barcode || v.gtin;
        if (gtin && Object.values(state.registrations).some(r => r.reg.extracted && r.reg.extracted.gtin === gtin && r.reg.status !== 'rejected'))
          throw rpcError('ALREADY_REGISTERED', '이미 등록한 제품이에요. 재구매 목록에서 볼 수 있어요.');
        const t = iso(now());
        const reg = {
          registration_id: rid('reg'), status: 'processing', images, repurchase_intent: repurchase_intent || 'unknown',
          reward: { status: 'none' }, created_at: t, updated_at: t
        };
        const rec = { reg, sample: local.sample, fp: local.fingerprint, barcode: barcode || null, hasBarcodePhoto: images.some(i => i.kind === 'barcode'), titles: {} };
        state.registrations[reg.registration_id] = rec;
        process(rec); afterApproved(rec);
        return { registration: rec.reg };
      }),

    'registration.addPhotos': ({ registration_id, images, idempotency_key }) =>
      call('registration.addPhotos', { registration_id, images, idempotency_key }, () => {
        const rec = findReg(registration_id);
        if (rec.reg.status !== 'needs_photo') throw rpcError('INVALID_REQUEST', '사진을 더 받을 수 있는 상태가 아니에요.');
        rec.reg.images.push(...images);
        if (images.some(i => i.kind === 'barcode')) rec.hasBarcodePhoto = true;
        rec.reg.updated_at = iso(now());
        process(rec); afterApproved(rec);
        return { registration: rec.reg };
      }),

    'registration.get': ({ registration_id }) => call('registration.get', { registration_id }, () => ({ registration: findReg(registration_id).reg })),
    'registration.list': () => call('registration.list', {}, () => ({ registrations: Object.values(state.registrations).map(r => r.reg).reverse(), next_cursor: null })),

    'reward.ledger': () => call('reward.ledger', {}, () => {
      const sum = s => state.ledger.filter(l => l.status === s).reduce((a, l) => a + l.amount.amount, 0);
      return { balance: { amount: sum('granted'), currency: 'KRW' }, pending: { amount: sum('pending'), currency: 'KRW' }, entries: state.ledger, next_cursor: null };
    }),

    'reorder.list': () => call('reorder.list', {}, () => ({ items: state.reorder })),
    'reorder.setAuto': ({ product_id, auto_order, cycle_days }) => call('reorder.setAuto', { product_id, auto_order, cycle_days }, () => {
      const it = state.reorder.find(i => i.product_id === product_id);
      if (!it) throw rpcError('NOT_FOUND', '목록에 없는 상품이에요.');
      it.auto_order = !!auto_order;
      if (cycle_days) { it.cycle_days = cycle_days; it.due_at = iso(new Date(+now() + cycle_days * 864e5)).slice(0, 10); }
      return { items: state.reorder };
    }),

    'mandate.get': () => call('mandate.get', { agent_id: state.mandate.agent_id }, () => ({ mandate: state.mandate })),
    'mandate.update': patch => call('mandate.update', Object.assign({ agent_id: state.mandate.agent_id }, patch), () => {
      if (state.mandate.status !== 'active') throw rpcError('MANDATE_INVALID', '철회한 위임이에요. 비서를 다시 연결해야 해요.');
      const { idempotency_key, ...rest } = patch;
      Object.assign(state.mandate, rest);
      return { mandate: state.mandate };
    }),
    'mandate.revoke': () => call('mandate.revoke', { agent_id: state.mandate.agent_id }, () => {
      state.mandate.status = 'revoked';
      return { mandate: state.mandate };
    }),
    'confirmation.list': () => call('confirmation.list', {}, () => ({ confirmations: state.confirmations })),
    'confirmation.respond': ({ confirmation_id, approve, idempotency_key }) => call('confirmation.respond', { confirmation_id, approve, idempotency_key }, () => {
      const c = state.confirmations.find(x => x.confirmation_id === confirmation_id);
      if (!c) throw rpcError('NOT_FOUND', '요청을 찾을 수 없어요.');
      if (c.status === 'pending') c.status = approve ? 'approved' : 'rejected';
      return { confirmation: c };
    }),

    // ---- app_only: 데모 조작 (운영 패널) ----
    demo: {
      setPolicy(path, value) {
        const p = path.split('.');
        let o = state.policy; while (p.length > 1) o = o[p.shift()];
        if (o[p[0]] && typeof o[p[0]] === 'object') o[p[0]].amount = Math.round(value); else o[p[0]] = value;
        save(); emit();
      },
      advanceDays(n) {
        state.clock_offset_days += n;
        const t = now();
        state.ledger.forEach(l => { if (l.status === 'pending' && new Date(l.available_at) <= t) l.status = 'granted'; });
        Object.values(state.registrations).forEach(r => {
          if (r.reg.reward.status === 'pending' && state.ledger.some(l => l.registration_id === r.reg.registration_id && l.type === 'first_registration' && l.status === 'granted')) r.reg.reward.status = 'granted';
        });
        save(); emit();
      },
      approveReview() { // 운영 검수 승인
        const rec = Object.values(state.registrations).find(r => r.reg.status === 'pending_review');
        if (!rec) return null;
        approve(rec); afterApproved(rec); rec.reg.updated_at = iso(now());
        save(); emit(); return rec.reg.extracted.title;
      },
      productEvent(type) { // claim_bonus: 판매자가 판매 조건을 검 / first_order_bonus: 첫 거래
        const rec = Object.values(state.registrations).find(r => r.reg.is_first_registrant && r.reg.status === 'approved' &&
          !state.ledger.some(l => l.registration_id === r.reg.registration_id && l.type === type));
        if (!rec) return null;
        addReward(type, rec); save(); emit(); return rec.reg.extracted.title;
      },
      reset() { state = fresh(); log.length = 0; save(); emit(); },
      fingerprint: async buf => { // 실제는 지각 해시(perceptual hash). 데모는 바이트 SHA-256
        try {
          const h = await crypto.subtle.digest('SHA-256', buf);
          return [...new Uint8Array(h)].map(b => b.toString(16).padStart(2, '0')).join('');
        } catch (e) {
          let h = 2166136261; const u = new Uint8Array(buf);
          for (let i = 0; i < u.length; i++) { h ^= u[i]; h = Math.imul(h, 16777619); }
          return 'fnv' + (h >>> 0).toString(16) + u.length;
        }
      }
    }
  };
  return api;
})();
