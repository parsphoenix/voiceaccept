<div dir="rtl">

# VoiceAccept <span dir="ltr">v2.2.0 (build 20)</span> — دوزبانهٔ هوشمند فارسی + انگلیسی (‎fa.tzf)، پیشنهاد مدل در اول فهرست و تنظیمات تب‌بندی‌شده

این نسخه خط لولهٔ ترکیبی فارسی + انگلیسی به سبک Dictagram را روی پک رسمی <span dir="ltr">`fa.tzf`</span> اضافه می‌کند، آن را به مدل پیشنهادی راه‌اندازی اولیه و صدر فهرست مدل‌ها می‌آورد و صفحهٔ تنظیمات را به پنج تب جمع‌وجور تقسیم می‌کند.

## ✨ تغییرات

### ۱) حالت «دوزبانهٔ هوشمند فارسی + انگلیسی» (‎fa.tzf)
- پک رسمی <span dir="ltr">**`fa.tzf`**</span> از <span dir="ltr">TelegramMessenger/TinyASR</span> (~۳۴٫۲ مگابایت) «قاضی خط» است: فارسی را در خط فارسی و واژه‌های انگلیسی را در خط لاتین می‌نویسد.
- هماهنگ‌کنندهٔ ترکیبی مشترک در Dart (<span dir="ltr">`lib/inference/mixed_asr_pipeline.dart`</span>) بین اندروید، ویندوز و لینوکس:
  - **`latinShare`** — نسبت حروف لاتین به همهٔ حروف برای تشخیص خط.
  - **`judge()`** — ترجیح پک <span dir="ltr">`fa.tzf`</span> بر <span dir="ltr">`en-fa.tzf`</span>.
  - **`choose()`** — انتخاب زبان هر بخش: تشخیص مطمئن <span dir="ltr">`tinylid` ≥ 0.90</span> یا زبان سوم، وگرنه دیکود با قاضی و تصمیم با <span dir="ltr">`latinShare < 0.5`</span>.
  - **`englishAfterAll()`** — بررسی دو‌مدلی برای انگلیسیِ با آکسان فارسی وقتی قاضی و پک همراه انگلیسی نصب‌اند (نسبت حروف <span dir="ltr">≥ 0.7</span> و اختلاف اطمینان <span dir="ltr">≥ −0.3</span> در صورت وجود امتیاز اطمینان).
  - **`readAgain()`** — خواندن دوبارهٔ بخش‌های بیش از ۲٫۵ ثانیه‌ای جاافتاده با تلاش مجدد در <span dir="ltr">+0.4s</span> و <span dir="ltr">+1.0s</span>.
  - **`secondEar()` / `fillHoles()`** — پر کردن شکاف‌های بیش از ۰٫۷ ثانیه‌ای بین واژه‌ها (با ≥ ۳۵۰ میلی‌ثانیه گفتار VAD) با مدل زبان همراه، فقط برای واژه‌های هم‌خط با زبان همراه.
  - **`movedOn()` + `turn()`** — تشخیص تغییر زبان در میان یک جمله در کم‌صداترین نقطهٔ صدا وقتی مدل فعال کم‌نویس می‌شود.
- **پک همراه انگلیسی <span dir="ltr">`en-ru-uk.tzf`</span>** (~۳۱٫۹ مگابایت) اختیاری و پیشنهادی: «گوش دوم» انگلیسی برای دقت بیشتر جمله‌های انگلیسی، پر کردن شکاف‌ها و تشخیص آکسان فارسی داخل انگلیسی. اگر نصب نباشد، <span dir="ltr">`fa.tzf`</span> همچنان کار می‌کند و در صورت وجود <span dir="ltr">`en-fa.tzf`</span> به آن برمی‌گردد.
- **اندروید:** پل JNI یک تابع جدید <span dir="ltr">`nativeLidSpeechMs`</span> (بر پایهٔ <span dir="ltr">`tinylid_speech`</span>) دارد که میلی‌ثانیهٔ گفتار VAD را برمی‌گرداند؛ موتور Android <span dir="ltr">`TinyAsrEngine`</span> پک همراه را با `<span dir="ltr">init</span>` دوم بارگذاری می‌کند و برای حالت دوزبانهٔ هوشمند از خط لوله استفاده می‌کند. بدون tinylid، VAD انرژی‌محور مشترک جایگزین می‌شود.
- **دسکتاپ:** موتور FFI تینِی‌ای‌اس‌آر (<span dir="ltr">`DesktopTinyAsrFfiEngine`</span>) همان خط لوله را با پک همراه و VAD انرژی‌محور اجرا می‌کند (کتابخانهٔ دسکتاپ این نسخه اتصال tinylid ندارد، پس تصمیم زبان با نسبت خط خود قاضی گرفته می‌شود).
- **کلید تنظیمات:** <span dir="ltr">`smartMixedEnabled`</span> (پیش‌فرض روشن) در تب «مدل و موتور» با کارت اختصاصی و وضعیت «پک قاضی / پک همراه / فعال بودن».
- **حالت Lombalo دست‌نخورده می‌ماند** و کاربران می‌توانند هر کدام را انتخاب کنند؛ حالت هوشمند فقط با پک <span dir="ltr">`fa.tzf`</span> و وقتی لومبالو خاموش است فعال می‌شود.
- **نکتهٔ فنی:** کتابخانهٔ <span dir="ltr">TinyASR</span> نسخهٔ فعلی C API امتیاز اطمینان (`confidence`) را در معرض قرار نمی‌دهد؛ فیلد اطمینان در Dart اختیاری است و در نبودش شرط اختلاف اطمینانِ <span dir="ltr">`englishAfterAll`</span> رد می‌شود و فقط شرط نسبت حروف اعمال می‌شود.

### ۲) مدل پیشنهادی در راه‌اندازی اولیه
- گام ۲ راه‌اندازی اولیه حالا پک **«فارسی + انگلیسی ترکیبی» (‎fa.tzf)** را به‌عنوان دانلود و استفادهٔ پیش‌فرض پیشنهاد می‌دهد، دکمهٔ اصلی «دریافت مدل پیشنهادی (‎fa.tzf)» است و دکمهٔ اختیاری «دریافت پک همراه انگلیسی ‎en-ru-uk» کنار آن قرار دارد.

### ۳) مرکز مدل: ‎fa.tzf در صدر فهرست
- پک <span dir="ltr">`tinyasr-fa-tzf`</span> («TinyASR فارسی + انگلیسی ترکیبی — پیشنهادی») با نشان «پیشنهاد ویژه» و برچسب‌های «پیشنهادی» و «دوزبانهٔ هوشمند» **اولین پک کل فهرست** است و پک <span dir="ltr">`tinyasr-en-ru-uk-tzf`</span> بلافاصله زیر آن قرار گرفته است.
- توضیح پک قبلی «فارسی خالص» اصلاح شد؛ پک‌های <span dir="ltr">`en-fa.tzf.gz`</span>، لومبالو و GGUF سر جای خود می‌مانند.

### ۴) تنظیمات جمع‌وجور با پنج تب
- صفحهٔ تنظیمات به پنج تب مرتب تقسیم شد: **عمومی** (زبان و ظاهر + پس‌پردازش)، **مدل و موتور** (دوزبانهٔ هوشمند + موتور و صدا + شبکه)، **دستگاه و حباب** (راه‌اندازی اندروید/دسکتاپ، حباب و کیبورد، پلتفرم‌ها)، **حریم خصوصی** (تاریخچه/صدا، حریم خصوصی، پشتیبان‌گیری) و **درباره** (به‌روزرسانی، درباره، بازنشانی همه).
- نوار تب به‌صورت کپسول‌های جمع‌وجور با `Wrap` ساخته شده تا هم روی گوشی باریک و هم پنجرهٔ کوچک دسکتاپ بدون سرریز جا شود.
- هیچ کلید تنظیمات، کلید روشن/خاموش یا مقدار ذخیره‌شده‌ای حذف نشد؛ کلیدهای قدیمی مثل قبل خوانده و نوشته می‌شوند.

### ۵) نسخه و مستندات
- نسخه به <span dir="ltr">**2.2.0+20**</span> رسید (<span dir="ltr">`pubspec.yaml`</span>، <span dir="ltr">`app_version.dart`</span>، <span dir="ltr">`Runner.rc`</span>، <span dir="ltr">`voiceaccept.iss`</span>، <span dir="ltr">`build-apk.sh`</span>).
- ریلیزهای قبلی (<span dir="ltr">v2.1.1</span>، <span dir="ltr">v2.1.0</span>، <span dir="ltr">v2.0.3</span>) دست‌نخورده باقی مانده‌اند.

## 📦 فایل‌های نسخهٔ <span dir="ltr">v2.2.0</span>

| فایل | پلتفرم | حجم | SHA-256 |
|---|---|---|---|
| `VoiceAccept-v2.2.0-release.apk` | Android (arm64-v8a + armeabi-v7a) | ۳۳٫۴۲ مگابایت (33,423,630 بایت) | `e6e9ffa6e2cdb61b024367ceb3be1436427b398029c7674152bd6f5363f37c8f` |
| `VoiceAccept-v2.2.0-windows-x64-Setup.exe` | Windows 10+ x64 | ۲۱٫۵۳ مگابایت (21,526,514 بایت) | `c69eadde4f351d86a917b66bc8cbef86f17602c7354bdf8ac32ffba0ceab9c9f` |
| `VoiceAccept-v2.2.0-windows-x64.zip` | Windows 10+ x64 | ۲۵٫۷۲ مگابایت (25,716,816 بایت) | `d8f9972e9fc8358521023caf7a59caa827e680e45e1240be1d141259c3e3cb6c` |
| `VoiceAccept-v2.2.0-linux-x64.tar.gz` | Linux x64 | ۲۳٫۵۴ مگابایت (23,544,685 بایت) | `b945bf142153d87efc00e9c619ba3a1be664c36910fecf0f4170db91ba8204fa` |
| `SHA256SUMS.txt` | — | ۴۰۷ بایت | `584225cf7e8a15aaca9a4269e108a3302f41abdf69281347232088e49341f32b` |

- APK: `minSdk 24` · `targetSdk 34` · `compileSdk 36` · `extractNativeLibs=true` · امضای `v1+v2+v3` با همان کلید (`6c44ef48…be4e`) · بدون سرویس Accessibility.
- بسته‌های دسکتاپ کم‌حجم‌اند (بدون `ffmpeg`، x86-64 بدون AVX/AVX2)؛ `Setup.exe` نصب‌کنندهٔ per-user بدون Admin/UAC است.

## ✅ تأییدها

- `flutter analyze --no-fatal-infos`: بدون خطا و هشدار.
- `flutter test`: همهٔ تست‌ها سبز (۶۰۴ تست) شامل تست‌های جدید خط لولهٔ <span dir="ltr">`mixed_asr_pipeline`</span> (۳۱ تست)، ترتیب مرکز مدل، پیشنهاد راه‌اندازی اولیه، تنظیمات تب‌بندی‌شده و نسخه.
- APK واقعی <span dir="ltr">2.2.0+20</span> ساخته و بررسی شد: `versionCode=20`، امضای یکسان `6c44ef48…be4e`، وجود نماد `Java_…_nativeLidSpeechMs` در هر دو ABI و نبود Accessibility در مانیفست.
- بیلدهای ویندوز و لینوکس در GitHub Actions (گردش‌کار Build Desktop v4، اجرای موفق `52627143113`، هر دو جاب Linux و Windows سبز) ساخته شدند؛ هر پنج فایل با HTTP 200 دانلود و SHA-256 آن‌ها با `SHA256SUMS.txt` و digest ریلیز تطبیق کامل داشت.
- بستهٔ لینوکس و ZIP ویندوز بدون `ffmpeg` هستند و هر دو شامل `libvoicewhisper`/`voicewhisper`، `voicetinyasr` و `voiceaudiocpp`؛ `data/app.so` نسخهٔ دسکتاپ (ویندوز و لینوکس) شامل خط لولهٔ `MixedAsrPipeline` و `fa.tzf` است و `version.json` نسخهٔ لینوکس `2.2.0 / build 20` را گزارش می‌کند.
- اجرای واقعی زمان‌بند روی دستگاه ویندوز/اندروید در این محیط (لینوکس بدون سر و بدون دستگاه) انجام نشد؛ فقط ساخت، بررسی محتوای باینری، تست‌های واحد/ویجت و SHA-256 تأیید شد.

</div>

---

VoiceAccept v2.2.0 (build 20) adds the Dictagram-style Smart Mixed Persian + English pipeline on the official `fa.tzf` judge pack (script-ratio language decision, tinylid detection, English `en-ru-uk.tzf` companion as second ear, gap filling `readAgain`/`fillHoles`/`secondEar`, mid-sentence `movedOn`/`turn`, all unit tested), makes `fa.tzf` the primary onboarding recommendation and the very first Model Hub entry with `en-ru-uk.tzf` right below it, and reorganizes the oversized Settings screen into five compact tabs (General, Model & Engine, Device & Bubble, Privacy, About) on Android, Windows and Linux. Previous releases (v2.1.1, v2.1.0, v2.0.3) remain available.
