# تعليمات بناء التطبيق

## الطريقة 1 — GitHub Actions (موصى بها، لا تحتاج تثبيت شيء)
1. أنشئ مستودعاً على GitHub وارفع محتوى المشروع كما هو (المجلد `android/` يُولَّد آلياً).
2. يبدأ سير العمل `.github/workflows/build.yml` تلقائياً عند كل `push`، أو يدوياً من تبويب **Actions → Build, test & package → Run workflow**.
3. الخطوات: تثبيت Flutter 3.24.5 وJava 17 ← توليد مشروع أندرويد وضبطه (`tool/prepare_android.py`) ← `flutter analyze` ← `flutter test` ← اختبارات Python ← بناء APK ثم AAB.
4. نزّل الملف المضغوط **ame-rabbit-smart-farm-build** من صفحة التشغيل؛ يحتوي `AME-Rabbit-Smart-Farm-v2.0.0.apk` و`.aab` وتقارير التحليل والاختبارات.
5. لإصدار رسمي: أنشئ وسماً `v2.0.0` فيُنشأ Release يحتوي الملفات.

### التوقيع للنشر في Google Play (اختياري)
بدون أسرار التوقيع يُوقَّع APK بمفتاح التصحيح (صالح للتثبيت والتجربة فقط).
```bash
keytool -genkey -v -keystore ame-release.jks -keyalg RSA -keysize 2048 -validity 10000 -alias ame
base64 -w0 ame-release.jks > ks.b64
```
أضف في **Settings → Secrets and variables → Actions**:
`AME_KEYSTORE_BASE64` (محتوى ks.b64)، `AME_KEYSTORE_PASSWORD`، `AME_KEY_ALIAS`، `AME_KEY_PASSWORD`.
احفظ ملف المفتاح وكلمات المرور في مكان آمن: فقدانها يمنع تحديث التطبيق المنشور.

## الطريقة 2 — على حاسوبك
المتطلبات: Flutter **3.24.5** (stable)، Android SDK (API 35)، Java 17، Python 3.
```bash
flutter --version            # 3.24.5
cd ame_rabbit_smart_farm
flutter create --platforms=android --org com.ame --project-name ame_rabbit_smart_farm .
rm -f test/widget_test.dart  # مثال العدّاد الذي ينشئه flutter create
python3 tool/prepare_android.py
flutter pub get
flutter analyze
flutter test
flutter build apk --release        # build/app/outputs/flutter-apk/app-release.apk
flutter build appbundle --release  # build/app/outputs/bundle/release/app-release.aab
```
اختبارات Linux لقاعدة البيانات تحتاج `libsqlite3-dev` (`sudo apt install libsqlite3-dev`).

اختبارات Python (تقارن المحركات بـ SciPy):
```bash
pip install -r backend/requirements.txt
python3 -m pytest -q tools/verification backend
python3 tools/verification/dart_static_check.py lib
```

## لماذا لا يوجد مجلد android/ في المصدر؟
يُولَّد من قالب Flutter المطابق للإصدار المثبت ثم يُضبط بسكربت واحد قابل للمراجعة (`tool/prepare_android.py`): الأذونات، مستقبلات الإشعارات، minSdk 24، compileSdk 35، desugaring، التوقيع، الأيقونة، وإصدارات AGP 8.3.2 / Kotlin 1.9.24 / Gradle 8.7. هذا يتجنب تعارض ملفات Gradle مع إصدارات Flutter المختلفة.

## الخادم الاختياري
```bash
pip install -r backend/requirements.txt
export AME_API_TOKEN=change-me
uvicorn backend.app:app --host 0.0.0.0 --port 8080
```
للوكيل الذكي: `AME_AI_PROVIDER` (anthropic|openai)، `AME_AI_KEY`، `AME_AI_MODEL`، `AME_AI_BASE_URL` (للمتوافق مع OpenAI).

## حساس ESP32
افتح `firmware/esp32_mqtt_sensor/esp32_mqtt_sensor.ino` في Arduino IDE، فعّل الحساسات المتوفرة بالمفاتيح `USE_*`، أدخل Wi‑Fi وعنوان وسيط MQTT (مثل Mosquitto على شبكة المزرعة)، ثم في التطبيق: البيئة ← الحساسات ← أدخل العنوان والموضوع `ame/farm/sensors`.

## iOS (تجريبي)
يبني سير عمل منفصل يدوي («iOS build» في Actions) نسخة iOS غير موقّعة على macOS للتأكد من سلامة الكود. للتثبيت على iPhone تحتاج حساب Apple Developer وتوقيعاً:
```bash
flutter create --platforms=ios --org com.ame --project-name ame_rabbit_smart_farm .
python3 tool/prepare_ios.py
flutter build ipa   # بعد ضبط التوقيع في Xcode
```

## خادم المزرعة (المزامنة، النسخ، لوحة الويب)
```bash
export AME_API_TOKEN=change-me AME_DATA_DIR=/srv/ame
uvicorn backend.app:app --host 0.0.0.0 --port 8080
# لوحة الويب: http://<server>:8080/dashboard?token=change-me
```
