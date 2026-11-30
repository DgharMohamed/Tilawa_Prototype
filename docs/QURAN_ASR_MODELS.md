# توثيق نماذج الذكاء الاصطناعي المجانية للتتبع الصوتي للقرآن (Quran ASR)

يهدف هذا الملف إلى توثيق النماذج المجانية ومفتوحة المصدر المتاحة للتعرف على تلاوة القرآن الكريم وتشغيلها محلياً (Offline) على الهاتف داخل `tilawa_prototype` عبر Flutter، لاستخدامها كبدائل في حال عدم كفاءة النموذج الأول.

---

## 1. الخيار الأساسي (الموصى به): `Abdou/quran-asr-small`
- **المستودع**: `https://huggingface.co/Abdou/quran-asr-small`
- **الحجم**: ~36 MB (نسخة `int8` ONNX).
- **البنية**: CTC مع `sherpa-onnx` (مُحسّن للتشغيل اللحظي Streaming على الهاتف).
- **المميزات**:
  - يخرج نصاً عربياً عثمانياً مباشراً بدلاً من الفونيمات الخام.
  - يدعم الترتيل البطيء والحدر السريع (حفص وورش).
  - خفيف جداً على الذاكرة والمعالج في أجهزة Android.
- **حزمة Flutter**: `sherpa_onnx` + `record` (16 kHz, 16-bit mono PCM).

---

## 2. البديل الأول (FastConformer): `mohammed/fastconformer-quran-ar-onnx-int8`
- **المستودع**: `https://huggingface.co/mohammed/fastconformer-quran-ar-onnx-int8`
- **البديل الشبيه**: `https://huggingface.co/TheGreatQuran/QuranKarim-SpeechToText-onnxModel`
- **البنية**: NVIDIA FastConformer (مُدرّب على بيانات `tarteel-ai/everyayah`) ومصدّر بصيغة ONNX (`int8` / `q8`) متوافقة مع `sherpa-onnx`.
- **متى نستخدمه؟**: إذا أردنا دقة أعلى في التعرف على التلاوة المتصلة مع قراء متنوعين عند توفر مساحة أكبر للتطبيق.

---

## 3. البديل الثاني (Whisper ONNX): نماذج Tarteel
- **النموذج الأساسي**: `https://huggingface.co/tarteel-ai/whisper-base-ar-quran`
- **نسخ ONNX الجاهزة للهاتف**:
  - `https://huggingface.co/omartariq612/tarteel-ai-whisper-tiny-ar-quran-onnx` (الأخف)
  - `https://huggingface.co/forgers20/tarteel-ai-onnx-whisper-base-ar-quran`
  - `https://huggingface.co/Synthesium/quran-whisper-sherpa-onnx`
- **البنية**: Encoder-Decoder (`encoder_model.onnx` + `decoder_model.onnx`).
- **متى نستخدمه؟**: ممتاز لتصحيح الآيات الكاملة أو التسميع غير المتصل بالزمن الحقيقي، لكنه أبطأ في التتبع الفوري كلمة بكلمة مقارنةً بنماذج CTC / FastConformer.

---

## 4. معيار التقييم (Benchmark)
- **المجموعة المرجعية**: `https://huggingface.co/datasets/Quran-Lab/quranic-asr-benchmark`
- تحتوي على 600 مقطع صوتي (تسجيلات استوديو + تسجيلات ميكروفون هاتف حقيقية) لاختبار دقة النموذج قبل اعتماده.

---

## 5. معمارية المطابقة الموصى بها فوق مخرجات النص (Post-Processing)
1. **تطبيع النص العربي**: إزالة التشكيل، وتوحيد الهمزات (`أ إ آ -> ا`)، والتاء المربوطة (`ة -> ه`)، والألف المقصورة (`ى -> ي`).
2. **نافذة بحث أمامية أحادية الاتجاه (Monotonic Word Window)**:
   - مقارنة آخر كلمات ناتجة من النموذج مع أقرب 5 إلى 8 كلمات قادمة في السورة الحالية فقط باستخدام مسافة Levenshtein على مستوى الكلمات.
   - تحريك المؤشر للأمام فقط لمنع القفز العشوائي بين الآيات المتشابهة.
3. **وضع التلاوة الحرة مقابل التسميع**:
   - في **التلاوة الحرة**: إضاءة الكلمات تدريجياً (Ink Reveal) دون وسم أخطاء باللون الأحمر.
## 6. مقارنة موضوعية للنماذج في وضع التتبع المحلي (Offline Evaluation)

| النموذج | البنية | الحجم | التشكيل | زمن الاستدلال (الهاتف) | التوصية |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `tarteel-ai/whisper-base-ar-quran` *(الأساس الحالي)* | Whisper INT8 (`sherpa_onnx`) | ~159 MB | **نعم (كامل)** | ~400–650 ms للمقطع | **الأساس الموصى به** مع `Silero VAD` للتسميع وفحص الحركات |
| `Abdou/quran-asr-small` | Zipformer CTC INT8 | ~36 MB | لا (حروف فقط) | ~55 ms | مناسب للأجهزة الضعيفة فقط، حساس للضوضاء بدون VAD |
| `mohammed/fastconformer-quran-ar-onnx-int8` | FastConformer RNN-T INT8 | ~129 MB (`encoder` 119 + `decoder` 5 + `joiner` 5) | غير متحقق على INT8 | غير متحقق على الهاتف | **تجريبي / بانتظار التحقق**: يتطلب مطابقة كاش NeMo (`17x70x512`, `17x512x8`) مع `sherpa_onnx` |

---

## 7. تدقيق المرحلة الثانية (Phase 2 Audit): FastConformer والعمارة الهجينة ومجموعة التقييم

### أ. مجموعة التقييم `Quran-Lab/quranic-asr-benchmark`
- **الحالة**: مقيدة بالوصول (`gated: "auto"`) برخصة `quran-lab-npl-1.2`، وتضم 600 مقطعاً (3 أقسام × 200 مقطع): `everyayah_heldout` (استوديو)، `qul_alnufais`، و`tlog_holdout` (تسجيلات ميكروفون هاتف حقيقية من مستخدمين).
- **التعامل**: لا يتم تنزيلها تلقائياً. تم بناء محمل محلي مرخّص `AsrMetrics.loadAuthorizedJsonlSamples` في `lib/engine/asr_evaluator.dart` لقراءة `metadata.jsonl` / `benchmark.jsonl` مع ملفات WAV المحلية.

### ب. تدقيق `mohammed/fastconformer-quran-ar-onnx-int8` وتوافقه مع `sherpa_onnx ^2.0.3`
- **البنية**: NeMo `EncDecHybridRNNTCTCBPEModel` (فرع RNN-T Transducer فقط: `encoder.int8.onnx`، `decoder.int8.onnx`، `joiner.int8.onnx`، `tokens.txt` بـ 1024 وحدة BPE، تردد 16 kHz، 80-dim log-Mel، subsampling 8x، سياق الانتباه `[128, 0]`).
- **تحذير التوافق**: بطاقة النموذج تذكر صراحةً: *"Python verification with sherpa-onnx pending due to cache dimension configuration. On-device testing recommended."* وتحتاج أبعاد الكاش `cache_last_channel: [17, 70, 512]` و`cache_last_time: [17, 512, 8]`. كما أن دقة `0.14%` WER هي لنسخة NeMo الأساسية وليست لنسخة INT8 ONNX (`Pending verification`).
- **توصية إدارة الأصول (Assets)**: عدم تضمين النموذج (~129 MB) داخل `assets/` الإنتاجية قبل التحقق الميداني؛ واستخدام التنزيل عند الطلب (On-demand model pack) مع التحقق من التجزئة (Checksum) عند اعتماده مستقبلاً.

### ج. تقييم العمارة الهجينة (Hybrid Architecture)
- تشغيل `FastConformer` (~129 MB) بالتوازي مع `Whisper Base` (~159 MB) يرفع حجم الأصول إلى ~288 MB+ ويزيد استهلاك الذاكرة والمعالج والحرارة والبطارية على الهواتف المتوسطة.
- **التوصية**: الإبقاء على **Silero VAD + Whisper Base AR Quran** كمحرك إنتاجي أساسي موثوق، واستخدام `StreamingWordCommitter` (`lib/engine/streaming_word_committer.dart`) مع `AsrEvaluator` (`lib/engine/asr_evaluator.dart`) لاختبار أي نموذج متدفق (FastConformer أو Zipformer) على عينات الهاتف الحقيقية قبل دمجه في التطبيق.

---

## 8. جاهزية التحقق على الأجهزة الحقيقية (Phase 4: Real-Device Validation & Tajweed Scope)
- **التتبع والقياس على Android (`DeviceProfiler` + `MainActivity.kt`)**: قناة `tilawa/device_profiler` تقيس طراز الجهاز، إصدار Android، الذاكرة المتاحة والكلية، `NativeHeap`، زمن CPU، مع حساب `P50`/`P95` وزمن VAD وWhisper و`WordMatcher` وفقدان مخزن الصوت (`bufferOverflows`). الحقول غير المدعومة تُرجع `null` صراحةً دون اختلاق.
- **التحقق من سلامة البيانات (`DatasetIntegrityValidator`)**: فحص التكرار، الملفات المفقودة، ترويسة WAV، معدل العينات (`16000 Hz`)، النصوص الفارغة، وصحة المراجع القرآنية.
- **اختيار الإعدادات وفق Accuracy-First (`selectAccuracyFirstConfig`)**: لا يتم ترشيح أي إعداد لـ `StreamingWordCommitter` إلا بعد اجتياز قيود الدقة ومنع التقدم الخاطئ والتراجع أولاً، ثم اختيار الأقل تأخيراً.
- **نطاق التجويد**: خط `Whisper + WordMatcher` الحالي يقيس **مطابقة الكلمات والحركات الأساسية (في وضع الحفظ) فقط**، ولا يدّعي تقييم أحكام التجويد (الغنة، المدود، الإدغام، الإخفاء، التفخيم، الترقيق) التي تتطلب نماذج صوتية متخصصة ومجموعات بيانات محكمة التجويد مستقبلاً.



