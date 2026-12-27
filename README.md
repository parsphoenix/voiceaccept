# VoiceAccept 1.8.0 — دیکتهٔ صوتی آفلاین و ابری فارسی/انگلیسی (Flutter + whisper.cpp + TinyASR + tinylid + audio.cpp)

## نسخهٔ 1.8.0 (build 12)

- **رفع برعکس‌بودن «استریمینگ» و «زنده»:** در `DictationController` فقط «استریمینگ» تایمر و دیکود افزایشی زنده را اجرا می‌کند (کلمه‌های موقت خاکستری همان لحظه ظاهر می‌شوند و با سکوت تثبیت می‌شوند)؛ «زنده» بی‌صدا ضبط می‌کند و متن کامل فقط بعد از توقف نمایش داده می‌شود (`DictationModePolicy` + تست‌های واحد). برچسب‌ها، توضیح حالت‌ها و متن راهنمای جعبهٔ رونویسی هم‌راستا شدند.
- **«حالت تمرکز»:** دکمهٔ حالت تمرکز از نوار بالای استودیو به زیر کادر رونویسی منتقل شد؛ در خود صفحهٔ تمرکز، کادر رونویسی از بالای صفحه تا میانهٔ صفحه کشیده شده و متن زندهٔ استریم داخل همان کادر نمایش داده می‌شود و کپسول کنترل زیر آن قرار دارد.
- **نوار ابزار جمع‌وجور و دسته‌بندی‌شدهٔ کادر رونویسی:** `TranscriptionToolBar` همهٔ ابزارها را در یک نوار افقی گروه‌بندی‌شده (خروجی / قالب‌بندی / ویرایش / پاک‌کردن) جمع می‌کند و همهٔ کارها در دسترس می‌مانند.
- **موج واقعی بر اساس RMS میکروفن در هر سه سطح:** `WaveformMapping` (Dart) و `WaveformMath` (Kotlin) سطح dBFS را به ارتفاع میله‌ها نگاشت می‌کنند؛ در حالت تمرکز، حباب شناور و کیبورد و استودیو دیگر موج مصنوعی/سینوسی تایمری ندارند و در سکوت صاف می‌مانند (`WaveformView`، `WaveformStripView`، `RecordingSession`، `AudioCaptureHandler`).
- **حباب شناور در صفحهٔ اصلی + بدون محو/بلور پس‌زمینه:** کلید یک‌لمسی «حباب شناور» در صفحهٔ اصلی (`BubbleQuickToggle`) با همان وضعیت `FloatingBubbleService`؛ پرچم‌های `FLAG_BLUR_BEHIND`، `blurBehindRadius` و `dimAmount` از پنجرهٔ حباب (`BubbleOverlay`) حذف شدند تا برنامهٔ زیر کاملاً واضح بماند.
- **کیبورد FlorisBoard (جایگزین کیبورد قبلی اپ):** مدل کلید و چیدمان از FlorisBoard (Apache-2.0؛ `THIRD_PARTY_NOTICES.md` و `NOTICE.txt` با هدرهای لایسنس) برای انگلیسی QWERTY و فارسی + ردیف پایین + لایهٔ نمادها پورت شد؛ پارسر با `org.json` و نمای کیبورد با Android Views کلاسیک بازنویسی شد (بدون Jetpack Compose و بدون asset سنگین). سرویس همان `VoiceImeService` با `ImeBridge`، حباب شناور، کلید میکروفون روی کیبورد و درج زنده/نهایی از طریق `InputConnection` است.
- **تست‌ها:** تست‌های واحد v1.8.0 برای مسیریابی حالت‌ها، چیدمان حالت تمرکز و جای دکمه، نوار ابزار گروه‌بندی‌شده، نگاشت RMS→موج، کلید حباب شناور و منطق چیدمان کیبورد FlorisBoard.
- پکیج: `com.parsgrand.voiceaccept` · نسخه: **`1.8.0+12`** · minSdk 24 · targetSdk 34 · compileSdk 36 · خروجی: `/workspace/downloads/VoiceAccept-v1.8.0-release.apk`


## نسخهٔ 1.7.0 (build 11)

- **حباب شناور Concept 1 (Wispr Flow Frosted Pill) در هر دو تم روشن و تیره:** `BubbleOverlay.kt` بازنویسی شد — حالت ۱ «قرص آماده» با نشان ۴میله‌ای آبی-سبز، حالت ۲ «کپسول شنیدن» با انیمیشن بازشدن، موج زندهٔ درخشان sky→emerald بر اساس RMS واقعی میکروفن، دکمهٔ مکث/ادامه، تایمر `0:04` و هالهٔ ضربانی بیرونی، و حالت ۳ «کارت متن زنده/آماده» با دکمه‌های × و ✓ و نشان وضعیت. کشیدن، چسبیدن به لبهٔ صفحه (edge docking)، مکث/ادامه و بستن حفظ شده‌اند. تم حباب از `themeMode` همگام‌شده با برنامه + تم سیستم پیروی می‌کند.
- **درج مستقیم متن از حباب در کادر متن فعال (بدون AccessibilityService):** پل درون‌پردازه‌ای `ImeBridge` (WeakReference به `VoiceImeService`): وقتی کیبورد VoiceAccept فعال است متن نهایی با `commitText` مستقیم درج و متن موقت به‌صورت composing استریم می‌شود (بدون تکرار کلمه) و نشان «درج شد» می‌آید؛ با هر کیبورد دیگر (مثل Gboard) متن خودکار در کلیپ‌بورد کپی می‌شود، کارت حالت ۳ با «کپی شد» نمایش داده می‌شود و راهنمای فارسی «برای درج خودکار، کیبورد VoiceAccept را انتخاب کنید» با لمس، انتخاب‌گر کیبورد سیستم را باز می‌کند.
- **حالت کارائوکه در جزئیات تاریخچه:** رونویسی به جمله‌های قابل‌لمس تقسیم می‌شود؛ لمس هر جمله پخش را به `startMs` همان جمله می‌برد و ادامه می‌دهد و جملهٔ در حال پخش با پس‌زمینهٔ آبی/سبز و نوار لهجه‌دار هایلایت می‌شود. اگر زمان‌بندی دقیق ASR موجود نباشد، تقسیم متناسب با طول جمله‌ها با برچسب صادقانهٔ «تقریبی» انجام می‌شود؛ اسکرابر موج، نشانک‌ها، ستاره، سنجاق، پوشه و خروجی‌های SRT/DOCX/PDF دست‌نخورده‌اند.
- **«حالت تمرکز» (Zen / Focus View):** صفحهٔ تازهٔ `focus_dictation_screen.dart` با فضای بزرگ و خوانای رونویسی زنده (متن تأییدشده + موقت خاکستری) و فقط یک کپسول فشردهٔ شیشه‌ای در پایین (نشان + موج زنده + مکث + تایمر + شروع/توقف)؛ بدون دکمهٔ کپی و خروج، بدون تنظیم اندازهٔ قلم، بدون نوار شمارش واژه و بدون نوار واگرد/ازنو. از دکمهٔ «حالت تمرکز» در نوار بالای استودیو باز می‌شود و با همان نشست `DictationController` همگام است.
- **واژه‌های انگلیسی داخل جملهٔ فارسی (عمیق‌تر):** پس‌پردازشگر اختیاری `EnglishTermRestorer` (پیش‌فرض روشن، فقط در حالت خودکار/فارسی+انگلیسی) اصطلاحات قطعی مثل «فلاتر»→Flutter، «گیت‌هاب»→GitHub، «وای‌فای»→Wi-Fi، «ای‌پی‌آی»→API، «کوتلین»→Kotlin را بابررسی نسخه‌های ZWNJ/فاصله به لاتین برمی‌گرداند و متن فارسی عادی را دست نمی‌زند؛ گزینهٔ «اصلاح نهایی دوزبانه با مدل آنلاین» (فقط با مدل چت ابری) با پرامپت سخت‌گیرانه فقط واژه‌های انگلیسیِ نوشته‌شده به خط فارسی را لاتین می‌کند (بدون ترجمه/بازنویسی؛ محافظ خروجی دارد). در TinyASR/tinylid آستانهٔ تکه‌سازی به ۰.۴۰ ثانیه رسید تا تکه‌های انگلیسی ۰.۴۰–۰.۸۰ ثانیه‌ای بین مکث‌ها گم نشوند. محدودیت صادقانه: تک‌واژهٔ نادر/چسبیدهٔ انگلیسی روی TinyASR آفلاین هنوز ممکن است فارسی نوشته شود؛ برای بهترین دقت Whisper(auto) یا اصلاح آنلاین را روشن کنید.
- **تست‌ها:** تست‌های واحد تازه برای مسیریابی ImeBridge (درج مستقیم/کپی)، جست‌وجوی بخش فعال کارائوکه (مرزها و ورودی خالی)، رندر «حالت تمرکز» در ۳۶۰dp در تم روشن و تیره بدون سرریز، `EnglishTermRestorer` (بازگردانی، عدم تخریب فارسی عادی، خودتوانی، نسخه‌های ZWNJ) و گیت/پرامپت/محافظ اصلاح نهایی ابری.
- پکیج: `com.parsgrand.voiceaccept` · نسخه: **`1.7.0+11`** · minSdk 24 · targetSdk 34 · compileSdk 36 · خروجی: `/workspace/downloads/VoiceAccept-v1.7.0-release.apk`


## نسخهٔ 1.6.0 (build 10)

- **رفع باگ تکرار جمله‌ها در حالت زنده/استریمینگ:** هم‌ترازی مقاوم پنجره‌ها در `IncrementalStreamCoordinator` (هم‌پوشانی دقیق + فازی، بدون تکرار پیشوند confirmed)، پاک‌سازی تکرار جمله/عبارت در `TranscriptDedupe`، و ریست کامل بافر نشست در شروع ضبط جدید. مسیر بومی IME/حباب (`RecordingSession.mergeOverlap`) هم همین اصلاح را دارد.
- **کلمهٔ انگلیسی تکی:** تکه‌های کوتاه ۰.۴۵–۰.۸ ثانیه‌ای که بین دو مکث جدا باشند با آستانهٔ سخت‌گیرانه‌تر (`en ≥ 0.60` و `en ≥ 2.5×fa`) به `en` سوییچ می‌شوند؛ پرامپت Whisper/ابری نمونهٔ دوزبانه دارد. محدودیت صادقانه: تک‌واژهٔ چسبیده وسط جملهٔ فارسیِ روان در TinyASR آفلاین هنوز ممکن است فارسی نوشته شود (روی میزبان با TTS تست شد) — برای دقت کامل از Whisper(auto) یا مدل آنلاین استفاده کنید.
- **آنبوردینگ:** مدل پیشنهادی «لومبالو — فارسی دقیق» (‎.tzf، ۳۴.۶MB) به جای ویسپر.
- **حساسیت میکروفون:** حالت پیش‌فرض «استاندارد» (تقویت ملایم ≤۶dB، آستانهٔ عادی VAD، بدون تقویت فریم VAD) + اسلایدر مستقل ۰.۲–۲.۰ (کم/استاندارد/زیاد/بسیار حساس) همگام با dart و Kotlin.
- **قابلیت‌های جدید:** تشخیص گوینده (نفر ۱/نفر ۲؛ آفلاین تقریبی + ابری)، قالب‌بندی هوشمند اعداد/ساعت/پول فارسی، ژورنال مقاومِ ضبط طولانی + بازیابی ضبط ناتمام، نشانک‌گذاری لحظه‌ها (نمایش سوزن روی موج و پرش)، Share-to-VoiceAccept (`ACTION_SEND` صوتی؛ بدون دسترسی‌پذیری)، بندبندی خودکار، «کارها و قرارها» + افزودن به تقویم (ACTION_INSERT بدون مجوز تقویم)، کاهش نویز محیط شلوغ (فیلتر بالاگذر + کم‌کردن طیفی سبک)، پوشه‌های رنگی تاریخچه (schema v5 + سه پوشهٔ پیش‌فرض کاری/جلسه/ایده)، «فارسی بگو، انگلیسی تحویل بگیر» (فقط ابری با پیام صادقانه در نبود مدل آنلاین).

## نسخهٔ 1.5.0 (build 9)

- **code-switching واقعی TinyASR با tinylid**: مدل تشخیص زبان `tinylid.bin` (۴.۴ مگابایت، از `TelegramMessenger/TinyASR`) در `assets/models/` باندل شد؛ JNI و Kotlin (`TinyAsrLid`/`CodeSwitchKo`) و Dart (`tinylid_code_switch.dart`) اضافه شدند. صدا در مکث‌ها به تکه‌های ≥۰.۸ ثانیه بریده می‌شود، tinylid هر تکه را روی `fa,en` می‌سنجد و تکه‌های انگلیسی با زبان `en` دوباره رونویسی و در متن جای‌گذاری می‌شوند (فقط وقتی `en ≥ 0.55` و `en ≥ 1.5×fa`). کلمهٔ تکی انگلیسی وسط جملهٔ فارسی ممکن است هنوز فارسی نوشته شود.
- **پک لومبالو — فارسی دقیق**: `lombalo/persian-lombalo` → `en-fa.tzf` (۳۴.۶ مگابایت، WER خودگزارش‌شدهٔ ۴.۹۹٪) در لیست پک‌های منتخب TinyASR.
- **تاریخچه**: عنوان قابل‌ویرایش، سنجاق (pin) و فیلتر «سنجاق‌شده»، جست‌وجوی عنوان، ذخیرهٔ زمان‌بندی بخش‌ها (`timed_segments_json`) — اسکیمای دیتابیس **v4**.
- **مکث/ادامهٔ ضبط** در استودیو و حباب شناور (Dart و `RecordingSession` نیتیو): صدای مکث نه ضبط می‌شود نه رونویسی؛ VAD و تایمرها در ادامه ریست می‌شوند.
- **صدای آروم/ضعیف**: `AdaptiveGain` (تقویت تا ۱۵ دسی‌بل، گیت نویز، محدودکنندهٔ نرم ۰.۹۵)، آستانهٔ VAD نسبی به نویز پس‌زمینه و تنظیم «تقویت صدای ضعیف» (پیش‌فرض روشن) در تنظیمات → موتور و صدا.
- **خروجی SRT واقعی**: `SrtExporter` کنار DOCX/PDF؛ از استودیو، تاریخچه و ویرایشگر کامل با اشتراک‌گذاری فایل. اگر زمان‌بندی واقعی نباشد، زمان‌ها تخمینی است و در UI گفته می‌شود.
- **کاشی Quick Settings**: لمس کاشی حالا حباب شناور را روشن/خاموش می‌کند؛ روی اندروید ۱۴+ از `startActivityAndCollapse(PendingIntent)` و اکتیویتی واسط `TileTrampolineActivity` استفاده می‌شود تا محدودیت شروع سرویس میکروفن از پس‌زمینه پیش نیاید؛ نبودن مجوز overlay با راهنمای فارسی پیگیری می‌شود.
- بستهٔ زبان انگلیسی فنی در واژه‌نامه کمی گسترش یافت. `voiceCommands` همچنان پیش‌فرض خاموش است.
اپلیکیشن اندروید برای رونویسی بلادرنگ و آفلاین گفتار فارسی/انگلیسی (به سبک Wispr Flow) با موتورهای محلی، و به‌صورت اختیاری رونویسی/خلاصه/ترجمه از طریق کلید API خود کاربر:
دیکته در همهٔ برنامه‌ها با کیبورد اختصاصی IME، حباب شناور میکروفن همیشه روی صفحه (`FloatingBubbleService`)، کاشی تنظیمات سریع، دانلود مدل از هاگینگ فیس، ویرایشگر وردمانند، خروجی Word/PDF و خط لولهٔ کامل پس‌پردازش فارسی/انگلیسی.

- پکیج: `com.parsgrand.voiceaccept` · نسخه: **`1.5.0+9`** · minSdk 24 · targetSdk 34 · compileSdk 36
- خروجی بیلد: `/workspace/downloads/VoiceAccept-v1.5.0-release.apk` (arm64 + arm، `extractNativeLibs=true` با `.so` فشرده، امضاشده با v1+v2+v3 و همان کلید دیباگ قبلی؛ نسخهٔ یکسان در `/workspace/downloads/VoiceAccept-release.apk`)

### تغییرات نسخهٔ ۱.۴.۰ — ویرایشگر وردمانند + موتورهای آنلاین + حباب جدید + رفع استریمینگ
- **ویرایشگر وردمانند (`lib/editor/rich_document.dart` + `lib/ui/rich_editor_screen.dart`)**: دکمهٔ «ویرایش کامل» از کادر متن استودیو و تاریخچه؛ پررنگ/کج/زیرخط/رنگ متن/هایلایت، عنوان‌های H1/H2/H3، فهرست نقطه‌ای و شماره‌دار، تراز راست/وسط/چپ/دوطرفه با آگاهی از RTL/LTR، واگرد/ازنو، جست‌وجو و جایگزینی همه، شمارش واژه/نویسه، ذخیرهٔ JSON غنی در ستون `rich_content` و ویرایش مجدد همان سند. سند تمام‌متن با `flatText` به رکورد تاریخچه ذخیره می‌شود.
- **رفع باگ استریمینگ (B)**: علت این بود که `_tick()` با شرط `vadEnabled && !inSpeech && coord.isEmpty` هر پنجره را بدون رونویسی رد می‌کرد در حالی که `nextWindow()` قبلاً نشانگر را جلو برده بود؛ روی میکروفن‌های آرام که VAD انرژی‌محور گفتار را تشخیص نمی‌داد، تا توقف ضبط هیچ کلمه‌ای emit نمی‌شد. `LiveStreamingDecoder` جدید هرگز به `inSpeech` وابسته نیست و فقط سکوت پنجره را با `SilenceTrimmer` رد می‌کند؛ UI استودیو هم حالا با تغییر `displayText` (شامل متن موقت) به‌روز می‌شود، نه فقط `confirmedText`. برای TinyASR بومی مسیر سشن زنده با `tinyasr_session_new/push/finish` و رویدادهای `partial/commit` در JNI اضافه شد (`nativeTranscribeLiveJson`) و whisper.cpp همان مسیر پنجرهٔ دمی بهینه را دارد. تست‌های `LiveStreamingDecoder` ثابت می‌کنند نتیجهٔ موقت قبل از stop/finalize منتشر می‌شود.
- **سیستم آنلاین/ابر (C)**: تب چهارم «آنلاین» در مرکز مدل برای OpenAI، Groq، Deepgram، Google Gemini و سفارشی سازگار OpenAI (Base URL + API key + model). فهرست مدل‌های گفتار‌به‌متن از API خود ارائه‌دهنده دریافت و فیلتر می‌شود (`CloudModelParsers`)، کلیدها با AES-256-GCM در **Android Keystore** رمزنگاری و در SharedPreferences خصوصی ذخیره می‌شوند (`SecureStore.kt`)، هیچ کلیدی لاگ نمی‌شود و خطاها فارسی و بدون افشای کلید هستند. صوت ضبط/فایل رمزگشایی‌شده به WAV ارسال می‌شود؛ استریم زنده برای ابر صریحاً غیرفعال است (نشان داده می‌شود و در پایان ارسال می‌شود). انتخاب مدل ابری یک ردیف `InstalledModel` با runtime `cloud` می‌سازد و در `DictationController` مسیریابی می‌شود.
- **تشخیص زبان خودکار با حفظ واژه‌های انگلیسی (D)**: حالت پیش‌فرض «خودکار (ترکیبی)» با `language=auto` برای Whisper و پرامپت راهنما برای لاتین نگه‌داشتن API/Docker/Flutter؛ انتخاب هر ضبط از قرص زبان (تشخیص خودکار / خودکار ترکیبی / فارسی / انگلیسی). TinyASR ذاتاً یک زبان در هر تشخیص دارد؛ این محدودیت در گزارش صادقانه ذکر شده است.
- **حباب شناور جدید (E)**: قرص شیشه‌ای کوچک‌تر و ظریف‌تر در `BubbleOverlay` با نوار موج ۵۴×۲۰ dp و دکمهٔ ۳۸ dp، بلور پشت زمینه (`FLAG_BLUR_BEHIND` روی Android 12+)، موج زنده مبتنی بر دامنهٔ واقعی میکروفن، لرزش ظریف روی شروع/توقف/پایان با احترام به تنظیم هپتیک سیستم، و انیمیشن باز/جمع‌شدن نرم. هیچ تغییری در مانیفست برای دسترس‌پذیری اضافه نشد.
- **کادر متن بهتر برای متن‌های طولانی (F)**: محدودهٔ اسکرول‌دار با حداقل/حداکثر ارتفاع (۱۷۶–۳۲۰ dp در حالت فوکوس، پیش‌نمایش تا ۲۶۰ dp)، بزرگ‌تر شدن پیش‌فرض، اسکرول نرم به مکان‌نما، کنترل اندازهٔ قلم (Aa: کوچک/متوسط/بزرگ در تنظیمات `editorFontSize`) و دکمهٔ «ویرایش کامل»؛ چیدمان ۳۶۰dp بدون سرریز تست شده است.
- **تاریخچه (G)**: اسکراب‌کردن نوار موج با کشیدن/ضربه برای جستجوی هر نقطه (`audioSeek` بومی روی MediaPlayer؛ بدون کنترل سرعت)، ستارهٔ علاقه‌مندی روی هر کارت و فیلتر «ستاره‌دار»؛ مهاجرت اسکیمای **v3** با `starred`, `rich_content`, `summary`, `translation`, `segments_json` و ایندکس `idx_transcriptions_starred_created`.
- **خروجی Word/PDF (H)**: `DocxExporter` یک zip واقعی OOXML با `word/document.xml`، `styles.xml`، RTL (`<w:bidi/>`)، عنوان‌ها، bold/italic/underline و شماره‌فهرست می‌سازد. `PdfExporter` با بستهٔ `pdf` فونت Vazirmatn را جاسازی و متن فارسی را شکل‌دهی/RTL می‌کند. اشتراک فایل از طریق Android share sheet با FileProvider (`shareFile` بومی) انجام می‌شود؛ خروجی از صفحهٔ ویرایشگر و جزئیات تاریخچه در دسترس است.
- **خلاصهٔ جلسه و ترجمهٔ زنده (I/J)**: `MeetingSummarizer` آفلاین با تقسیم جملهٔ فارسی‌آگاه، امتیازدهی کلیدواژه و فهرست اقدامات اکتشافی؛ اگر مدل چت ابری تنظیم شده باشد از آن استفاده و در خطا به خلاصهٔ محلی با پیام شفاف برمی‌گردد. ترجمه فقط با مدل ابری و در غیر این صورت پیام صریح «نیازمند مدل ابری» (بدون مدل ترجمهٔ بسته‌بندی‌شده). خروجی خلاصه/ترجمه قابل ویرایش/کپی و ذخیره در رکورد تاریخچه است.
- **فرمان‌های صوتی نشانه‌گذاری (J)**: «ویرگول ← ،»، «نقطه ← .»، «سؤال ← ؟»، «تعجب ← !»، «خط جدید»، پرانتز/گیومه و… با گزینهٔ خاموش به‌صورت پیش‌فرض (تا متن شلوغ نشود) و فهرست قابل ویرایش در واژه‌نامه (`voiceCommandRules`).
- **برگشت خودکار به آفلاین + ادامهٔ ضبط (K)**: خطای ابری وسط ضبط (کلید نامعتبر، قطعی اینترنت، سهمیه) باعث بارگذاری خودکار مدل آفلاین (آخرین مدل آفلاین یا اولین پشتیبانی‌شده) و رونویسی همان صدا می‌شود؛ ضبط از دست نمی‌رود و هشدار فارسی نمایش داده می‌شود (`CloudFallback`). دکمهٔ «ادامهٔ ضبط» در تاریخچه/ویرایشگر بخش جدید ضبط‌شده را با زمان و صدای خودش به همان یادداشت اضافه می‌کند.
- **تست‌ها**: ۲۳۲ تست (۲۰۹ تست قبلی با به‌روزرسانی انتظار اسکیمای v3 و برچسب زبان جدید + ۲۳ تست `v140_features_test` برای سریال‌سازی ویرایشگر، پارس فهرست مدل‌ها و CloudService با MockClient، فرمان‌های صوتی، فیلتر ستاره و مهاجرت v3، ساختار DOCX/PDF، خلاصه‌سازی/ترجمه، fallback و انتشار متن موقت استریم).

### تغییرات نسخهٔ ۱.۳.۰ — بازطراحی کامل Bento Glass + جست‌وجوی تاریخچه
- **توکن‌ها و تم Bento Glass** (`lib/ui/theme/bento_tokens.dart` و `bento_theme.dart`؛ `lib/core/theme.dart` فقط re-export است): بوم روشن یخی `#F4F8FB` با کارت‌های سفید `#FFFFFF`، حاشیهٔ مویی `#E2EBF2` و سایهٔ بسیار نرم؛ تم تیرهٔ مات `#0A0F14` با کارت `#131B23` و حاشیهٔ `#22303D`؛ گرادیانت امضای برند آبی→سبز (`#0EA5E9` → `#22C55E` / تیره `#38BDF8` → `#34D399`)؛ بدون هیچ بنفش نئونی.
- **تایپوگرافی ریزتر و استاندارد** (متن ۱۳–۱۳.۵، زیرنویس/چیپ ۱۰.۵–۱۱.۵، عنوان کارت ۱۳.۵–۱۴.۵، عنوان صفحه ۱۶–۱۸، برچسب بخش ۱۱.۵–۱۲.۵ sp) و گوشه‌های اسکوئرکل ۱۸–۲۲ dp، فاصله‌گذاری منظم و حذف شلوغی همهٔ صفحه‌ها.
- **نوار ناوبری شناور شیشه‌ای (Floating Frosted Pill Dock)**: ۵ تب با ترتیب `دیکته · مدل‌ها · تاریخچه · واژه‌نامه · تنظیمات`، پس‌زمینهٔ مات شیشه‌ای با `BackdropFilter`، هایلایت قرصی ظریف تب فعال، آیکون‌های گرد یکدست و برچسب‌های ۱۰.۵ sp.
- **استودیوی دیکته**: کارت هیرو گرادیانت آبی-سبز فشرده با میکروفن لمسی، نوار موج زنده، تایمر ۲۶ sp و قرص‌های حالت `زنده / فایل / استریمینگ`؛ ادیتور Bento مرتب با نوار ابزار فشرده (کپی سریع، بریدن، پاک کردن، ویرایش، خروجی TXT/MD/SRT، اشتراک، واگرد/ازنو)؛ دو کارت مینی چیدمان Bento در حالت آماده (مدل فعال + آمار سریع/آخرین رونویسی).
- **تاریخچه با جست‌وجوی واقعی SQL**: نوار جست‌وجوی گرد `جست‌وجو در رونویسی‌ها…` با debounce ۲۰۰ms که متن، مدل، منبع، زبان، مسیر صدا و تاریخ محلی را جست‌وجو می‌کند (`HistoryQuery` در `lib/storage/history_search.dart`؛ فرار کاراکترهای LIKE و نرمال‌سازی ارقام فارسی/عربی)؛ قرص‌های فیلتر `همه / دارای صدا / فایل صوتی` + منوی ترتیب `جدیدترین / قدیمی‌ترین / طولانی‌ترین`؛ سرصفحه‌های تاریخ `امروز / دیروز / این هفته / قدیمی‌تر`؛ صفحه‌بندی تنبل ۴۰تایی با `HistoryPager` و `ListView.builder`؛ کارت فشرده با زمان، چیپ مدت، پخش‌کنندهٔ صوتی با نوار موج مینیمال، پیش‌نمایش دوخطی و شیت جزئیات با کپی/اشتراک/حذف؛ اسکیمای دیتابیس v2 با ایندکس `idx_transcriptions_created_id (created_at DESC, id DESC)`.
- **مرکز مدل**: سه‌تب قرصی `پک‌ها / نصب‌شده‌ها / جست‌وجو`، کارت‌های Bento جدا برای `TinyASR (فوق‌سریع)` و `Whisper (whisper.cpp)`، چیپ‌های فرمت و نشان زبان فارسی؛ یک نوار پیشرفت یکپارچه برای هر دانلود (رفع A5 حفظ شد).
- **واژه‌نامه و اصطلاحات**: جست‌وجو در واژگان و پک‌ها، دکمهٔ قرصی `افزودن واژه`، کارت‌های جفت‌واژه `واژه اشتباه ← واژه صحیح` با کلید فعال/غیرفعال و برچسب «یادگرفته»، خروجی/دریافت فایل واژه‌ها، و بخش‌های گروه‌بندی‌شدهٔ زبان، پک‌های اصطلاحات، نرمال‌سازی، پرامپت اولیه و LLM.
- **تنظیمات**: پیش‌نمایش تصویری پوسته (`خودکار / روشن / تاریک`)، کلید نمایش حباب شناور (`FloatingBubbleService`)، بخش‌های فشرده و مرتب، پشتیبان رمزگذاری‌شده `.vab` و کارت «درباره» با `VoiceAccept 1.3.0 (build 7)`.
- **آنبوردینگ سه‌مرحله‌ای Bento**: لوگوی اسکوئرکل با هالهٔ گرادیانت، چک‌لیست سه‌مرحله‌ای و کارت‌های مرحله با دکمهٔ گرادیانت.
- **حباب شناور و کیبورد بومی**: کارت شیشه‌ای گرد با نوار موج `WaveformStripView` و دکمهٔ میکروفن گرادیانت آبی-سبز در `BubbleOverlay`؛ پنل Bento روشن/تیره با همان نوار موج و میکروفن گرادیانت در `VoiceImeService` — بدون هیچ تغییر در مجوزها یا افزودن سرویس دسترس‌پذیری (مانیفست دست‌نخورده).
- **تست‌ها**: ۲۰۹ تست (۱۸۷ تست قبلی + ۱۳ تست `history_search_test` برای SQL جست‌وجو، فرار LIKE، نرمال‌سازی، ایندکس اسکیمای v2 و گروه‌بندی تاریخ + ۹ تست/بررسی `bento_smoke_test` برای توکن‌های تم، ترتیب تب‌های داک، جست‌وجوی تاریخچه، دیکشنری، پیش‌نمایش پوسته، استودیو و عدم سرریز چیدمان در صفحهٔ ۳۶۰dp).

### تغییرات نسخهٔ ۱.۲.۰ — TinyASR بومی (‎.tzf.gz) + TinyASR GGUF (audio.cpp) + رفع تگ فارسی اشتباه
- **موتور واقعی TinyASR بومی** (`TinyAsrEngine` + `TinyAsrBridge` + `TinyAsrNative` → `libvoicetinyasr.so`): کتابخانهٔ Rust رسمی `dkaraush/tinyasr` (نسخهٔ API ۱۰، بدون هیچ وابستگی خارجی) با Rust 1.101 و C API به‌صورت staticlib برای `arm64-v8a` و `armeabi-v7a` (armv7 با `+neon`) کامپایل و از طریق JNI به C API (`tinyasr_load_file` / `tinyasr_file_*`) وصل شد. فایل‌های ‎.tzf.gz هنگام بارگذاری خودکار باز می‌شوند؛ VAD مورد نیاز (`silero_vad.onnx`، ۲.۲ مگابایت، MIT) در APK به‌صورت asset بسته‌بندی شده و در اولین اجرا استخراج می‌شود. زبان پک از مدل خوانده می‌شود (`tinyasr_lang`) و انتخاب زبان/خطای عدم تطابق زبان با پیام فارسی روشن انجام می‌شود.
- **موتور واقعی TinyASR GGUF** (`AudioCppEngine` + `AudioCppBridge` + `AudioCppNative` → `libvoiceaudiocpp.so` + `libaudiocpp.so`): `0xShug0/audio.cpp` با CMake و NDK 26.3 برای هر دو ABI با `-DAUDIOCPP_MODEL_SET=custom -DAUDIOCPP_MODELS=tinyasr -DAUDIOCPP_BUILD_C_API=ON -DENGINE_ENABLE_OPENMP=OFF -DGGML_OPENMP=OFF -DENGINE_ENABLE_LLAMAFILE=OFF -DENGINE_ENABLE_NATIVE_CPU=OFF` ساخته شد (‎libaudiocpp.so` استریپ‌شده: arm64 ۳.۶۹ مگابایت، armv7 ۲.۶۸ مگابایت؛ ۱۶KB-align؛ بدون libomp). برای armeabi-v7a یک اصلاح تک‌خطی narrowing در `clap_audio_conditioner_runtime.cpp` لازم بود. پورت GGUF فقط پک‌های Zipformer2 را پشتیبانی می‌کند؛ از فارسی، `en-fa` (`tinyasr-en-fa-q4_0.gguf`) پشتیبانی می‌شود و پک خالص `fa` فقط با ‎.tzf.gz` اجرا می‌شود (پیام خطای صادقانه در صورت تلاش برای GGUF پشتیبانی‌نشده).
- **مسیریابی موتور** (`RoutedInferenceEngine`): `.bin`/`.ggml` و GGUF غیر TinyASR → whisper.cpp؛ `.tzf.gz`/`.tzf`/`.gz` → TinyASR بومی؛ `.gguf` با نام یا هدر GGUF خانوادهٔ tinyasr (`general.architecture=audiocpp`) → audio.cpp. `GgufProbe` فقط بلوک متادیتای GGUF را می‌خواند (بدون بارگذاری وزن‌ها). مسیر بومی IME/حباب (`RecordingSession`) هم بر اساس نوع مدل به همان سه موتور مسلح شد (`DictationConfig.modelRuntime`).
- **رفع باگ تگ سبز «فارسی» اشتباه**: `PersianSupportDetector` بازنویسی شد؛ کدهای زبان صریح نام فایل (مثل `tinyasr-en-ru-uk-q8_0.gguf` → en, ru, uk) پیش از متادیتای مخزن بررسی می‌شوند، `repoId` دیگر وارد هیوریستیک نام Whisper نمی‌شود و TinyASR هرگز به «چندزبانه» Whisper نمی‌افتد. مدل بدون فارسی تگ «بدون فارسی» می‌گیرد؛ کارت هر فایل در شیت مخزن هم تگ فارسی مخصوص خودش را نشان می‌دهد.
- **پک‌های TinyASR در کاتالوگ** (بخش جدا در تب «پک‌ها»): `TelegramMessenger/TinyASR → models/en-fa.tzf.gz` (۲۸.۷ MiB، دوزبانه)، `models/fa.tzf.gz` (۳۴.۲ MiB، فارسی خالص)، `amx-community/TinyASR-GGUF → tinyasr-en-fa-q4_0.gguf` (۳۷.۱ MiB). پک‌های Whisper قبلی دست‌نخورده‌اند.
- **تست‌ها**: ۱۸۷ تست (۱۳ تست جدید برای تگ فارسی TinyASR/Whisper، مسیریابی فرمت‌ها و ‎.gz`، حل زبان پک‌ها، `GgufProbe` با هدر مصنوعی، گروه‌بندی مخزن TinyASR و کاتالوگ پک‌ها).
- **مجوز**: کتابخانهٔ TinyASR و وزن‌های مدل‌های آن GPL-3.0-or-later (Silero VAD: MIT) هستند؛ وزن‌ها جدا از APK و هنگام دانلود پک از هاگینگ فیس دریافت می‌شوند. توضیح در صفحهٔ «درباره» آمده است.

### تغییرات نسخهٔ ۱.۱.۳ — رفع قطعی نصب روی Android 17 / HyperOS
- حذف کامل اعلان `<service android:name=".KeyboardAccessibilityService">` از `AndroidManifest.xml` — تست‌های جداسازی روی Poco M7 4G (Android 17 / HyperOS) نشان داد همین اعلان باعث خطای سخت «App not installed» می‌شد؛ بدون آن نصب عادی (با هشدار امنیتی sideload) انجام می‌شود.
- حالت پیش‌فرض حباب از «خودکار با کیبورد» (دسترس‌پذیری) به **«همیشه روی صفحه»** (`always` / `FloatingBubbleService`) تغییر کرد؛ تنظیمات ذخیره‌شدهٔ قدیمی با مقدار `auto` به‌صورت خودکار به `always` برمی‌گردند و در `DictationConfig` بومی نیز مقدار `always` است.
- متن بخش «حباب شناور و کیبورد» تنظیمات و مرحلهٔ سوم آنبوردینگ به‌روز شد: حباب شناور همیشه‌روی‌صفحه (دکمهٔ بستن روی حباب + کاشی Quick Settings) حالت فعال است و توضیح داده می‌شود چرا نمایش خودکار با کیبورد (دسترس‌پذیری) در این نسخهٔ sideload غیرفعال است؛ دکمهٔ صدا نیز چون به همان سرویس وابسته بود در این نسخه غیرفعال شد.
- رشتهٔ نسخه در «درباره» به `1.1.3 (build 5)` و `pubspec.yaml` به `1.1.3+5` به‌روز شد. سایر امکانات و رفع‌باگ‌های ۱.۱.۲ بدون تغییر حفظ شدند.

### تغییرات نسخهٔ ۱.۱.۲ — بیلد سازگار همگانی
- `targetSdk = 34` (اندروید ۱۴) با حفظ `compileSdk = 36` و `minSdk = 24` — بدون سخت‌گیری‌های نصب‌کنندهٔ اندروید ۱۵/۱۶ روی همهٔ نسخه‌های اندروید ۷ تا ۱۶.
- `packaging.jniLibs.useLegacyPackaging = true` و `android:extractNativeLibs="true"` — کتابخانه‌های `.so` داخل APK فشرده می‌شوند (حجم APK از ۴۱.۳ به ۱۹.۸ مگابایت رسید) و هنگام نصب روی دیسک استخراج می‌شوند؛ بدون هیچ محدودیت mmap/اندازهٔ صفحه/OEM.
- امضا مستقیماً توسط Gradle با `debug.keystore` قبلی و هر سه طرح v1+v2+v3 (`enableV1Signing/enableV2Signing/enableV3Signing = true`) — بدون zipalign/امضای دستی پس از بیلد.
- همان ۶ فایل `.so` فقط برای `arm64-v8a` و `armeabi-v7a`؛ `resources.arsc` فشرده‌نشده و ۴ بایتی هم‌تراز؛ پرچم‌های ۱۶ کیلوبایتی ELF در `CMakeLists.txt` حفظ شدند.

### تغییرات نسخهٔ ۱.۱.۱
- رفع خطای نصب «App not installed»: بخش‌های `LOAD` کتابخانهٔ بومی `libvoicewhisper.so` با `-Wl,-z,max-page-size=16384 -Wl,-z,common-page-size=16384` به ۱۶ کیلوبایت هم‌تراز شد (`Align 0x4000` در arm64 و arm؛ سازگار با Android 15/16 و `extractNativeLibs=false`).
- حذف `lib/x86_64/libvoicewhisper.so` سرگردان از APK با `packaging.jniLibs.excludes` — اکنون APK فقط `arm64-v8a` و `armeabi-v7a` دارد و هر دو شامل هر سه فایل `libapp.so`، `libflutter.so` و `libvoicewhisper.so` هستند.
- امضای مجدد با هر سه طرح v1 (JAR) + v2 + v3 با همان `debug.keystore` (SHA-256: `6c44ef48…be4e`) و `zipalign -P 16 4` پیش از امضا.
- آیکون جدید تخت آبی/سبز گوگل‌استایل: آیکون‌های legacy و round در همهٔ چگالی‌ها + آیکون adaptive (پس‌زمینهٔ `#FFFFFF` و foreground در ناحیهٔ امن ۶۶٪) + لوگوی داخل اپ در هدر استودیو، هیروی آنبوردینگ و کارت «درباره» تنظیمات.

## تغییرات نسخهٔ ۱.۱.۰ در یک نگاه

| بخش | خلاصه |
|---|---|
| رونویسی فایل | چانک‌بندی ۱۸ ثانیه‌ای با ۰.۵ ثانیه هم‌پوشانی، پیشرفت یکنوای ۰→۱۰۰٪ (بر اساس مدت صدا)، موقعیت mm:ss / mm:ss، ETA، لغو، افزودن متن جزئی با هر چانک (`FileTranscriber`) |
| سرعت | استنتاج افزایشی روی «پنجرهٔ دُمی» (۰.۳۵ ثانیه صوتی جدید، ۰.۴ ثانیه هم‌پوشانی، سقف ۲.۵ ثانیه) به‌جای رونویسی کل بافر؛ حریصانه `best_of=1` و `single_segment` و `no_context` در حالت زنده؛ حذف سکوت با VAD پیش از استنتاج؛ `flash_attn` روی CPU؛ کامپایل `-O3`؛ نخ‌ها = min(۴، هسته‌ها)؛ نشان RTF/سرعت؛ پیشنهاد مدل بر اساس رم/CPU |
| استریمینگ | حالت «استریمینگ» با کلمات موقت خاکستری و تثبیت خودکار با توافق محلی (Local Agreement)، پایان خودکار بخش با VAD و ادامهٔ شنیدن، توقف = تثبیت باقی‌مانده؛ حذف واژه‌های هم‌پوشان با توافق واژه‌ای |
| استودیوی دیکته | ساختار سه‌حالته (ضبط زنده / رونویسی فایل / استریمینگ)، سطح نوشتار چندخطی قابل ویرایش با RTL هوشمند + نمایش خاکستری متن موقت، نوار ابزار (کپی سریع، بریدن، پاک کردن، واگرد/ازنو، اشتراک، خروجی txt/md/srt)، شمارش واژه/نویسه و زمان، پیش‌نویس خودکار، نوار عمل چسبان پایین، چیدمان واکنش‌گرا (افقی/عمودی) |
| مدل‌ها | صف دانلود با کلید `DownloadTask.id` و به‌روزرسانی درجا: دقیقاً **یک کارت برای هر دانلود** (نام، فایل، یک نوار ۰–۱۰۰٪، سرعت/ETA، توقف/ادامه/لغو، ردیف‌های جمع‌شوندهٔ فایل‌ها برای مدل‌های چندفایلی)؛ تگ «فارسی»/«فقط انگلیسی»؛ فیلتر «فارسی‌پشتیبان»؛ بنچمارک خودکار RTF پس از دانلود/انتخاب اول |
| تاریخچه | صفحه‌بندی کران‌دار (۴۰تایی) با توقف در انتها، بدون کلید/آیتم تکراری، وضعیت خالی با تصویر، جست‌وجو/حذف/کپی/اشتراک/خروجی، رفع باگ لیست بی‌نهایت (Spacer داخل Wrap و بارگذاری مکرر) |
| پخش صدا | ذخیرهٔ WAV ضبط‌ها/فایل‌ها (به‌صورت پیش‌فرض روشن) و پخش‌کنندهٔ کوچک کنار هر رونویسی در تاریخچه (MediaPlayer بومی) |
| تنظیمات | بازنشانی به پیش‌فرض برای هر بخش (موتور و صدا، زبان و ظاهر، شبکه/هاگینگ فیس، پس‌پردازش و دیکشنری، حباب) + «بازنشانی همهٔ تنظیمات»؛ مدل‌ها، تاریخچه و دیکشنری دست‌نخورده می‌مانند |
| حباب شناور | حالت فعال در ۱.۱.۳: «همیشه روی صفحه» با `FloatingBubbleService` (کد ۱.۱.۲ آن برای مقایسه در سورس مانده اما در `AndroidManifest.xml` اعلان نمی‌شود)؛ تنظیمات قدیمی `auto` به `always` برمی‌گردند |
| دکمهٔ صدا | در ۱.۱.۲ آزمایشی از طریق `onKeyEvent` سرویس دسترس‌پذیری بود؛ در ۱.۱.۳ چون آن سرویس از مانیفست حذف شد غیرفعال است |
| دیکشنری خودآموز | تشخیص اصلاح کاربر در ویرایش متن (`EditLearner`)، پیشنهاد قاعدهٔ آوایی/عبارتی، افزودن به دیکشنری با «واگرد» و برچسب «یادگرفته» |
| پشتیبان رمزگذاری‌شده | خروجی/بازیابی تنظیمات، تاریخچه، دیکشنری و میان‌برها در فایل `.vab` با AES-256-GCM و PBKDF2-HMAC-SHA256؛ رمز اشتباه رد می‌شود |
| آموزش اول‌بار | آنبوردینگ سه‌مرحله‌ای ساده (انتخاب زبان، دانلود مدل پیشنهادی، فعال‌سازی کیبورد) با «رد کردن» |
| پک‌های جدید فارسی | C1Tech Small/Base (safetensors — با هشدار نیاز به تبدیل به GGML)، Givia Large v3 Turbo GGUF (۵ کوانت آمادهٔ اجرا)، armantee Base فارسی GGML (۷۸ مگابایت، آماده و سبک) |

## معماری

```
lib/
  core/            theme.dart (re-export تم Bento Glass در ui/theme/)، formatting.dart، bidi.dart، draft_store.dart
  cloud/           cloud_models.dart (ارائه‌دهنده‌ها/CloudConfig)، cloud_engine.dart (CloudService + parsers)، cloud_key_store.dart (Keystore/platform+memory)، cloud_fallback.dart (انتخاب آفلاین جایگزین)، smart_text_service.dart (خلاصه/ترجمه)
  editor/          rich_document.dart (مدل سند غنی + JSON)، document_exporter.dart (DOCX OOXML + PDF فارسی با Vazirmatn)
  storage/         models.dart (AppSettings + SettingsSection + StoredTranscriptSegment)، database.dart (اسکیمای v3)، repositories.dart، history_pager.dart، history_search.dart (HistoryQuery + HistoryDateGrouper + فیلتر ستاره)، backup.dart
  audio/           ring_buffer.dart، pcm_accumulator.dart، vad.dart، wav_codec.dart، audio_capture.dart
  inference/       inference_engine.dart، model_format_router.dart، whisper_engine.dart (JNI؛ live/singleSegment/noContext)،
                   tiny_asr_engine.dart + audio_cpp_engine.dart + inference_router.dart (مسیریابی whisper.cpp / TinyASR بومی / audio.cpp)،
                   tiny_asr_language.dart (حل زبان پک‌های تک‌زبانه)، gguf_probe.dart (خواندن هدر GGUF)،
                   streaming_coordinator.dart (StreamingCoordinator + IncrementalStreamCoordinator + SilenceTrimmer)،
                   file_transcriber.dart (FileChunkPlan + FileTranscriber)، device_benchmark.dart، model_advisor.dart، memory_guard.dart
  hf_hub/          hf_api.dart، hf_url_parser.dart، model_grouping.dart، download_manager.dart (اسنپ‌شات + پیشرفت هر فایل)،
                   download_queue.dart (upsert درجا)، persian_support.dart (تشخیص فارسی/چندزبانه/فقط انگلیسی)، curated_packs.dart، proxy_support.dart
  post_processing/ persian_normalizer.dart، custom_dictionary.dart، edit_learner.dart، glossary_packs.dart، voice_commands.dart،
                   filler_removal.dart، snippets.dart، initial_prompt_builder.dart (ساخت پرامپت کامل و فشرده)، post_processing_pipeline.dart، exporters.dart
  system_integration/ platform_bridge.dart (مجوزها، دسترس‌پذیری، پخش صدا، decode، overlay، syncConfig)
  ui/              theme/bento_tokens.dart + bento_theme.dart، app_shell.dart (داک شیشه‌ای شناور)، onboarding_screen.dart، dictation_studio_screen.dart،
                   model_hub_screen.dart، dictionary_screen.dart، history_snippets_screen.dart، settings_screen.dart، providers.dart،
                   widgets/app_widgets.dart (BentoCard و اجزای فشرده)، widgets/waveform_view.dart (WaveformView + MiniWaveformStrip)
assets/            fonts/ (Vazirmatn + Inter)، icons/*.svg (۲۹ آیکون برداری)، illustrations/*.svg (۷ تصویر برداری)
android/app/src/main/
  cpp/             CMakeLists.txt (-O3؛ اهداف voicewhisper + voicetinyasr + voiceaudiocpp، ۱۶KB-align)، whisper_jni.cpp، tinyasr_jni.cpp، audiocpp_jni.cpp، jni_util.h، whisper.cpp v1.9.6،
                   prebuilt/ (include/tinyasr.h + audiocpp.h، libtinyasr.a برای arm64-v8a و armeabi-v7a)، jniLibs/ (libaudiocpp.so برای دو ABI)
  kotlin/com/parsgrand/voiceaccept/
                   MainActivity.kt، WhisperNative.kt، WhisperBridge.kt، TinyAsrNative.kt (TinyAsrPaths + EngineLanguage)، TinyAsrBridge.kt، AudioCppNative.kt، AudioCppBridge.kt، RecordingSession.kt (پنجرهٔ دُمی افزایشی برای IME/حباب؛ مسلح به هر سه موتور)،
                   AudioCaptureHandler.kt، AudioFileDecoder.kt، DictationConfig.kt،
                   BubbleOverlay.kt (کارت Bento شیشه‌ای + WaveformStripView + میکروفن گرادیانت + انیمیشن ورود/پالس + کشیدن + پیش‌نمایش زنده)، WaveformStripView.kt،
                   FloatingBubbleService.kt (حباب همیشه روی صفحه + FGS)، KeyboardAccessibilityService.kt (کد ۱.۱.۲؛ در ۱.۱.۳ از مانیفست حذف شده),
                   VoiceImeService.kt (پنل Bento روشن/تیره)، DictationTileService.kt، SystemBridge.kt (پخش صدا، pickFile)
  res/xml/accessibility_service_config.xml  (پیکربندی کد ۱.۱.۲؛ در ۱.۱.۳ به آن ارجاع داده نمی‌شود)
assets/models/     silero_vad.onnx (VAD مورد نیاز TinyASR بومی؛ MIT، از TelegramMessenger/TinyASR)
tool/native-build/ build_tinyasr.sh، build_audiocpp.sh (دستورهای بازتولید کتابخانه‌های بومی) + متن مجوزها
test/              ۲۰۹ تست: تست‌های قبلی + history_search_test (HistoryQuery/LIKE/نرمال‌سازی/ایندکس v2/گروه‌بندی تاریخ) + bento_smoke_test (توکن‌های تم، داک شناور، جست‌وجوی تاریخچه، دیکشنری، پیش‌نمایش پوسته، استودیو، چیدمان ۳۶۰dp)
                   + model_routing_test (مسیریابی فرمت/‎.tzf.gz/‎.gz/GGUF، GgufProbe، حل زبان TinyASR، کاتالوگ و گروه‌بندی TinyASR)
                   + persian_support_test گسترش‌یافته (رفع تگ فارسی اشتباه TinyASR en-ru-uk)
```

## خط لولهٔ زنده (نسخهٔ ۱.۱)

1. `AudioCaptureService` از `AudioRecord` اندروید (۱۶ کیلوهرتز، مونو، PCM16، منبع `VOICE_RECOGNITION`) هر ۵۰ میلی‌ثانیه `Float32List` + RMS می‌گیرد.
2. `IncrementalStreamCoordinator` بافر بخش گفتار را نگه می‌دارد و `EnergyVad` شروع/پایان گفتار را تشخیص می‌دهد.
3. هر `streamingStepMs` (پیش‌فرض ۹۰۰ms) فقط پنجرهٔ دُمی جدید (از `lastEnd − overlap` تا انتها، سقف ۲.۵ ثانیه) با `SilenceTrimmer` از سکوت پاک‌سازی و با `EngineConfig(live: true)` → `WhisperEngine` → JNI (`single_segment=true`، `no_context=true`، `best_of=1`، `temperature=0`) روی نخ کاری Kotlin (خارج از UI isolate) اجرا می‌شود.
4. فرضیه با «توافق واژه‌ای» روی هم‌پوشانی در مختصات جریان هم‌تراز می‌شود؛ واژه‌های مورد توافق `agreementCount` فرضیهٔ آخر تثبیت (متن پررنگ) و دنبالهٔ آن موقت (خاکستری) می‌ماند.
5. پایان گفتار (VAD) در حالت «استریمینگ» بخش فعلی را با پرامپت کامل نهایی، در متن تثبیت‌شده اضافه و شنیدن را ادامه می‌دهد؛ در حالت «ضبط زنده» با تنظیم «پایان خودکار با سکوت» ضبط تمام می‌شود. توقف، باقی‌مانده را نهایی می‌کند.
6. مسیر بومی IME/حباب/دکمهٔ صدا (`RecordingSession`) هم همین پنجرهٔ دُمی افزایشی (~۰.۷ ثانیه) را با حذف واژه‌های هم‌پوشان به‌صورت متن موقت (`setComposingText` / پیش‌نمایش حباب) می‌فرستد و در پایان بخش، کل صدا را برای متن نهایی رونویسی می‌کند.

## موتور بومی whisper.cpp

- سورس v1.9.6 در `android/app/src/main/cpp/whisper.cpp` (ggml CPU، NEON برای arm64/armv7)، با `-O3` در بیلد Release/RelWithDebInfo.
- `whisper_jni.cpp`: `nativeInit(modelPath, threads)` (با `flash_attn = true`)، `nativeFree`، `nativeTranscribe`، `nativeTranscribeJson(..., singleSegment, noContext)`، `nativeSystemInfo`.
- کتابخانه‌ها در APK: `lib/arm64-v8a/libvoicewhisper.so` (~۱.۷MB) و `lib/armeabi-v7a/libvoicewhisper.so` (~۱.۲MB)، strip شده.
- مدل‌ها از `/sdcard/Android/data/com.parsgrand.voiceaccept/files/models/<repo>/<bundle>/...` بارگذاری می‌شوند (GGML/GGUF). یک `whisper_context` بارگذاری‌شده بین همهٔ بخش‌های یک نشست دوباره استفاده می‌شود.

## یکپارچگی سیستمی اندروید

| قابلیت | پیاده‌سازی |
|---|---|
| کیبورد صوتی در هر اپ | `VoiceImeService`: دکمهٔ میکروفن، متن موقت افزایشی با `setComposingText`، درج نهایی با `commitText`، زبان FA/EN، فاصله/بک‌اسپیس/اینتر |
| حباب شناور | `BubbleOverlay` + `FloatingBubbleService` (FGS، `SYSTEM_ALERT_WINDOW`، حالت «همیشه روی صفحه»): انیمیشن ورود scale/fade، پالس آرام هنگام شنیدن، کشیدن نرم، ضربه برای شروع/توقف، پیش‌نمایش متن، کپی خودکار، دکمهٔ بستن |
| حباب خودکار با کیبورد | در ۱.۱.۳ غیرفعال (اعلان `KeyboardAccessibilityService` از مانیفست حذف شد تا نصب روی Android 17 / HyperOS مسدود نشود) |
| دکمهٔ صدا | در ۱.۱.۳ غیرفعال (وابسته به سرویس دسترس‌پذیری حذف‌شده) |
| کاشی Quick Settings | `DictationTileService`: روشن/خاموش کردن حباب |
| مجوزها و راه‌اندازی | صفحهٔ «راه‌اندازی اندروید» در تنظیمات: میکروفن، اعلان، overlay، فعال/انتخاب IME، معافیت باتری + دکمه‌های مستقیم تنظیمات |
| پخش صدا | `SystemBridge.audioPlay/audioStop` با `MediaPlayer` + `MiniAudioPlayer` در تاریخچه |
| انتخاب فایل و رمزگشایی صدا | SystemBridge + `AudioFileDecoder` (MediaExtractor/MediaCodec برای mp3/m4a/ogg/mp4/wav + fallback WAV خالص در Kotlin) |

## پک‌های پیشنهادی (فایل‌های واقعی تأییدشده در HF API — ۲۰۲۶-۱۲-۲۶)

- `givia/whisper-large-v3-turbo-persian-gguf` — GGUF آمادهٔ اجرا: Q4_K_M 511MB، Q5_K_M 591MB، Q6_K 661MB، Q8_0 845MB، F16 1561MB — «مناسب فارسی» «پیشنهادی»
- `ggerganov/whisper.cpp` — `ggml-small-q5_1.bin` ~181MB (چندزبانه، پذیرش فارسی)، `ggml-base-q5_1.bin` ~57MB، `ggml-base.en-q5_1.bin` ~57MB (فقط انگلیسی)، `ggml-tiny-q5_1.bin` ~31MB
- `armantee/whisper-base-persian-ggml` — `ggml-base-persian-q8_0.bin` 78MB — «مناسب فارسی» «آماده و سبک»
- `C1Tech/whisper_small_persian` — `model.safetensors` 922MB — safetensors؛ برای اجرا نیاز به تبدیل به GGML (q5_1 ≈ ۱۹۰MB) — «مناسب فارسی» «پیشنهادی» «نیاز به تبدیل»
- `C1Tech/whisper_base_persian` — `model.safetensors` 277MB — safetensors؛ برای اجرا نیاز به تبدیل به GGML (q5_1 ≈ ۶۰–۷۰MB)
- `givia/whisper-large-v3-turbo-persian` — `ggml-persian-v3-turbo.bin` ~1549MB — «مناسب فارسی»

هیچ‌کدام خودکار دانلود نمی‌شوند؛ فقط فهرست می‌شوند و دانلود با انتخاب کاربر شروع می‌شود.

## بیلد

```bash
./build-apk.sh
# یا دستی:
export PATH=/workspace/flutter/bin:/workspace/android-build/jdk/bin:$PATH
export JAVA_HOME=/workspace/android-build/jdk
export ANDROID_HOME=/workspace/android-build/sdk ANDROID_SDK_ROOT=/workspace/android-build/sdk
export GRADLE_USER_HOME=/workspace/android-build/gradle-home
export TMPDIR=/workspace/tmp/flutter_tmp
cd /workspace/projects/voiceaccept
flutter build apk --release --target-platform android-arm64,android-arm
BT=/workspace/android-build/sdk/build-tools/36.0.0
cp build/app/outputs/flutter-apk/app-release.apk /workspace/downloads/VoiceAccept-v1.3.0-release.apk
$BT/apksigner verify --min-sdk-version 21 --print-certs --verbose /workspace/downloads/VoiceAccept-v1.3.0-release.apk
$BT/zipalign -c -v 4 /workspace/downloads/VoiceAccept-v1.3.0-release.apk
```

- `android/gradle.properties` برای این محیط ۴ گیگابایتی روی `-Xmx1280m`، `MaxMetaspaceSize=320m`، `workers.max=2` و `kotlin.daemon.jvmargs=-Xmx384m` تنظیم شده است (در بیلد ۱.۳.۰ از `-Xmx1536m` به `1280m` کم شد تا JVM در حین R8/کامپایل کاتلین با کمبود حافظهٔ بومی روبرو نشود؛ `-Xmx2048m` هم پیش‌تر باعث OOM می‌شد).
- کامپایل بومی با `-O3` روی این محیط ممکن است یک بار به سقف زمان/رمز نیاز داشته باشد؛ بیلد افزایشی است و اجرای دوباره از همان‌جا ادامه می‌دهد.
- APK با کلید دیباگ قالب Flutter امضا می‌شود؛ برای انتشار در Play باید کلید release خودتان را تنظیم کنید.
