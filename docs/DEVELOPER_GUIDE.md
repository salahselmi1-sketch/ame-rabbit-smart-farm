# دليل المطور — AME Rabbit Smart Farm

## البنية
```
lib/
  main.dart                تهيئة قاعدة البيانات والإشعارات وتسجيل الأخطاء
  app.dart                 MaterialApp، الإعداد الأول، الدخول، الصفحة الرئيسية (DashboardData)
  core/
    db.dart                مخطط SQLite (37 جدولاً) + زرع البيانات العلمية
    repo.dart              وصول عام للبيانات مع سجل تدقيق لكل إضافة/تعديل/حذف
    app_state.dart         اللغة، الثيم، المزرعة، المستخدم، الصلاحيات، الوحدات (provider)
    security.dart          تجزئة PIN، التخزين الآمن للمفاتيح
    i18n.dart              context.tr(ar,en)، التسميات، قائمة الوحدات
    theme.dart             الألوان (أخضر داكن/فاتح، أحمر للتحذير، برتقالي للتنبيه)
  data/                    seed_breeds / seed_diseases / seed_reference / seed_rules (مع المصادر)
  engines/                 منطق نقي بلا Flutter — قابل للاختبار
    simplex.dart           برمجة خطية ثنائية المرحلة (Bland)
    feed_formulator.dart   تركيب علف بأقل تكلفة + LP مرن لتحديد العجز
    breeding_calendar.dart التقويم التناسلي وفاحص التوافق
    pedigree.dart          القرابة وF (طريقة تكرارية بترتيب طوبولوجي)
    inference.dart         نظام خبير بأوزان أدلة + كتالوج الحقائق
    stats.dart             إحصاءات، ADG، FCR، اتجاهات، شذوذ، انتخاب، QuantGen
    finance.dart           أرباح وخسائر، تعادل، ROI، NPV، جدوى بسيناريوهات
    farm_design.dart       الأقفاص، المساحات، التهوية، الطاقة الشمسية، المخلفات
    audio_analysis.dart    إطارات RMS، كشف أحداث، مركز طيفي، كاتب WAV
    image_analysis.dart    جودة الصورة، كاشف الحركة/الخمول، دورية الإشارة
  services/                facts (تجميع الحقائق)، incidents (سير المراقبة + الماسح)،
                           notifications، reports (PDF/Excel/CSV/JSON/QR)، backup،
                           mqtt_service، ai_provider
  ui/                      شاشة لكل وحدة + widgets/entity.dart (CRUD عام مبني على specs.dart)
test/                      engines_test.dart، database_test.dart (sqflite_common_ffi)، fixtures/
tools/verification/        نسخ Python مطابقة للمحركات مقارنة بـ SciPy + فاحص ساكن
backend/                   FastAPI اختياري (تحسين، نسب، وكيل ذكاء اصطناعي)
firmware/                  ESP32 → MQTT
tool/prepare_android.py    ضبط مشروع أندرويد المولَّد
```

## قرارات تقنية
| القرار | السبب |
|---|---|
| Flutter + Dart، sqflite بـ SQL صريح بدل Drift | لا توليد كود (build_runner) → أقل نقاط فشل؛ المخطط واضح في ملف واحد |
| provider بدل Riverpod/Bloc | حالة عامة صغيرة؛ الشاشات تقرأ من المستودع مباشرة |
| محركات في Dart نقية | تعمل دون إنترنت وتُختبر دون جهاز |
| Simplex مكتوب يدوياً | المسائل صغيرة (عشرات المتغيرات)؛ لا مكتبة أصلية؛ مطابق لـ HiGHS في الاختبارات |
| tflite_flutter دون نموذج مضمّن (v1.2) | المحرك جاهز لنماذج يستوردها المالك ويعتمدها؛ لا يوجد نموذج أرانب عام موثوق لتضمينه |
| وصف الصور عبر نموذج عام بصيغة JSON مقيدة | قائمة علامات مغلقة (`visualFactKeys`)، والمحلل يتجاهل أي مفتاح أو قيمة غير منطقية، والمستخدم يؤكد كل علامة |
| تسميات ثنائية اللغة في موضع الاستخدام | لا ملفات ARB أو توليد؛ لا نص بلا ترجمة |
| مشروع android/ يولَّد في CI | توافق قالب Gradle مع إصدار Flutter المثبت |

## المبادئ الإلزامية في الكود
1. **لا قيمة مختلقة**: الدوال الإحصائية تعيد `null` عند نقص البيانات، والواجهة تعرض "-" أو "غير متوفر".
2. **لا نتيجة ذكاء اصطناعي محاكاة**: ما لا نموذج له يُعرض كقياس إشارة أو فحص موجه، مع ذكر الحدود.
3. **الخلطة غير المتوازنة ليست صالحة**: `FormulationResult.feasible == false` يمنع الحفظ.
4. **"استكمال" ≠ "محلول"**: `IncidentService.continueWithOverride` يسجل `overridden` بسبب إلزامي.
5. **كل كتابة مدققة**: استخدم `Repo.i.insert/update/delete` وليس `db` مباشرة.
6. **لا إرسال خارجي دون موافقة**: `AiProvider.chat` يُستدعى فقط بعد نافذة الموافقة.

## إضافة وحدة جديدة
1. جدول في `AppDb.schema` + أضف اسمه إلى `AppDb.tables` (للنسخ الاحتياطي). لتغيير مخطط قاعدة موجودة: ارفع `AppDb.version` وأضف `onUpgrade`.
2. إن كانت CRUD بسيطة: `EntitySpec` في `ui/specs.dart` واستخدم `EntityListScreen`.
3. منطق الحساب في `engines/` مع اختبار في `test/`.
4. أضف المفتاح إلى `Modules.all` (i18n.dart) وإلى `_modules()` في `app.dart`.

## إضافة حقيقة/قاعدة استنتاج
- الحقيقة: أضفها إلى `FactCatalog.facts` (النوع، العربية، الإنجليزية) واجمعها في `FactsService.collect` من السجلات أو في الفحص الموجه.
- القاعدة: من لوحة المالك أو في `data/seed_rules.dart` (للقيم الافتراضية) — اختبار `every seeded rule parses` يتحقق منها.

## النماذج والذكاء الاصطناعي (v1.2)
- `services/vision_ai.dart`: `buildVisionPrompt` + `parseVisionReply` (نقيّة ومختبرة) + `VisionAi.analyze` (يحفظ في `media` بنوع `ai_vision`).
- `services/ai_provider.dart` → `AiProvider.vision()`: صور base64 لـ Anthropic Messages أو `image_url` لواجهات OpenAI.
- `services/model_runner.dart`: `ModelMeta` (من `ai_models.validation` JSON) و`ModelRunner.classifyImage/classifyAudio` (TFLite؛ يدعم مخرجات float/uint8/int8).
- `engines/frames.dart`: تحويل YUV420→RGB، JPEG، موتر الإدخال `[1,h,w,3]`، قراءة التسميات، topK.
- `ui/vision/ai_review_screen.dart` (موافقة ← مراجعة ← فحص موجه) و`ui/vision/models_screen.dart` (استيراد/تحقق/اعتماد/تصدير).
- لإضافة نموذج أرانب حقيقي: صدّر قاعدة البيانات التدريبية، درّب (مثلاً MobileNetV3 مع Model Maker أو Keras ← TFLite)، اختبر على بيانات مستقلة، ثم استورد واعتمد من التطبيق.

## الاختبارات
- `flutter test`: محركات (LP، علف، نسب، تقويم، استنتاج، مالية، تصميم، إحصاء، صوت، صورة، أمان) + تكامل قاعدة البيانات (الزرع، التدقيق، الاستمرارية بعد الإغلاق، النسخ والاستعادة، سير الحوادث، الماسح، اللوحة).
- `pytest tools/verification backend`: مطابقة المحركات لـ SciPy/HiGHS والطريقة الجدولية للقرابة.
- `tools/verification/dart_static_check.py`: استيرادات مفقودة، رموز غير مستوردة، أعضاء غير معرفة، أقواس.
