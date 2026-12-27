<p align="center">
  <img src="docs/images/logo.png" width="128" alt="VoiceAccept logo" />
</p>

<h1 align="center">VoiceAccept</h1>

<p align="center"><b>دیکتهٔ صوتی آفلاین و ابری فارسی / انگلیسی — سریع، خصوصی و همه‌جا</b></p>
<p align="center"><i>Offline &amp; cloud Persian/English dictation — fast, private, and everywhere you type</i></p>

<p align="center">
  <a href="https://github.com/parsphoenix/voiceaccept/releases/latest"><img alt="GitHub release" src="https://img.shields.io/github/v/release/parsphoenix/voiceaccept?label=release&color=0EA5E9"></a>
  <img alt="Version" src="https://img.shields.io/badge/version-1.8.0%2B12-22C55E">
  <img alt="Platform" src="https://img.shields.io/badge/platform-Android%207%2B%20(minSdk%2024)-3DDC84">
  <img alt="Flutter" src="https://img.shields.io/badge/Flutter-3.50.4-02569B?logo=flutter&logoColor=white">
  <img alt="Dart" src="https://img.shields.io/badge/Dart-3.14.4-0175C2?logo=dart&logoColor=white">
</p>

<p align="center">
  <a href="https://github.com/parsphoenix/voiceaccept/releases/tag/v1.8.0"><b>⬇️ دانلود v1.8.0</b></a> ·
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

آخرین نسخه: **[v1.8.0 (build 12)](https://github.com/parsphoenix/voiceaccept/releases/tag/v1.8.0)**

| فایل | پلتفرم | توضیح |
|---|---|---|
| [`VoiceAccept-v1.8.0-release.apk`](https://github.com/parsphoenix/voiceaccept/releases/download/v1.8.0/VoiceAccept-v1.8.0-release.apk) | Android (arm64-v8a + armeabi-v7a) | ۳۱٫۲ مگابایت · minSdk 24 · targetSdk 34 · compileSdk 36 |
| بیلدهای Linux / Windows | دسکتاپ (آزمایشی) | توسط گردش‌کار [Build Desktop](.github/workflows/build-desktop.yml) ساخته و در صورت موفقیت به همان ریلیز پیوست می‌شوند |

**SHA-256 فایل APK نسخهٔ 1.8.0:**

```text
63cedf8f0d177cd02a44b25a5837961f9ba151f7346edf5d9afe52b3412b60c9
```

**نصب:** فایل APK را روی گوشی اندروید ۷ به بالا باز کنید و اجازهٔ نصب از منابع ناشناس را بدهید. این APK با کلید **debug** قالب Flutter امضا شده و مناسب نصب مستقیم (sideload) است؛ برای انتشار در Google Play باید با کلید release خودتان امضا شود.

> 🖥️ **دسکتاپ (آزمایشی):** بیلدهای Linux و Windows فقط برای ساخت و ارزیابی رابط کاربری ارائه می‌شوند. هستهٔ اصلی محصول — کیبورد IME، حباب شناور، ضبط صدا و موتورهای بومی — پیاده‌سازی اندرویدی دارد و در دسکتاپ فعال نیست.

## 🆕 تغییرات برجستهٔ نسخهٔ 1.8.0

- **کیبورد جدید مبتنی بر FlorisBoard (Apache-2.0):** مدل کلید و چیدمان‌های انگلیسی QWERTY، فارسی + ردیف پایین و لایهٔ نمادها با Android Views کلاسیک و پارسر `org.json` بازنویسی شدند (بدون Jetpack Compose و بدون asset سنگین) — فقط حدود **۲۳ کیلوبایت** افزایش حجم APK.
- **موج واقعی بر اساس RMS میکروفن** در استودیو، حالت تمرکز، حباب شناور و کیبورد (نگاشت dBFS → ارتفاع میله‌ها در Dart و Kotlin).
- **رفع برعکس‌بودن حالت‌های «استریمینگ» و «زنده»** و هم‌راستاسازی برچسب‌ها و راهنماها.
- **«حالت تمرکز» (Focus View)** با کادر رونویسی بزرگ و کپسول کنترل فشرده، و **نوار ابزار جمع‌وجور و دسته‌بندی‌شدهٔ** کادر رونویسی.
- **حباب شناور Concept 1** سه‌حالته با درج مستقیم متن در کادر فعال از طریق `ImeBridge` (بدون AccessibilityService) و حذف بلور/تیرگی پس‌زمینه.
- **دوزبانگی عمیق‌تر:** `tinylid` + پک فارسی دقیق **Lombalo** + `EnglishTermRestorer` + اصلاح نهایی اختیاری دوزبانه با مدل آنلاین.
- **کارائوکه، پوشه‌های رنگی، نشانک‌ها، ژورنال مقاوم و خروجی SRT/DOCX/PDF** (به‌همراه امکانات قبلی مثل تاریخچهٔ جست‌وجوپذیر، ویرایشگر وردمانند، خلاصه/ترجمه، پشتیبان رمزگذاری‌شده `.vab`).

شرح کامل فارسی و انگلیسی نسخه‌ها در [صفحهٔ Releases](https://github.com/parsphoenix/voiceaccept/releases) آمده است.

## 🏗️ معماری در یک نگاه

```text
lib/
  audio/            ضبط PCM ۱۶kHz، VAD انرژی‌محور، بافر حلقه‌ای، کدک WAV
  inference/        Whisper (JNI/whisper.cpp)، TinyASR بومی، audio.cpp، مسیریابی مدل،
                    هم‌ترازی استریم افزایشی، رونویسی فایل چانک‌بندی‌شده
  hf_hub/           دانلود مدل از Hugging Face (صف، پیشرفت هر فایل، پروکسی، پک‌های منتخب)
  post_processing/  نرمال‌سازی فارسی، دیکشنری خودآموز، اصطلاحات، دستورهای صوتی، خروجی‌ها
  storage/          SQLite (schema v5): تاریخچه، پوشه‌ها، نشانک‌ها، مدل‌ها، واژه‌نامه، ژورنال
  cloud/            ارائه‌دهنده‌های ابری + رمزنگاری کلید در Android Keystore
  editor/           سند غنی + خروجی DOCX (OOXML) و PDF فارسی
  system_integration/ پل بومی: میکروفن، overlay، IME، کاشی Quick Settings، اشتراک فایل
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

### Linux / Windows (آزمایشی، از طریق GitHub Actions)

فایل [`.github/workflows/build-desktop.yml`](.github/workflows/build-desktop.yml) دو کار `build-linux` و `build-windows` را اجرا می‌کند:

- با `workflow_dispatch` (ورودی `tag`، پیش‌فرض `v1.8.0`) یا push روی تگ‌های `v*`
- خروجی‌ها: `VoiceAccept-<tag>-linux-x64.tar.gz` و `VoiceAccept-<tag>-windows-x64.zip`
- هر دو به‌عنوان Artifact نگه‌داری و به GitHub Release همان تگ پیوست می‌شوند.

اجرای دستی محلی:

```bash
# Linux
flutter config --enable-linux-desktop && flutter pub get && flutter build linux --release

# Windows (PowerShell)
flutter config --enable-windows-desktop ; flutter pub get ; flutter build windows --release
```

> ⚠️ بیلد دسکتاپ فقط برای اعتبارسنجی کامپایل و نمایش رابط کاربری است؛ امکاناتی که به پل اندرویدی وابسته‌اند (میکروفن بومی، موتورهای JNI، IME و حباب شناور) در لینوکس/ویندوز فعال نمی‌شوند.

## 📜 مجوزها و اعتبارها

- **FlorisBoard** — مدل کلید و چیدمان‌های کیبورد (انگلیسی QWERTY، فارسی، ردیف پایین و لایهٔ نمادها) از [florisboard/florisboard](https://github.com/florisboard/florisboard) با **مجوز Apache License 2.0** اقتباس شده‌اند. متن کامل مجوز در [`android/app/src/main/assets/floris/LICENSE-Apache-2.0.txt`](android/app/src/main/assets/floris/LICENSE-Apache-2.0.txt) و هدرهای اقتباس در [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md) ثبت شده‌اند. کد پارسر و نما به‌صورت مستقل با `org.json` و Android Views بازنویسی شده و هیچ کد Jetpack Compose یا asset مربوطه بسته‌بندی نشده است.
- **whisper.cpp** — MIT License (سورس در `android/app/src/main/cpp/whisper.cpp`).
- **TinyASR** — GPL-3.0-or-later؛ وزن‌های مدل جدا از APK و هنگام دانلود پک از Hugging Face دریافت می‌شوند. **Silero VAD** — MIT.
- کتابخانه‌ها و فونت‌های شخص ثالث Flutter/Dart طبق مجوزهای خودشان در `pubspec.lock` مشخص شده‌اند (از جمله فونت وزیرمتن با SIL OFL 1.1).

---

<p align="center"><sub>ساخته‌شده با ❤️ برای فارسی‌زبان‌ها — Built with Flutter &amp; whisper.cpp</sub></p>
