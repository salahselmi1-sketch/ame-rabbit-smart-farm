# AME Rabbit Smart Farm — v1.1.0

تطبيق أندرويد متكامل لإدارة مزارع الأرانب وتربيتها وتشخيص مشكلاتها وتحسين إنتاجها. مستقل عن أي مشروع AME آخر، يعمل دون إنترنت، وتحت سيطرة المالك الكاملة.

**Android app for rabbit-farm management: herd, breeding, genetics, least-cost feed formulation, environment, camera/audio measurements, veterinary decision support, monitoring workflow, farm design, production, finance, inventory, waste, reports. Offline-first, Arabic (RTL) + English.**

## الوحدات
مهام اليوم • القطيع وQR • السلالات • التزاوج والتكاثر • الوراثة والانتخاب • التغذية وتركيب الأعلاف بأقل تكلفة • مراقبة البيئة وحساسات ESP32 (MQTT وBluetooth) ومراقبة في الخلفية • الكاميرا (حركة، خمول، جودة صورة، تنفس تجريبي) • تحليل الأصوات وبناء قاعدة تدريب • الموسوعة البيطرية (25) والفحص الموجه ومحرك الاستنتاج • أطلس التشريح • التحصينات والأدوية وفترات السحب • المراقبة والإرشاد (حوادث بسجل دائم) • تصميم المزرعة والطاقة الشمسية ومخطط ثنائي الأبعاد • الإنتاج والتسمين • المالية ودراسة الجدوى • المخزون • المخلفات • جهات الاتصال • المساعد الذكي • التقارير PDF/Excel/CSV/JSON • لوحة تحكم المالك.

الحالة التفصيلية لكل وظيفة (مكتمل/جزئي/غير مكتمل): [docs/FEATURE_STATUS.md](docs/FEATURE_STATUS.md)

## المبادئ
- لا بيانات وهمية ولا نتائج ذكاء اصطناعي محاكاة؛ ما لا نموذج له يُصرَّح به.
- كل قيمة علمية مرفقة بمصدرها؛ القيم غير الموثقة تبقى فارغة.
- لا تشخيص مؤكد ولا جرعات تلقائية؛ الاشتباهات تُعرض مع الأدلة والبيانات الناقصة والبدائل.
- لا إرسال لأي بيانات خارج الهاتف دون موافقة صريحة؛ لا مفاتيح سرية داخل APK.

## البناء
راجع [docs/BUILD.md](docs/BUILD.md). باختصار: ارفع المشروع إلى GitHub وسيبني سير العمل APK وAAB ويشغل الاختبارات تلقائياً.

## الوثائق
| الملف | المحتوى |
|---|---|
| docs/USER_GUIDE_AR.md | دليل الاستخدام |
| docs/ADMIN_GUIDE_AR.md | دليل إدارة البرنامج ولوحة المالك |
| docs/DEVELOPER_GUIDE.md | دليل المطور والبنية |
| docs/BUILD.md | تعليمات البناء والتوقيع والخادم والحساس |
| docs/TEST_REPORT.md | تقرير الاختبارات |
| docs/FEATURE_STATUS.md | الوظائف المكتملة وغير المكتملة |
| docs/LIBRARIES_AND_LICENSES.md | المكتبات والتراخيص |
| CHANGELOG.md | سجل التغييرات |

## هيكل المشروع
`lib/` التطبيق • `test/` اختبارات Dart • `tools/verification/` مطابقة المحركات مع SciPy • `backend/` خادم FastAPI اختياري • `firmware/` ESP32 • `tool/prepare_android.py` ضبط أندرويد • `.github/workflows/build.yml` البناء الآلي.
