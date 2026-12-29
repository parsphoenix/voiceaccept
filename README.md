<p align="center">
  <img src="docs/images/logo.png" width="128" alt="VoiceAccept logo" />
</p>

<h1 align="center">VoiceAccept</h1>

<p align="center"><b>دیکتهٔ صوتی آفلاین و ابری فارسی / انگلیسی — سریع، خصوصی و همه‌جا</b></p>
<p align="center"><i>Offline &amp; cloud Persian/English dictation for Android, Windows and Linux</i></p>

<p align="center">
  <a href="https://github.com/parsphoenix/voiceaccept/releases/latest"><img alt="GitHub release" src="https://img.shields.io/github/v/release/parsphoenix/voiceaccept?label=release&color=0EA5E9"></a>
  <img alt="Version" src="https://img.shields.io/badge/version-2.2.1%2B21-22C55E">
  <img alt="Platform" src="https://img.shields.io/badge/platform-Android%207%2B%20%7C%20Windows%20%7C%20Linux-0EA5E9">
  <img alt="Flutter" src="https://img.shields.io/badge/Flutter-3.50.4-02569B?logo=flutter&logoColor=white">
  <img alt="Dart" src="https://img.shields.io/badge/Dart-3.14.4-0175C2?logo=dart&logoColor=white">
</p>

<p align="center">
  <a href="https://github.com/parsphoenix/voiceaccept/releases/tag/v2.2.1"><b>⬇️ دانلود v2.2.1</b></a> ·
  <a href="https://github.com/parsphoenix/voiceaccept/releases">ریلیزها</a> ·
  <a href="#-ساخت-از-سورس">ساخت از سورس</a> ·
  <a href="#-مجوزها-و-اعتبارها">مجوزها</a>
</p>

---

<div dir="rtl">

## ✨ معرفی

**VoiceAccept** یک اپلیکیشن دیکتهٔ صوتی فارسی و انگلیسی با موتورهای **کاملاً آفلاین** روی دستگاه (TinyASR، whisper.cpp و audio.cpp) و امکان اختیاری استفاده از **کلید API خودتان** برای سرویس‌های ابری است. روی **Android 7+**، **Windows 10+ x64** و **Linux x64** اجرا می‌شود و متن را مستقیم در هر برنامه‌ای که تایپ می‌کنید قرار می‌دهد.

- 🎙️ **دیکته در همه‌جا:** کیبورد اختصاصی IME و حباب شناور روی اندروید؛ کپسول شناور، هات‌کیف سراسری و تایپ مستقیم در کادر فعال روی ویندوز/لینوکس.
- 🧠 **موتورهای آفلاین متنوع:** TinyASR سریع (‎`.tzf`/‎`.tzf.gz`)، پک رسمی **‎`fa.tzf`** (فارسی + انگلیسی ترکیبی) با همراه اختیاری **‎`en-ru-uk.tzf`**، مدل دقیق فارسی **Lombalo**، Whisper (whisper.cpp، GGML/GGUF) و audio.cpp (GGUF خانوادهٔ TinyASR).
- 🇮🇷🇬🇧 **دوزبانگی واقعی:** **حالت دوزبانهٔ هوشمند** روی پک ‎`fa.tzf` (قاضی خط + `tinylid` + «گوش دوم» انگلیسی ‎`en-ru-uk.tzf` + پر کردن شکاف‌ها)، حالت خودکار ترکیبی و بازیابی اصطلاحات انگلیسی داخل جملهٔ فارسی. با **مدل Lombalo** (`lombalo/persian-lombalo`) اصطلاحات انگلیسی فعال واژه‌نامه به‌عنوان context bias به مدل Lombalo داده می‌شوند تا داخل متن فارسی لاتین بمانند.
- 📚 **مدیریت فایلی واژه‌نامه:** فایل‌های `.txt` / `.csv` / `.tsv` / `.json` را یک‌بار وارد کنید؛ قواعد در SQLite و پشت پرده ذخیره می‌شوند و هر فایل در UI یک کارت جمع‌وجور با کلید خاموش/روشن و حذف دارد.
- 📈 **موج واقعی میکروفن:** نوار موج بر پایهٔ RMS واقعی (dBFS) در استودیو، حالت تمرکز، کپسول شناور و کیبورد.
- ⚡ **دو حالت ضبط:** «استریمینگ» (متن موقت همان‌لحظه) و «زنده» (نمایش متن کامل پس از توقف) در کنار حالت «فایل» برای رونویسی فایل صوتی.
- 🗂️ **تاریخچهٔ حرفه‌ای:** پوشه‌های رنگی، سنجاق، نشانک روی موج، جست‌وجوی SQL، عنوان قابل‌ویرایش، پخش صوتی و کارائوکه.
- 🗂️ **تنظیمات تب‌بندی‌شده:** پنج تب جمع‌وجور — عمومی، مدل و موتور، دستگاه و حباب، حریم خصوصی، درباره — روی گوشی و پنجرهٔ دسکتاپ.
- 🔐 **حریم خصوصی:** رونویسی آفلاین روی خود دستگاه انجام می‌شود؛ کلیدهای ابری رمزنگاری‌شده ذخیره می‌شوند و پشتیبان‌گیری اختیاری با رمزگذاری AES است.

## 🆕 تازه در نسخهٔ <span dir="ltr">2.2.1 (build 21)</span>

- **رفع مشکل «کلمات انگلیسی نوشته نمی‌شوند» در دوزبانهٔ هوشمند:**
  - پر کردن حفره‌های انگلیسی مقاوم‌تر شد: اگر «گوش دوم» انگلیسی (`en-ru-uk.tzf`) روی یک حفرهٔ کوتاه خروجی خالی بدهد، ابتدا برش کمی کوتاه‌تر دوباره امتحان می‌شود و در صورت خالی ماندن، خودِ قاضی خط `fa.tzf` آن حفره را می‌خواند و فقط واژه‌های لاتین‌اش نگه داشته می‌شود؛ حتی بدون نصب `en-ru-uk.tzf` هم واژه‌های انگلیسیِ داخل جملهٔ فارسی با خود `fa.tzf` پر می‌شوند.
  - پاس دقیق خط لوله با حداقل ۴ پرتو (`DEFAULT_BEAM` در TinyASR، مثل Dictagram) اجرا می‌شود؛ wrapperهای JNI و دسکتاپ مقدار `beam<=0` را به پیش‌فرض ۴ تبدیل می‌کنند و مثل Dictagram ۰٫۴ ثانیه سکوت انتهایی قبل از `finish` می‌فرستند تا آخرین واژه بریده نشود.
  - اتصال **tinylid** (تشخیص زبان و VAD سیلیرو) به موتور TinyASR دسکتاپ (`va_tinylid_init / detect / speech_ms`) در همان گردش‌کار CI؛ در نبودش همان مسیر قبلی (نسبت خط + VAD انرژی‌محور) کار می‌کند.
  - انتخاب هر مدل غیرلومبالو (از جمله `fa.tzf`) حالت لومبالوی روشن را خودکار خاموش می‌کند و پرچم کهنهٔ آن دیگر `smartMixed` را غیرفعال نمی‌کند.
- **کارت اختصاصی «جفت دوزبانهٔ هوشمند» در بالای مرکز مدل:** هر دو پک `fa.tzf` (قاضی خط) و `en-ru-uk.tzf` (گوش دوم انگلیسی) کنار هم (در عرض کم زیر هم)، با وضعیت نصب هر کدام، **دانلود هر دو با یک لمس** (فقط پک‌های نصب‌نشده) و **«فعال‌سازی با هم»**: انتخاب `fa.tzf`، روشن‌کردن `smartMixedEnabled`، خاموش‌کردن لومبالو و تنظیم حالت زبان روی «خودکار (ترکیبی)». بعد از پایان دانلود هر دو، جفت خودکار فعال می‌شود و نشان «هر دو فعال» نمایش داده می‌شود.
- **صفحهٔ اول تمیزتر:** چیپ «لومبالو دوزبانه» و بنر فعال‌بودنش از صفحهٔ اول حذف شد (مدل Lombalo مثل بقیهٔ مدل‌ها از مرکز مدل قابل انتخاب است) و دکمهٔ اشتراک‌گذاری از نوار بالای صفحهٔ اول برداشته شد؛ اشتراک‌گذاری همچنان از منوی متن/ابزارها در دسترس است.
- **اعلان‌های خوانا (رفع سفید روی سفید):** `snackBarTheme` رنگ متن و پس‌زمینهٔ صریح گرفت — در تم تیره پس‌زمینهٔ روشن با متن سرمه‌ای `#0F172A` (همانند درخواست) و در تم روشن پس‌زمینهٔ تیره با متن روشن؛ اعلان‌های خطا هم جفت پرکنتراست `error / onError` خودشان را می‌گیرند.
- **نسخه:** <span dir="ltr">2.2.1+21</span>.

## 🆕 تازه در نسخهٔ <span dir="ltr">2.2.0 (build 20)</span>

- **حالت دوزبانهٔ هوشمند فارسی + انگلیسی روی <span dir="ltr">`fa.tzf`</span>:** خط لولهٔ ترکیبی مشترک در Dart (<span dir="ltr">`lib/inference/mixed_asr_pipeline.dart`</span>) بین Android، Windows و Linux با نقطه‌های کلیدی: <span dir="ltr">`latinShare`</span> (نسبت حروف لاتین)، <span dir="ltr">`judge()`</span> (ترجیح <span dir="ltr">`fa.tzf`</span> بر <span dir="ltr">`en-fa.tzf`</span>)، <span dir="ltr">`choose()`</span> (تشخیص مطمئن <span dir="ltr">`tinylid` ≥ 0.90</span> یا زبان سوم، وگرنه قاضی با <span dir="ltr">`latinShare < 0.5`</span>)، <span dir="ltr">`englishAfterAll()`</span> (بررسی دومدلی برای انگلیسی با آکسان فارسی؛ نسبت حروف <span dir="ltr">≥ 0.7</span> و اختلاف اطمینان <span dir="ltr">≥ −0.3</span> در صورت وجود امتیاز)، <span dir="ltr">`readAgain()`</span> (بازخوانی شکاف‌های بیش از ۲٫۵ ثانیه با تلاش <span dir="ltr">+0.4s/+1.0s</span>)، <span dir="ltr">`secondEar()`/`fillHoles()`</span> (پر کردن شکاف‌های بیش از ۰٫۷ ثانیه با ≥ ۳۵۰ms گفتار VAD فقط با واژه‌های هم‌خط زبان همراه) و <span dir="ltr">`movedOn()`/`turn()`</span> (تشخیص تغییر زبان میان جمله).
- **پک همراه انگلیسی <span dir="ltr">`en-ru-uk.tzf`</span> (~۳۱٫۹ مگابایت):** اختیاری و پیشنهادی؛ «گوش دوم» انگلیسی برای جمله‌های انگلیسی و آکسان فارسی. در نبودش <span dir="ltr">`fa.tzf`</span> انگلیسی را لاتین می‌نویسد و در صورت وجود <span dir="ltr">`en-fa.tzf`</span> به آن برمی‌گردد.
- **پل بومی:** تابع جدید JNI <span dir="ltr">`nativeLidSpeechMs`</span> (بر پایهٔ <span dir="ltr">`tinylid_speech`</span>) میلی‌ثانیهٔ گفتار VAD را می‌دهد؛ موتور اندروید و موتور FFI دسکتاپ پک همراه را بارگذاری و خط لوله را اجرا می‌کنند. VAD انرژی‌محور مشترک جایگزین در نبود tinylid است.
- **تنظیمات دوزبانهٔ هوشمند:** کلید <span dir="ltr">`smartMixedEnabled`</span> (پیش‌فرض روشن) در تب «مدل و موتور» با کارت وضعیت «پک قاضی / پک همراه / فعال بودن». حالت Lombalo سر جای خود مانده و قابل انتخاب است.
- **راه‌اندازی اولیه:** گام ۲ پک رسمی **«فارسی + انگلیسی ترکیبی» (‎`fa.tzf`)** را به‌عنوان دریافت و استفادهٔ پیش‌فرض پیشنهاد می‌دهد و دکمهٔ اختیاری دریافت پک همراه <span dir="ltr">`en-ru-uk.tzf`</span> را کنار آن دارد.
- **مرکز مدل:** پک <span dir="ltr">`fa.tzf`</span> با نشان «پیشنهاد ویژه» **اولین پک کل فهرست** است و <span dir="ltr">`en-ru-uk.tzf`</span> بلافاصله زیر آن.
- **تنظیمات تب‌بندی‌شده:** پنج تب جمع‌وجور (عمومی، مدل و موتور، دستگاه و حباب، حریم خصوصی، درباره) به‌جای یک فهرست بلند؛ هیچ کلید تنظیماتی حذف یا تغییر نام نداد.
- **نسخه:** <span dir="ltr">2.2.0+20</span>.

## 📦 دانلود و نصب

آخرین نسخه: **[v2.2.1 (build 21)](https://github.com/parsphoenix/voiceaccept/releases/tag/v2.2.1)**

| فایل | پلتفرم | توضیح |
|---|---|---|
| [`VoiceAccept-v2.2.1-release.apk`](https://github.com/parsphoenix/voiceaccept/releases/download/v2.2.1/VoiceAccept-v2.2.1-release.apk) | Android (arm64-v8a + armeabi-v7a) | minSdk 24 · targetSdk 34 · compileSdk 36 · امضای v1+v2+v3 |
| [`VoiceAccept-v2.2.1-windows-x64-Setup.exe`](https://github.com/parsphoenix/voiceaccept/releases/download/v2.2.1/VoiceAccept-v2.2.1-windows-x64-Setup.exe) | Windows 10+ x64 | نصب‌کنندهٔ کم‌حجم per-user (Inno Setup، بدون Admin/UAC) در `%LOCALAPPDATA%\Programs\VoiceAccept` + میان‌بر دسکتاپ و Start Menu |
| [`VoiceAccept-v2.2.1-windows-x64.zip`](https://github.com/parsphoenix/voiceaccept/releases/download/v2.2.1/VoiceAccept-v2.2.1-windows-x64.zip) | Windows 10+ x64 | نسخهٔ پرتابل کم‌حجم (بدون `ffmpeg`) |
| [`VoiceAccept-v2.2.1-linux-x64.tar.gz`](https://github.com/parsphoenix/voiceaccept/releases/download/v2.2.1/VoiceAccept-v2.2.1-linux-x64.tar.gz) | Linux x64 | بستهٔ کم‌حجم (بدون `ffmpeg`) |
| `SHA256SUMS.txt` | — | هش SHA-256 هر چهار فایل |

**نصب اندروید:** فایل APK را روی اندروید ۷ به بالا باز کنید و اجازهٔ نصب از منابع ناشناس را بدهید. APK با کلید debug قالب Flutter امضا شده و برای نصب مستقیم (sideload) مناسب است؛ برای انتشار در Google Play باید با کلید release خودتان امضا شود. نصب بر پایهٔ `minSdk 24`، `targetSdk 34`، `extractNativeLibs=true` و بدون هیچ ارجاع Accessibility است تا روی Android 14–17 از جمله HyperOS نصب شود.

**نصب ویندوز:**
- حداقل **Windows 10 x64**. پنجره بلافاصله پس از ساخته‌شدن نمایش داده می‌شود.
- ضبط میکروفن بومی (`waveIn`) و دیکود فایل صوتی با **Windows Media Foundation** انجام می‌شود و به `ffmpeg` نیاز ندارد؛ `ffmpeg` فقط fallback اختیاری برای فرمت‌های غیرپشتیبانی‌شده است.
- اگر بستهٔ رسمی **Microsoft Visual C++ Redistributable 2015–2022 x64** نصب باشد بهتر است؛ در صورت وجود، فایل‌های `vcruntime140.dll` و `msvcp140.dll` کنار برنامه هم باندل می‌شوند.
- لاگ شروع و کرش‌های بومی در `%APPDATA%\VoiceAccept\startup.log` ثبت می‌شوند.

**نصب لینوکس:** بسته را باز کنید و `voiceaccept` را اجرا کنید. برای ضبط زندهٔ میکروفن به `arecord` (بستهٔ `alsa-utils`) یا `ffmpeg` نیاز است؛ دیکود فایل‌های غیر WAV و پخش تاریخچه هم با `ffmpeg`/`ffplay` سیستمی انجام می‌شود (اختیاری).

## 🎯 مدل و حالت Lombalo

1. از تب **مدل‌ها** ← بخش TinyASR، پک **«لومبالو — فارسی دقیق»** (`lombalo/persian-lombalo`, فایل `en-fa.tzf`) را دانلود و مثل بقیهٔ مدل‌ها انتخاب کنید.
2. از نسخهٔ 2.2.1 چیپ تک‌کلیدی «لومبالو دوزبانه» از صفحهٔ اول برداشته شد و حالت هوشمند (`fa.tzf` + گوش دوم) مسیر پیشنهادی برای دوزبانه است. هستهٔ حالت Lombalo (ذخیره/بازیابی تنظیمات تست‌شده: `tinyasr`، زبان `fa`، `beam=4`، `context score=5.0` و context bias اصطلاحات انگلیسی) در برنامه دست‌نخورده مانده و انتخاب هر مدل دیگر آن را خودکار خاموش می‌کند.

## 🎯 حالت دوزبانهٔ هوشمند (‎fa.tzf)

1. در **مرکز مدل ← تب «پک‌ها»**، کارت بالای صفحه **«جفت دوزبانهٔ هوشمند: ‎fa.tzf + ‎en-ru-uk.tzf»** هر دو پک را با هم نشان می‌دهد: با یک لمس **«دانلود هر دو با هم»** فقط پک‌های نصب‌نشده دانلود می‌شوند و پس از پایان هر دو، جفت خودکار فعال می‌شود. (هر پک را می‌توان جدا هم دانلود کرد؛ `fa.tzf` قاضی خط و `en-ru-uk.tzf` گوش دوم انگلیسی اختیاری است.)
2. با **«فعال‌سازی با هم»** مدل `fa.tzf` انتخاب، `smartMixedEnabled` روشن، حالت Lombalo خاموش و حالت زبان روی «خودکار (ترکیبی)» گذاشته می‌شود؛ نشان «هر دو فعال» نمایش داده می‌شود. در **تنظیمات ← تب «مدل و موتور»** هم کارت **«دوزبانهٔ هوشمند فارسی + انگلیسی (‎fa.tzf)»** وضعیت پک قاضی/همراه/فعال را نشان می‌دهد.
3. وقتی مدل انتخاب‌شده `fa.tzf` باشد، هر جملهٔ نهایی با خط لولهٔ هوشمند رونویسی می‌شود: تشخیص زبان با `tinylid` ≥ 0.90 یا زبان سوم، در غیر این صورت دیکود با قاضی `fa.tzf` و تصمیم با نسبت حروف لاتین (`latinShare < 0.5` → فارسی)؛ شکاف‌های کوتاه با «گوش دوم» انگلیسی پر می‌شوند (و اگر گوش دوم خالی برگردد، خود قاضی `fa.tzf` واژه‌های لاتین را برمی‌گرداند) و بخش‌های جاافتادهٔ بلند دوباره خوانده می‌شوند. پاس دقیق با `beam=4` و ۰٫۴ ثانیه سکوت انتهایی اجرا می‌شود.
4. **نکته:** کتابخانهٔ TinyASR فعلی امتیاز اطمینان (`confidence`) را در C API نمی‌دهد؛ پس شرط اختلاف اطمینان در `englishAfterAll` در نبودش نادیده گرفته می‌شود و شرط نسبت حروف باقی می‌ماند. در دسکتاپ 2.2.1 اتصال tinylid به کتابخانهٔ FFI اضافه شده و در نبود `tinylid.bin` تصمیم زبان با نسبت خط قاضی و VAD انرژی‌محور گرفته می‌شود.

## 📚 واژه‌نامهٔ فایلی

فایل واژه‌نامه را با یکی از قالب‌های زیر انتخاب کنید:

- **‎`.txt` / `.tsv`:** هر خط `spoken => replacement` یا `spoken => replacement | phonetic|phrase` (یا جداشده با Tab). خطوط آغازشده با `#` نادیده گرفته می‌شوند.
- **‎`.csv`:** `spoken,replacement[,kind]` (سطر عنوان اختیاری است).
- **‎`.json`:** آرایه‌ای از `{spoken, replacement, kind}` یا نگاشت `{spoken: replacement}`.

رکوردهای بی‌اثر (مثل `x => x`) و تکراری‌ها هنگام ایمپورت حذف می‌شوند و کل فایل در یک تراکنش SQLite ذخیره می‌شود. هر فایل یک کارت با نام، تعداد قاعده، حجم، کلید خاموش/روشن و دکمهٔ حذف دارد؛ با خاموش‌کردن فایل، قواعد آن از تطبیق متن و از context bias خارج می‌شوند.

## 🧠 موتورها و مدل‌ها

| موتور | قالب | پلتفرم | نکته |
|---|---|---|---|
| **TinyASR** (Rust) | `.tzf` / `.tzf.gz` | Android، Windows، Linux | سریع و کم‌حجم؛ پک‌های en-fa، fa و Lombalo |
| **Whisper (whisper.cpp)** | `.bin` / `.ggml` / `.gguf` | Android، Windows، Linux | دقت بالا؛ چندزبانه |
| **audio.cpp** | `.gguf` (خانوادهٔ TinyASR) | Android، Windows، Linux | پک‌های Zipformer2 مانند en-fa در قالب GGUF |
| **ابر (اختیاری)** | OpenAI، Groq، Deepgram، Gemini، endpoint سازگار | همه | کلید API را خودتان وارد می‌کنید |

مدل‌ها از Hugging Face (یا mirror سفارشی) با دانلودر داخلی و تأیید SHA-256 دریافت می‌شوند و در پوشهٔ دادهٔ برنامه ذخیره می‌شوند.

## 🔒 حریم خصوصی و داده‌ها

- رونویسی آفلاین روی خود دستگاه انجام می‌شود و صدایی ارسال نمی‌شود.
- سرویس ابری فقط وقتی فعال است که خودتان کلید API وارد کنید؛ کلیدها با Android Keystore (اندروید) یا فایل محلی با دسترسی محدود (دسکتاپ) ذخیره می‌شوند.
- تاریخچه، واژه‌نامه و تنظیمات در SQLite محلی ذخیره می‌شوند. بکاپ رمزگذاری‌شده اختیاری است.
- ذخیرهٔ صدا در تاریخچه، پاک‌سازی زمان‌محور و دانلود خودکار به‌روزرسانی قابل تنظیم‌اند (به‌روزرسانی خودکار پیش‌فرض خاموش است).

## 🛠️ ساخت از سورس

پیش‌نیازها: Flutter 3.50.4 / Dart 3.14.4، و برای ویندوز Visual Studio 2022 با workload دسکتاپ C++.

```bash
# Android (Release APK، arm64-v8a + armeabi-v7a)
./build-apk.sh

# Linux
flutter config --enable-linux-desktop && flutter pub get && flutter build linux --release

# Windows (PowerShell / CMD)
flutter config --enable-windows-desktop && flutter pub get && flutter build windows --release
```

برای دسکتاپ، کتابخانه‌های موتور (`libvoicewhisper`، `libvoicetinyasr` و اختیاری `libvoiceaudiocpp`) با اسکریپت‌های `tool/build_desktop_engines.sh` / `.ps1` ساخته و کنار فایل اجرایی قرار می‌گیرند. گردش‌کار رسمی انتشار `Build Desktop v4` در `.github/workflows/build-desktop.yml` تعریف شده است.

**تست‌ها:** `flutter analyze --no-fatal-infos` و `flutter test` (تست‌های واحد و ویجت همهٔ لایه‌ها از جمله SQLite واقعی با `sqflite_common_ffi`، دانلودر HTTP و منطق موتورها).

## 📜 مجوزها و اعتبارها

- **FlorisBoard** — مدل کلید و چیدمان‌های کیبورد از [florisboard/florisboard](https://github.com/florisboard/florisboard) با **Apache License 2.0** اقتباس شده‌اند (متن مجوز در [`android/app/src/main/assets/floris/LICENSE-Apache-2.0.txt`](android/app/src/main/assets/floris/LICENSE-Apache-2.0.txt)).
- **whisper.cpp** — MIT License.
- **TinyASR** — GPL-3.0-or-later؛ وزن‌های مدل‌ها جدا از برنامه از Hugging Face دریافت می‌شوند. **Silero VAD** — MIT.
- **Dictagram** — GPL-3.0-or-later؛ ایده‌ها و ساختار خط لولهٔ ترکیبی فارسی + انگلیسی (قاضی خط، گوش دوم، بازخوانی شکاف‌ها و تشخیص تغییر زبان) از [Evilenor/Dictagram](https://github.com/Evilenor/Dictagram) الهام گرفته و به‌صورت کد اصلی Dart برای معماری VoiceAccept بازنویسی شده است.
- جزئیات سایر کتابخانه‌ها و فونت‌ها (از جمله فونت وزیرمتن با SIL OFL 1.1) در [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md) و `pubspec.lock` آمده است.

</div>

---

## English summary

**VoiceAccept** is a fast, private Persian/English dictation app for Android 7+, Windows 10+ (x64) and Linux x64. It runs fully offline ASR engines (TinyASR `.tzf`, whisper.cpp GGML/GGUF, audio.cpp GGUF) and optionally cloud providers with your own API key. Version **2.2.1 (build 21)** fixes English words being dropped in the Smart Mixed Persian + English mode (robust second-ear hole filling with a trimmed-slice retry and a `fa.tzf` judge fallback that recovers Latin words even without the `en-ru-uk.tzf` companion; accurate passes now use 4 beams with 0.4 s trailing silence like Dictagram; desktop `tinylid` bindings added), adds a dedicated top-of-Model-Hub **Smart Mixed pair card** (`fa.tzf` + `en-ru-uk.tzf`) with one-tap download and one-tap activation (selects `fa.tzf`, enables Smart Mixed, turns Lombalo off), removes the Lombalo chip and the share button from the home screen, and fixes white-on-white SnackBar contrast (light surface with dark `#0F172A` text in dark mode, dark surface with light text in light mode). Previous releases (v2.2.0, v2.1.1, v2.1.0, v2.0.3) remain available.

## License

Third-party components retain their own licenses (see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)); TinyASR is GPL-3.0-or-later, whisper.cpp is MIT, and FlorisBoard keyboard assets are Apache-2.0.
