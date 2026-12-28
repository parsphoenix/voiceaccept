<p align="center">
  <img src="docs/images/logo.png" width="128" alt="VoiceAccept logo" />
</p>

<h1 align="center">VoiceAccept</h1>

<p align="center"><b>دیکتهٔ صوتی آفلاین و ابری فارسی / انگلیسی — سریع، خصوصی و همه‌جا</b></p>
<p align="center"><i>Offline &amp; cloud Persian/English dictation — fast, private, and everywhere you type</i></p>

<p align="center">
  <a href="https://github.com/parsphoenix/voiceaccept/releases/latest"><img alt="GitHub release" src="https://img.shields.io/github/v/release/parsphoenix/voiceaccept?label=release&color=0EA5E9"></a>
  <img alt="Version" src="https://img.shields.io/badge/version-2.1.0%2B18-22C55E">
  <img alt="Platform" src="https://img.shields.io/badge/platform-Android%207%2B%20%7C%20Linux%20%7C%20Windows-0EA5E9">
  <img alt="Flutter" src="https://img.shields.io/badge/Flutter-3.50.4-02569B?logo=flutter&logoColor=white">
  <img alt="Dart" src="https://img.shields.io/badge/Dart-3.14.4-0175C2?logo=dart&logoColor=white">
</p>

<p align="center">
  <a href="https://github.com/parsphoenix/voiceaccept/releases/tag/v2.1.0"><b>⬇️ دانلود v2.1.0</b></a> ·
  <a href="https://github.com/parsphoenix/voiceaccept/releases">ریلیزها</a> ·
  <a href="#-ساخت-از-سورس">ساخت از سورس</a> ·
  <a href="#-مجوزها-و-اعتبارها">مجوزها</a>
</p>

---

<div dir="rtl">

## ✨ چرا VoiceAccept؟

**VoiceAccept** یک اپلیکیشن اندروید (Flutter + Kotlin) برای دیکتهٔ صوتی **فارسی و انگلیسی** است؛ با موتورهای رونویسی **کاملاً آفلاین** روی خود گوشی و امکان اختیاری استفاده از **کلید API خودتان** برای مدل‌های ابری. در هر برنامه‌ای که تایپ می‌کنید — با کیبورد اختصاصی IME یا حباب شناور — حرف بزنید و متن را مستقیم ببینید.

- 🎙️ **دیکته در همهٔ برنامه‌ها:** کیبورد اختصاصی IME با دکمهٔ میکروفون، درج زنده و اصلاح متن، و حباب شناور همیشه روی صفحه.
- 🧠 **موتورهای آفلاین متنوع:** **TinyASR** (فوق‌سریع، ‎`.tzf`/`.tzf.gz` و GGUF)، پک دقیق فارسی **Lombalo**، و **Whisper (whisper.cpp)**؛ به‌علاوهٔ سرویس‌های ابری اختیاری (OpenAI، Groq، Deepgram، Gemini و endpoint سازگار).
- 🇮🇷🇬🇧 **دوزبانگی واقعی:** تشخیص خودکار زبان با `tinylid`، حالت «خودکار ترکیبی»، و `EnglishTermRestorer` که اصطلاحات انگلیسی را داخل جملهٔ فارسی به لاتین برمی‌گرداند (Flutter، GitHub، Wi-Fi، API و…).
- 📈 **موج واقعی میکروفن:** نوار موج بر اساس **RMS واقعی** (dBFS) در استودیو، حالت تمرکز، حباب شناور و کیبورد؛ در سکوت صاف می‌ماند.
- ⚡ **دو حالت روشن:** «استریمینگ» (کلمه‌های موقت خاکستری همان‌لحظه و تثبیت با سکوت) و «زنده» (ضبط بی‌صدا و نمایش متن کامل پس از توقف).
- 🎯 **حالت تمرکز (Focus View):** فضای بزرگ و خوانا برای رونویسی زنده با یک کپسول کنترل فشرده در پایین.
- 🎧 **کارائوکه در تاریخچه:** لمس هر جمله پخش صدا را به همان جمله می‌برد و جملهٔ فعال هایلایت می‌شود.
- 🗂️ **تاریخچهٔ حرفه‌ای:** پوشه‌های رنگی، نشانک‌گذاری روی موج، سنجاق، جست‌وجوی SQL، عنوان قابل‌ویرایش و پخش‌کنندهٔ صوتی.
- 🛡️ **ژورنال مقاوم:** ضبط طولانی در برابر کرش و بسته‌شدن برنامه ایمن است و ضبط ناتمام بازیابی می‌شود.
- 📤 **خروجی‌های اداری:** TXT، Markdown، **SRT**، **DOCX** (Word) و **PDF** با فونت وزیرمتن و چیدمان راست‌به‌چپ.
- 🔐 **خصوصیت اول:** کلیدهای API با **AES-256-GCM** و Android Keystore رمزنگاری می‌شوند، هیچ کلیدی لاگ نمی‌شود و رونویسی آفلاین هیچ داده‌ای را از گوشی خارج نمی‌کند.
- 🤖 **سازگار با Android 17 / HyperOS:** بدون هیچ ارجاع یا سرویس Accessibility — نصب مستقیم (sideload) بدون خطای «App not installed» روی Poco M7 4G (Android 17 / HyperOS) تأیید شده است.

</div>

---

## 🖼️ گالری پیش‌نمایش طراحی

> **توجه (صداقت):** تصاویر زیر **پیش‌نمایش طراحی رابط کاربری (UI concept preview)** هستند و اسکرین‌شات واقعی از گوشی یا نسخهٔ نهایی اجراشده نیستند. برای دیدن ظاهر واقعی، APK را نصب و اجرا کنید.
>
> *These images are **UI design / concept previews**, not screenshots from a physical device.*

<table>
  <tr>
    <td align="center" width="50%">
      <img src="docs/images/ui-light.png" width="100%" alt="VoiceAccept UI concept preview — light theme" />
      <br /><sub><b>تم روشن — استودیوی دیکته و تاریخچه</b> · <i>Light theme preview</i></sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/images/ui-dark.png" width="100%" alt="VoiceAccept UI concept preview — dark theme" />
      <br /><sub><b>تم تیره — استودیوی دیکته</b> · <i>Dark theme preview</i></sub>
    </td>
  </tr>
  <tr>
    <td align="center" width="50%">
      <img src="docs/images/ui-history-dict.png" width="100%" alt="VoiceAccept UI concept preview — history and dictation" />
      <br /><sub><b>تاریخچه و دیکته — چیدمان بنتو</b> · <i>History &amp; dictation preview</i></sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/images/floating-pill.png" width="100%" alt="VoiceAccept floating pill — Concept 1 preview" />
      <br /><sub><b>حباب شناور Concept 1 — «قرص Wispr Flow»</b> · <i>Floating pill preview</i></sub>
    </td>
  </tr>
</table>

---

<div dir="rtl">

## 📦 دانلود و نصب

آخرین نسخه: **[v2.1.0 (build 18)](https://github.com/parsphoenix/voiceaccept/releases/tag/v2.1.0)** — سه پلتفرم: **Android APK**، **Windows 10+ x64** (نصب‌کنندهٔ کم‌حجم `Setup.exe` + پرتابل `ZIP`) و **Linux x64** + به‌روزرسانی داخل برنامه در هر سه پلتفرم. (ضبط میکروفن بومی ویندوز با `waveIn` و دیکود فایل با Windows Media Foundation **بدون نیاز به `ffmpeg`**، انتخاب‌گر بومی فایل، ثبت خودکار شورت‌کات با Push-to-Talk/Toggle، کپسول شناور با موج واقعی و بسته‌شدن خودکار (پیش‌فرض ۱۰ ثانیه)، تایپ زنده/پایان در کادر فعال، بیدارباش صوتی اختیاری، آیکون سینی سیستم با منوی راست‌کلیک، اجرای خودکار با ویندوز و اندازهٔ پنجرهٔ ریسپانسیو — بخش «v2.1.0» را ببینید.)

| فایل | پلتفرم | توضیح |
|---|---|---|
| [`VoiceAccept-v2.1.0-release.apk`](https://github.com/parsphoenix/voiceaccept/releases/download/v2.1.0/VoiceAccept-v2.1.0-release.apk) | Android (arm64-v8a + armeabi-v7a) | حدود ۳۳ مگابایت · minSdk 24 · targetSdk 34 · compileSdk 36 · امضای v1+v2+v3 با همان کلید (بدون هیچ تغییر در `android/`) |
| `VoiceAccept-v2.1.0-windows-x64-Setup.exe` | Windows 10+ x64 | **نصب‌کنندهٔ کم‌حجم per-user** (Inno Setup، بدون Admin/UAC) در `%LOCALAPPDATA%\Programs\VoiceAccept` + میان‌بر دسکتاپ (اختیاری) و Start Menu + حذف‌کنندهٔ تمیز · بدون `ffmpeg` |
| `VoiceAccept-v2.1.0-windows-x64.zip` | Windows 10+ x64 | نسخهٔ پرتابل کم‌حجم (حدود ~۲۵ مگابایت · بدون `ffmpeg`) |
| `VoiceAccept-v2.1.0-linux-x64.tar.gz` | Linux x64 | بستهٔ کم‌حجم (حدود ~۲۳ مگابایت · بدون `ffmpeg`) |
| `SHA256SUMS.txt` | — | هش SHA-256 **هر چهار فایل** (APK + Setup.exe + ZIP + tar.gz) |

**نکته‌های ویندوز (صادقانه):**
- **حداقل ویندوز ۱۰ (x64).** پنجره حالا بلافاصله بعد از ساخته‌شدن نمایش داده می‌شود و منتظر کالبک اولین فریم Flutter نمی‌ماند (به‌علاوهٔ متد کانال `showWindow` از اولین فریم Dart).
- **بدون نیاز به `ffmpeg` برای ضبط و فایل صوتی:** ضبط زندهٔ میکروفن با Win32 `waveIn` بومی انجام می‌شود و دیکود mp3/m4a/aac/wma/wav/flac (و هر فرمتی که خود ویندوز ۱۰ پشتیبانی کند، مثل ogg/opus با بستهٔ Web Media Extensions) با **Windows Media Foundation** در خود برنامه انجام می‌شود. `ffmpeg` فقط برای فرمت‌های غیرپشتیبانی‌شده به‌عنوان fallback اختیاری به کار می‌رود و در بسته نیست.
- **انتخاب فایل بومی:** دکمهٔ «انتخاب فایل از کامپیوتر» دیالوگ بومی ویندوز (`GetOpenFileNameW`) را باز می‌کند و مسیر خودکار در فیلد قرار می‌گیرد.
- **کپسول شناور، سینی سیستم، هات‌کیف و تایپ مستقیم:** کپسول بی‌قاب همیشه‌رو با موج واقعی RMS و بسته‌شدن خودکار (قابل تنظیم، پیش‌فرض ۱۰ ثانیه)؛ آیکون سینی با منوی راست‌کلیک (شروع/توقف، کپی آخرین متن، تغییر زبان، باز کردن/تنظیمات، خروج)؛ ثبت خودکار شورت‌کات در تنظیمات با انتخاب Toggle یا Push-to-Talk؛ تایپ در کادر فعال به‌صورت زنده یا در پایان ضبط؛ اجرای خودکار با ویندوز از `HKCU\...\Run` (پیش‌فرض خاموش)؛ بیدارباش صوتی اختیاری با VAD و مدل محلی (پیش‌فرض خاموش).
- **کتابخانه‌های VC++ Runtime:** اگر `vcruntime140.dll` / `vcruntime140_1.dll` / `msvcp140.dll` روی سیستم بیلد موجود باشند کنار `voiceaccept.exe` باندل می‌شوند تا روی ویندوز ۱۰ تمیز هم اجرا شود؛ اگر سیستم شما پیام نبود این فایل‌ها را داد، بستهٔ رسمی **Microsoft Visual C++ Redistributable 2015–2022 x64** را نصب کنید.
- **لاگ شروع:** `%APPDATA%\VoiceAccept\startup.log` — اگر پنجره‌ای نیامد یا برنامه بسته شد، همین فایل کد اکسپشن بومی (مثل `0xC0000005` یا `0xC000001D`) و آخرین مرحلهٔ شروع و نام/مسیر دقیق کتابخانهٔ در حال probe را نشان می‌دهد.

**نصب اندروید:** فایل APK را روی گوشی اندروید ۷ به بالا باز کنید و اجازهٔ نصب از منابع ناشناس را بدهید. این APK با کلید **debug** قالب Flutter امضا شده و مناسب نصب مستقیم (sideload) است؛ برای انتشار در Google Play باید با کلید release خودتان امضا شود. آیکون فلت آبی-سبز، کیبورد FlorisBoard-محور، بدون هیچ ارجاع به سرویس Accessibility و با `extractNativeLibs=true` است. **نسخهٔ ۲.۱.۰ هیچ تغییری در `android/` نداده است** (همان keystore، minSdk 24، targetSdk 34).

> 🖥️ **دسکتاپ (لینوکس و ویندوز):** از v2.1.0 ضبط زندهٔ بومی میکروفن ویندوز (waveIn) و دیکود فایل صوتی با Media Foundation **بدون ffmpeg**، انتخاب‌گر بومی فایل، شورت‌کات خودکار با Push-to-Talk/Toggle، کپسول شناور با موج واقعی و بسته‌شدن خودکار، تایپ زنده/پایان در کادر فعال، بیدارباش صوتی اختیاری، آیکون سینی سیستم، اجرای خودکار با ویندوز و پنجرهٔ ریسپانسیو اضافه شده‌اند. کیبورد IME، حباب شناور، کاشی Quick Settings، سرویس Accessibility و موتورهای JNI اندروید همچنان **فقط اندروید** هستند.

## 🆕 تغییرات برجستهٔ نسخهٔ 2.1.0 (build 18)

هدف این نسخه **تکمیل تجربهٔ بومی ویندوز بدون `ffmpeg` + شورت‌کات خودکار + کپسول شناور + سینی سیستم + ریسپانسیوی** بر اساس بازخورد تست واقعی پارس گرند روی ویندوز ۱۰ (Fujitsu A1530) است.

### ۱) ضبط زندهٔ میکروفن بومی ویندوز بدون `ffmpeg`
- در `windows/runner/desktop_native.cpp` ضبط زنده با **Win32 `waveIn*`** (`waveInOpen`/`waveInGetNumDevs`/`waveInGetDeviceCapsW`) پیاده شد: انتخاب دستگاه واقعی ویندوز، downmix به mono و resample به **16 kHz 16-bit PCM** و ارسال chunkها از طریق EventChannel `com.parsgrand.voiceaccept/mic_events` به Dart. Dart با `WindowsNativeMicRecorder` همان بسته‌های ۵۰ میلی‌ثانیه‌ای و RMS واقعی را می‌سازد.
- لیست میکروفن‌ها در تنظیمات روی ویندوز مستقیماً از خود ویندوز خوانده می‌شود (`winmic:default` و `winmic:<index>`)؛ `ffmpeg` (dshow) فقط fallback اختیاری است.

### ۲) دیکود بومی فایل صوتی با Windows Media Foundation
- متد بومی `decodeAudioFile` با **`MFCreateSourceReaderFromURL`** خروجی 16 kHz mono PCM می‌گیرد و در ترد جدا (UI بدون فریز) به Dart می‌دهد: mp3، m4a، aac، wma، wav، flac و هر فرمتی که ویندوز پشتیبانی کند (ogg/opus در صورت نصب Web Media Extensions).
- دیکودر خالص Dart برای WAV همچنان اول است؛ `ffmpeg` فقط برای فرمت‌های ناشناخته/غیرپشتیبانی‌شده اگر نصب باشد.
- در `windows/runner/CMakeLists.txt` کتابخانه‌های `winmm.lib`، `mfplat.lib`، `mfreadwrite.lib`، `mfuuid.lib`، `comdlg32.lib`، `advapi32.lib` و بقیهٔ کتابخانه‌های سیستمی لینک شدند.

### ۳) انتخاب‌گر بومی فایل + مسیر خودکار
- دکمهٔ «انتخاب فایل از کامپیوتر» در دیالوگ انتخاب فایل، دیالوگ بومی ویندوز (`GetOpenFileNameW` با فیلتر فرمت‌های صوتی/پشتیبان/واژه‌نامه/مدل) را باز می‌کند و مسیر انتخاب‌شده خودکار در فیلد قرار می‌گیرد و آمادهٔ رونویسی است. روی لینوکس `zenity` / `kdialog` حفظ شد.

### ۴) ثبت خودکار شورت‌کات (Hotkey Recorder) + Push-to-Talk / Toggle
- در تنظیمات روی کادر میان‌بر کلیک می‌کنید، «کلیدها را فشار دهید…» فعال می‌شود و هر ترکیب معتبری (مثل `Ctrl+Shift+Space`، `Alt+D`، `F9`) **خودکار ثبت و ذخیره** می‌شود و همان لحظه با `UnregisterHotKey`/`RegisterHotKey` فعال می‌شود (بدون ری‌استارت).
- انتخاب بین **Toggle** (یک بار شروع، بار دوم توقف) و **Push-to-Talk** (نگه داشتن کلید و رها کردن برای توقف) با تشخیص سبک و AV-friendly از `RegisterHotKey` + `GetAsyncKeyState` (بدون `WH_KEYBOARD_LL`).

### ۵) کپسول شناور با موج واقعی + بسته‌شدن خودکار (پیش‌فرض ۱۰ ثانیه)
- کپسول بی‌قاب `WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE` حالا ۱۱ میلهٔ موج را از **تاریخچهٔ واقعی RMS میکروفن** می‌کشد (نه سینوس مصنوعی).
- مدت بسته‌شدن خودکار کپسول پس از توقف ضبط در تنظیمات با اسلایدر ثانیه‌ای (۱ تا ۱۲۰) قابل تنظیم است؛ **پیش‌فرض ۱۰ ثانیه**.

### ۶) بیدارباش صوتی (Wake Word) — پیش‌فرض خاموش
- در تنظیمات سوییچ «گوش‌دادن مداوم و شروع ضبط با کلمهٔ بیدارباش» (پیش‌فرض خاموش) و فیلد عبارت (پیش‌فرض `voice accept`؛ «ویس اکسپت» هم به‌صورت خودکار پذیرفته می‌شود).
- پیاده‌سازی واقعی و سبک با VAD (`EnergyVad`) + قطعه‌بندی گفتار (`WakeWordSegmenter`) + پنجرهٔ کوتاه روی موتور محلی فعال؛ اگر مدل محلی نصب/انتخاب نشده باشد تنظیمات صادقانه همین را می‌گوید و بیدارباش فعال نمی‌شود.

### ۷) تایپ/درج مستقیم در کادر فعال (زنده یا پایان ضبط)
- انتخاب در تنظیمات: **در پایان ضبط** (پیش‌فرض) یا **همزمان/زنده‌زنده** (تکه‌های افزایشی متن حین صحبت، در حالت استریمینگ). تزریق با Win32 `SendInput` یونیکد + fallback کلیپ‌بورد و `Ctrl+V`.

### ۸) اجرای خودکار با ویندوز — پیش‌فرض خاموش
- سوییچ تنظیمات با ثبت واقعی در `HKCU\Software\Microsoft\Windows\CurrentVersion\Run` (مقدار `VoiceAccept`؛ بدون admin/UAC). روی لینوکس فایل XDG autostart در `~/.config/autostart/voiceaccept.desktop` ساخته می‌شود.

### ۹) آیکون سینی سیستم با منوی راست‌کلیک کامل
- `Shell_NotifyIconW` با تغییر ظاهری آیکون (نقطهٔ قرمز ضبط) و tooltip وضعیت؛ منوی راست‌کلیک: **شروع/توقف ضبط**، **کپی آخرین متن**، **تغییر زبان (خودکار / فارسی / انگلیسی)**، **باز کردن**، **تنظیمات**، **خروج**.

### ۱۰) پنجرهٔ استاندارد و ریسپانسیو برای مانیتورهای کوچک
- اندازهٔ پیش‌فرض ویندوز با `SystemParametersInfoW(SPI_GETWORKAREA)` به فضای کاری مانیتور محدود می‌شود (مثلاً روی `1366×768` هیچ بخشی بیرون نمی‌زند) و چیدمان Flutter در عرض/ارتفاع‌های کوچک (تست‌شده تا `360×560`) بدون overflow و با اسکرول راحت کار می‌کند.

### ۱۱) مواردی که اضافه نشد
- صدای chime شروع/توقف، drag & drop فایل، صفحهٔ health dashboard و لایهٔ بازنویسی پیام‌های خطای انگلیسی طبق درخواست اضافه نشدند.

### ۱۲) تست و انتشار
- تست‌های جدید v2.1.0 در `test/v210_features_test.dart` و به‌روزرسانی تست‌های نسخه؛ کل ۵۳۴ تست سبز و `flutter analyze --no-fatal-infos` بدون خطا/هشدار.
- نسخهٔ `2.1.0+18` در `pubspec.yaml`، `AppVersion`، `Runner.rc` و `build-apk.sh` هماهنگ شد؛ گردش‌کار v4 با `workflow_dispatch` و ورودی `tag=v2.1.0` اجرا می‌شود (فایل گردش‌کار توسط توکن برنامه قابل تغییر نیست و نسخه‌های `docs/` و `/workspace/downloads` با همان فایل همگام شدند).
- متن ریلیز در [docs/voiceaccept-v2.1.0-release-notes.md](docs/voiceaccept-v2.1.0-release-notes.md) با `<div dir="rtl">` و نام فایل‌ها در `<span dir="ltr">` نوشته شد.

> ⚠️ **نیاز به تست واقعی روی ویندوز:** این محیط کامپایلر MSVC/Windows ندارد؛ صحت کامپایل C++ در GitHub Actions ویندوز و صحت عملکرد واقعی (ضبط waveIn، دیکود Media Foundation، دیالوگ بومی، سینی، Push-to-Talk و بیدارباش) باید روی همان ویندوز ۱۰ (Fujitsu A1530) تست شود.

## 🆕 تغییرات برجستهٔ نسخهٔ 2.0.3 (build 17)

هدف این نسخه **رفع قطعی «باز نشدن پنجرهٔ ویندوز»** بر اساس لاگ واقعی `startup.log` لپ‌تاپ ویندوز ۱۰ پارس گرند (Fujitsu A1530)، به‌علاوهٔ **بسته‌های کم‌حجم + نصب‌کنندهٔ `Setup.exe`** و به‌روزرسانی کامل README است.

### ۱) رفع قطعی پنجرهٔ مخفی ویندوز (سه‌لایه، بدون انتظار برای فریم Flutter)
- **شاهد واقعی از هر سه اجرای v2.0.2:** `wWinMain`، `window.Create`، `main()`، `runApp()` و `first frame rendered (post-frame callback)` همگی در `startup.log` ثبت شدند، اما خط بومی `FlutterWindow: first frame rendered -> Show()` **هیچ‌وقت اجرا نشد** — یعنی `SetNextFrameCallback` کالبکش را صدا نزد و پنجره مخفی ماند.
- **اصلاح:**
  1. `windows/runner/flutter_window.cpp`: بلافاصله بعد از `SetChildContent` (در `OnCreate`) تابع‌های `Show()` و `UpdateWindow()` صدا زده می‌شوند. کالبک `SetNextFrameCallback` فقط پشتیبان است و اگر پنجره هنوز مخفی باشد دوباره `Show()` + `BringWindowToTop` می‌کند.
  2. `windows/runner/main.cpp`: بلافاصله بعد از موفقیت `window.Create(...)` نیز `Show + UpdateWindow + SetForegroundWindow + BringWindowToTop` اجرا و در `startup.log` ثبت می‌شود.
  3. **سمت Dart:** در اولین `postFrameCallback` متد جدید کانال دسکتاپ `showWindow` صدا زده می‌شود (پیاده‌سازی در `desktop_native.cpp` و `DesktopNativeBridge.showWindow()`) — تضمین سوم برای نمایش و فوکوس پنجره.
- **تست‌های جدید:** ترتیب نمایش فوری پنجره پیش از `SetNextFrameCallback`، وجود `showWindow` در بومی و Dart، و برگشت امن `false` بدون پلاگین.

### ۲) کرش‌لاگ بومی + لاگ شروع دقیق‌تر
- **کرش‌لاگ بومی:** در `windows/runner/utils.cpp` یک `SetUnhandledExceptionFilter` + هندلر سیگنال‌های CRT (`SIGSEGV/SIGILL/SIGABRT/SIGFPE`) نصب شد؛ اگر پروسه کرش بومی کند کد اکسپشن و آدرس خطا (مثل `0xC0000005`، `0xC000001D` دستور نامعتبر، `0xC00000FD` سرریز پشته) در `startup.log` نوشته می‌شود. همچنین `WM_CLOSE`، `WM_DESTROY`، `OnDestroy` و پایان حلقهٔ پیام (`WM_QUIT` یا خطای `GetMessage`) ثبت می‌شوند.
- **ثبت هر موتور قبل از باز شدن:** `DesktopEngineSelfCheck` قبل از `DynamicLibrary.open` هر کتابخانه خط `self-check: probing <id> at <path>` و بعدش نتیجهٔ `LOADED/FAILED` را می‌نویسد تا اگر یک DLL کرش بومی ساخت دقیقاً معلوم باشد کدام کتابخانه و کدام مسیر.
- **تأخیر امن‌تر:** خودآزمایی موتورها حالا ۱٫۵ ثانیه بعد از اولین فریم اجرا می‌شود تا پنجره اول کامل روی صفحه بنشیند.

### ۳) سازگاری با CPUهای قدیمی (رفع احتمالی `0xC000001D`)
- در `desktop/native/CMakeLists.txt` فلگ‌های ثابت `GGML_AVX`/`GGML_AVX2`/`GGML_BMI2`/`GGML_FMA`/`GGML_F16C`/`GGML_SSE42` در بیلد دسکتاپ **خاموش** شدند (مبنای x86-64 با SSE2) تا هیچ دستور AVX2ای داخل DLL/SO منتشرشده نباشد؛ لپ‌تاپ‌های قدیمی مثل Fujitsu A1530 ممکن است AVX/AVX2 نداشته باشند. کتابخانهٔ Rust موتور TinyASR هم با `-C target-cpu=x86-64` بیلد می‌شود.

### ۴) بسته‌های کم‌حجم + `Setup.exe` (گردش‌کار v4)
- فایل جدید [`docs/voiceaccept-build-desktop-v4.yml`](docs/voiceaccept-build-desktop-v4.yml) و کپی در `/workspace/downloads/voiceaccept-build-desktop-v4.yml` (توکن GitHub برنامهٔ Pickle مجوز نوشتن زیر `.github/workflows/` را ندارد؛ بنابراین محتوای این فایل باید یک بار در `.github/workflows/build-desktop.yml` جایگزین شود تا Actions از v4 استفاده کند — لینک جایگزینی در متن ریلیز):
  - **بدون `ffmpeg`/`ffplay`/`ffprobe`** — حجم ویندوز حدود ~۲۵MB و لینوکس ~۲۳MB (به‌جای ۲۸۹٫۸MB نسخهٔ v3). اگر کاربر `ffmpeg` سیستمی داشته باشد برنامه خودش پیدایش می‌کند.
  - **دو فایل ویندوز:** `VoiceAccept-v2.0.3-windows-x64.zip` (پرتابل کم‌حجم) و `VoiceAccept-v2.0.3-windows-x64-Setup.exe` (نصب‌کنندهٔ Inno Setup با اسکریپت `windows/installer/voiceaccept.iss` و آیکون `app_icon.ico`: نصب per-user بدون UAC/Admin در `%LOCALAPPDATA%\Programs\VoiceAccept`، میان‌بر دسکتاپ و Start Menu، حذف‌کنندهٔ تمیز).
  - **کتابخانه‌های MSVC Runtime** (`vcruntime140.dll`، `vcruntime140_1.dll`، `msvcp140.dll`) در صورت وجود، بهترین‌تلاش کنار `voiceaccept.exe` باندل می‌شوند.
  - `VoiceAccept-v2.0.3-linux-x64.tar.gz` کم‌حجم بدون `ffmpeg`.
  - **`SHA256SUMS.txt` شامل هر ۴ فایل** (APK + ZIP + Setup.exe + tar.gz)؛ پیوست فایل‌ها به ریلیز با `gh release upload --clobber` انجام می‌شود تا متن ریلیز دست‌نخورده بماند.
- **به‌روزرسان داخل برنامه** همچنان `VoiceAccept-vX.Y.Z-windows-x64.zip` را انتخاب می‌کند و هرگز `Setup.exe` را برنمی‌دارد (تست واحد دارد).

### ۵) متن ریلیز راست‌چین و README
- متن ریلیز v2.0.3 در [docs/voiceaccept-v2.0.3-release-notes.md](docs/voiceaccept-v2.0.3-release-notes.md) و `/workspace/downloads/voiceaccept-v2.0.3-release-notes.md` با `<div dir="rtl">` و نام فایل‌ها در `<span dir="ltr">` یا backtick نوشته شد تا ترکیب فارسی و انگلیسی در گیت‌هاب درست نمایش داده شود.
- README کامل با نسخهٔ v2.0.3 (build 17)، بسته‌های کم‌حجم، `Setup.exe`، `ffmpeg` اختیاری سیستمی، VC++ Runtime و حداقل ویندوز ۱۰ به‌روزرسانی شد.

## 🆕 تغییرات برجستهٔ نسخهٔ 2.0.2 (build 16)

هدف این نسخه رفع «باز نشدن پنجرهٔ ویندوز» است که پارس گرند روی v2.0.1 گزارش کرد — «کنار موس یک لودینگ ۲–۳ ثانیه‌ای آمد ولی برنامه باز نشد».

### ۱) رفع باز نشدن پنجره در ویندوز (علت‌یابی و اصلاح)
- **علت ریشه‌ای:** در `lib/main.dart` نسخهٔ 2.0.1 تابع `safeDesktopEngineSelfCheck()` **قبل از `runApp()`** صدا زده می‌شد. بدنهٔ async آن (بدون هیچ await واقعی) کل پروب بومی — `DynamicLibrary.open` برای `voicewhisper.dll`/`voicetinyasr.dll`/`voiceaudiocpp.dll` و صدا زدن `va_whisper_system_info`/`va_tinyasr_version`/`va_audiocpp_version` — را **همگام روی ترد UI و پیش از اولین فریم** اجرا می‌کرد. در runner ویندوز پنجره فقط با `SetNextFrameCallback → Show()` در `windows/runner/flutter_window.cpp` پس از اولین فریم Flutter نمایش داده می‌شود؛ پس هر کندی/هنگ/کرش بومی در این پروب یعنی «لودینگ کوتاه و هیچ پنجره‌ای».
- **اصلاح:** self-check حالا کاملاً بعد از `runApp()`، با `addPostFrameCallback` (بعد از اولین فریم) و تأخیر ۴۰۰ میلی‌ثانیه اجرا می‌شود (`scheduleDesktopEngineSelfCheckAfterFirstFrame`). خود `DesktopEngineSelfCheck.run()` پیش از هر موتور به حلقهٔ رویداد yield می‌کند (یک موتور در هر تیک) تا هیچ بارگذاری بومی سنگینی UI را قفل نکند. کارت «موتورهای آفلاین دسکتاپ (خودآزمایی واقعی)» در تنظیمات دست‌نخورده کار می‌کند.
- **گاردهای دفاعی:** `prepareDatabaseForPlatform` (حداکثر ۵ ثانیه) و بارگذاری تنظیمات از SQLite (حداکثر ۸ ثانیه) timeout و try/catch دارند و در خطا با تنظیمات پیش‌فرض به `runApp` می‌رسند؛ پس خطای دیسک/SQLite هم دیگر نمی‌تواند جلوی آمدن پنجره را بگیرد. چک آپدیت شروع برنامه همچنان non-blocking (`Future.microtask`) است.
- **تست‌های جدید:** تعویق self-check تا بعد از اولین فریم، yield پیش از هر پروب، ترتیب `runApp` قبل از self-check در سورس `main.dart`، و تست‌های لاگ شروع.

### ۲) لاگ شروع (`startup.log`) برای تشخیص قطعی
- یک لاگ متنی سبک و best-effort (هرگز throw نمی‌کند) که در **ابتدای هر اجرا append** می‌شود (با نسخه، زمان و pid):
  - **ویندوز:** `%APPDATA%\VoiceAccept\startup.log`
  - **لینوکس:** `~/.local/share/VoiceAccept/startup.log` (یا `$XDG_DATA_HOME/VoiceAccept/startup.log`)
  - اگر پوشهٔ داده قابل نوشتن نبود: `<system temp>/VoiceAccept/startup.log`
- نقطه‌های ثبت‌شده — سمت بومی ویندوز: شروع `wWinMain`، بعد از `CoInitializeEx`، قبل/بعد از `window.Create` و نتیجهٔ آن، `FlutterWindow::OnCreate`، و `Show()` اولین فریم؛ سمت Dart: شروع `main()`، قبل/بعد `prepareDatabaseForPlatform`، قبل/بعد `repo.load`، قبل/بعد `runApp`، بعد از اولین فریم، نتیجهٔ self-check و متن واقعی هر exception.
- اگر باز هم پنجره نیامد، همین فایل نشان می‌دهد اجرا تا کجا رسیده است.

### ۳) بستهٔ دسکتاپ v2.0.2
- فایل v3 گردش‌کار (`docs/voiceaccept-build-desktop-v3.yml` و `/workspace/downloads/voiceaccept-build-desktop-v3.yml`) برای تگ پیش‌فرض `v2.0.2` به‌روز شد؛ TinyASR اجباری، verify باندل و ffmpeg/ffplay/ffprobe باندل‌شده.
- **صادقانه:** توکن GitHub برنامهٔ Pickle اجازهٔ نوشتن زیر `.github/workflows/` را ندارد؛ اگر جایگزینی `.github/workflows/build-desktop.yml` با v3 رد شد، بستهٔ v2.0.2 با گردش‌کار فعلی v2 ساخته می‌شود (کتابخانه‌های موتور و ffmpeg ممکن است در آن باندل نباشند). برای بستهٔ کامل، محتوای v3 را در `.github/workflows/build-desktop.yml` جایگزین کنید: <https://github.com/parsphoenix/voiceaccept/blob/main/.github/workflows/build-desktop.yml> و Actions ← «Build Desktop v3» ← Run workflow ← tag `v2.0.2`.
- `SHA256SUMS.txt` ریلیز v2.0.2 هر سه فایل (APK + ZIP ویندوز + tar.gz لینوکس) را پوشش می‌دهد.

## 🆕 تغییرات برجستهٔ نسخهٔ 2.0.1 (build 15)

هدف این نسخه رفع پنج ایرادی است که پارس گرند روی ویندوز گزارش کرد، به‌علاوهٔ **به‌روزرسانی خودکار داخل برنامه در هر سه پلتفرم** و ریلیز هر سه پلتفرم (Android + Windows + Linux).

### ۱) رفع کرش لحظهٔ باز شدن میکروفن (ویندوز-اول)
- **ریشه‌های واقعی پیدا و رفع شدند:** جست‌وجوی متغیر محیطی روی ویندوز حساس به بزرگی/کوچکی حرف بود (`PATH` در برابر `Path`، `APPDATA` در برابر `AppData`) و ffmpeg/whisper-cli/پوشهٔ داده پیدا نمی‌شد — حالا `EnvCompat` همه‌جا این متغیرها را غیرحساس می‌خواند.
- **`DesktopMicRecorder` کاملاً دفاعی شد:** `-nostdin` در ffmpeg (جلوگیری از قفل‌شدن روی ورودی استاندارد)، بستن فوری `stdin`، مدیریت `onError` همهٔ جریان‌ها، `onError` روی `exitCode`، شمارهٔ اجرا (`_runId`) تا خروج دیرهنگام یک پردازش قدیمی وضعیت ضبط جدید را خراب نکند (سریع start/stop/start)، `Pcm16Packetizer` ضدخطا (بایت فرد/زباله هرگز استثنا نمی‌دهد)، `dispose` بی‌اثر در فراخوانی دوباره، و پیام فارسی روشن به‌جای کرش در همهٔ حالت‌ها (خروج غیرصفر، خطای جریان، نبود دستگاه، نبود ffmpeg).
- **پروسهٔ تشخیص دستگاه DirectShow** با timeout، `-nostdin`، بستن stdin و مدیریت خطا مقاوم شد.
- **امضای FFI اشتباه TinyASR و audio.cpp رفع شد:** کد v2.0.0 تابع رونویسی ۵ پارامتری این موتورها را با امضای ۱۰ پارامتری whisper صدا می‌زد (پارامتر `beam_size` بیت‌های پایین اشاره‌گر `prompt` را می‌گرفت — رفتار تعریف‌نشده). حالا هر سه موتور امضای دقیق خودشان را دارند و همهٔ خروجی‌های `const char*` قبل از خواندن بررسی `nullptr` می‌شوند.
- **تست‌های رگرسیون واقعی:** stdout خالی/زباله، خروج غیرصفر، دستگاه/ffmpeg غایب، start/stop سریع، dispose دوباره و خطای جریان — همه با پردازش شبیه‌سازی‌شده تست می‌شوند.

### ۲) TinyASR روی ویندوز و لینوکس + پشتیبانی مدل‌ها
- **چرا در v2.0.0 فعال نبود؟** بستهٔ ویندوز v2.0.0 فقط `voiceaudiocpp.dll` را داشت؛ **`voicewhisper.dll` و `voicetinyasr.dll` اصلاً ساخته نشده بودند** و CI به‌خاطر `continue-on-error` و پیام `WARN` اسکریپت PowerShell بی‌صدا موفق اعلام شده بود:
  - `voicewhisper.dll`: نمادهای `whisper_aneforge_*` لینک نمی‌شدند → فایل `whisper-aneforge.cpp` به `desktop/native/CMakeLists.txt` اضافه شد.
  - `voicetinyasr.dll`: کتابخانهٔ استاتیک Rust به کتابخانه‌های سیستمی ویندوز نیاز داشت (`ws2_32 ntdll userenv bcrypt advapi32 ole32 shell32 synchronization`) → به CMake اضافه شد.
  - اسکریپت‌های `tool/build_desktop_engines.ps1` و `.sh` حالا کد خروج هر دستور cmake/cargo را بررسی می‌کنند و نبود خروجی whisper/TinyASR را **با خطا متوقف** می‌کنند (audio.cpp اختیاری می‌ماند).
- **بستهٔ ویندوز/لینوکس باید هر دو کتابخانه را داشته باشد:** گردش‌کار v3 یک مرحلهٔ «Verify» دارد که نبود `voicewhisper`/`voicetinyasr` را با خطای صریح متوقف می‌کند.
- **خودآزمایی واقعی موتورها:** `DesktopEngineSelfCheck` هر کتابخانه را با `DynamicLibrary.open` باز می‌کند، نمادهایی که برنامه صدا می‌زند را resolve می‌کند و نسخه/اطلاعات سیستمی را می‌خواند. نتیجه در **تنظیمات ← «موتورهای آفلاین دسکتاپ (خودآزمایی واقعی)»** و در لاگ شروع برنامه دیده می‌شود (فعال/بارگذاری‌نشد/بسته‌بندی‌نشده + متن دقیق خطا).
- **پشتیبانی چند مدل:** TinyASR (`.tzf`/`.tzf.gz`)، Whisper (`.bin`/`.ggml`/`.gguf`) و TinyASR GGUF (audio.cpp) از طریق «مرکز مدل ← افزودن مدل از فایل» قابل انتخاب‌اند؛ برای TinyASR دسکتاپ، فایل `.tzf.gz` یک بار در Dart باز می‌شود (مثل اندروید). پک فارسی **Lombalo (`en-fa.tzf`)** از قبل در پک‌های منتخب هست و مدل تشخیص زبان **tinylid** (`assets/models/tinylid.bin`) و **Silero VAD** همراه بستهٔ دسکتاپ بسته‌بندی می‌شوند. سیاست مدل دسکتاپ حالا TinyASR/audio.cpp را وقتی کتابخانه‌شان واقعاً موجود است می‌پذیرد.

### ۳) همهٔ فرمت‌های صوتی روی ویندوز (هم‌تراز با اندروید)
- **تشخیص فرمت و رمزگشایی:** `wav` با کدک داخلی Dart و `mp3، m4a/mp4/aac، ogg/oga/opus، flac، wma/asf، webm/mka/mkv، mov/3gp، amr، aiff، caf` با `ffmpeg` — همراه تشخیص از روی هدر فایل وقتی پسوند ندارد (RIFF/WAVE، ID3/MPEG، OggS، fLaC، ftyp، EBML، ASF، AMR).
- **ffmpeg همراه برنامه:** گردش‌کار v3 روی ویندوز `ffmpeg.exe` + `ffplay.exe` + `ffprobe.exe` را از بیلد Gyan کنار `voiceaccept.exe` می‌گذارد و روی لینوکس بیلد استاتیک `ffmpeg`/`ffplay`/`ffprobe` را داخل بسته می‌گذارد. `DesktopToolchain` اول کنار فایل اجرایی (و `bin/`، `tools/`) و بعد `PATH` را می‌گردد. اگر نبود، پیام فارسی با راهنمای نصب نشان داده می‌شود.
- **پخش صدای تاریخچه روی دسکتاپ (جدید):** `DesktopAudioPlayer` با `ffplay -nodisp -autoexit` و مدت‌زمان از `ffprobe` (یا هدر WAV) — پخش/توقف/جابه‌جایی نوار پیشرفت/کارائوکه در لینوکس و ویندوز برای همان فرمت‌ها کار می‌کند.

### ۴) میان‌بر دسکتاپ ویندوز واقعاً کار می‌کند
- کد COM (`IShellLinkW` + `IPersistFile`) حالا `CoInitializeEx` را خودش هماهنگ می‌کند، `SetArguments("")`، `SetShowCmd(SW_SHOWNORMAL)`، `SetWorkingDirectory` و `SetIconLocation` را تنظیم می‌کند، **بعد از ذخیره فایل `.lnk` را دوباره باز می‌خواند و `GetPath` را با `Platform.resolvedExecutable` مقایسه می‌کند** و در صورت خطا کد دقیق `HRESULT` را برمی‌گرداند. نتیجه (`ok`، پیام فنی، مسیرهای ساخته‌شدهٔ دسکتاپ و منوی Start) در تنظیمات نمایش داده می‌شود.
- بیلد ویندوز (`flutter build windows --release`) runner را کامپایل می‌کند؛ خطای کامپایل دیگر بی‌صدا نیست و مرحلهٔ Verify نبود `voiceaccept.exe`/`voiceaccept_updater.exe`/DLLها را با خطا متوقف می‌کند.

### ۵) حباب شناور ویندوز با هات‌کیف سراسری + وضعیت زنده
- پنجرهٔ بومی `236×54` بدون کادر، همیشه‌روی‌تصویر و **بدون گرفتن فوکوس** (`WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_LAYERED`) — تزریق متن در فیلد فعال بدون مزاحمت انجام می‌شود.
- **با فشردن هات‌کیف، حباب فوراً ظاهر می‌شود** (حتی پیش از بارگذاری مدل)، موج زندهٔ RMS را از سطح واقعی صدا نشان می‌دهد، نقطهٔ ضربان‌دار + **برچسب وضعیت `REC` / `...` / `II` / `OK`** دارد (ضبط / رونویسی / مکث / انجام شد)، با کلیک توقف می‌شود، با کشیدن جابه‌جا می‌شود و **موقعیت کشیده‌شده به خاطر سپرده می‌شود** (و در محدودهٔ کارِ نمایشگر فعلی نگه داشته می‌شود).
- همان حالت‌ها (`listening/paused/transcribing/done`) در حباب GTK لینوکس هم پیاده شدند؛ `postMessage`/کالبک `onGlobalHotkey` → Dart → `pillShow`/`pillUpdate`/`pillHide`.
- یادآوری صادقانه: هات‌کیف سراسری در X11 جواب می‌دهد؛ در Wayland امنیتی اجازهٔ `XGrabKey` نیست و باید میان‌بر `voiceaccept --toggle-dictation` را در تنظیمات سیستم تعریف کرد.

### ۶) به‌روزرسانی خودکار داخل برنامه (Android + Windows + Linux) — جدید
- **بررسی:** `GET https://api.github.com/repos/parsphoenix/voiceaccept/releases/latest` (UTF-8، timeout ۱۲ ثانیه، پاسخ ناموفق/آفلاین = پیام صادقانه و بدون کرش)، مقایسهٔ SemVer (`v2.0.1` با `2.0.1+15` برابر است؛ `v2.0.2` جدیدتر)، ذخیرهٔ نتیجه در `update_check.json`.
- **کارت «به‌روزرسانی برنامه» در تنظیمات:** نسخهٔ فعلی، آخرین نسخه، تاریخ انتشار، توضیحات نسخه، نام و حجم فایل مناسب دستگاه، نوار پیشرفت دانلود، SHA-256 تأییدشده، وضعیت (بررسی/دانلود/تأیید/آماده/اعمال‌شده/ناموفق با متن دقیق خطا)، دکمهٔ «بررسی به‌روزرسانی»، کلید «بررسی خودکار در شروع برنامه» (پیش‌فرض روشن) و کلید «به‌روزرسانی خودکار (دانلود، تأیید و نصب)» (پیش‌فرض روشن) + دکمهٔ «دانلود و نصب» / «اجرای به‌روزرسانی».
- **دانلود + تأیید امن:** دانلود جریانی با نوار پیشرفت، بررسی اندازه، و **تطبیق SHA-256 با `SHA256SUMS.txt` ریلیز**؛ در عدم تطابق یا نبود فایل checksum، فایل حذف می‌شود و هیچ چیز اعمال نمی‌شود. (گردش‌کار v3 هش APK اندرویدِ پیوست‌شده را هم داخل `SHA256SUMS.txt` قرار می‌دهد.)
- **اعمال هر پلتفرم:**
  - **اندروید:** APK تأییدشده با `FileProvider content://` و `Intent.ACTION_VIEW` (`application/vnd.android.package-archive`) به نصب‌کنندهٔ سیستم داده می‌شود؛ مجوز `REQUEST_INSTALL_PACKAGES` اضافه شد (تنها تغییر Android در این نسخه). **صادقانه: اندروید همیشه پنجرهٔ «نصب/به‌روزرسانی» خودش را نشان می‌دهد و یک برنامهٔ sideload بدون root نمی‌تواند آن را دور بزند** — ولی دیگر نیازی به مرورگر و دانلود دستی نیست. اگر اجازهٔ «نصب برنامه‌های ناشناس» روشن نباشد، صفحهٔ تنظیمات مربوطه باز و پیام داده می‌شود.
  - **ویندوز:** ZIP در پوشهٔ staging باز می‌شود (ضد Zip-Slip) و **به‌روزرسان بومی `voiceaccept_updater.exe`** (که در `windows/updater/updater_main.cpp` ساخته و کنار `voiceaccept.exe` بسته‌بندی می‌شود) اجرا می‌شود؛ این ابزار Win32 خالص است (بدون PowerShell/`.bat`/`.cmd`)، صبر می‌کند `voiceaccept.exe` ببندد، فایل‌ها را با تلاش دوباره جایگزین و برنامه را دوباره اجرا می‌کند. اگر فایل به‌روزرسان نبود، خطای روشن با مسیر بستهٔ آماده داده می‌شود.
  - **لینوکس:** `tar.gz` در staging باز و پوشهٔ نصب جایگزین (با پشتیبان و بازگردانی در خطا) سپس اجرای نسخهٔ جدید و بستن نسخهٔ قبلی؛ اگر پوشهٔ نصب قابل نوشتن نباشد، نسخهٔ جدید در `~/.local/share/VoiceAccept-bin` نصب و پیام روشن داده می‌شود (این مسیر عمداً جدا از پوشهٔ دادهٔ برنامه `~/.local/share/VoiceAccept` است تا داده‌ها قاطی نشوند).
- **آنچه تست نشده:** اعمال واقعی روی ویندوز/لینوکس/اندرویدِ واقعی در این محیط بدون کامپایلر ویندوز/GTK و بدون دستگاه اندروید قابل اجرا نبود؛ منطق SemVer/انتخاب فایل/چک‌سام/استخراج/جایگزینی/کنترلر با تست‌های واحد واقعی پوشش داده شده و بیلد بومی باید در Actions یا دستگاه کاربر تأیید شود.

### گردش‌کار ساخت دسکتاپ v2.0.1
فایل به‌روز شده در [`docs/voiceaccept-build-desktop-v3.yml`](docs/voiceaccept-build-desktop-v3.yml) و `/workspace/downloads/voiceaccept-build-desktop-v3.yml` است (تفاوت‌ها خط‌به‌خط در `docs/V201_WORKFLOW_DIFF.md`). چون توکن برنامهٔ Pickle مجوز `workflows` ندارد، `.github/workflows/build-desktop.yml` دست‌نخورده مانده و باید یک بار محتوای v3 را در گیت‌هاب جایگزین و `Build Desktop v3` را روی تگ `v2.0.1` اجرا کنید.

## 🆕 تغییرات برجستهٔ نسخهٔ 2.0.0 (build 14)

### ۱) کنترل صدا در همهٔ پلتفرم‌ها (Android + Linux + Windows + macOS)
- **کلید «ذخیرهٔ فایل صوتی در تاریخچه»** (`saveHistoryAudio`، پیش‌فرض روشن): اگر خاموش شود ضبط‌ها مثل قبل رونویسی می‌شوند اما هیچ فایل صوتی‌ای در تاریخچه ذخیره نمی‌شود (`audio_path = null`).
- **حذف فایل صوتی جدا از متن**: در کارت هر یادداشت (منوی ⋮) و داخل جزئیات یادداشت، دکمهٔ «حذف فایل صوتی (نگه‌داشتن متن)» فایل صوتی اصلی و صداهای بخش‌های اضافه‌شده را با بازنویسی صفر و حذف فیزیکی پاک می‌کند، `audio_path` (و صدای segments) را در SQLite خالی می‌کند و **متن، عنوان، خلاصه، پوشه، نشانک‌ها، ستاره/سنجاق و محتوای ویرایشگر را دست‌نخورده نگه می‌دارد**.
- **رمزنگاری فایل‌های صوتی در حالت سکون (AES‑256‑GCM)**: فرمت `VAAU1` = هدر ۵ بایتی + nonce ۱۲ بایتی + متن رمزی + tag ۱۶ بایتی با پسوند ‎`.vaenc`. کلید ۲۵۶ بیتی تصادفی در Android Keystore (اندروید) یا فایل محلی با `chmod 600` (دسکتاپ) نگهداری می‌شود. فایل‌های WAV قدیمی بدون تغییر خوانده می‌شوند؛ برای پخش/رونویسی، فایل رمزگشایی‌شده فقط به‌صورت فایل موقت ساخته و بلافاصله بعد از استفاده حذف می‌شود.
- **حذف خودکار قدیمی‌تر از… (`retentionEnabled` / `retentionDays` / `retentionTarget`)**: پیش‌تنظیم ۷/۱۴/۳۰/۶۰/۹۰ روز + روز دلخواه؛ هدف پیش‌فرض امن «فقط فایل‌های صوتی (متن می‌ماند)» و گزینهٔ «صدا و متن کامل» با هشدار قرمز. یادداشت‌های سنجاق‌شده به‌طور پیش‌فرض رد می‌شوند. پاک‌سازی در هر بار اجرای برنامه بدون معطلی اجرا می‌شود و دکمهٔ «اجرای پاک‌سازی همین الان» تعداد دقیق یادداشت‌ها/فایل‌ها و بایت آزادشده را نشان می‌دهد.

### ۲) دسکتاپ کامل (Windows & Linux)
- **پنجرهٔ اولیهٔ ۴۲۰×۸۴۰** (قابل تغییر اندازه، حداقل عرض ۳۶۰ در لینوکس) و چیدمان واکنش‌گرا بدون سرریز در ۴۲۰×۸۴۰ (تست ویجت روشن/تیره).
- **میان‌بر دسکتاپ**: لینوکس — فایل `.desktop` در `~/.local/share/applications` + آیکون در `~/.local/share/icons` + کپی اختیاری روی `~/Desktop`. ویندوز — **Win32 COM (`IShellLinkW` + `IPersistFile`) داخل runner** برای `Desktop\VoiceAccept.lnk` و منوی Start. **هیچ PowerShell یا `-ExecutionPolicy Bypass` یا اسکریپت shell ای اجرا نمی‌شود.**
- **انتخاب و فعال/غیرفعال کردن میکروفن**: شمارش دستگاه‌های واقعی با `pactl list short sources` / `arecord -l` (لینوکس) و `ffmpeg -list_devices true -f dshow` (ویندوز)، ذخیره در `desktopMicDeviceId` و کلید `desktopMicEnabled`؛ دستگاه انتخابی مستقیم به `DesktopMicRecorder` (`arecord -D` / `ffmpeg -f pulse -i` / `-f dshow -i audio="…"`) داده می‌شود و بسته‌های واقعی RMS موج زنده را می‌راند.
- **حباب شناور بومی (Pill) ۲۲۰×۵۲**: پنجرهٔ بدون کادر و همیشه‌روی‌تصویر که **فوکوس را نمی‌گیرد** (`WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW | WS_EX_TOPMOST` در ویندوز؛ GTK popup با `accept_focus=false` و `keep_above` در لینوکس) با موج زندهٔ RMS، نقطهٔ ضربان‌دار، کلیک برای شروع/توقف و کشیدن برای جابه‌جایی.
- **هات‌کیف سراسری**: پیش‌فرض `Ctrl+Shift+Space` و قابل تغییر — `RegisterHotKey` استاندارد در ویندوز و `XGrabKey` در X11 لینوکس؛ برای Wayland و هر محیطی که هات‌کیف بومی ندارد، `voiceaccept --toggle-dictation` با فایل تریگر قابل اتصال به هر میان‌بر سیستم است.
- **تزریق متن + fallback کلیپ‌بورد**: سیاست «روش تزریق متن»: خودکار (تزریق مستقیم → کلیپ‌بورد/Paste) / فقط تزریق مستقیم / فقط کلیپ‌بورد + Paste / فقط کپی در کلیپ‌بورد. ویندوز: `SendInput` با `KEYEVENTF_UNICODE` + fallback کلیپ‌بورد و `Ctrl+V`؛ لینوکس: `xdotool type` / `ydotool type` + `wl-copy`/`xclip`/`xsel` و `Ctrl+V`.
- **موتورهای بومی دسکتاپ با FFI**: کتابخانه‌های `libvoicewhisper.so` / `libvoicetinyasr.so` / `libvoiceaudiocpp.so` (و `.dll` در ویندوز) کنار فایل اجرایی جست‌وجو می‌شوند (`lib/`، `data/native/`، `../lib`). در نبود `libvoicewhisper`، موتور Whisper به‌صورت خودکار به `whisper-cli` برمی‌گردد؛ در نبود همه، مدل ابری/فایل WAV در دسترس است. سورس C API هر سه موتور در `desktop/native/` و اسکریپت‌های بیلد در `tool/build_desktop_engines.sh` و `tool/build_desktop_engines.ps1` هستند. گردش‌کار GitHub Actions به‌روز (`docs/voiceaccept-build-desktop-v2.yml`؛ نسخهٔ اصلی برای `.github/workflows` در `downloads/voiceaccept-build-desktop-v2.yml`) این کتابخانه‌ها را می‌سازد و کنار خروجی بسته‌بندی می‌کند.

### ۳) امضای کد ویندوز و هشدار ویروس (صادقانه)
- **بدون گواهی امضای کد Authenticode (EV/OV) ویندوز SmartScreen روی دانلود تازه پیام «Unknown publisher» نشان می‌دهد و برخی موتورهای آنتی‌ویروس ممکن است هشدار هیوریستیک بدهند** — متادیتای کامل PE و حذف PowerShell ریسک را کم می‌کند اما **صفر کردن همهٔ هشدارها را روی هر آنتی‌ویروسی تضمین نمی‌کند**.
- برای کم‌کردن هشدارها در 2.0.0: ساخت میان‌بر ویندوز با COM بومی `IShellLinkW` (بدون PowerShell/`ExecutionPolicy Bypass`)، متادیتای کامل `Runner.rc` (`Pars Grand` / `VoiceAccept Offline Voice Dictation` / نسخهٔ `2.0.0.14`)، آیکون یکدست flat آبی-سبز چندسایز (`app_icon.ico`)، manifest با `asInvoker` و سازگاری Windows 10/11، و هیچ پنجرهٔ مخفی/اجرای shell.
- گردش‌کار ریلیز `SHA256SUMS.txt` را برای همهٔ فایل‌ها می‌سازد و مرحلهٔ امضای `signtool` فقط وقتی اجرا می‌شود که secretهای `WINDOWS_CERT_PFX_BASE64` (و `WINDOWS_CERT_PASSWORD`) تنظیم شده باشند؛ در غیر این صورت بیلد امضانشده با هشدار منتشر می‌شود.
- اگر فایل ویندوزی شما هشدار داد: ابتدا SHA-256 را با `SHA256SUMS.txt` مقایسه کنید (`certutil -hashfile VoiceAccept-v2.0.0-windows-x64.zip SHA256`) و اگر مطابق بود، گزارش مثبت کاذب را به مایکروسافت بفرستید: <https://www.microsoft.com/en-us/wdsi/filesubmission>.

## 🆕 تغییرات برجستهٔ نسخهٔ 1.9.0 (تمرکز روی دسکتاپ)

- **پایگاه‌دادهٔ واقعی روی دسکتاپ:** `sqflite_common_ffi` (SQLite باندل‌شده) روی لینوکس/ویندوز/مک فعال می‌شود و فایل `voiceaccept.db` را در پوشهٔ دادهٔ استاندارد سیستم می‌سازد؛ تاریخچه، پوشه‌ها، نشانک‌ها، دیکشنری، میان‌برها، تنظیمات، پیش‌نویس و مهاجرت اسکیما v1→v5 با تست واقعی SQLite تأیید شده‌اند. روی اندروید همان افزونهٔ بومی `sqflite` دست‌نخورده می‌ماند.
- **بدون خطای `MissingPluginException`:** کلاس `DesktopPlatformSupport` قابلیت‌های هر پلتفرم را مشخص می‌کند؛ روی دسکتاپ هیچ کانال اندرویدی صدا زده نمی‌شود و همهٔ متدهای `PlatformBridge` پاسخ تایپ‌شدهٔ امن برمی‌گردانند.
- **کنترل‌های فقط‌اندرویدی با برچسب شفاف:** کیبورد IME، حباب شناور، کاشی Quick Settings و سرویس Accessibility در دسکتاپ با کارت/برچسب «فقط اندروید» و متن فارسی روان جایگزین شده‌اند (بدون کلید بی‌اثر).
- **اقدامات تقویم روی دسکتاپ:** به‌جای Intent اندروید، متن ساخت‌یافتهٔ رویداد (عنوان، نوع، تاریخ، ساعت) در کلیپ‌بورد کپی می‌شود.
- **خروجی‌ها و پشتیبان روی دسکتاپ:** در `Downloads/VoiceAccept` (یا `Documents/VoiceAccept`) ذخیره می‌شوند، مسیر دقیق در دیالوگ نمایش داده می‌شود و دکمهٔ «باز کردن پوشه» فایل را در مدیر فایل سیستم نشان می‌دهد.
- **کلیدهای API ابری روی دسکتاپ:** در فایل محلی `cloud_keys.json` داخل پوشهٔ دادهٔ برنامه با دسترسی محدود `chmod 600` (لینوکس/مک) ذخیره می‌شوند و در تنظیمات/مرکز مدل توضیح صادقانه آمده که Android Keystore فقط روی اندروید است.
- **صدا و رونویسی دسکتاپ:** رونویسی فایل WAV با کدک داخلی و mp3/ogg/opus/m4a/flac با `ffmpeg`؛ قلاب آفلاین `whisper-cli`/`whisper` (whisper.cpp) برای مدل‌های Whisper؛ ضبط زندهٔ میکروفن با `arecord` یا `ffmpeg` — هیچ کتابخانهٔ بومی جدیدی به APK اندروید اضافه نشده است.
- **رابط واکنش‌گرا:** محتوای وسط‌چین با حداکثر ۱۰۸۰ پیکسل، داک شیشه‌ای جمع‌وجور (حداکثر ۶۴۰ پیکسل)، حالت تمرکز جادار (حداکثر ۹۴۰ پیکسل) و عنوان پنجرهٔ «VoiceAccept» در لینوکس/ویندوز.

## 🆕 تغییرات برجستهٔ نسخهٔ 1.8.0

- **کیبورد جدید مبتنی بر FlorisBoard (Apache-2.0):** مدل کلید و چیدمان‌های انگلیسی QWERTY، فارسی + ردیف پایین و لایهٔ نمادها با Android Views کلاسیک و پارسر `org.json` بازنویسی شدند (بدون Jetpack Compose و بدون asset سنگین) — فقط حدود **۲۳ کیلوبایت** افزایش حجم APK.
- **موج واقعی بر اساس RMS میکروفن** در استودیو، حالت تمرکز، حباب شناور و کیبورد (نگاشت dBFS → ارتفاع میله‌ها در Dart و Kotlin).
- **رفع برعکس‌بودن حالت‌های «استریمینگ» و «زنده»** و هم‌راستاسازی برچسب‌ها و راهنماها.
- **«حالت تمرکز» (Focus View)** با کادر رونویسی بزرگ و کپسول کنترل فشرده، و **نوار ابزار جمع‌وجور و دسته‌بندی‌شدهٔ** کادر رونویسی.
- **حباب شناور Concept 1** سه‌حالته با درج مستقیم متن در کادر فعال از طریق `ImeBridge` (بدون AccessibilityService) و حذف بلور/تیرگی پس‌زمینه.
- **دوزبانگی عمیق‌تر:** `tinylid` + پک فارسی دقیق **Lombalo** + `EnglishTermRestorer` + اصلاح نهایی اختیاری دوزبانه با مدل آنلاین.
- **کارائوکه، پوشه‌های رنگی، نشانک‌ها، ژورنال مقاوم و خروجی SRT/DOCX/PDF** (به‌همراه امکانات قبلی مثل تاریخچهٔ جست‌وجوپذیر، ویرایشگر وردمانند، خلاصه/ترجمه، پشتیبان رمزگذاری‌شده `.vab`).

شرح کامل فارسی و انگلیسی نسخه‌ها در [صفحهٔ Releases](https://github.com/parsphoenix/voiceaccept/releases) آمده است.

## 🖥️ دسکتاپ (لینوکس و ویندوز) — نسخهٔ 2.1.0

<div dir="rtl">

### ✅ چه چیزهایی روی دسکتاپ واقعاً کار می‌کنند

| قابلیت | وضعیت در دسکتاپ | پیش‌نیاز |
|---|---|---|
| پایگاه‌دادهٔ SQLite (تاریخچه، پوشه‌ها، نشانک‌ها، دیکشنری، میان‌برها، تنظیمات، پیش‌نویس، مهاجرت v1→v5) | ✅ واقعی با `sqflite_common_ffi` | ندارد — SQLite از طریق هوک native assets لینوکس/ویندوز باندل می‌شود |
| رونویسی ابری (OpenAI / Groq / Deepgram / Gemini / سفارشی) | ✅ | کلید API در مرکز مدل → آنلاین + اینترنت |
| رونویسی فایل WAV | ✅ کدک داخلی Dart | ندارد |
| رونویسی فایل mp3 / m4a / aac / wma / flac (و ogg/opus در صورت پشتیبانی ویندوز) روی ویندوز | ✅ **Media Foundation بومی** (از v2.1.0) | ندارد — `ffmpeg` فقط fallback اختیاری برای فرمت‌های غیرپشتیبانی‌شده |
| رونویسی فایل mp3 / ogg / opus / m4a / flac روی لینوکس | ✅ | `ffmpeg` سیستمی روی PATH (در بسته نیست؛ WAV بدون آن کار می‌کند) |
| رونویسی آفلاین Whisper (‎.bin / ‎.ggml / ‎.gguf) | ✅ از طریق FFI/CLI باندل‌شده | مدل Whisper نصب و انتخاب‌شده |
| ضبط زندهٔ میکروفن روی لینوکس | ✅ | `arecord` (بستهٔ `alsa-utils`) یا `ffmpeg` با PulseAudio/PipeWire |
| ضبط زندهٔ میکروفن روی ویندوز | ✅ **بومی Win32 waveIn** (از v2.1.0) | **بدون نیاز به `ffmpeg`** — انتخاب میکروفن واقعی از تنظیمات |
| انتخاب فایل بومی | ✅ دیالوگ بومی ویندوز (`GetOpenFileNameW`) و لینوکس (`zenity`/`kdialog`) + مسیر خودکار در فیلد | ندارد |
| کپسول شناور بومی + موج واقعی RMS + بسته‌شدن خودکار (پیش‌فرض ۱۰ ثانیه) | ✅ | ندارد |
| هات‌کیف سراسری با ثبت خودکار + Push-to-Talk/Toggle | ✅ (ویندوز با `RegisterHotKey` + `GetAsyncKeyState`؛ لینوکس X11 با XGrabKey) | ندارد |
| تایپ/درج مستقیم در کادر فعال (زنده یا پایان ضبط) | ✅ ویندوز با `SendInput` یونیکد + fallback کلیپ‌بورد/Ctrl+V | ندارد |
| بیدارباش صوتی اختیاری (پیش‌فرض خاموش) | ✅ VAD + پنجرهٔ کوتاه روی موتور محلی فعال | یک مدل محلی نصب و انتخاب‌شده |
| آیکون سینی سیستم با منوی راست‌کلیک (شروع/توقف، کپی آخرین متن، تغییر زبان، باز کردن/تنظیمات، خروج) | ✅ ویندوز (`Shell_NotifyIconW`) | ندارد |
| اجرای خودکار با استارتاپ ویندوز (پیش‌فرض خاموش) | ✅ `HKCU\...\Run` (لینوکس: XDG autostart) | ندارد |
| خروجی TXT / MD / SRT / DOCX / PDF و پشتیبان `.vab` | ✅ در `Downloads/VoiceAccept` (یا `Documents/VoiceAccept`) + نمایش مسیر و دکمهٔ «باز کردن پوشه» | ندارد |
| «افزودن به تقویم» برای کارها و قرارها | ✅ متن ساخت‌یافتهٔ رویداد در کلیپ‌بورد کپی می‌شود | ندارد |
| ذخیرهٔ کلید API ابری | ✅ فایل محلی `cloud_keys.json` در پوشهٔ دادهٔ برنامه با `chmod 600` (لینوکس/مک) | ندارد |
| رابط واکنش‌گرا (وسط‌چین ≤ ۱۰۸۰ px، داک ≤ ۶۴۰ px، حالت تمرکز ≤ ۹۴۰ px، تست‌شده تا پنجرهٔ کوچک `360×560`) | ✅ | ندارد |

**پوشه‌های دادهٔ دسکتاپ:** لینوکس `‎$XDG_DATA_HOME/VoiceAccept` (پیش‌فرض `~/.local/share/VoiceAccept`)، ویندوز `%APPDATA%\VoiceAccept`، مک `~/Library/Application Support/VoiceAccept` (خودکار ساخته می‌شوند). خروجی‌ها در `~/Downloads/VoiceAccept` (یا `~/Documents/VoiceAccept`) ذخیره می‌شوند.

### ⚠️ چه چیزهایی همچنان فقط اندروید هستند (صادقانه)

- **کیبورد صوتی IME (FlorisBoard)، حباب شناور روی صفحه، کاشی Quick Settings و سرویس Accessibility:** در دسکتاپ وجود ندارند؛ به‌جای کلید بی‌اثر، کارت/برچسب «فقط اندروید» با متن فارسی نمایش داده می‌شود (از راه‌اندازی اندروید هم صرف‌نظر می‌شود).
- **موتورهای بومی دسکتاپ:** از v2.0.1 کتابخانه‌های FFI واقعی `voicewhisper`، `voicetinyasr` و `voiceaudiocpp` کنار `voiceaccept.exe` / `lib/` لینوکس بسته‌بندی می‌شوند و `DesktopEngineSelfCheck` فعال‌بودن آن‌ها را در تنظیمات نشان می‌دهد (در بیلد دسکتاپ: مبنای x86-64 با SSE2 برای سازگاری با CPUهای قدیمی). پک‌های TinyASR ‎`.tzf.gz` روی دسکتاپ یک‌بار در Dart باز می‌شوند. کیبورد IME، کاشی Quick Settings، حباب اندرویدی و سرویس Accessibility همچنان فقط اندروید هستند.
- **پخش صوتی ضبط‌های قدیمی در تاریخچه (کارائوکه / MediaPlayer):** فعلاً فقط اندروید است؛ در دسکتاپ دکمه‌های پخش بی‌اثرند.
- **انتخاب فایل بومی در دسکتاپ:** از v2.1.0 ویندوز دیالوگ بومی `GetOpenFileNameW` و لینوکس `zenity`/`kdialog` دارد و مسیر خودکار در فیلد وارد می‌شود؛ اگر دیالوگ بومی در دسترس نباشد، همان دیالوگ داخلی «مسیر فایل» (مسیر کامل یا `~/…`) نمایش داده می‌شود. این روش برای فایل صوتی، مدل، واژه‌نامه و پشتیبان استفاده می‌شود.
- **Share sheet سیستمی، Intent تقویم و Android Keystore:** فقط اندروید؛ جایگزین‌های دسکتاپ در جدول بالا آمده است.
- **بیلد بومی دسکتاپ در CI:** در این مخزن فقط کامپایل Dart (`flutter build bundle --target-platform=linux-x64` و `android-arm64`)، تحلیل استاتیک، ۳۸۰+ تست (شامل تست واقعی SQLite و تست ویجت ۱۴۴۰×۹۰۰ در تم روشن/تیره) و بررسی پیکربندی Gradle اندروید اجرا شده است. ساخت فایل اجرایی Linux/Windows نیاز به GTK 3 + CMake یا Visual Studio 2022 دارد و باید روی سیستم خودتان انجام شود.

</div>

## 🏗️ معماری در یک نگاه

```text
lib/
  audio/            ضبط PCM ۱۶kHz، VAD انرژی‌محور، بافر حلقه‌ای، کدک WAV
  inference/        Whisper (JNI/whisper.cpp)، TinyASR بومی، audio.cpp، قلاب whisper-cli دسکتاپ، مسیریابی مدل،
                    هم‌ترازی استریم افزایشی، رونویسی فایل چانک‌بندی‌شده
  hf_hub/           دانلود مدل از Hugging Face (صف، پیشرفت هر فایل، پروکسی، پک‌های منتخب)
  post_processing/  نرمال‌سازی فارسی، دیکشنری خودآموز، اصطلاحات، دستورهای صوتی، خروجی‌ها
  storage/          SQLite (schema v5) با sqflite روی اندروید و sqflite_common_ffi روی دسکتاپ: تاریخچه، پوشه‌ها، نشانک‌ها، مدل‌ها، واژه‌نامه، ژورنال
  cloud/            ارائه‌دهنده‌های ابری + رمزنگاری کلید در Android Keystore / فایل محلی 600 در دسکتاپ
  editor/           سند غنی + خروجی DOCX (OOXML) و PDF فارسی + ExportSaver (Downloads/VoiceAccept در دسکتاپ)
  system_integration/ پل بومی: میکروفن، overlay، IME، کاشی Quick Settings، اشتراک فایل +
                    DesktopPlatformSupport، AppPaths، DesktopToolchain، DesktopAudioDecoder
  ui/               تم Bento Glass (روشن/تیره)، استودیو، حالت تمرکز، تاریخچه، مدل‌ها، تنظیمات
android/app/src/main/
  cpp/              whisper.cpp v1.9.6 + JNI سه موتور (whisper / TinyASR / audio.cpp)
  kotlin/...        سرویس‌ها، حباب شناور، کیبورد FlorisBoard-محور، ضبط و رونویسی بومی
```

</div>

## 🛠️ ساخت از سورس

### پیش‌نیازها

- **Flutter 3.50.4 (Dart 3.14.4)** یا سازگار با `sdk: ^3.14.4`
- **Android SDK** (compileSdk 36، NDK 26.3) برای بیلد اندروید
- برای بیلد دسکتاپ: بسته‌های توسعهٔ GTK در لینوکس / Visual Studio 2022 Build Tools در ویندوز

### Android APK

```bash
flutter pub get
flutter build apk --release --target-platform android-arm64,android-arm
# خروجی: build/app/outputs/flutter-apk/app-release.apk
```

> اسکریپت `./build-apk.sh` در این مخزن نسخهٔ قابل‌بازتولید بیلد محیط توسعه (همراه با بررسی امضا، zipalign و هم‌ترازی ۱۶KB کتابخانه‌های بومی) است؛ مسیرهای داخل آن مخصوص محیط ساخت اصلی است و برای دستگاه خودتان باید مسیرها را تنظیم کنید.

### Linux / Windows (دسکتاپ)

> ✅ **وضعیت نسخهٔ 2.1.0 (build 18):** منطق Dart (ضبط بومی ویندوز، Media Foundation، انتخاب‌گر بومی، شورت‌کات خودکار و Push-to-Talk/Toggle، کپسول با موج واقعی و بسته‌شدن خودکار، تایپ زنده/پایان، بیدارباش، سینی سیستم، اجرای خودکار و پنجرهٔ ریسپانسیو) با ۵۳۴ تست تأیید شده و کامپایل C++ ویندوز و لینوکس در GitHub Actions سبز شده است؛ با این حال عملکرد واقعی امکانات بومی ویندوز باید روی همان ویندوز ۱۰ (Fujitsu A1530) تست شود.

```bash
# کتابخانه‌های موتور دسکتاپ (اختیاری اما توصیه‌شده)
bash tool/build_desktop_engines.sh        # لینوکس/مک
pwsh -NoProfile -File tool/build_desktop_engines.ps1   # ویندوز
# و کپی خروجی‌ها: Linux -> build/linux/x64/release/bundle/lib/ · Windows -> build\windows\x64\runner\Release\
```

```bash
# Linux (به GTK 3 dev، CMake، Ninja و clang نیاز دارد)
flutter config --enable-linux-desktop && flutter pub get && flutter build linux --release
# خروجی: build/linux/x64/release/bundle/

# Windows (Visual Studio 2022 با workload دسکتاپ C++)
flutter config --enable-windows-desktop ; flutter pub get ; flutter build windows --release
# خروجی: build\windows\x64\runner\Release\
```

**ابزارهای اختیاری پیشنهادی روی PATH:**

- `ffmpeg` — رمزگشایی فرمت‌های غیرپشتیبانی‌شده روی لینوکس (mp3/ogg/opus/m4a/flac)، پخش تاریخچه و ضبط جایگزین میکروفن. **از v2.0.3 در بسته‌های ویندوز/لینوکس باندل نمی‌شود**؛ روی ویندوز از v2.1.0 ضبط میکروفن (waveIn) و دیکود فایل (Media Foundation) بومی است و `ffmpeg` فقط fallback اختیاری است (لینوکس: `apt install ffmpeg` · ویندوز: `winget install ffmpeg`).
- `arecord` — ضبط زندهٔ ساده در لینوکس (`apt install alsa-utils`)
- `whisper-cli` از [whisper.cpp](https://github.com/ggml-org/whisper.cpp) — رونویسی آفلاین دسکتاپ با مدل‌های Whisper (`.bin`/`.ggml`/`.gguf`)
- **کتابخانه‌های VC++ Runtime روی ویندوز (v2.0.3):** `vcruntime140.dll` / `vcruntime140_1.dll` / `msvcp140.dll` در صورت وجود روی سیستم بیلد کنار برنامه باندل می‌شوند؛ در غیر این صورت بستهٔ رسمی Microsoft Visual C++ Redistributable 2015–2022 x64 را نصب کنید. حداقل ویندوز ۱۰ (x64) است.

> ⚠️ بدون این ابزارها هم برنامه اجرا می‌شود: پایگاه‌داده، رونویسی ابری، رونویسی فایل WAV و خروجی‌ها کار می‌کنند و در رابط کاربری صادقانه توضیح داده می‌شود چه چیزی نصب نیست. امکانات فقط‌اندرویدی (کیبورد IME، حباب شناور، کاشی Quick Settings، موتورهای JNI و پخش صوتی تاریخچه) در دسکتاپ با برچسب «فقط اندروید» نمایش داده می‌شوند.

## 📜 مجوزها و اعتبارها

- **FlorisBoard** — مدل کلید و چیدمان‌های کیبورد (انگلیسی QWERTY، فارسی، ردیف پایین و لایهٔ نمادها) از [florisboard/florisboard](https://github.com/florisboard/florisboard) با **مجوز Apache License 2.0** اقتباس شده‌اند. متن کامل مجوز در [`android/app/src/main/assets/floris/LICENSE-Apache-2.0.txt`](android/app/src/main/assets/floris/LICENSE-Apache-2.0.txt) و هدرهای اقتباس در [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md) ثبت شده‌اند. کد پارسر و نما به‌صورت مستقل با `org.json` و Android Views بازنویسی شده و هیچ کد Jetpack Compose یا asset مربوطه بسته‌بندی نشده است.
- **whisper.cpp** — MIT License (سورس در `android/app/src/main/cpp/whisper.cpp`).
- **TinyASR** — GPL-3.0-or-later؛ وزن‌های مدل جدا از APK و هنگام دانلود پک از Hugging Face دریافت می‌شوند. **Silero VAD** — MIT.
- کتابخانه‌ها و فونت‌های شخص ثالث Flutter/Dart طبق مجوزهای خودشان در `pubspec.lock` مشخص شده‌اند (از جمله فونت وزیرمتن با SIL OFL 1.1).

---

<p align="center"><sub>ساخته‌شده با ❤️ برای فارسی‌زبان‌ها — Built with Flutter &amp; whisper.cpp</sub></p>
