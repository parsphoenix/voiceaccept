<div dir="rtl">

# VoiceAccept <span dir="ltr">v2.1.0 (build 18)</span> — تجربهٔ بومی ویندوز بدون <span dir="ltr">ffmpeg</span> + شورت‌کات خودکار + کپسول شناور + سینی سیستم + بیدارباش

این نسخه ادامهٔ مستقیم <span dir="ltr">v2.0.3 (build 17)</span> است و بر اساس تست واقعی روی ویندوز ۱۰ (<span dir="ltr">Fujitsu A1530</span>) ساخته شده است. همهٔ موارد تأییدشدهٔ تماس صوتی <span dir="ltr">2026-12-28</span> پیاده شدند و مواردی که صریحاً خواسته نشده بودند (صدای chime، drag & drop، health dashboard و لایهٔ ترجمهٔ خطاها) اضافه نشدند.

## ✅ چه چیزهایی در <span dir="ltr">v2.1.0</span> اضافه شد

### ۱) ضبط زندهٔ میکروفن بومی ویندوز — بدون <span dir="ltr">ffmpeg</span>
- ضبط با <span dir="ltr">Win32 waveIn*</span> (`waveInOpen` / `waveInGetNumDevs` / `waveInGetDevCapsW`) در <span dir="ltr">`windows/runner/desktop_native.cpp`</span> پیاده شد: خروجی <span dir="ltr">16 kHz mono PCM (s16le)</span> از طریق <span dir="ltr">EventChannel</span> به نام <span dir="ltr">`com.parsgrand.voiceaccept/mic_events`</span> به Dart می‌رسد و با همان بسته‌های ۵۰ میلی‌ثانیه‌ای و <span dir="ltr">RMS</span> واقعی پردازش می‌شود.
- لیست و انتخاب میکروفن‌های واقعی ویندوز (پیش‌فرض ویندوز + دستگاه‌های <span dir="ltr">waveIn</span>) در تنظیمات. <span dir="ltr">ffmpeg (dshow)</span> فقط <span dir="ltr">fallback</span> اختیاری است.

### ۲) دیکود بومی فایل صوتی با <span dir="ltr">Windows Media Foundation</span> — بدون <span dir="ltr">ffmpeg</span>
- متد بومی <span dir="ltr">`decodeAudioFile`</span> با <span dir="ltr">`MFCreateSourceReaderFromURL`</span> خروجی <span dir="ltr">16 kHz mono PCM</span> می‌گیرد و در یک ترد جدا (بدون فریز شدن <span dir="ltr">UI</span>) به Dart می‌دهد؛ پشتیبانی از <span dir="ltr">mp3 / m4a / aac / wma / wav / flac</span> و هر فرمتی که ویندوز ۱۰ پشتیبانی کند (<span dir="ltr">ogg/opus</span> در صورت نصب <span dir="ltr">Web Media Extensions</span>).
- دیکودر خالص Dart برای <span dir="ltr">WAV</span> همچنان اولویت دارد و <span dir="ltr">ffmpeg</span> فقط برای فرمت‌های ناشناخته/غیرپشتیبانی‌شده اگر روی سیستم نصب باشد به کار می‌رود.
- کتابخانه‌های سیستمی در <span dir="ltr">`windows/runner/CMakeLists.txt`</span> لینک شدند: <span dir="ltr">`winmm.lib`</span>، <span dir="ltr">`mfplat.lib`</span>، <span dir="ltr">`mfreadwrite.lib`</span>، <span dir="ltr">`mfuuid.lib`</span>، <span dir="ltr">`comdlg32.lib`</span>، <span dir="ltr">`advapi32.lib`</span>، <span dir="ltr">`ole32.lib`</span>، <span dir="ltr">`shell32.lib`</span>، <span dir="ltr">`user32.lib`</span> و <span dir="ltr">`gdi32.lib`</span>.

### ۳) انتخاب‌گر بومی فایل + مسیر خودکار
- دکمهٔ «انتخاب فایل از کامپیوتر» در دیالوگ انتخاب فایل، در ویندوز دیالوگ بومی <span dir="ltr">`GetOpenFileNameW`</span> با فیلتر فرمت‌های صوتی (و مدل/واژه‌نامه/پشتیبان) را باز می‌کند؛ مسیر انتخاب‌شده خودکار در فیلد قرار می‌گیرد و آمادهٔ رونویسی است. روی لینوکس <span dir="ltr">`zenity` / `kdialog`</span> حفظ شد.

### ۴) ثبت خودکار شورت‌کات (<span dir="ltr">Hotkey Recorder</span>) + <span dir="ltr">Push-to-Talk</span> / <span dir="ltr">Toggle</span>
- با کلیک روی کادر میان‌بر در تنظیمات، حالت «کلیدها را فشار دهید…» فعال می‌شود و هر ترکیب معتبری (مثل <span dir="ltr">`Ctrl+Shift+Space`</span>، <span dir="ltr">`Alt+D`</span>، <span dir="ltr">`F9`</span>) خودکار ذخیره و همان لحظه با <span dir="ltr">`UnregisterHotKey` / `RegisterHotKey`</span> فعال می‌شود (بدون ری‌استارت).
- انتخاب بین <span dir="ltr">Toggle</span> (یک بار شروع، بار دوم توقف) و <span dir="ltr">Push-to-Talk</span> (نگه داشتن کلید و رها کردن برای توقف). تشخیص رها شدن کلید با <span dir="ltr">`GetAsyncKeyState`</span> روی <span dir="ltr">`RegisterHotKey`</span> است — بدون <span dir="ltr">`WH_KEYBOARD_LL`</span> سنگین و حساسیت کاذب آنتی‌ویروس.

### ۵) کپسول شناور با موج واقعی + بسته‌شدن خودکار (پیش‌فرض ۱۰ ثانیه)
- کپسول بی‌قاب و همیشه‌رو با <span dir="ltr">`WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE`</span> بدون گرفتن فوکوس؛ ۱۱ میلهٔ موج از **تاریخچهٔ واقعی <span dir="ltr">RMS</span> میکروفن** (نه انیمیشن سینوسی مصنوعی) رسم می‌شود.
- مدت بسته‌شدن خودکار کپسول پس از توقف ضبط در تنظیمات با اسلایدر ثانیه‌ای (۱ تا ۱۲۰ ثانیه) قابل تنظیم است؛ **پیش‌فرض ۱۰ ثانیه**.

### ۶) بیدارباش صوتی (<span dir="ltr">Wake Word</span>) — پیش‌فرض خاموش
- سوییچ «گوش‌دادن مداوم و شروع ضبط با کلمهٔ بیدارباش» (پیش‌فرض **خاموش**) و فیلد عبارت (پیش‌فرض <span dir="ltr">`voice accept`</span>؛ «ویس اکسپت» هم به‌صورت خودکار پذیرفته می‌شود).
- پیاده‌سازی واقعی و سبک با <span dir="ltr">VAD</span> + قطعه‌بندی گفتار + پنجرهٔ کوتاه روی موتور محلی فعال. اگر مدل محلی نصب/انتخاب نشده باشد، تنظیمات صادقانه همین را اعلام می‌کند و بیدارباش فعال نمی‌شود.

### ۷) تایپ/درج مستقیم در کادر فعال (قابل تنظیم)
- انتخاب بین **در پایان ضبط** (پیش‌فرض) و **همزمان / زنده‌زنده** (تکه‌های افزایشی متن در حالت استریمینگ حین صحبت). تزریق با <span dir="ltr">Win32 SendInput</span> یونیکد + <span dir="ltr">fallback</span> کلیپ‌بورد و <span dir="ltr">Ctrl+V</span>.

### ۸) اجرای خودکار با ویندوز — پیش‌فرض خاموش
- سوییچ تنظیمات با ثبت واقعی در <span dir="ltr">`HKCU\Software\Microsoft\Windows\CurrentVersion\Run`</span> (مقدار <span dir="ltr">`VoiceAccept`</span>، بدون نیاز به <span dir="ltr">admin/UAC</span>). روی لینوکس فایل <span dir="ltr">XDG autostart</span> در <span dir="ltr">`~/.config/autostart/voiceaccept.desktop`</span> ساخته می‌شود.

### ۹) آیکون سینی سیستم با منوی راست‌کلیک کامل
- <span dir="ltr">`Shell_NotifyIconW`</span> با تغییر ظاهری آیکون (نقطهٔ قرمز هنگام ضبط) و <span dir="ltr">tooltip</span> وضعیت؛ منوی راست‌کلیک شامل: **شروع / توقف ضبط**، **کپی آخرین متن**، **تغییر زبان (خودکار / فارسی / انگلیسی)**، **باز کردن**، **تنظیمات** و **خروج**.

### ۱۰) اندازهٔ استاندارد و ریسپانسیو پنجره برای مانیتورهای کوچک
- اندازهٔ پیش‌فرض پنجرهٔ ویندوز با <span dir="ltr">`SystemParametersInfoW(SPI_GETWORKAREA)`</span> به فضای کاری مانیتور محدود می‌شود تا روی صفحه‌های کوچک مثل <span dir="ltr">`1366×768`</span> هیچ بخشی بیرون نزند؛ چیدمان Flutter تا پنجرهٔ کوچک <span dir="ltr">`360×560`</span> بدون <span dir="ltr">overflow</span> تست شد.

### ۱۱) مواردی که اضافه نشدند
- صدای chime شروع/توقف، drag & drop فایل روی پنجره، صفحهٔ وضعیت سلامت و بازنویسی پیام‌های خطای انگلیسی طبق درخواست اضافه نشدند.

## 📦 فایل‌های نسخهٔ <span dir="ltr">v2.1.0</span>

| فایل | پلتفرم | حجم | توضیح |
|---|---|---|---|
| <span dir="ltr">`VoiceAccept-v2.1.0-release.apk`</span> | Android (<span dir="ltr">arm64-v8a + armeabi-v7a</span>) | ۳۳٫۲۷ مگابایت <span dir="ltr">(33,271,500 B)</span> | <span dir="ltr">minSdk 24 · targetSdk 34 · compileSdk 36</span> · امضای <span dir="ltr">v1+v2+v3</span> با همان کلید · بدون هیچ تغییری در <span dir="ltr">`android/`</span> |
| <span dir="ltr">`VoiceAccept-v2.1.0-windows-x64-Setup.exe`</span> | Windows 10+ x64 | ۲۱٫۴۵ مگابایت <span dir="ltr">(21,454,009 B)</span> | نصب‌کنندهٔ کم‌حجم <span dir="ltr">per-user</span> (<span dir="ltr">Inno Setup</span>، بدون <span dir="ltr">Admin/UAC</span>) در <span dir="ltr">`%LOCALAPPDATA%\Programs\VoiceAccept`</span> |
| <span dir="ltr">`VoiceAccept-v2.1.0-windows-x64.zip`</span> | Windows 10+ x64 | ۲۵٫۶۳ مگابایت <span dir="ltr">(25,628,350 B)</span> | نسخهٔ پرتابل کم‌حجم (بدون <span dir="ltr">`ffmpeg`</span>) |
| <span dir="ltr">`VoiceAccept-v2.1.0-linux-x64.tar.gz`</span> | Linux x64 | ۲۳٫۴۸ مگابایت <span dir="ltr">(23,482,919 B)</span> | بستهٔ کم‌حجم (بدون <span dir="ltr">`ffmpeg`</span>) |
| <span dir="ltr">`SHA256SUMS.txt`</span> | — | — | هش <span dir="ltr">SHA-256</span> هر چهار فایل |

## ⚠️ نکات صادقانه
- **کامپایل و تست واقعی ویندوز:** کامپایل C++ در GitHub Actions ویندوز (<span dir="ltr">windows-latest</span>) سبز شد، اما عملکرد واقعی (ضبط <span dir="ltr">waveIn</span>، دیکود <span dir="ltr">Media Foundation</span>، دیالوگ بومی، سینی سیستم، <span dir="ltr">Push-to-Talk</span> و بیدارباش) باید روی ویندوز ۱۰ خودتان تست شود.
- **فرمت‌های <span dir="ltr">ogg/opus</span> در ویندوز:** به کدک‌های خود ویندوز بستگی دارد؛ اگر ویندوز نتواند دیکود کند، با نصب <span dir="ltr">`ffmpeg`</span> سیستمی به‌عنوان <span dir="ltr">fallback</span> اختیاری کار می‌کند و پیام فارسی روشن نمایش داده می‌شود.
- **بیدارباش صوتی:** فقط با یک مدل محلی نصب و انتخاب‌شده فعال می‌شود؛ دقت تشخیص به مدل و میکروفن شما وابسته است.
- **ویندوز ۱۰ (x64) حداقل نسخه است.** کتابخانه‌های <span dir="ltr">VC++ Runtime</span> در صورت وجود کنار فایل اجرایی باندل می‌شوند.
- **نسخهٔ قبلی <span dir="ltr">v2.0.3</span>** تا تأیید کامل هر چهار فایل این نسخه دست‌نخورده باقی می‌ماند.

## 🧪 تست و کیفیت
- <span dir="ltr">`flutter analyze --no-fatal-infos`</span>: ۰ خطا / ۰ هشدار.
- <span dir="ltr">`flutter test`</span>: **۵۳۴ تست سبز** (شامل ۲۴ تست جدید <span dir="ltr">v2.1.0</span> در <span dir="ltr">`test/v210_features_test.dart`</span>).
- بیلد واقعی <span dir="ltr">APK</span> نسخهٔ <span dir="ltr">2.1.0+18</span> (SHA-256: <span dir="ltr">`388b6bd4a2c9a80452d77f6925a828e8b3379935d356caea673f3be3507670ab`</span>) و بیلدهای <span dir="ltr">GitHub Actions</span> ویندوز/لینوکس (run <span dir="ltr">52373868379</span>، موفق) و تأیید <span dir="ltr">HTTP 200</span> + <span dir="ltr">SHA-256</span> هر چهار فایل با <span dir="ltr">`SHA256SUMS.txt`</span>.

## 🇬🇧 English summary
<span dir="ltr">VoiceAccept v2.1.0 (build 18) adds native Windows microphone capture via Win32 waveIn and native audio file decoding via Windows Media Foundation (no ffmpeg required), a native Windows file picker, an auto-recording hotkey field with Push-to-Talk / Toggle modes, a real-RMS floating capsule with auto-hide (default 10 s), optional configurable wake-word listening (off by default), live or end-of-recording typing into the focused field, Windows startup via HKCU Run (off by default), a system tray icon with a full right-click menu, and a compact responsive window clamped to the monitor work area.</span>

</div>
