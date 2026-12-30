<div dir="rtl">

# VoiceAccept <span dir="ltr">v2.2.1 (build 21)</span> — رفع ننوشتن واژه‌های انگلیسی، کارت جفت دوزبانهٔ هوشمند، صفحهٔ اول تمیزتر و اعلان‌های خوانا

این نسخه مشکل «کلمات انگلیسی در حالت دوزبانهٔ هوشمند نوشته نمی‌شوند» را در ریشه برطرف می‌کند، یک کارت اختصاصی برای دانلود و فعال‌سازی هم‌زمان جفت <span dir="ltr">`fa.tzf` + `en-ru-uk.tzf`</span> به بالای مرکز مدل اضافه می‌کند، چیپ «لومبالو دوزبانه» و دکمهٔ اشتراک‌گذاری را از نوار/صفحهٔ اول برمی‌دارد و کنتراست اعلان‌ها را (متن تیره روی زمینهٔ روشن) درست می‌کند.

## ✨ تغییرات

### ۱) رفع ریشه‌ای «واژه‌های انگلیسی نوشته نمی‌شوند»
- **علت واقعی:** پک <span dir="ltr">`fa.tzf`</span> در دیکود فارسی، بخش‌های انگلیسیِ داخل گفتار فارسی را خالی می‌گذارد (حفرهٔ زمانی) و واژه‌های انگلیسی فقط از راه «گوش دوم» خط لولهٔ دوزبانهٔ هوشمند برمی‌گردند. اگر خط لوله غیرفعال می‌ماند (مدل فعال نشده یا حالت Lombalo روشن مانده) یا «گوش دوم» روی یک حفرهٔ کوتاه خروجی خالی می‌داد، واژهٔ انگلیسی حتی با نصب هر دو پک گم می‌شد.
- **پر کردن حفره‌ها مقاوم‌تر شد (`fillHoles` / `secondEar`):**
  - اگر پک همراه انگلیسی (<span dir="ltr">`en-ru-uk.tzf`</span>) روی حفره خروجی هم‌خط ندهد، همان حفره با برش کمی کوتاه‌تر (<span dir="ltr">0.12s</span> کمتر) دوباره با پک همراه امتحان می‌شود.
  - اگر باز هم خالی بود، خودِ قاضی خط <span dir="ltr">`fa.tzf`</span> حفره را می‌خواند و فقط واژه‌های لاتین آن (با سقف تعداد بر اساس مدت گفتار) نگه داشته می‌شود.
  - **بدون نصب `en-ru-uk.tzf` هم** واژه‌های انگلیسیِ داخل جملهٔ فارسی با خود `fa.tzf` پر می‌شوند (پیش از این در نبود پک همراه، secondEar کلاً اجرا نمی‌شد).
- **هم‌راستایی با پاس دقیق Dictagram:** دیکودهای کامل خط لولهٔ هوشمند با حداقل ۴ پرتو (<span dir="ltr">`DEFAULT_BEAM=4`</span>) اجرا می‌شوند؛ wrapperهای JNI و C دسکتاپ مقدار <span dir="ltr">`beam<=0`</span> را به پیش‌فرض ۴ تبدیل می‌کنند و پیش از `finish` ۰٫۴ ثانیه سکوت انتهایی می‌فرستند تا آخرین واژه بریده نشود.
- **اتصال tinylid به دسکتاپ:** توابع <span dir="ltr">`va_tinylid_init` / `va_tinylid_free` / `va_tinylid_detect` / `va_tinylid_speech_ms`</span> به wrapper دسکتاپ (`voicetinyasr_capi.cpp`) اضافه شد و موتور FFI دسکتاپ در صورت وجود نمادها و <span dir="ltr">`tinylid.bin</span>` از تشخیص زبان و VAD سیلیرو استفاده می‌کند؛ نبودشان همان مسیر قبلی (نسبت خط قاضی + VAD انرژی‌محور) را فعال می‌کند.
- **رفع دسترس‌پذیری حالت Lombalo:** انتخاب هر مدل غیرلومبالو (از جمله `fa.tzf`) حالت لومبالوی روشن را خودکار خاموش و تنظیمات زبان/beam/context قبلی را بازمی‌گرداند؛ پرچم کهنهٔ Lombalo دیگر `smartMixed` را غیرفعال نمی‌کند و کارت تنظیمات دوزبانهٔ هوشمند هم وضعیت را درست نشان می‌دهد.

### ۲) کارت اختصاصی «جفت دوزبانهٔ هوشمند» در بالای مرکز مدل
- در **مرکز مدل ← تب «پک‌ها»**، بالاتر از همهٔ کارت‌ها، کارت برجستهٔ **«جفت دوزبانهٔ هوشمند: ‎fa.tzf + ‎en-ru-uk.tzf»** اضافه شد:
  - هر دو پک کنار هم (در عرض کمتر از ۵۲۰ پیکسل زیر هم) با نقش و حجم و وضعیت نصب/دریافت هر کدام: `fa.tzf` (قاضی خط — ۳۴٫۲ مگابایت) و `en-ru-uk.tzf` (گوش دوم انگلیسی — ۳۱٫۹ مگابایت).
  - **«دانلود هر دو با هم (~۶۶ مگابایت)»:** فقط پک(های) نصب‌نشده را از مخزن رسمی `TelegramMessenger/TinyASR` دانلود می‌کند؛ پس از پایان دانلود هر دو، جفت **خودکار فعال می‌شود**. هر پک دکمهٔ «دریافت» جدا هم دارد.
  - **«فعال‌سازی با هم (‎fa.tzf + ‎en-ru-uk)»:** مدل `fa.tzf` را انتخاب، `smartMixedEnabled` را روشن، حالت Lombalo را خاموش و حالت زبان را روی «خودکار (ترکیبی)» تنظیم می‌کند و مسیر گوش دوم را به `en-ru-uk.tzf` می‌رساند.
  - وقتی `fa.tzf` انتخاب و `smartMixedEnabled` روشن باشد و همراه نصب باشد، نشان **«هر دو فعال»** نمایش داده می‌شود.

### ۳) صفحهٔ اول تمیزتر
- چیپ **«لومبالو دوزبانه»** و بنر فعال‌بودنش از صفحهٔ اول حذف شد؛ مدل Lombalo مثل بقیهٔ مدل‌ها از مرکز مدل قابل انتخاب است و هستهٔ حالت Lombalo (ذخیره/بازیابی تنظیمات تست‌شده) دست‌نخورده مانده است.
- دکمهٔ **اشتراک‌گذاری** از نوار بالای صفحهٔ اول برداشته شد؛ اشتراک‌گذاری همچنان از منوی متن/ابزارها در دسترس است. دکمه‌های واگرد و ازنو سر جای خود هستند.

### ۴) رفع کنتراست اعلان‌ها (سفید روی سفید)
- در تم تیرهٔ پیش‌فرض، `snackBarTheme.contentTextStyle` رنگ صریح نداشت و متن سفیدِ محیط روی زمینهٔ روشن پیش‌فرض مادیال دیده نمی‌شد. اکنون:
  - **تم تیره:** زمینهٔ روشن `#F1F5F9` با متن سرمه‌ای/مشکی `#0F172A` و رنگ اکشن `#1D4ED8`.
  - **تم روشن:** زمینهٔ تیره `#0F172A` با متن روشن `#F8FAFC` و رنگ اکشن `#7DD3FC`.
  - اعلان‌های خطا (`showAppSnack(..., error: true)`) جفت صریح `error / onError` می‌گیرند.

### ۵) نسخه و مستندات
- نسخه به <span dir="ltr">**2.2.1+21**</span> رسید (<span dir="ltr">`pubspec.yaml`</span>، <span dir="ltr">`app_version.dart`</span>، <span dir="ltr">`Runner.rc`</span>، <span dir="ltr">`voiceaccept.iss`</span>، <span dir="ltr">`build-apk.sh`</span>، متن «درباره»).
- ریلیزهای قبلی (<span dir="ltr">v2.2.0</span>، <span dir="ltr">v2.1.1</span>، <span dir="ltr">v2.1.0</span>، <span dir="ltr">v2.0.3</span>) دست‌نخورده باقی مانده‌اند.

## 📦 فایل‌های نسخهٔ <span dir="ltr">v2.2.1</span>

| فایل | پلتفرم | حجم | SHA-256 |
|---|---|---|---|
| `VoiceAccept-v2.2.1-release.apk` | Android (arm64-v8a + armeabi-v7a) | ۳۳٫۴۴ مگابایت (33,439,854 بایت) | `ad314f7a1ec9614e09978e4a2de1d5c7a3d76e2b9fc6d91c9fd47d87ba5a73d6` |
| `VoiceAccept-v2.2.1-windows-x64-Setup.exe` | Windows 10+ x64 | ۲۱٫۵۶ مگابایت (21,556,022 بایت) | `bdb2accb7f19fdbbcbf111c8b32874796206316ee35ceef4b1f0952b843e13dc` |
| `VoiceAccept-v2.2.1-windows-x64.zip` | Windows 10+ x64 | ۲۵٫۷۷ مگابایت (25,767,818 بایت) | `348e5737272a861bf35a06705b0834b1ddb14bab5e4064348c1e1cdd02c78ff2` |
| `VoiceAccept-v2.2.1-linux-x64.tar.gz` | Linux x64 | ۲۳٫۵۵ مگابایت (23,554,903 بایت) | `644dccc1699de37a08f1baa9a25379a7532db68f3360b9c46ee4880baf5eb182` |
| `SHA256SUMS.txt` | — | ۴۰۷ بایت | `aed2634bf74675a9eb11a0bd22cb99d05475da483d2ec379604b3a65c84f7551` |

- APK: `minSdk 24` · `targetSdk 34` · `compileSdk 36` · `extractNativeLibs=true` · امضای `v1+v2+v3` با همان کلید (`6c44ef48…be4e`) · بدون سرویس Accessibility.
- بسته‌های دسکتاپ کم‌حجم‌اند (بدون `ffmpeg`، x86-64 بدون AVX/AVX2)؛ `Setup.exe` نصب‌کنندهٔ per-user بدون Admin/UAC است.

## ✅ تأییدها

- `flutter analyze --no-fatal-infos`: بدون خطا و هشدار (۳۰ info سبک از قبل موجود).
- `flutter test`: همهٔ **۶۱۹** تست سبز، شامل ۳۱ تست خط لولهٔ `mixed_asr_pipeline` و ۱۵ تست جدید `v221_features_test` (نسخه، `accurateBeam=4`، تبدیل `beam<=0` به ۴ و سکوت ۰٫۴ ثانیه در JNI/C، اتصال tinylid دسکتاپ، تلاش دوبارهٔ برش کوتاه‌تر و fallback قاضی در `fillHoles`، پر شدن حفره‌ها بدون پک همراه، حذف چیپ Lombalo و دکمهٔ اشتراک از صفحهٔ اول، کنتراست SnackBar در تم تیره/روشن، کارت جفت در مرکز مدل با دانلود یک‌ضربه‌ای، نشان «هر دو فعال» و «فعال‌سازی با هم»).
- APK واقعی `2.2.1+21` ساخته و بررسی شد: `versionCode=21`، `versionName=2.2.1`، امضای یکسان `6c44ef48…be4e`، وجود نماد `Java_…_nativeLidSpeechMs` در هر دو ABI و نبود Accessibility در مانیفست.
- بیلدهای ویندوز و لینوکس در GitHub Actions (گردش‌کار Build Desktop v4، اجرای موفق `52641666549`؛ جاب‌های Linux و Windows و SHA256SUMS سبز) ساخته شدند؛ هر پنج فایل با HTTP 200 دانلود و SHA-256 آن‌ها با `SHA256SUMS.txt` و digest ریلیز تطبیق کامل داشت. بستهٔ لینوکس و ZIP ویندوز بدون `ffmpeg` هستند و هر دو شامل `voicetinyasr` و `data/flutter_assets/assets/models/tinylid.bin` + `silero_vad.onnx`؛ `data/app.so` هر دو بسته شامل خط لولهٔ `MixedAsrPipeline` و کارت جفت `smart-mixed-pair-card` است؛ `libvoicetinyasr.so` لینوکس با `tinylid.bin` واقعی تست شد: `va_tinylid_init`، `va_tinylid_detect` (fa 0.979 روی کلیپ فارسی و en 0.933 روی کلیپ انگلیسی)، `va_tinylid_speech_ms` (11456ms/7856ms) و دیکود `fa.tzf` با `beam=0 → 4` و سکوت انتهایی پاسخ درست دادند؛ `voicetinyasr.dll` ویندوز نیز نمادهای `va_tinylid_*` را صادر می‌کند.
- اجرای واقعی روی دستگاه ویندوز/اندروید در این محیط (لینوکس بدون سر و بدون دستگاه) انجام نشد؛ ساخت، بررسی محتوای باینری، تست‌های واحد/ویجت، اعتبارسنجی خروجی موتور TinyASR روی میزبان (مدل‌های واقعی `fa.tzf` + `en-ru-uk.tzf`) و SHA-256 تأیید شد.

</div>

---

VoiceAccept v2.2.1 (build 21) fixes English words being dropped in the Smart Mixed Persian + English mode: robust second-ear hole filling now retries a slightly trimmed slice, falls back to the `fa.tzf` judge to recover Latin words even without the `en-ru-uk.tzf` companion, accurate passes use 4 beams with 0.4 s trailing silence like Dictagram, and the desktop engine gains optional `tinylid` bindings (`va_tinylid_init/detect/speech_ms`). A dedicated highlighted **Smart Mixed pair card** at the top of Model Hub shows `fa.tzf` (judge) and `en-ru-uk.tzf` (English second ear) together, downloads whichever is missing in one tap and activates both in one tap (selects `fa.tzf`, enables Smart Mixed, turns Lombalo off, sets the auto mixed language mode; auto-activates after both downloads finish) with a «هر دو فعال» badge. The Lombalo chip/banner and the share button were removed from the home screen (sharing stays available in the text menu), selecting any non-Lombalo model now turns a stale Lombalo mode off, and SnackBar contrast is fixed (dark mode: light `#F1F5F9` surface with near-black `#0F172A` text; light mode: dark `#0F172A` surface with light `#F8FAFC` text; errors use the `error/onError` pair). Previous releases (v2.2.0, v2.1.1, v2.1.0, v2.0.3) remain available.
