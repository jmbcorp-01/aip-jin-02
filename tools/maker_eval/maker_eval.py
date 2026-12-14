import os, json, sys, urllib.request, re, concurrent.futures as cf
MODEL = sys.argv[1]; MODE = sys.argv[2]  # search | nosearch
URL = f"https://generativelanguage.googleapis.com/v1beta/models/{MODEL}:generateContent"
PROMPT = """바코드(GTIN) {g} 인 상품의 바코드 소유 회사를 찾아라.
GTIN 앞자리(GS1 회사 코드)를 발급받은 회사, 즉 브랜드 소유자와, 확인되면 실제 제조사도 구분해라.
확실하지 않으면 지어내지 말고 company를 null로 둬라.
마지막 줄에 JSON 한 줄만 출력: {{"company": 회사명|null, "role": "brand_owner|manufacturer|importer|distributor|unknown", "manufacturer": 제조사|null, "product": 제품명|null, "confidence": 0~1}}"""
def call(g):
    body = {"contents":[{"parts":[{"text":PROMPT.format(g=g)}]}]}
    if MODE=="search": body["tools"]=[{"google_search":{}}]
    req = urllib.request.Request(URL, json.dumps(body).encode(), {"Content-Type":"application/json","x-goog-api-key":os.environ.get("GEMINI_API_KEY","")})
    for _ in range(3):
        try:
            d = json.load(urllib.request.urlopen(req, timeout=120)); break
        except Exception as e: err=str(e)
    else: return {"error":err}
    c = d["candidates"][0]
    text = "".join(p.get("text","") for p in c["content"].get("parts",[]))
    m = re.findall(r"\{.*\}", text)
    try: out = json.loads(m[-1])
    except Exception: out = {"company":None,"parse_error":text[-300:]}
    gm = c.get("groundingMetadata",{})
    out["sources"] = [x.get("web",{}).get("title") for x in gm.get("groundingChunks",[])][:5]
    return out
items = json.load(open(os.path.join(os.path.dirname(__file__),"set.json")))
with cf.ThreadPoolExecutor(5) as ex: res = list(ex.map(lambda it: call(it["gtin"]), items))
rows=[]
for it,r in zip(items,res):
    comp = " ".join(str(r.get(k) or "") for k in ("company","manufacturer")).lower()
    if it["truth"] is None: verdict = "abstain_ok" if not r.get("company") else "HALLUCINATED"
    elif not r.get("company"): verdict = "abstain"
    else: verdict = "correct" if any(t.lower() in comp for t in it["truth"]) else "WRONG"
    rows.append({**it, "pred":r, "verdict":verdict})
json.dump(rows, open(os.path.join(os.path.dirname(__file__),"results",f"out-{MODEL}-{MODE}.json"),"w"), ensure_ascii=False, indent=1)
from collections import Counter
print(MODEL, MODE, Counter(r["verdict"] for r in rows))
for r in rows: print(r["gtin"], r["verdict"], r["pred"].get("company"), "|", r["pred"].get("role"), "|", r["pred"].get("manufacturer"), "|", r["pred"].get("product"), r["pred"].get("confidence"), r["pred"].get("error",""))
