<div dir="rtl">

# VoiceAccept <span dir="ltr">v2.0.3 (build 17)</span> — رفع قطعی پنجرهٔ ویندوز + بسته‌های کم‌حجم و <span dir="ltr">Setup.exe</span>

رفع قطعی «باز نشدن پنجره در ویندوز ۱۰» (بر اساس لاگ واقعی `startup.log` لپ‌تاپ <span dir="ltr">Fujitsu A1530</span> پارس گرند)، بستهٔ کم‌حجم ویندوز و لینوکس بدون `ffmpeg`، فایل نصب ویندوزی <span dir="ltr">Setup.exe</span>، و به‌روزرسانی <span dir="ltr">README</span>.

## ۱) رفع قطعی نمایش پنجره در ویندوز

- **شاهد واقعی:** در هر سه اجرای <span dir="ltr">v2.0.2</span> روی ویندوز ۱۰ کاربر، فریم اول Flutter رندر می‌شد ولی کالبک بومی <span dir="ltr">`SetNextFrameCallback`</span> (که قرار بود پنجره را <span dir="ltr">`Show()`</span> کند) **هیچ‌وقت اجرا نشد** — پنجره ساخته می‌شد اما مخفی می‌ماند.
- **اصلاح سه‌لایه (دیگر منتظر فریم Flutter نمی‌مانیم):**
  1. در <span dir="ltr">`windows/runner/flutter_window.cpp`</span>: بلافاصله بعد از <span dir="ltr">`SetChildContent`</span> (و در <span dir="ltr">`OnCreate`</span>) تابع‌های <span dir="ltr">`Show()`</span> و <span dir="ltr">`UpdateWindow()`</span> صدا زده می‌شوند. کالبک <span dir="ltr">`SetNextFrameCallback`</span> فقط به‌عنوان مسیر پشتیبان می‌ماند و اگر پنجره هنوز مخفی باشد دوباره <span dir="ltr">`Show()`</span> و <span dir="ltr">`BringWindowToTop`</span> می‌کند.
  2. در <span dir="ltr">`windows/runner/main.cpp`</span>: بلافاصله بعد از موفقیت <span dir="ltr">`window.Create(...)`</span> نیز <span dir="ltr">`Show + UpdateWindow + SetForegroundWindow + BringWindowToTop`</span> اجرا و در <span dir="ltr">`startup.log`</span> ثبت می‌شود.
  3. در سمت Dart: در <span dir="ltr">`postFrameCallback`</span> اولین فریم، متد جدید کانال دسکتاپ <span dir="ltr">`showWindow`</span> صدا زده می‌شود (پل بومی ویندوز در <span dir="ltr">`desktop_native.cpp`</span> آن را پیاده می‌کند) — تضمین سوم برای نمایش و فوکوس پنجره.

## ۲) لاگ شروع دقیق‌تر و کرش‌لاگ بومی

- **کرش‌لاگ بومی:** در <span dir="ltr">`windows/runner/utils.cpp`</span> یک <span dir="ltr">`SetUnhandledExceptionFilter`</span> به‌همراه هندلر سیگنال‌های CRT (<span dir="ltr">SIGSEGV/SIGILL/SIGABRT/SIGFPE</span>) نصب می‌شود. اگر پروسه کرش بومی کند، **کد اکسپشن و آدرس خطا** (مثل `0xC0000005` یا `0xC000001D` برای دستور نامعتبر) در <span dir="ltr">`startup.log`</span> نوشته می‌شود. همچنین <span dir="ltr">`WM_CLOSE`</span>، <span dir="ltr">`WM_DESTROY`</span>، <span dir="ltr">`OnDestroy`</span> و پایان حلقهٔ پیام (<span dir="ltr">`WM_QUIT`</span> یا خطای <span dir="ltr">`GetMessage`</span>) ثبت می‌شوند.
- **ثبت هر موتور قبل از باز کردن کتابخانه:** <span dir="ltr">`DesktopEngineSelfCheck`</span> حالا پیش از هر <span dir="ltr">`DynamicLibrary.open`</span> خط <span dir="ltr">`self-check: probing &lt;id&gt; at &lt;path&gt;`</span> و بلافاصله بعدش نتیجهٔ <span dir="ltr">`LOADED/FAILED`</span> را در <span dir="ltr">`startup.log`</span> می‌نویسد؛ پس اگر یک <span dir="ltr">DLL</span> باعث کرش بومی شود، دقیقاً معلوم است کدام کتابخانه و کدام مسیر بوده است.
- **تأخیر امن‌تر:** خودآزمایی موتورها حالا با تأخیر <span dir="ltr">۱٫۵ ثانیه</span> پس از اولین فریم اجرا می‌شود تا پنجره اول کامل روی صفحه بنشیند.

## ۳) سازگاری با CPUهای قدیمی (رفع احتمالی <span dir="ltr">0xC000001D</span>)

- در <span dir="ltr">`desktop/native/CMakeLists.txt`</span> ساخت <span dir="ltr">whisper.cpp</span> برای بسته‌های دسکتاپ روی **مبنای <span dir="ltr">x86-64</span> (فقط <span dir="ltr">SSE2</span>)** تنظیم شد؛ فلگ‌های <span dir="ltr">`GGML_AVX`</span>، <span dir="ltr">`GGML_AVX2`</span>، <span dir="ltr">`GGML_BMI2`</span>، <span dir="ltr">`GGML_FMA`</span>، <span dir="ltr">`GGML_F16C`</span> و <span dir="ltr">`GGML_SSE42`</span> خاموش شدند تا هیچ دستور <span dir="ltr">AVX/AVX2</span> ثابتی داخل <span dir="ltr">DLL/SO</span> منتشرشده نباشد (لپ‌تاپ‌های قدیمی مثل <span dir="ltr">Fujitsu A1530</span> ممکن است <span dir="ltr">AVX/AVX2</span> نداشته باشند).
- کتابخانهٔ Rust موتور <span dir="ltr">TinyASR</span> هم با <span dir="ltr">`-C target-cpu=x86-64`</span> بیلد می‌شود.

## ۴) بسته‌های دسکتاپ کم‌حجم + <span dir="ltr">Setup.exe</span> (گردش‌کار <span dir="ltr">v4</span>)

- **بدون <span dir="ltr">ffmpeg/ffplay/ffprobe</span>:** گردش‌کار جدید <span dir="ltr">`docs/voiceaccept-build-desktop-v4.yml`</span> دیگر این سه ابزار را باندل نمی‌کند (نسخهٔ <span dir="ltr">v3</span> به‌خاطر آن‌ها ۲۸۹٫۸ مگابایت شده بود). حجم بستهٔ پرتابل ویندوز حدود ~۲۵ مگابایت و بستهٔ لینوکس حدود ~۲۳ مگابایت است. اگر <span dir="ltr">`ffmpeg`</span> روی سیستم شما (در <span dir="ltr">`PATH`</span> یا کنار فایل اجرایی) باشد، برنامه خودش پیدایش می‌کند؛ بدون آن هم <span dir="ltr">WAV</span>، رونویسی ابری و بقیهٔ امکانات کار می‌کنند و پیام فارسی راهنما نمایش داده می‌شود.
- **دو فایل ویندوز:**
  - <span dir="ltr">`VoiceAccept-v2.0.3-windows-x64.zip`</span> — نسخهٔ پرتابل کم‌حجم
  - <span dir="ltr">`VoiceAccept-v2.0.3-windows-x64-Setup.exe`</span> — **نصب‌کنندهٔ کم‌حجم ویندوز** با <span dir="ltr">Inno Setup</span> (اسکریپت <span dir="ltr">`windows/installer/voiceaccept.iss`</span>، آیکون <span dir="ltr">`app_icon.ico`</span>): نصب پیش‌فرض **per-user و بدون نیاز به <span dir="ltr">UAC/Admin</span>** در <span dir="ltr">`%LOCALAPPDATA%\Programs\VoiceAccept`</span>، میان‌بر دسکتاپ (اختیاری) و منوی <span dir="ltr">Start</span>، حذف‌کنندهٔ تمیز <span dir="ltr">`unins000.exe`</span>.
- **فایل لینوکس:** <span dir="ltr">`VoiceAccept-v2.0.3-linux-x64.tar.gz`</span> بدون <span dir="ltr">ffmpeg</span>.
- **<span dir="ltr">SHA256SUMS.txt</span>:** هش <span dir="ltr">SHA-256</span> هر چهار فایل (<span dir="ltr">APK</span> + <span dir="ltr">ZIP</span> + <span dir="ltr">Setup.exe</span> + <span dir="ltr">tar.gz</span>).
- **کتابخانه‌های <span dir="ltr">MSVC Runtime</span>:** اگر <span dir="ltr">`vcruntime140.dll`</span>، <span dir="ltr">`vcruntime140_1.dll`</span> و <span dir="ltr">`msvcp140.dll`</span> روی سیستم بیلد پیدا شوند، کنار <span dir="ltr">`voiceaccept.exe`</span> باندل می‌شوند تا برنامه روی ویندوز ۱۰ تمیز (بدون <span dir="ltr">VC++ Redistributable</span>) هم اجرا شود. اگر سیستم شما با خطای نبود این کتابخانه‌ها مواجه شد، بستهٔ رسمی <span dir="ltr">Microsoft Visual C++ Redistributable 2015–2022 x64</span> را نصب کنید.
- به‌روزرسان داخل برنامه همچنان فایل <span dir="ltr">`VoiceAccept-vX.Y.Z-windows-x64.zip`</span> را انتخاب می‌کند و هرگز اشتباهاً <span dir="ltr">`Setup.exe`</span> را برنمی‌دارد (تست واحد دارد).

## ۵) بستهٔ اندروید <span dir="ltr">v2.0.3+17</span>

- همان keystore قبلی (SHA-256 گواهی `6c44ef48…be4e`)، امضای <span dir="ltr">v1 + v2 + v3</span>، <span dir="ltr">`minSdk 24`</span>، <span dir="ltr">`targetSdk 34`</span>، <span dir="ltr">`extractNativeLibs=true`</span>، بدون هیچ ارجاع به سرویس دسترس‌پذیری (<span dir="ltr">Accessibility</span>) و بدون تغییر ناخواسته در پوشهٔ <span dir="ltr">`android/`</span>.

## ۶) <span dir="ltr">README</span> و تست‌ها

- <span dir="ltr">`README.md`</span> کامل به‌روزرسانی شد: نسخهٔ <span dir="ltr">v2.0.3 (build 17)</span>، بخش فارسی راست‌چین با <span dir="ltr">`<div dir="rtl">`</span>، روش‌های نصب کم‌حجم (ZIP پرتابل و <span dir="ltr">Setup.exe</span>)، نکتهٔ <span dir="ltr">ffmpeg</span> اختیاری سیستمی، باندل اختیاری <span dir="ltr">VC++ Runtime</span> و حداقل ویندوز ۱۰.
- تست‌های جدید <span dir="ltr">v2.0.3</span>: نمایش فوری پنجره در C++، متد <span dir="ltr">`showWindow`</span>، کرش‌لاگ بومی، خاموش بودن فلگ‌های <span dir="ltr">AVX/AVX2</span>، ثبت <span dir="ltr">`probing`</span> برای هر موتور، تأخیر ۱٫۵ ثانیه، انتخاب‌نشدن <span dir="ltr">`Setup.exe`</span> در به‌روزرسان، پوشش چهار فایل در <span dir="ltr">`SHA256SUMS.txt`</span> و راست‌چین بودن متن ریلیز.

## فایل‌های این ریلیز

| فایل | پلتفرم | توضیح |
|---|---|---|
| <span dir="ltr">`VoiceAccept-v2.0.3-release.apk`</span> | Android (<span dir="ltr">arm64-v8a + armeabi-v7a</span>) | <span dir="ltr">versionCode 17</span> · <span dir="ltr">minSdk 24</span> · <span dir="ltr">targetSdk 34</span> |
| <span dir="ltr">`VoiceAccept-v2.0.3-windows-x64-Setup.exe`</span> | Windows 10+ x64 | نصب‌کنندهٔ کم‌حجم per-user (بدون <span dir="ltr">Admin/UAC</span>) |
| <span dir="ltr">`VoiceAccept-v2.0.3-windows-x64.zip`</span> | Windows 10+ x64 | پرتابل کم‌حجم (بدون <span dir="ltr">ffmpeg</span>) |
| <span dir="ltr">`VoiceAccept-v2.0.3-linux-x64.tar.gz`</span> | Linux x64 | کم‌حجم (بدون <span dir="ltr">ffmpeg</span>) |
| <span dir="ltr">`SHA256SUMS.txt`</span> | — | هش <span dir="ltr">SHA-256</span> هر چهار فایل |

## English summary

<span dir="ltr">VoiceAccept v2.0.3 (build 17): definitively fixes the hidden Windows window by showing it immediately after `window.Create` / `SetChildContent` (plus a `showWindow` desktop-channel call from Dart's first post-frame) instead of waiting for the engine's first-frame callback that never fired on the user's Windows 10 laptop. Adds a native crash handler (`SetUnhandledExceptionFilter` + CRT signals logging exception codes like `0xC000001D`) and per-engine `self-check: probing &lt;id&gt; at &lt;path&gt;` lines to `startup.log`; runs the desktop engine self-check 1.5 s after the first frame. Builds desktop engines for baseline x86-64 (no static AVX/AVX2). New v4 workflow ships slim bundles without ffmpeg (~25 MB Windows ZIP, ~23 MB Linux tar.gz) and a per-user Inno Setup `Setup.exe`; `SHA256SUMS.txt` covers APK + ZIP + Setup.exe + tar.gz. Android APK uses the same debug keystore (v1+v2+v3), minSdk 24, targetSdk 34, no Accessibility references.</span>

</div>
