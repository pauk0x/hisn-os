# Hisn OS

Hisn OS هو مشروع توزيعة Linux خفيفة موجهة للأداء العالي والألعاب. يستخدم المشروع نواة Linux مع قاعدة Debian Minimal، ويفصل مكونات سطح المكتب والتطبيقات في حزم Rust مستقلة داخل Cargo Workspace.

## الحالة الحالية

المستودع يضم نموذجاً أولياً قابلاً للبناء لكل وحدة:

- `hisn-shell`: نموذج حالة لسطح المكتب وشريط علوي وDock، مع نقطة تكامل Wayland/Labwc.
- `hisn-files`: نموذج مدير الملفات مع الأماكن السريعة وBreadcrumb وعدّ العناصر.
- `hisn-runner`: تشغيل `.exe` و`.msi` عبر Wine مع مسار prefix قابل للتخصيص.
- `hisn-store`: كتالوج Flatpak أولي لتثبيت Steam وLutris وDiscord وFirefox.
- `assets/logo.svg`: الشعار الرسمي المتدرج المستخدم في الثيم وشاشة الإقلاع.
- `build-hisn-iso.sh`: بناء الحزم وتجميع ISO أولي.

تستخدم الوحدات الثلاث واجهات رسومية فعلية مبنية بـ Slint. كل واجهة تحمل الشعار البنفسجي من SVG، وتستخدم ألواناً شبه شفافة وحوافاً دائرية مستوحاة من تصميم الزجاج الشفاف. تعمل الواجهات على Wayland/X11 عبر backend Slint الافتراضي، ويمكن تشغيلها عبر `cargo run -p hisn-shell` أو `cargo run -p hisn-files` أو `cargo run -p hisn-store`.

## المتطلبات

للفحص والبناء المحلي:

```bash
sudo apt install build-essential pkg-config xorriso
rustup toolchain install stable
cargo check --workspace
cargo build --workspace --release
```

لتجربة الوحدات:

```bash
cargo run -p hisn-shell
cargo run -p hisn-files -- "$HOME"
cargo run -p hisn-store
cargo run -p hisn-runner -- ./game.exe
```

يتطلب `hisn-runner` وجود Wine، ويتطلب `hisn-store` وجود Flatpak مع مستودع Flathub. لن يتم تثبيت أي حزمة تلقائياً عند تشغيل القائمة بدون اسم تطبيق.

## بناء ISO

```bash
./build-hisn-iso.sh
```

ينتج السكربت `Hisn-OS-amd64.iso`. يحتاج بناء صورة إقلاع إنتاجية إلى إضافة rootfs حي، kernel، initramfs، bootloader، Mesa/Vulkan، Calamares، وضبط Labwc داخل مرحلة image assembly. السكربت الحالي يتحقق من Cargo ويضع الملفات التنفيذية والثيم والشعار في staging directory، ثم ينشئ ISO صالحاً للفحص الآلي.

يمكن اختيار ملف تعريف مستقبلي عبر:

```bash
HISN_PROFILE=debian-minimal ./build-hisn-iso.sh
```

يرفض السكربت البناء على معمارية غير `amd64` افتراضياً. لإنشاء حاوية ISO smoke test محلية على `arm64` فقط، استخدم `HISN_ALLOW_NON_AMD64=1`؛ لا تُعد هذه الصورة وسيط تثبيت amd64.

## الهوية البصرية

الشعار مبني بالكامل من SVG، لا يعتمد على صور نقطية. الخلفية تستخدم تدرج `#DCD6F7` إلى `#7B68EE`. المكعب يستخدم تدرجات `#6C5CE7` إلى `#A29BFE` مع وجه علوي أبيض وعلامتي H وW.

## GitHub Actions

يعمل `.github/workflows/build-iso.yml` عند تشغيله يدوياً أو دفع tag يبدأ بـ `v`. ينفذ `cargo build --workspace --release`، يبني ISO، يحفظه كـ artifact، ويرفعه إلى GitHub Release عند وجود tag.

## الترخيص

MIT. راجع `LICENSE` عند إضافة ملفات الترخيص الرسمية للمشروع.
