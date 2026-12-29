<p align="center">
  <img src="docs/images/logo.png" width="128" alt="VoiceAccept logo" />
</p>

<h1 align="center">VoiceAccept</h1>

<p align="center"><b>دیکتهٔ صوتی آفلاین و ابری فارسی / انگلیسی — سریع، خصوصی و همه‌جا</b></p>
<p align="center"><i>Offline &amp; cloud Persian/English dictation for Android, Windows and Linux</i></p>

<p align="center">
  <a href="https://github.com/parsphoenix/voiceaccept/releases/latest"><img alt="GitHub release" src="https://img.shields.io/github/v/release/parsphoenix/voiceaccept?label=release&color=0EA5E9"></a>
  <img alt="Version" src="https://img.shields.io/badge/version-2.1.1%2B19-22C55E">
  <img alt="Platform" src="https://img.shields.io/badge/platform-Android%207%2B%20%7C%20Windows%20%7C%20Linux-0EA5E9">
  <img alt="Flutter" src="https://img.shields.io/badge/Flutter-3.50.4-02569B?logo=flutter&logoColor=white">
  <img alt="Dart" src="https://img.shields.io/badge/Dart-3.14.4-0175C2?logo=dart&logoColor=white">
</p>

<p align="center">
  <a href="https://github.com/parsphoenix/voiceaccept/releases/tag/v2.1.1"><b>⬇️ دانلود v2.1.1</b></a> ·
  <a href="https://github.com/parsphoenix/voiceaccept/releases">ریلیزها</a> ·
  <a href="#-ساخت-از-سورس">ساخت از سورس</a> ·
  <a href="#-مجوزها-و-اعتبارها">مجوزها</a>
</p>

---

<div dir="rtl">

## ✨ معرفی

**VoiceAccept** یک اپلیکیشن دیکتهٔ صوتی فارسی و انگلیسی با موتورهای **کاملاً آفلاین** روی دستگاه (TinyASR، whisper.cpp و audio.cpp) و امکان اختیاری استفاده از **کلید API خودتان** برای سرویس‌های ابری است. روی **Android 7+**، **Windows 10+ x64** و **Linux x64** اجرا می‌شود و متن را مستقیم در هر برنامه‌ای که تایپ می‌کنید قرار می‌دهد.

- 🎙️ **دیکته در همه‌جا:** کیبورد اختصاصی IME و حباب شناور روی اندروید؛ کپسول شناور، هات‌کیف سراسری و تایپ مستقیم در کادر فعال روی ویندوز/لینوکس.
- 🧠 **موتورهای آفلاین متنوع:** TinyASR سریع (‎`.tzf`/‎`.tzf.gz`)، مدل دقیق فارسی **Lombalo**، Whisper (whisper.cpp، GGML/GGUF) و audio.cpp (GGUF خانوادهٔ TinyASR).
- 🇮🇷🇬🇧 **دوزبانگی واقعی:** حالت خودکار ترکیبی، تشخیص زبان با `tinylid` و بازیابی اصطلاحات انگلیسی داخل جملهٔ فارسی. با **حالت دوزبانهٔ Lombalo** (تک‌کلید در صفحهٔ اول) اصطلاحات انگلیسی فعال واژه‌نامه به‌عنوان context bias به مدل Lombalo داده می‌شوند تا داخل متن فارسی لاتین بمانند.
- 📚 **مدیریت فایلی واژه‌نامه:** فایل‌های `.txt` / `.csv` / `.tsv` / `.json` را یک‌بار وارد کنید؛ قواعد در SQLite و پشت پرده ذخیره می‌شوند و هر فایل در UI یک کارت جمع‌وجور با کلید خاموش/روشن و حذف دارد.
- 📈 **موج واقعی میکروفن:** نوار موج بر پایهٔ RMS واقعی (dBFS) در استودیو، حالت تمرکز، کپسول شناور و کیبورد.
- ⚡ **دو حالت ضبط:** «استریمینگ» (متن موقت همان‌لحظه) و «زنده» (نمایش متن کامل پس از توقف) در کنار حالت «فایل» برای رونویسی فایل صوتی.
- 🗂️ **تاریخچهٔ حرفه‌ای:** پوشه‌های رنگی، سنجاق، نشانک روی موج، جست‌وجوی SQL، عنوان قابل‌ویرایش، پخش صوتی و کارائوکه.
- 🔐 **حریم خصوصی:** رونویسی آفلاین روی خود دستگاه انجام می‌شود؛ کلیدهای ابری رمزنگاری‌شده ذخیره می‌شوند و پشتیبان‌گیری اختیاری با رمزگذاری AES است.

## 🆕 تازه در نسخهٔ <span dir="ltr">2.1.1 (build 19)</span>

- **حالت دوزبانهٔ Lombalo در صفحهٔ اول:** یک چیپ «لومبالو دوزبانه» تنظیمات تست‌شده را فعال می‌کند — مدل <span dir="ltr">`en-fa.tzf`</span> روی موتور <span dir="ltr">`tinyasr`</span>، زبان <span dir="ltr">`fa`</span>، <span dir="ltr">`beam=4`</span> و <span dir="ltr">`context score=5.0`</span> (سقف ایمن <span dir="ltr">`≤ 7.0`</span>) با ارسال اصطلاحات انگلیسی از منابع فعال واژه‌نامه به <span dir="ltr">`set_context`</span> و خاموش‌کردن سوییچ خودکار <span dir="ltr">`tinylid`</span>. با خاموش‌کردن چیپ، مدل/زبان/beam و تنظیمات قبلی دقیقاً بازگردانی می‌شوند.
- **مدیریت فایلی واژه‌نامه:** ایمپورت دسته‌ای (batch transaction) فایل‌های بزرگ مثل یک فایل ۶۶ هزار خطی در چند ثانیه، پشتیبانی از <span dir="ltr">`.txt`</span>، <span dir="ltr">`.csv`</span>، <span dir="ltr">`.tsv`</span> و <span dir="ltr">`.json`</span>، و تطبیق سریع قواعد با یک matcher درختی به‌جای ساختن هزاران RegExp.
- **اصلاح اندازهٔ پنجرهٔ ویندوز:** پنجره بر اساس ابعاد واقعی بیرونی (نوار عنوان + قاب) داخل ناحیهٔ کاری نمایشگر (<span dir="ltr">`rcWork`</span>) جا می‌گیرد و دیگر زیر نوار وظیفه (Taskbar) نمی‌رود؛ بیشینه‌سازی هم به همان ناحیه محدود است.
- **ضبط زندهٔ میکروفن ویندوز:** ضبط بومی با ترد اختصاصی و <span dir="ltr">`CALLBACK_EVENT`</span> (بدون انجام کار سنگین در callback)، لاگ تشخیصی <span dir="ltr">`MMRESULT`</span> در <span dir="ltr">`startup.log`</span>، بازگشت خودکار به میکروفن پیش‌فرض و پیام خطای دقیق و فارسی به‌جای خطای گمراه‌کنندهٔ <span dir="ltr">`ffmpeg`</span>.
- **مقاوم‌سازی دانلودر مدل:** دنبال‌کردن ریدایرکت‌ها، timeout اتصال/خواندن، کشف توقف انتقال، تلاش مجدد خودکار با backoff روی خطاهای موقت، از سرگیری <span dir="ltr">`Range`</span> و شروع از صفر وقتی سرور <span dir="ltr">`200`</span> برمی‌گرداند، و بستن کامل فایل پیش از <span dir="ltr">`rename`</span> در ویندوز.
- **به‌روزرسانی خودکار پیش‌فرض خاموش:** بررسی خودکار شروع برنامه و نصب خودکار به‌طور پیش‌فرض غیرفعال‌اند؛ دکمهٔ بررسی دستی در تنظیمات همچنان کار می‌کند.
- **صفحهٔ اول تمیزتر:** دکمهٔ «شروع ضبط/استریم» و تایمر پایین صفحه حذف شدند؛ دکمهٔ اصلی میکروفن استودیو بدون تغییر است.

## 📦 دانلود و نصب

آخرین نسخه: **[v2.1.1 (build 19)](https://github.com/parsphoenix/voiceaccept/releases/tag/v2.1.1)**

| فایل | پلتفرم | توضیح |
|---|---|---|
| [`VoiceAccept-v2.1.1-release.apk`](https://github.com/parsphoenix/voiceaccept/releases/download/v2.1.1/VoiceAccept-v2.1.1-release.apk) | Android (arm64-v8a + armeabi-v7a) | minSdk 24 · targetSdk 34 · compileSdk 36 · امضای v1+v2+v3 |
| [`VoiceAccept-v2.1.1-windows-x64-Setup.exe`](https://github.com/parsphoenix/voiceaccept/releases/download/v2.1.1/VoiceAccept-v2.1.1-windows-x64-Setup.exe) | Windows 10+ x64 | نصب‌کنندهٔ کم‌حجم per-user (Inno Setup، بدون Admin/UAC) در `%LOCALAPPDATA%\Programs\VoiceAccept` + میان‌بر دسکتاپ و Start Menu |
| [`VoiceAccept-v2.1.1-windows-x64.zip`](https://github.com/parsphoenix/voiceaccept/releases/download/v2.1.1/VoiceAccept-v2.1.1-windows-x64.zip) | Windows 10+ x64 | نسخهٔ پرتابل کم‌حجم (بدون `ffmpeg`) |
| [`VoiceAccept-v2.1.1-linux-x64.tar.gz`](https://github.com/parsphoenix/voiceaccept/releases/download/v2.1.1/VoiceAccept-v2.1.1-linux-x64.tar.gz) | Linux x64 | بستهٔ کم‌حجم (بدون `ffmpeg`) |
| `SHA256SUMS.txt` | — | هش SHA-256 هر چهار فایل |

**نصب اندروید:** فایل APK را روی اندروید ۷ به بالا باز کنید و اجازهٔ نصب از منابع ناشناس را بدهید. APK با کلید debug قالب Flutter امضا شده و برای نصب مستقیم (sideload) مناسب است؛ برای انتشار در Google Play باید با کلید release خودتان امضا شود. نصب بر پایهٔ `minSdk 24`، `targetSdk 34`، `extractNativeLibs=true` و بدون هیچ ارجاع Accessibility است تا روی Android 14–17 از جمله HyperOS نصب شود.

**نصب ویندوز:**
- حداقل **Windows 10 x64**. پنجره بلافاصله پس از ساخته‌شدن نمایش داده می‌شود.
- ضبط میکروفن بومی (`waveIn`) و دیکود فایل صوتی با **Windows Media Foundation** انجام می‌شود و به `ffmpeg` نیاز ندارد؛ `ffmpeg` فقط fallback اختیاری برای فرمت‌های غیرپشتیبانی‌شده است.
- اگر بستهٔ رسمی **Microsoft Visual C++ Redistributable 2015–2022 x64** نصب باشد بهتر است؛ در صورت وجود، فایل‌های `vcruntime140.dll` و `msvcp140.dll` کنار برنامه هم باندل می‌شوند.
- لاگ شروع و کرش‌های بومی در `%APPDATA%\VoiceAccept\startup.log` ثبت می‌شوند.

**نصب لینوکس:** بسته را باز کنید و `voiceaccept` را اجرا کنید. برای ضبط زندهٔ میکروفن به `arecord` (بستهٔ `alsa-utils`) یا `ffmpeg` نیاز است؛ دیکود فایل‌های غیر WAV و پخش تاریخچه هم با `ffmpeg`/`ffplay` سیستمی انجام می‌شود (اختیاری).

## 🎯 حالت دوزبانهٔ Lombalo

1. از تب **مدل‌ها** ← بخش TinyASR، پک **«لومبالو — فارسی دقیق»** (`lombalo/persian-lombalo`, فایل `en-fa.tzf`) را دانلود کنید.
2. در صفحهٔ اول چیپ **«لومبالو دوزبانه»** را روشن کنید.
3. VoiceAccept خودکار مدل Lombalo را انتخاب می‌کند و تنظیمات تست‌شده را اعمال می‌کند: `tinyasr`، زبان `fa`، `beam=4`، `context score=5.0` و ارسال اصطلاحات انگلیسی از پک‌های فعال و منابع روشن واژه‌نامه (یا فهرست داخلی اصطلاحات رایج در صورت نداشتن منبع) به `tinyasr_file_set_context` / `tinyasr_session_set_context`. `tinylid` در این نشست خاموش می‌شود.
4. با خاموش‌کردن چیپ، مدل، حالت زبان، `beam`، تنظیم `tinylid` و `context score` قبلی بازیابی می‌شوند.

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
- جزئیات سایر کتابخانه‌ها و فونت‌ها (از جمله فونت وزیرمتن با SIL OFL 1.1) در [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md) و `pubspec.lock` آمده است.

</div>

---

## English summary

**VoiceAccept** is a fast, private Persian/English dictation app for Android 7+, Windows 10+ (x64) and Linux x64. It runs fully offline ASR engines (TinyASR `.tzf`, whisper.cpp GGML/GGUF, audio.cpp GGUF) and optionally cloud providers with your own API key. Version **2.1.1 (build 19)** adds a one-tap **Lombalo bilingual mode** (model `en-fa.tzf`, language `fa`, beam `4`, context score `5.0` capped at `≤ 7.0`), file-based dictionary sources (`.txt` / `.csv` / `.tsv` / `.json`) with per-file on/off switches and fast trie matching, a Windows window clamped to the monitor work area, event-driven native Windows microphone capture with diagnostics, a hardened resumable model downloader, auto-update OFF by default, and a cleaner first screen.

## License

Third-party components retain their own licenses (see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)); TinyASR is GPL-3.0-or-later, whisper.cpp is MIT, and FlorisBoard keyboard assets are Apache-2.0.
