{
const A = window.AipMock;
const $ = s => document.querySelector(s);
const scr = $('#scr');
const esc = v => String(v ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
const won = n => n.toLocaleString('ko-KR') + '원';
const key = () => 'idem_' + Math.random().toString(36).slice(2, 14);
const upl = () => 'upl_' + Math.random().toString(36).slice(2, 12);

const SAMPLES = [
  { id: 'cream', name: '수분 크림', hint: '새 상품, 바로 승인', art: '<rect x="30" y="34" width="60" height="38" rx="8" fill="#fff"/><rect x="26" y="22" width="68" height="16" rx="5" fill="#8fc9e8"/><rect x="44" y="46" width="32" height="10" rx="3" fill="#8fc9e8" opacity=".5"/>' },
  { id: 'vacuum', name: '무선 청소기', hint: '바코드 사진이 더 필요', art: '<rect x="54" y="8" width="12" height="54" rx="5" fill="#555"/><rect x="40" y="56" width="40" height="22" rx="8" fill="#ff5a36"/><rect x="48" y="2" width="24" height="12" rx="4" fill="#333"/>' },
  { id: 'probiotic', name: '유산균 통', hint: '분류가 애매해 검수', art: '<rect x="38" y="26" width="44" height="52" rx="8" fill="#fff"/><rect x="40" y="16" width="40" height="14" rx="4" fill="#5fd39a"/><circle cx="60" cy="52" r="10" fill="#5fd39a" opacity=".6"/>' },
  { id: 'dish', name: '주방세제 리필', hint: '다른 사람이 먼저 등록', art: '<path d="M38 30h44l4 48H34z" fill="#ffd23f" stroke="#141414" stroke-width="2"/><rect x="52" y="14" width="16" height="18" rx="3" fill="#141414"/>' }
];
const CAMERA = '<svg width="30" height="30" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" aria-hidden="true"><path d="M4 8h3l2-3h6l2 3h3v11H4z"/><circle cx="12" cy="13" r="3.5"/></svg>';

let view = 'home';
let draft = null; // { sample, file, url, fingerprint, barcode, intent, reg }
let toastT;
function toast(msg) { const t = $('#toast'); t.textContent = msg; t.classList.add('show'); clearTimeout(toastT); toastT = setTimeout(() => t.classList.remove('show'), 3400); }
function safe(fn) { try { return fn(); } catch (e) { toast(e.message); return null; } }
function go(v) { view = v; if (v === 'register' && (!draft || draft.reg)) draft = { barcode: '' }; render(); scr.scrollTop = 0; }

const TYPE = { first_registration: '최초 등록', claim_bonus: '판매자 연결 보너스', first_order_bonus: '첫 거래 보너스', adjustment: '조정' };
const RSTATUS = { pending: '지급 대기', granted: '지급 완료', revoked: '취소됨' };
const REJECT = { duplicate_photo: '이미 등록에 쓰인 사진이에요. 직접 찍은 새 사진으로 다시 해 주세요.', not_a_product: '제품 사진이 아니에요.', prohibited_category: '등록할 수 없는 종류의 제품이에요.', fraud_suspected: '확인이 필요한 등록이라 접수하지 않았어요.', unreadable: '사진을 읽을 수 없어요. 밝은 곳에서 다시 찍어 주세요.' };
const TOPS = { beauty: '화장품', health: '건강식품', household: '생활용품', appliance: '소형가전', food: '식품' };
const PHOTO = { front: '앞면', barcode: '바코드', label: '성분·라벨' };

const V = {};

V.home = () => {
  const L = A['reward.ledger']();
  const items = A['reorder.list']().items.filter(i => i.due_at).slice(0, 3);
  const conf = A['confirmation.list']().confirmations.filter(c => c.status === 'pending');
  const reviewing = A['registration.list']().registrations.filter(r => r.status === 'pending_review' || r.status === 'needs_photo');
  const R = A.policy.reward;
  return `
  ${!A.account.verified ? `<div class="card" style="border-color:var(--coral)"><b>본인인증을 하면 등록하고 리워드를 받을 수 있어요</b><p class="mute" style="margin:4px 0 10px">한 사람당 계정 하나만 쓸 수 있어요.</p><button class="btn" data-go="verify">휴대폰으로 본인인증</button></div>` : ''}
  <div class="coupon">
    <div style="font-size:14px">받은 리워드</div>
    <div class="big">${won(L.balance.amount)}</div>
    <small>지급 대기 ${won(L.pending.amount)} · 대기분은 ${R.pending_days}일 뒤 들어와요</small>
  </div>
  <button class="btn" data-go="${A.account.verified ? 'register' : 'verify'}">제품 찍고 ${won(R.first_registration.amount)} 받기</button>
  <p class="mute" style="margin:8px 2px 18px">처음 등록한 사람에게 ${won(R.first_registration.amount)}, 판매자가 연결되면 ${won(R.claim_bonus.amount)}, 첫 거래가 생기면 ${won(R.first_order_bonus.amount)}을 더 드려요. 하루 ${R.daily_registration_limit}개까지.</p>
  ${conf.length ? `<div class="card" style="background:var(--sunp);border:0"><b>비서가 구매 확인을 기다려요</b><p class="mute" style="margin:4px 0 10px">${esc(conf[0].product_title)} · ${won(conf[0].amount.amount)}</p><button class="btn ghost" data-go="agent">확인하러 가기</button></div>` : ''}
  ${reviewing.length ? `<div class="card"><b>처리 중인 등록 ${reviewing.length}건</b><p class="mute" style="margin:4px 0 0">${reviewing.map(r => esc((r.extracted || {}).title || '제품') + (r.status === 'needs_photo' ? ' (사진 필요)' : ' (검수 중)')).join(', ')}</p></div>` : ''}
  <div class="row"><h2 style="font-size:22px">곧 떨어질 것</h2><button class="mute" data-go="list" style="background:none">전체 보기</button></div>
  ${items.length ? items.map(i => `<div class="card"><div class="row"><b>${esc(i.title)}</b>${i.auto_order ? '<span class="chip">비서가 주문</span>' : ''}</div><div class="mute">${esc(i.due_at)}쯤 · 약 ${i.cycle_days}일마다</div></div>`).join('') : `<div class="card mute">아직 없어요. 다 쓰면 다시 살 제품을 등록하면 비서가 챙겨요.</div>`}`;
};

V.verify = () => `
  <h2>본인인증</h2>
  <p class="mute">휴대폰 본인인증으로 한 사람당 계정 하나만 쓰게 해요. 리워드를 여러 계정으로 나눠 받을 수 없어요.</p>
  <form id="vf"><label class="mute" for="ph">휴대폰 번호</label>
  <input id="ph" type="tel" inputmode="numeric" placeholder="01012345678" autocomplete="tel" required>
  <p class="note">데모에서는 형식만 확인하고 바로 인증돼요. 번호는 저장하지 않아요.</p>
  <button class="btn" style="margin-top:14px">인증하기</button></form>`;

const photoBox = (id, label, sub) => `<label class="upload"><input type="file" id="${id}" accept="image/*" capture="environment">
  ${draft.url && id === 'file' ? `<img class="preview" src="${draft.url}" alt="">` : `<span class="preview" style="display:grid;place-items:center">${CAMERA}</span>`}
  <span><b>${label}</b><br><span class="mute">${sub}</span></span></label>`;

V.register = () => `
  <h2>제품 등록</h2>
  <p class="mute" style="margin-top:-6px">집에 있는 제품의 앞면을 찍어 주세요. 바코드가 보이면 더 빨라요.</p>
  ${photoBox('file', draft.file ? '사진을 골랐어요' : '앞면 사진 찍기', draft.file ? esc(draft.file.name) : '휴대폰에서는 카메라가 열려요')}
  <p class="mute" style="margin:14px 0 0">또는 샘플 사진으로 해 보기</p>
  <div class="samples">${SAMPLES.map(s => `<button data-sample="${s.id}" aria-pressed="${draft.sample === s.id}"><svg viewBox="0 0 120 84" aria-hidden="true">${s.art}</svg><b>${s.name}</b><br><span class="mute">${s.hint}</span></button>`).join('')}</div>
  <label class="mute" for="bc">바코드 숫자 (앱이 읽으면 자동으로 채워져요)</label>
  <input type="text" id="bc" inputmode="numeric" placeholder="예: 8804444555566" value="${esc(draft.barcode)}">
  <button class="btn sun" id="next" style="margin-top:14px" ${draft.sample || draft.file ? '' : 'disabled'}>다음</button>`;

V.ask = () => `
  <div class="card row">${draft.url ? `<img class="preview" src="${draft.url}" alt="">` : `<svg class="preview" viewBox="0 0 120 84" aria-hidden="true">${SAMPLES.find(s => s.id === draft.sample).art}</svg>`}
    <span style="flex:1"><b>${draft.sample ? SAMPLES.find(s => s.id === draft.sample).name : '내가 찍은 제품'}</b><br><span class="mute">카테고리는 서버가 알아서 정해요</span></span></div>
  <h2 style="margin-top:22px">다 쓰면 다시 살 건가요?</h2>
  <p class="mute">"네"라고 하면 AI 비서의 재구매 목록에 주기가 잡혀요. 나중에 바꿀 수 있어요.</p>
  <div class="ask"><button class="btn sun" data-ans="yes">네, 또 살 거예요</button><button class="btn ghost" data-ans="no">아니요</button><button class="btn ghost" data-ans="unknown" style="min-height:48px;font-size:15px">잘 모르겠어요</button></div>`;

V.processing = () => `
  <h2>확인하고 있어요</h2>
  <ul class="steps" id="steps">
    <li><b>·</b>같은 사진이 이미 올라왔는지 확인</li>
    <li><b>·</b>바코드로 카탈로그 조회</li>
    <li><b>·</b>사진에서 이름·용량 읽고 카테고리 분류</li>
  </ul>`;

V.result = () => {
  const r = draft.reg;
  const ex = r.extracted || {};
  const R = A.policy.reward;
  const head = ex.title ? `<div class="card"><b style="font-size:18px">${esc(ex.title)}</b>${ex.category ? `<div style="margin-top:6px"><span class="chip">${esc(A.categoryLabel(ex.category.internal))}</span> <span class="chip src">자동 분류 ${Math.round(ex.category.confidence * 100)}%</span></div>` : ''}${ex.gtin ? `<div class="mute" style="margin-top:6px">바코드 ${esc(ex.gtin)}</div>` : ''}</div>` : '';
  const more = `<button class="btn sun" data-go="register">하나 더 등록</button><button class="btn ghost" data-go="home" style="margin-top:8px">홈으로</button>`;
  const listNote = r.repurchase_intent === 'yes' ? '재구매 목록에 넣었어요. 떨어질 때쯤 비서가 챙겨요.' : '재구매 목록에 넣었어요. 주기는 목록에서 정할 수 있어요.';
  if (r.status === 'approved' && r.is_first_registrant) return `
    <div class="coupon"><div class="stamp">최초<br>등록</div><div style="font-size:14px">리워드 적립</div><div class="big">+${won(r.reward.amount.amount)}</div><small>${R.pending_days}일 뒤 지급돼요</small></div>
    ${head}
    <ul class="tl">${[['first_registration', '지금 적립, ' + R.pending_days + '일 뒤 지급'], ['claim_bonus', '판매자가 이 제품에 판매 조건을 걸면'], ['first_order_bonus', '이 제품으로 첫 거래가 생기면']].map(([t, d], i) => `<li><span class="dot ${i === 0 ? 'on' : ''}">${i + 1}</span><span><b>${TYPE[t]}</b><br><span class="mute">${d}</span></span><span class="amt">${won(R[t].amount)}</span></li>`).join('')}</ul>
    <p class="mute">${listNote}</p>${more}`;
  if (r.status === 'approved') return `${head}<div class="card" style="background:var(--sunp);border:0"><b>등록됐어요</b><p style="margin:6px 0 0">다른 분이 먼저 등록한 제품이라 최초 등록 리워드는 없어요. 실제로 쓰는 사람 수에 더해졌고, ${listNote}</p></div>${more}`;
  if (r.status === 'pending_review') return `${head}<div class="card" style="background:var(--sunp);border:0"><b>운영팀이 확인하고 있어요</b><p style="margin:6px 0 0">자동 분류가 확실하지 않아서 사람이 한 번 봐요. 승인되면 알려 드리고, 처음 등록한 제품이면 그때 ${won(R.first_registration.amount)}이 적립돼요.</p></div>${more}`;
  if (r.status === 'rejected') return `<div class="card" style="border-color:var(--coral)"><b>등록하지 못했어요</b><p style="margin:6px 0 0">${REJECT[r.rejection_reason] || '등록할 수 없어요.'}</p></div>${more}`;
  if (r.status === 'needs_photo') return `
    <h2>사진이 하나 더 필요해요</h2>
    <p class="mute">${esc(ex.title || '이 제품')}의 ${r.requested_photos.map(k => PHOTO[k]).join(', ')} 사진을 찍어 주세요. 같은 상품인지 정확히 확인하려고 해요.</p>
    ${photoBox('more', PHOTO[r.requested_photos[0]] + ' 사진 찍기', '제품 뒷면이나 바닥에 있어요')}
    ${draft.sample ? `<button class="btn ghost" id="sampleMore" style="margin-top:10px">샘플 바코드 사진 쓰기</button>` : ''}
    <button class="btn ghost" data-go="home" style="margin-top:8px">나중에 할게요</button>`;
  return head + more;
};

V.list = () => {
  const all = A['reorder.list']().items;
  if (!all.length) return `<h2>재구매 목록</h2><div class="card mute">아직 등록한 제품이 없어요.</div><button class="btn sun" data-go="${A.account.verified ? 'register' : 'verify'}">첫 제품 등록하기</button>`;
  return `<h2>재구매 목록</h2><p class="mute" style="margin-top:-6px">AI 비서가 이 목록을 보고 떨어질 때쯤 챙겨요.</p>
  ${all.map(i => { const cat = A.categoryOf(i.product_id); return `<div class="card"><b>${esc(i.title)}</b><div class="mute">${cat ? esc(A.categoryLabel(cat)) : ''}${i.due_at ? ' · ' + esc(i.due_at) + '쯤' : ''}</div>
    <label class="switch"><span>주기</span><select data-cyc="${esc(i.product_id)}">${[['', '정하지 않음'], [14, '2주'], [30, '한 달'], [60, '두 달'], [90, '석 달']].map(([v, l]) => `<option value="${v}" ${String(i.cycle_days || '') === String(v) ? 'selected' : ''}>${l}</option>`).join('')}</select></label>
    <label class="switch"><span>떨어지면 비서가 주문<br><span class="mute">결제 한도 안에서만</span></span><input type="checkbox" data-auto="${esc(i.product_id)}" ${i.auto_order ? 'checked' : ''} ${i.cycle_days ? '' : 'disabled'}></label></div>`; }).join('')}`;
};

V.reward = () => {
  const L = A['reward.ledger']();
  return `<h2>리워드</h2>
  <div class="coupon"><div class="big">${won(L.balance.amount)}</div><small>지급 대기 ${won(L.pending.amount)}</small></div>
  ${L.entries.length ? `<ul class="tl">${L.entries.map(x => `<li><span class="dot ${x.status === 'granted' ? 'on' : ''}">${x.status === 'granted' ? '✓' : ''}</span><span><b>${esc(A.titleOf(x))}</b><br><span class="mute">${TYPE[x.type]} · ${RSTATUS[x.status]}${x.status === 'pending' ? ' · ' + esc(x.available_at.slice(0, 10)) + ' 지급' : ''}</span></span><span class="amt">${won(x.amount.amount)}</span></li>`).join('')}</ul>`
  : `<div class="card mute">아직 리워드가 없어요. 처음 등록하는 제품마다 적립돼요.</div>`}
  <p class="note">리워드 금액과 하루 한도는 운영 설정값이라 바뀔 수 있어요. 이미 적립된 금액은 그대로예요.</p>`;
};

V.agent = () => {
  const m = A['mandate.get']().mandate;
  const c = A['confirmation.list']().confirmations;
  const off = m.status !== 'active';
  return `<h2>비서 권한</h2>
  ${c.map(x => `<div class="card" style="${x.status === 'pending' ? 'background:var(--sunp);border:0' : ''}"><div class="row"><b>구매 확인 요청</b><span class="chip src">${{ pending: '대기', approved: '승인함', rejected: '거절함', expired: '만료' }[x.status]}</span></div>
    <p style="margin:6px 0">${esc(x.product_title)} · <b>${won(x.amount.amount)}</b></p>
    <p class="mute" style="margin:0 0 8px">한 번 한도(${won(m.per_order.amount)})를 넘어서 물어봐요.<br><span class="chip src">비서가 쓴 메모</span> ${esc(x.message)}</p>
    ${x.status === 'pending' ? `<div class="row"><button class="btn" data-cnf="${esc(x.confirmation_id)}" data-ok="1">사도 돼요</button><button class="btn ghost" data-cnf="${esc(x.confirmation_id)}" data-ok="">안 살래요</button></div>` : ''}</div>`).join('')}
  ${off ? `<div class="card" style="border-color:var(--coral)"><b>비서 권한을 끊었어요</b><p class="mute" style="margin:4px 0 0">비서는 이제 대신 살 수 없어요. 다시 쓰려면 비서 앱에서 다시 연결해야 해요.</p></div>` : `
  <div class="card"><p style="margin:0">비서는 <b>한 번에 ${won(m.per_order.amount)}</b>, <b>한 달 ${won(m.monthly.amount)}</b>까지 확인 없이 살 수 있어요. 넘으면 이 앱으로 물어봐요.</p></div>
  <label class="mute" for="po">한 번에: <b id="pov" style="color:var(--ink)">${won(m.per_order.amount)}</b></label>
  <input type="range" id="po" min="0" max="200000" step="5000" value="${m.per_order.amount}">
  <label class="mute" for="mo">한 달 합계: <b id="mov" style="color:var(--ink)">${won(m.monthly.amount)}</b></label>
  <input type="range" id="mo" min="0" max="1000000" step="10000" value="${m.monthly.amount}">
  <p class="mute" style="margin:12px 0 6px">비서가 살 수 있는 종류</p>
  <div class="cats">${Object.entries(TOPS).map(([k, v]) => `<button data-cat="${k}" aria-pressed="${m.allowed_categories.includes(k)}">${v}</button>`).join('')}</div>
  <label class="switch" style="margin-top:10px"><span>처음 거래하는 판매처는 항상 물어보기</span><input type="checkbox" id="ns" ${m.first_purchase_from_seller_requires_confirmation ? 'checked' : ''}></label>
  <p class="mute" style="margin:4px 0 12px">권한 만료일 ${esc(m.expires_at.slice(0, 10))}</p>
  <button class="btn ghost" id="revoke" style="color:var(--coral)">비서 권한 끊기</button>
  <p class="note">0원으로 두면 비서는 모든 구매를 물어봐요.</p>`}`;
};

function render() {
  $('#acct').textContent = A.account.verified ? '본인인증 완료' : '본인인증 전';
  const flow = ['register', 'ask', 'processing', 'result'].includes(view);
  document.querySelectorAll('#tabs button').forEach(b => b.setAttribute('aria-current', String(b.dataset.go === view || (flow && b.dataset.go === 'register'))));
  scr.innerHTML = (V[view] || V.home)();
  renderPanel();
}

const F = [['reward.first_registration', '최초 등록 리워드 (원)', 10], ['reward.claim_bonus', '판매자 연결 보너스 (원)', 10], ['reward.first_order_bonus', '첫 거래 보너스 (원)', 10],
  ['reward.daily_registration_limit', '하루 등록 한도 (개)', 1], ['reward.pending_days', '지급 대기 (일)', 1], ['category_auto_approve_confidence', '자동 승인 분류 신뢰도 (0~1)', 0.05]];
function renderPanel() {
  const box = $('#cfg');
  if (!box.dataset.ok) { box.innerHTML = F.map(([p, l, st]) => `<label>${l}<input type="number" data-cfg="${p}" step="${st}" min="0"></label>`).join(''); box.dataset.ok = 1; }
  F.forEach(([p]) => {
    const i = box.querySelector(`[data-cfg="${p}"]`);
    if (document.activeElement === i) return;
    let v = A.policy; p.split('.').forEach(k => v = v[k]);
    i.value = typeof v === 'object' ? v.amount : v;
  });
  $('#log').innerHTML = A.log.length ? A.log.map(l => `<details><summary><span class="mute">${l.at.toLocaleTimeString('ko-KR')}</span><code class="${l.error ? 'err' : ''}">${esc(l.method)}</code>${l.error ? `<span class="err">${esc(l.error.data ? l.error.data.reason : l.error.code)}</span>` : ''}</summary><pre>${esc(JSON.stringify({ params: l.params, [l.error ? 'error' : 'result']: l.error || l.result }, null, 2))}</pre></details>`).join('') : '<p class="mute">아직 호출이 없어요.</p>';
}

async function submit() {
  view = 'processing'; render();
  const lis = [...document.querySelectorAll('#steps li b')];
  const reduce = matchMedia('(prefers-reduced-motion: reduce)').matches;
  for (const b of lis) { await new Promise(r => setTimeout(r, reduce ? 0 : 380)); b.textContent = '✓'; }
  const images = [{ upload_ref: upl(), kind: 'front' }];
  const res = safe(() => A['registration.create']({ images, barcode: draft.barcode || undefined, repurchase_intent: draft.intent, idempotency_key: key() },
    { sample: draft.sample, fingerprint: draft.fingerprint || 'sample-front-' + draft.sample }));
  if (!res) { view = 'register'; return render(); }
  draft.reg = res.registration; view = 'result'; render();
}
function addPhoto() {
  const res = safe(() => A['registration.addPhotos']({ registration_id: draft.reg.registration_id, images: [{ upload_ref: upl(), kind: 'barcode' }], idempotency_key: key() }));
  if (res) { draft.reg = res.registration; render(); scr.scrollTop = 0; }
}

document.addEventListener('click', e => {
  const t = e.target.closest('button');
  if (!t) return;
  if (t.dataset.go) return go(t.dataset.go);
  if (t.dataset.sample) { draft.sample = t.dataset.sample; draft.file = null; draft.url = null; draft.fingerprint = null; return render(); }
  if (t.id === 'next') {
    draft.barcode = $('#bc').value.replace(/\D/g, '');
    if (draft.barcode && !/^\d{8,14}$/.test(draft.barcode)) return toast('바코드는 숫자 8~14자리예요.');
    return go('ask');
  }
  if (t.dataset.ans) { draft.intent = t.dataset.ans; return submit(); }
  if (t.id === 'sampleMore') return addPhoto();
  if (t.dataset.cnf) { safe(() => A['confirmation.respond']({ confirmation_id: t.dataset.cnf, approve: !!t.dataset.ok, idempotency_key: key() })); return render(); }
  if (t.dataset.cat) {
    const set = new Set(A['mandate.get']().mandate.allowed_categories);
    set.has(t.dataset.cat) ? set.delete(t.dataset.cat) : set.add(t.dataset.cat);
    safe(() => A['mandate.update']({ allowed_categories: [...set], idempotency_key: key() }));
    return render();
  }
  if (t.id === 'revoke') { safe(() => A['mandate.revoke']()); return render(); }
  const d = t.dataset.demo;
  if (!d) return;
  if (d === 'week') { A.demo.advanceDays(A.policy.reward.pending_days); toast(`${A.policy.reward.pending_days}일이 지났어요. 대기 중이던 리워드가 지급됐어요.`); }
  if (d === 'review') { const n = A.demo.approveReview(); toast(n ? `${n}: 운영 검수 승인` : '검수 중인 등록이 없어요. 유산균 샘플로 해 보세요.'); }
  if (d === 'claim' || d === 'order') {
    const n = A.demo.productEvent(d === 'claim' ? 'claim_bonus' : 'first_order_bonus');
    toast(n ? `${n}: ${d === 'claim' ? '판매자 연결 보너스' : '첫 거래 보너스'} 적립` : '처음 등록한 제품이 없거나 이미 받았어요.');
  }
  if (d === 'reset') { A.demo.reset(); draft = null; view = 'home'; }
  render();
});

document.addEventListener('change', async e => {
  const t = e.target;
  if ((t.id === 'file' || t.id === 'more') && t.files[0]) {
    const f = t.files[0];
    if (t.id === 'more') return addPhoto();
    draft.barcode = $('#bc').value.replace(/\D/g, '');
    draft.file = f; draft.sample = null;
    draft.fingerprint = await A.demo.fingerprint(await f.arrayBuffer());
    draft.url = URL.createObjectURL(f);
    return render();
  }
  if (t.dataset.auto) { const it = A['reorder.list']().items.find(i => i.product_id === t.dataset.auto); safe(() => A['reorder.setAuto']({ product_id: it.product_id, auto_order: t.checked, cycle_days: it.cycle_days })); return render(); }
  if (t.dataset.cyc) {
    const it = A['reorder.list']().items.find(i => i.product_id === t.dataset.cyc);
    safe(() => A['reorder.setAuto']({ product_id: it.product_id, auto_order: t.value ? it.auto_order : false, cycle_days: t.value ? +t.value : undefined }));
    return render();
  }
  if (t.dataset.cfg) { const v = parseFloat(t.value); if (!isNaN(v) && v >= 0) A.demo.setPolicy(t.dataset.cfg, v); return render(); }
  if (t.id === 'po') safe(() => A['mandate.update']({ per_order: { amount: +t.value, currency: 'KRW' }, idempotency_key: key() }));
  if (t.id === 'mo') safe(() => A['mandate.update']({ monthly: { amount: +t.value, currency: 'KRW' }, idempotency_key: key() }));
  if (t.id === 'ns') safe(() => A['mandate.update']({ first_purchase_from_seller_requires_confirmation: t.checked, idempotency_key: key() }));
  if (['po', 'mo', 'ns'].includes(t.id)) render();
});

document.addEventListener('input', e => {
  if (e.target.id === 'po') $('#pov').textContent = won(+e.target.value);
  if (e.target.id === 'mo') $('#mov').textContent = won(+e.target.value);
});

document.addEventListener('submit', e => {
  e.preventDefault();
  if (e.target.id === 'vf') {
    const r = safe(() => A['app_only.account.verify']({ phone: $('#ph').value.replace(/\D/g, '') }));
    if (r) { toast('본인인증이 끝났어요. 이제 제품을 등록할 수 있어요.'); go('home'); }
  }
});

$('#clock').textContent = new Date().toLocaleDateString('ko-KR', { month: 'long', day: 'numeric', weekday: 'short' });
A.onChange(renderPanel);
render();
}
