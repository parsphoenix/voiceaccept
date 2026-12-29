<div dir="rtl">

# VoiceAccept <span dir="ltr">v2.1.1 (build 19)</span> — حالت دوزبانهٔ Lombalo، واژه‌نامهٔ فایلی، مقاوم‌سازی میکروفن و دانلودر ویندوز

این نسخه چند اصلاح مهم پایداری و دو قابلیت کاربردی را روی هر سه پلتفرم (Android، Windows 10+ x64 و Linux x64) اضافه می‌کند.

## ✨ تغییرات

### ۱) حالت دوزبانهٔ Lombalo (تک‌کلید در صفحهٔ اول)
- چیپ **«لومبالو دوزبانه»** در صفحهٔ اول: با فعال‌سازی، تنظیمات تست‌شده به‌صورت خودکار اعمال می‌شوند:
  - مدل `lombalo/persian-lombalo` (`en-fa.tzf`) روی موتور `tinyasr`
  - زبان `fa` (بدون `en` و بدون سوییچ خودکار `tinylid`)
  - `beam = 4`
  - `context score = 5.0` با سقف ایمن `≤ 7.0`
- ارسال اصطلاحات انگلیسی فعال (از پک‌ها و منابع روشن واژه‌نامه، یا فهرست داخلی اصطلاحات رایج) به `tinyasr_file_set_context` و `tinyasr_session_set_context` در هر سه مسیر: JNI اندروید، FFI دسکتاپ و Dart.
- وضعیت قبلی (مدل انتخابی، زبان، `beam`، `tinylid` و `context score`) در snapshot ذخیره می‌شود و با خاموش‌کردن چیپ دقیقاً بازگردانی می‌شود (حتی پس از راه‌اندازی مجدد برنامه).
- اگر مدل Lombalo نصب نباشد، پیام روشن با دکمهٔ رفتن به تب «مدل‌ها» نمایش داده می‌شود.

### ۲) مدیریت فایلی واژه‌نامه و پشتیبانی از `‎.txt`
- ایمپورت فایل‌های `.txt`، `.csv`، `.tsv` و `.json` در یک تراکنش SQLite (ایمپورت ده‌ها هزار قاعده در چند ثانیه).
- جدول `dictionary_sources` (اسکیمای SQLite نسخهٔ ۶) با مهاجرت بدون از دست رفتن قواعد دستی؛ هر فایل یک کارت با نام، تعداد قاعده، حجم، کلید خاموش/روشن و دکمهٔ حذف دارد.
- قواعد بی‌اثر (مثل `x => x`) و تکراری‌ها هنگام ایمپورت حذف می‌شوند.
- matcher درختی سریع جای ساختن RegExp برای هر قاعده؛ خاموش‌کردن یک فایل، قواعد آن را بی‌درنگ از تطبیق متن و context bias خارج می‌کند.
- قواعد تکی دستی در بخش جمع‌شوندهٔ «قواعد دستی» نگه داشته می‌شوند تا صفحه هرگز با هزاران ردیف پر نشود.

### ۳) اصلاح اندازهٔ پنجرهٔ ویندوز
- اندازه‌گیری ابعاد واقعی بیرونی پنجره (شامل نوار عنوان و قاب) با `GetWindowRect` و قراردادن آن داخل ناحیهٔ کاری نمایشگر (`rcWork`) با حاشیهٔ امن و وسط‌چین‌سازی؛ پنجره دیگر زیر نوار وظیفه (Taskbar) نمی‌رود.
- محدودسازی بیشینه‌سازی و کمینهٔ اندازه به ناحیهٔ کاری در `WM_GETMINMAXINFO` و اصلاح ناحیه هنگام `WM_DPICHANGED`.
- ثبت ابعاد واقعی، ناحیهٔ کاری و نتیجه در `startup.log`.

### ۴) رفع خطای ضبط زندهٔ میکروفن در ویندوز
- جایگزینی `CALLBACK_FUNCTION` با **ترد اختصاصی + `CALLBACK_EVENT`**؛ هیچ فراخوانی `waveIn*` یا قفل سنگین داخل callback انجام نمی‌شود.
- لاگ تشخیصی تعداد دستگاه‌ها، نام میکروفن‌ها و کد `MMRESULT` هر تلاش در `startup.log`.
- بازگشت خودکار به میکروفن پیش‌فرض (`WAVE_MAPPER`) اگر دستگاه انتخاب‌شده در دسترس نباشد، و پیام خطای دقیق و فارسی (نبود میکروفن، اشغال‌بودن یا بسته‌بودن دسترسی) به‌جای خطای گمراه‌کنندهٔ `ffmpeg`.

### ۵) مقاوم‌سازی دانلودر مدل
- دنبال‌کردن ریدایرکت‌های CDN (تا ۸ پرش)، timeout اتصال/پاسخ و کشف توقف انتقال (idle timeout).
- تلاش مجدد خودکار با backoff روی خطاهای موقت شبکه، HTTP 5xx/408/429، قطع زودرس و خطای یکپارچگی.
- از سرگیری `Range` از فایل `.part`؛ اگر سرور `200` برگرداند، فایل `.part` پاک و دانلود از صفر شروع می‌شود.
- بستن کامل `IOSink` پیش از `rename` و حذف فایل مقصد پیش از جابه‌جایی (سازگار با ویندوز) و حذف فایل ناقص در خطای SHA-256.
- pause/resume/cancel بدون race با اجرای قبلی و پاک‌سازی کامل پوشه در لغو.

### ۶) به‌روزرسانی خودکار پیش‌فرض خاموش و صفحهٔ اول تمیزتر
- گزینه‌های «بررسی خودکار به‌روزرسانی در شروع» و «به‌روزرسانی خودکار» به‌صورت پیش‌فرض خاموش‌اند؛ بررسی دستی در تنظیمات همچنان کار می‌کند.
- دکمهٔ «شروع ضبط/استریم» و تایمر پایین صفحهٔ اول حذف شدند؛ دکمهٔ اصلی میکروفن استودیو بدون تغییر است.

## 📦 فایل‌های نسخهٔ <span dir="ltr">v2.1.1</span>

| فایل | پلتفرم | حجم | نکته |
|---|---|---|---|
| `VoiceAccept-v2.1.1-release.apk` | Android (arm64-v8a + armeabi-v7a) | ۳۱٫۸۳ مگابایت (33,379,355 بایت) | minSdk 24 · targetSdk 34 · compileSdk 36 · امضای v1+v2+v3 |
| `VoiceAccept-v2.1.1-windows-x64-Setup.exe` | Windows 10+ x64 | — | نصب‌کنندهٔ per-user (Inno Setup، بدون Admin/UAC) |
| `VoiceAccept-v2.1.1-windows-x64.zip` | Windows 10+ x64 | — | نسخهٔ پرتابل کم‌حجم (بدون `ffmpeg`) |
| `VoiceAccept-v2.1.1-linux-x64.tar.gz` | Linux x64 | — | بستهٔ کم‌حجم (بدون `ffmpeg`) |
| `SHA256SUMS.txt` | — | — | هش SHA-256 هر چهار فایل |

- APK: SHA-256 `1b9e86047f4704efcfe01ad876133deb0b935bd63856f95e8d9db9066052a98f`
- قطعیت اندازه و هش فایل‌های دسکتاپ در `SHA256SUMS.txt` همین ریلیز آمده است.

## ✅ تأییدها

- `flutter analyze --no-fatal-infos`: بدون خطا و هشدار.
- `flutter test`: کل تست‌ها سبز، شامل تست‌های جدید `v2.1.1` برای حالت Lombalo، واژه‌نامهٔ فایلی و ایمپورت دسته‌ای، matcher سریع، دانلودر HTTP واقعی، پیش‌فرض‌های به‌روزرسانی، تغییرات ویندوز و نسخه.
- APK واقعی نسخهٔ `2.1.1+19` با همان کلید (`6c44ef48…be4e`)، `versionCode=19`، `extractNativeLibs=true` و بدون ارجاع Accessibility ساخته و بررسی شد.
- بیلدهای ویندوز و لینوکس در GitHub Actions (گردش‌کار Build Desktop v4) ساخته و هر چهار فایل با HTTP 200 و SHA-256 تأیید شدند.

</div>

---

VoiceAccept v2.1.1 (build 19) adds a one-tap Lombalo bilingual mode (model `en-fa.tzf`, `tinyasr`, language `fa`, beam 4, context score 5.0 capped at ≤ 7.0 with English context phrases via `set_context`), file-based dictionary sources (`.txt`/`.csv`/`.tsv`/`.json`) with per-file on/off switches and a fast trie matcher, a Windows window clamped to the monitor work area, event-driven native Windows microphone capture with diagnostics, a hardened resumable model downloader, auto-update disabled by default, and a cleaner first screen. Previous releases (v2.1.0, v2.0.3) remain available.
