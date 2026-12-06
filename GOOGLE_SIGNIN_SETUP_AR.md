# الدخول بحساب Google في Trust in Med — خطوات المالك

> هذه الخطوات يعملها مالك المشروع (السوبر أدمن) مرة واحدة فقط.
> لا توجد أي كلمات سر أو مفاتيح سرية في هذا الملف — لا ترسل أي رمز هنا في المحادثة.

## 1) إنشاء جدول حسابات Google في Supabase

1. افتح لوحة Supabase: https://supabase.com/dashboard/project/jezkxfmrwfebevwrfnal
2. من القائمة اليسرى: **SQL Editor** ثم **New query**.
3. انسخ كل محتوى ملف `tim_google_users.sql` والصقه في المحرر، ثم اضغط **Run**.
4. إذا ظهر خطأ عن سياسة موجودة، أعد التشغيل مرة واحدة — الملف آمن لإعادة التشغيل.

## 2) تفعيل مزوّد Google في Supabase

1. في لوحة Supabase: **Authentication** ثم **Providers**.
2. افتح **Google** وفعّل **Enable Sign in with Google**.
3. أنشئ عميل OAuth في Google Cloud:
   - افتح https://console.cloud.google.com/apis/credentials
   - **Create Credentials > OAuth client ID**، نوع التطبيق **Web application**.
   - في **Authorized redirect URIs** أضف بالضبط:
     `https://jezkxfmrwfebevwrfnal.supabase.co/auth/v1/callback`
   - انسخ **Client ID** و **Client Secret** الناتجين.
4. ارجع إلى Supabase والصق Client ID و Client Secret في حقلي Google، ثم **Save**.

## 3) إضافة أول حسابات من داخل التطبيق

1. افتح التطبيق https://trust-in-med.vercel.app وادخل برمز السوبر أدمن.
2. افتح **الإعدادات** — ستجد بطاقة **«إدارة حسابات Google»**.
3. أضف إيميل Google، واختر الدور (طالب / دكتور / أدمن / مندوب)، وحدّد المادة للدكتور.
4. احفظ — يُحفظ الإيميل محلياً ويُزامَن مع جدول `tim_google_users` عند توفر الاتصال.

## 4) كيف يدخل الطلاب والدكاترة

- من شاشة الدخول، اضغط **«الدخول بحساب Google»** واختر حساب Google.
- الطالب يفتح له **بوابة الطلاب** مباشرة.
- الدكتور يفتح له **بوابة الدكتور** لمادته فقط: يرفع محاضراتها ويحضّر فيها.
- أي حساب Google غير مضاف في البطاقة يدخل **كطالب (قراءة فقط)**، ويظهر له تنبيه يطلب من المشرف العام إضافة إيميله.

## ملاحظات

- الدخول برمز الدخول القديم ما زال يعمل كما هو — Google خيار إضافي، وليس بديلاً إجبارياً.
- تشديد الكتابة في الجدول على السوبر أدمن فقط موضّح في أعلى ملف `tim_google_users.sql` — يحتاج UID حساب السوبر أدمن في Supabase Auth.
- إذا ظهرت رسالة «الدخول بحساب Google غير مفعّل بعد»، فهذا يعني أن الخطوة (2) لم تكتمل بعد.
