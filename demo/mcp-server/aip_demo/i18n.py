"""서버가 사용자에게 보내는 글(알림함·푸시)을 그 사람이 고른 언어로.

앱 화면 글은 앱(assets/i18n)이 번역한다. 여기는 서버가 만드는 문장만.
언어는 계정에 저장된 값(profile.language.set). 없으면 한국어.
금액 표기는 앱 nod_ui formatWon 과 같다.
"""
from __future__ import annotations

LANGS = ("ko", "en", "zh", "ja", "vi", "th", "ru", "mn", "ne", "id", "fil")

# 열쇠: 한국어 원문 문장 이름. {0}, {1} 자리는 언어마다 같아야 한다 (tests/test_i18n.py).
MESSAGES: dict[str, dict[str, str]] = {
    "registered_item": {
        "ko": "등록한 제품", "en": "Your product", "zh": "已登记的商品", "ja": "登録した製品", "vi": "Sản phẩm đã đăng",
        "th": "สินค้าที่ลงทะเบียน", "ru": "Ваш товар", "mn": "Бүртгүүлсэн бүтээгдэхүүн", "ne": "दर्ता गरिएको उत्पादन",
        "id": "Produk yang didaftarkan", "fil": "Inirehistrong produkto"},
    "approved_title": {
        "ko": "확인됐어요 · {0}", "en": "Confirmed · {0}", "zh": "已确认 · {0}", "ja": "確認できました · {0}",
        "vi": "Đã xác nhận · {0}", "th": "ยืนยันแล้ว · {0}", "ru": "Подтверждено · {0}", "mn": "Баталгаажлаа · {0}",
        "ne": "पुष्टि भयो · {0}", "id": "Sudah dikonfirmasi · {0}", "fil": "Nakumpirma na · {0}"},
    "usable_now": {
        "ko": "바로 쓸 수 있어요.", "en": "You can use it right away.", "zh": "现在就可以使用。", "ja": "すぐに使えます。",
        "vi": "Có thể dùng ngay.", "th": "ใช้ได้ทันที", "ru": "Можно использовать сразу.", "mn": "Шууд ашиглах боломжтой.",
        "ne": "तुरुन्तै प्रयोग गर्न सकिन्छ।", "id": "Bisa langsung dipakai.", "fil": "Magagamit mo na agad."},
    "usable_in_days": {
        "ko": "{0}일 뒤 쓸 수 있어요.", "en": "You can use it in {0} days.", "zh": "{0}天后即可使用。", "ja": "{0}日後に使えます。",
        "vi": "Có thể dùng sau {0} ngày.", "th": "ใช้ได้ในอีก {0} วัน", "ru": "Можно будет использовать через {0} дн.",
        "mn": "{0} хоногийн дараа ашиглах боломжтой.", "ne": "{0} दिनपछि प्रयोग गर्न सकिन्छ।",
        "id": "Bisa dipakai dalam {0} hari.", "fil": "Magagamit mo ito pagkalipas ng {0} araw."},
    "approved_first": {
        "ko": "처음 올린 제품이라 {0}이 쌓였어요. {1}",
        "en": "You were the first to add this product, so {0} was added. {1}",
        "zh": "您是第一个登记此商品的人，已累积{0}。{1}",
        "ja": "最初に登録した製品なので{0}が貯まりました。{1}",
        "vi": "Bạn là người đầu tiên đăng sản phẩm này nên đã được cộng {0}. {1}",
        "th": "คุณเป็นคนแรกที่ลงสินค้านี้ จึงได้รับ {0} {1}",
        "ru": "Вы первым добавили этот товар, начислено {0}. {1}",
        "mn": "Та энэ бүтээгдэхүүнийг анх оруулсан тул {0} хуримтлагдлаа. {1}",
        "ne": "तपाईंले यो उत्पादन पहिलो पटक राख्नुभएकोले {0} जम्मा भयो। {1}",
        "id": "Anda yang pertama mendaftarkan produk ini, jadi {0} sudah masuk. {1}",
        "fil": "Ikaw ang unang nag-upload ng produktong ito kaya nadagdagan ka ng {0}. {1}"},
    "approved_not_first": {
        "ko": "다른 분이 먼저 올린 제품이라 최초 등록 리워드는 없어요. 재구매 목록에 넣어 뒀어요.",
        "en": "Someone else added this product first, so there's no first-upload reward. We've added it to your reorder list.",
        "zh": "此商品已有其他人先登记，因此没有首次登记奖励。已加入您的回购清单。",
        "ja": "ほかの方が先に登録した製品のため、初回登録リワードはありません。再購入リストに追加しました。",
        "vi": "Người khác đã đăng sản phẩm này trước nên không có thưởng đăng đầu tiên. Đã thêm vào danh sách mua lại.",
        "th": "มีคนอื่นลงสินค้านี้ไปก่อนแล้ว จึงไม่มีรางวัลลงทะเบียนครั้งแรก เราเพิ่มไว้ในรายการซื้อซ้ำแล้ว",
        "ru": "Этот товар уже добавил кто-то другой, поэтому награды за первую загрузку нет. Мы добавили его в список повторных покупок.",
        "mn": "Энэ бүтээгдэхүүнийг өөр хүн түрүүлж оруулсан тул анхны бүртгэлийн урамшуулал байхгүй. Дахин худалдан авах жагсаалтад нэмлээ.",
        "ne": "यो उत्पादन अरू कसैले पहिले नै राखिसक्नुभएकोले पहिलो दर्ताको इनाम छैन। पुनः किन्ने सूचीमा थपिएको छ।",
        "id": "Produk ini sudah lebih dulu didaftarkan orang lain, jadi tidak ada hadiah unggahan pertama. Sudah kami masukkan ke daftar beli ulang.",
        "fil": "May ibang naunang nag-upload ng produktong ito kaya walang reward sa unang upload. Idinagdag na namin ito sa listahan mo ng muling pagbili."},
    "rejected_title": {
        "ko": "등록하지 못했어요 · {0}", "en": "Couldn't register · {0}", "zh": "未能登记 · {0}", "ja": "登録できませんでした · {0}",
        "vi": "Không thể đăng · {0}", "th": "ลงทะเบียนไม่สำเร็จ · {0}", "ru": "Не удалось добавить · {0}",
        "mn": "Бүртгэж чадсангүй · {0}", "ne": "दर्ता हुन सकेन · {0}", "id": "Gagal didaftarkan · {0}", "fil": "Hindi nairehistro · {0}"},
    "rejected_body": {
        "ko": "사진으로 제품을 확인하지 못했어요. 제품 앞면이 잘 보이게 다시 찍어 주세요.",
        "en": "We couldn't identify the product from the photo. Please retake it so the front of the product is clearly visible.",
        "zh": "无法通过照片确认商品。请重新拍摄，确保商品正面清晰可见。",
        "ja": "写真から製品を確認できませんでした。製品の正面がよく見えるように撮り直してください。",
        "vi": "Không thể nhận diện sản phẩm từ ảnh. Vui lòng chụp lại sao cho thấy rõ mặt trước sản phẩm.",
        "th": "ไม่สามารถยืนยันสินค้าจากรูปภาพได้ กรุณาถ่ายใหม่ให้เห็นด้านหน้าสินค้าชัดเจน",
        "ru": "Не удалось распознать товар на фото. Сфотографируйте его ещё раз так, чтобы была хорошо видна лицевая сторона.",
        "mn": "Зурагнаас бүтээгдэхүүнийг тодорхойлж чадсангүй. Бүтээгдэхүүний нүүр тал тод харагдахаар дахин зураг авна уу.",
        "ne": "फोटोबाट उत्पादन पहिचान गर्न सकिएन। उत्पादनको अगाडिको भाग स्पष्ट देखिने गरी फेरि फोटो खिच्नुहोस्।",
        "id": "Kami tidak bisa mengenali produk dari foto. Silakan foto ulang agar bagian depan produk terlihat jelas.",
        "fil": "Hindi namin matukoy ang produkto mula sa larawan. Pakikuhanan ulit para malinaw na makita ang harap ng produkto."},
    "agent": {
        "ko": "비서", "en": "Your assistant", "zh": "助理", "ja": "アシスタント", "vi": "Trợ lý", "th": "ผู้ช่วย",
        "ru": "Ассистент", "mn": "Туслах", "ne": "सहायक", "id": "Asisten", "fil": "Ang iyong assistant"},
    "auto_title": {
        "ko": "내일 비서가 주문해요 · {0}", "en": "Your assistant orders tomorrow · {0}", "zh": "助理明天下单 · {0}",
        "ja": "明日アシスタントが注文します · {0}", "vi": "Ngày mai trợ lý sẽ đặt hàng · {0}",
        "th": "พรุ่งนี้ผู้ช่วยจะสั่งซื้อ · {0}", "ru": "Завтра ассистент сделает заказ · {0}",
        "mn": "Маргааш туслах захиална · {0}", "ne": "भोलि सहायकले अर्डर गर्छ · {0}",
        "id": "Besok asisten akan memesan · {0}", "fil": "Mag-o-order bukas ang assistant · {0}"},
    "auto_body": {
        "ko": "{0}가 내일 주문해요{1}. 그만두려면 눌러 주세요.", "en": "{0} will place the order tomorrow{1}. Tap to stop it.",
        "zh": "{0}将于明天下单{1}。如需取消，请点按。", "ja": "{0}が明日注文します{1}。やめる場合はタップしてください。",
        "vi": "{0} sẽ đặt hàng vào ngày mai{1}. Chạm để dừng.", "th": "{0}จะสั่งซื้อพรุ่งนี้{1} แตะเพื่อยกเลิก",
        "ru": "{0} сделает заказ завтра{1}. Нажмите, чтобы отменить.", "mn": "{0} маргааш захиална{1}. Зогсоох бол дарна уу.",
        "ne": "{0}ले भोलि अर्डर गर्छ{1}। रोक्न थिच्नुहोस्।", "id": "{0} akan memesan besok{1}. Ketuk untuk membatalkan.",
        "fil": "Mag-o-order si {0} bukas{1}. I-tap para itigil."},
    "due_title": {
        "ko": "곧 떨어져요 · {0}", "en": "Running low soon · {0}", "zh": "快用完了 · {0}", "ja": "もうすぐなくなります · {0}",
        "vi": "Sắp hết · {0}", "th": "ใกล้หมดแล้ว · {0}", "ru": "Скоро закончится · {0}", "mn": "Удахгүй дуусна · {0}",
        "ne": "चाँडै सकिँदैछ · {0}", "id": "Segera habis · {0}", "fil": "Malapit nang maubos · {0}"},
    "due_body": {
        "ko": "지난번 산 지 {0}일 됐어요. 다시 살까요?", "en": "It's been {0} days since you last bought it. Buy again?",
        "zh": "距上次购买已经{0}天了。要再买吗？", "ja": "前回の購入から{0}日たちました。また買いますか？",
        "vi": "Đã {0} ngày kể từ lần mua trước. Mua lại nhé?", "th": "ซื้อครั้งล่าสุดมา {0} วันแล้ว ซื้ออีกไหม?",
        "ru": "С последней покупки прошло {0} дн. Купить снова?", "mn": "Сүүлд авснаас хойш {0} хоног боллоо. Дахин авах уу?",
        "ne": "पछिल्लो पटक किनेको {0} दिन भयो। फेरि किन्ने?", "id": "Sudah {0} hari sejak terakhir dibeli. Beli lagi?",
        "fil": "{0} araw na mula nang huli mong bilhin. Bibili ulit?"},
    "due_many": {
        "ko": "곧 떨어져요 · {0}개", "en": "Running low soon · {0} items", "zh": "快用完了 · {0}件", "ja": "もうすぐなくなります · {0}件",
        "vi": "Sắp hết · {0} sản phẩm", "th": "ใกล้หมดแล้ว · {0} รายการ", "ru": "Скоро закончится · {0} шт.",
        "mn": "Удахгүй дуусна · {0} бүтээгдэхүүн", "ne": "चाँडै सकिँदैछ · {0} वटा", "id": "Segera habis · {0} produk",
        "fil": "Malapit nang maubos · {0} produkto"},
    "and_more": {
        "ko": " 외", "en": " and more", "zh": " 等", "ja": " ほか", "vi": " và các sản phẩm khác", "th": " และอื่นๆ",
        "ru": " и др.", "mn": " гэх мэт", "ne": " र अन्य", "id": " dan lainnya", "fil": " at iba pa"},
    "nudge_body": {
        "ko": "{0} 님이 알려 줬어요.", "en": "{0} let you know.", "zh": "{0}提醒了您。", "ja": "{0}さんからのお知らせです。",
        "vi": "{0} đã nhắc bạn.", "th": "{0} แจ้งเตือนคุณ", "ru": "{0} напоминает вам.", "mn": "{0} танд сануулж байна.",
        "ne": "{0}ले सम्झाउनुभयो।", "id": "{0} mengingatkan Anda.", "fil": "Ipinaalala ito sa iyo ni {0}."},
    "nudge_body_inbox": {
        "ko": "{0} 님이 알려 줬어요. 다시 살까요?", "en": "{0} let you know. Buy again?", "zh": "{0}提醒了您。要再买吗？",
        "ja": "{0}さんからのお知らせです。また買いますか？", "vi": "{0} đã nhắc bạn. Mua lại nhé?", "th": "{0} แจ้งเตือนคุณ ซื้ออีกไหม?",
        "ru": "{0} напоминает вам. Купить снова?", "mn": "{0} танд сануулж байна. Дахин авах уу?",
        "ne": "{0}ले सम्झाउनुभयो। फेरि किन्ने?", "id": "{0} mengingatkan Anda. Beli lagi?", "fil": "Ipinaalala ito sa iyo ni {0}. Bibili ulit?"},
}


def norm(lang: str | None) -> str:
    """지원하는 언어 코드로. 모르면 한국어."""
    return lang if lang in LANGS else "ko"


def user_lang(gw, uid: str) -> str:
    return norm((getattr(gw, "users", {}).get(uid) or {}).get("lang"))


def t(lang: str | None, key: str, *args) -> str:
    row = MESSAGES[key]
    s = row.get(norm(lang)) or row["ko"]
    for i, a in enumerate(args):
        s = s.replace("{%d}" % i, str(a))
    return s


def _group(n: int, sep: str) -> str:
    sign = "-" if n < 0 else ""
    return sign + f"{abs(int(round(n))):,}".replace(",", sep)


def won(lang: str | None, n: int) -> str:
    """원화 금액 (앱 formatWon 과 같은 모양)."""
    lang = norm(lang)
    if lang == "ko":
        return f"{_group(n, ',')}원"
    if lang == "vi":
        return f"{_group(n, '.')} ₩"
    if lang == "ru":
        return f"{_group(n, chr(0xA0))}{chr(0xA0)}₩"
    if lang == "id":
        return f"₩{_group(n, '.')}"
    return f"₩{_group(n, ',')}"


# ---------------------------------------------------------------- 약관 웹 페이지 (/legal/<doc>?lang=)
# 번역본은 참고용. 한국어 원문이 우선한다 (출시 전 변호사 확인).
LEGAL_UI: dict[str, dict[str, str]] = {
    "terms": {"en": "Terms of Service", "zh": "服务条款", "ja": "利用規約", "vi": "Điều khoản sử dụng", "th": "ข้อกำหนดการใช้บริการ",
              "ru": "Условия использования", "mn": "Үйлчилгээний нөхцөл", "ne": "सेवाका सर्तहरू", "id": "Ketentuan Layanan",
              "fil": "Mga Tuntunin ng Serbisyo"},
    "privacy": {"en": "Privacy Policy", "zh": "隐私政策", "ja": "プライバシーポリシー", "vi": "Chính sách quyền riêng tư",
                "th": "นโยบายความเป็นส่วนตัว", "ru": "Политика конфиденциальности", "mn": "Нууцлалын бодлого",
                "ne": "गोपनीयता नीति", "id": "Kebijakan Privasi", "fil": "Patakaran sa Privacy"},
    "banner": {
        "en": "This translation is provided for reference only. If it differs from the Korean original, the Korean original prevails.",
        "zh": "本译文仅供参考。如与韩文原文不一致，以韩文原文为准。",
        "ja": "この翻訳は参考用です。韓国語の原文と異なる場合は、韓国語の原文が優先します。",
        "vi": "Bản dịch này chỉ để tham khảo. Nếu có khác biệt với bản gốc tiếng Hàn, bản gốc tiếng Hàn được ưu tiên áp dụng.",
        "th": "คำแปลนี้มีไว้เพื่อใช้อ้างอิงเท่านั้น หากแตกต่างจากต้นฉบับภาษาเกาหลี ให้ยึดต้นฉบับภาษาเกาหลีเป็นหลัก",
        "ru": "Перевод предоставлен только для справки. При расхождении с оригиналом на корейском языке преимущественную силу имеет корейский оригинал.",
        "mn": "Энэ орчуулга нь зөвхөн лавлагаанд зориулагдсан. Солонгос эх хувиас зөрвөл солонгос эх хувь давуу хүчинтэй.",
        "ne": "यो अनुवाद सन्दर्भका लागि मात्र हो। कोरियाली मूल प्रतिसँग फरक परेमा कोरियाली मूल प्रति मान्य हुनेछ।",
        "id": "Terjemahan ini hanya sebagai referensi. Jika berbeda dengan naskah asli bahasa Korea, naskah asli bahasa Korea yang berlaku.",
        "fil": "Ang salin na ito ay para sa sanggunian lamang. Kung may pagkakaiba sa orihinal na Korean, ang orihinal na Korean ang masusunod."},
    "original": {"en": "Korean original", "zh": "韩文原文", "ja": "韓国語の原文", "vi": "Bản gốc tiếng Hàn", "th": "ต้นฉบับภาษาเกาหลี",
                 "ru": "Оригинал на корейском", "mn": "Солонгос эх хувь", "ne": "कोरियाली मूल प्रति", "id": "Naskah asli bahasa Korea",
                 "fil": "Orihinal na Korean"},
    "untranslated": {
        "en": "This version has not been translated yet. The Korean original is shown below.",
        "zh": "此版本尚未翻译。下方显示韩文原文。",
        "ja": "この版はまだ翻訳されていません。以下に韓国語の原文を表示します。",
        "vi": "Phiên bản này chưa được dịch. Bản gốc tiếng Hàn được hiển thị bên dưới.",
        "th": "เวอร์ชันนี้ยังไม่ได้แปล ด้านล่างแสดงต้นฉบับภาษาเกาหลี",
        "ru": "Эта версия ещё не переведена. Ниже приведён оригинал на корейском языке.",
        "mn": "Энэ хувилбарыг хараахан орчуулаагүй байна. Доор солонгос эх хувийг харуулав.",
        "ne": "यो संस्करण अझै अनुवाद भएको छैन। तल कोरियाली मूल प्रति देखाइएको छ।",
        "id": "Versi ini belum diterjemahkan. Naskah asli bahasa Korea ditampilkan di bawah.",
        "fil": "Hindi pa naisasalin ang bersyong ito. Ipinapakita sa ibaba ang orihinal na Korean."},
    "effective": {"en": "Effective date", "zh": "生效日期", "ja": "施行日", "vi": "Ngày hiệu lực", "th": "วันที่มีผลบังคับใช้",
                  "ru": "Дата вступления в силу", "mn": "Хүчин төгөлдөр болох огноо", "ne": "लागू मिति", "id": "Tanggal berlaku",
                  "fil": "Petsa ng bisa"},
}


def legal_ui(lang: str, key: str) -> str:
    return LEGAL_UI[key].get(norm(lang), "")
