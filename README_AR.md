# NotchLyrics — دليل التثبيت بالعربي
لبناء IPA وتثبيته على Windows بدون Mac، ابدأ من README_WINDOWS_AR.md.
**iPhone • iOS 26 أو أحدث • SwiftUI + ActivityKit + WidgetKit**

هذا مشروع Xcode كامل، وليس تطبيق IPA موقّعًا أو منشورًا. لا يشغّل أي صوت ولا يتحكم في Spotify ولا يحتاج إلى CarPlay entitlement.

## مهم قبل البداية

1. Apple تدعم عرض Live Activities في CarPlay ابتداءً من iOS 26. التطبيق يستخدم `ActivityFamily.small` بدل تطبيق CarPlay منفصل. النظام هو الذي يختار مكان وتوقيت ظهور البطاقة.
2. في Spotify، القسم III من Developer Policy يقيّد الدمج مع خدمة كلمات خارجية. **الربط Spotify + LRCLIB متاح من إعدادات الإصدار 1.2 لمن لديه الموافقات اللازمة من Spotify وحقوق عرض/تخزين الكلمات.** يتطلب تأكيد الاستخدام المصرح به قبل تسجيل الدخول. لا تعتبر الحصول على Client ID أو كون المشروع شخصيًا إذنًا بهذا الدمج.
3. iOS يعلّق التطبيقات التي تعمل في الخلفية. لا يستطيع Widget أو Live Activity طلب الإنترنت بنفسه. هذا الإصدار يزامن الخطوط أثناء بقاء NotchLyrics مفتوحًا، ويوقف المزامنة عند الانتقال للخلفية ويظهر حالة التوقف المؤقت. عند العودة يجلب موقع Spotify الحقيقي من جديد. **لا يضمن تغيير الكلمات باستمرار على شاشة القفل أو أثناء استخدام تطبيق آخر / قفل الهاتف**. لا توجد حيلة تشغيل صوت صامت أو إذن غير مناسب.
4. المشروع لم يُبنَ على Mac ولم يُختبر على سيارة فعلية. فُحصت بنية وملفات المشروع في Linux؛ يجب إجراء بناء واختبار Xcode على جهازك.

## 1. ماذا تحتاج؟
- Mac يستطيع تشغيل Xcode 26 أو أحدث (وSDK متوافق مع جهازك). Xcode غير متاح على Windows.
- iPhone عليه iOS 26 أو أحدث؛ Dynamic Island يتطلب جهازًا يدعمه.
- حساب Apple لتوقيع التطبيق. يمكن تجربة Personal Team على جهازك عند توفر التوقيع، وقد يكون التثبيت المجاني مؤقتًا.
- Spotify Premium للحساب المطوّر إذا أردت استخدام Spotify Development Mode، والحساب مصرح له في لوحة Spotify. لا تحتاج Spotify لتجربة Demo.

## 2. تشغيل التطبيق من Xcode
1. فك ضغط ملف ZIP على الـ Mac بالكامل.
2. افتح المجلد `NotchLyrics` ثم انقر مرتين على `NotchLyrics.xcodeproj`. **لا تنشئ مشروعًا جديدًا ولا تنسخ الملفات يدويًا.**
3. من Xcode > Settings > Accounts، اضغط + وسجل Apple Account.
4. من Project Navigator (يسار الشاشة) اضغط الأيقونة الزرقاء NotchLyrics.
5. تحت TARGETS، اختر **NotchLyrics** > Signing & Capabilities. فعّل Automatically manage signing، ثم حدد Team الخاص بك.
6. كرر لنفس Team على **NotchLyricsWidget**، و**NotchLyricsTests** إذا أردت تشغيل الاختبارات على جهاز حقيقي.
7. لو ظهر خطأ بأن Bundle Identifier مستخدم، غيّر معرف التطبيق مثل:
   - App: `com.yourname.notchlyrics`
   - Widget: `com.yourname.notchlyrics.widget`
   - Tests: `com.yourname.notchlyrics.tests`
   يجب أن يبدأ معرف الـ Widget بمعرف التطبيق، ثم لاحقة. لا تغيّر OAuth callback إلا إذا عدّلت الإعدادات والكود ولوحة Spotify معًا.
8. أوصل iPhone بالـ Mac عن طريق USB، افتح قفل الهاتف ووافق على Trust إذا ظهر.
9. من أعلى Xcode حدد Scheme **NotchLyrics** وحدد iPhone كوجهة بدل Simulator. عند الحاجة افتح iPhone Settings > Privacy & Security > Developer Mode، فعّله وأعد التشغيل ثم وافق. قد يظهر الخيار بعد اقتران الجهاز بالـ Mac.
10. اضغط **▶ Run** أو Cmd+R. إذا ظهر خطأ توقيع، تأكد من Team في التطبيق والـ Widget والمعرفات.
11. على iPhone تأكد من تمكين Live Activities في إعدادات النظام/التطبيق. افتح NotchLyrics.

## 3. جرب أولًا بدون Spotify
1. اضغط **Run demo**. ستظهر كلمات تجريبية أصلية بالعربي والإنجليزي كل 3 ثوانٍ. التطبيق لا يشغل صوتًا.
2. جرّب Pause demo ثم Resume demo، واسحب شريط التقدم لاختبار الانتقال للأمام والخلف.
3. عدّل Sync offset بواسطة + و− بمقدار 0.25 ثانية، من −10 إلى +10. + يعني إظهار الكلمات أبكر، و− يعني تأخيرها.
4. إن كان الجهاز يدعم Dynamic Island راقب ظهور النشاط. تستطيع الضغط مطولًا عندما يكون ذلك آمنًا لرؤية العرض الموسع.
5. افتح **CarPlay Dashboard** والسيارة متوقفة أو استخدم CarPlay Simulator. أبقِ NotchLyrics في واجهة الآيفون أثناء اختبار المزامنة. إذا انتقلت للخلفية سيعرض النشاط أن المزامنة توقفت. قد يؤخر النظام التحديث أو يخفي النشاط حسب مساحة الشاشة والأولويات.
6. اضغط **End session** لإغلاق النشاط نهائيًا.
7. يمكنك بدل Demo الضغط على **Import my LRC file** ثم اختيار ملف LRC خاص بك أو مصرح لك باستخدامه من Files. الاختبار محلي بساعة مستقلة ويمكن تحريكها يدويًا، وليس ربطًا مع Spotify.
   يوجد ملف مثال `Examples/Practice.lrc`.

## 4. إعداد Spotify وLRCLIB (فقط للاستخدام المصرّح به)
**لا تنفذ هذه المرحلة إلا بعد الحصول على الموافقات اللازمة فعلًا.**

- افتح https://developer.spotify.com/dashboard
- سجل الدخول بحساب Spotify Premium للمطور.
- أنشئ تطبيقًا باسم NotchLyrics باختيار **iOS** (‏App Remote SDK)، وأضف Bundle ID الخاص بالتطبيق المثبّت (الافتراضي `com.moath.notchlyrics`؛ وإذا غيّرته أداة التوقيع مثل Sideloadly فأضف المعرّف الجديد). لا تحتاج Client Secret.
- في Settings الخاص بتطبيق Spotify، أضف Redirect URI بالضبط:
  ```
  com.moath.notchlyrics.oauth://callback
  ```
- احفظ الإعدادات. في Development Mode استخدم حساب المالك أو أضف حسابك في User Management/Authorized Users حسب ما يظهر في اللوحة. الحد الحالي للتطبيقات الجديدة هو Client ID واحد للمطور وما يصل إلى خمسة حسابات مصرح لها؛ قد تتغير شروط اللوحة.
- انسخ **Client ID** فقط؛ لا تنسخ Client Secret.

بعد الإذن المسبق والحقوق اللازمة:
1. ثبّت الإصدار 1.2 وافتح NotchLyrics > Connect Spotify، أو اضغط الترس.
2. اضغط Enable authorized Spotify integration. اقرأ التنبيه وأكد فقط إن كانت لديك الموافقات اللازمة.
3. ألصق Client ID واضغط Sign in with Spotify. افتح صفحة تسجيل الدخول الرسمية ووافق على صلاحية قراءة حالة التشغيل.
4. شغّل أغنية في تطبيق Spotify الرسمي، ثم عد إلى NotchLyrics واضغط Done ثم Start Spotify sync. أبقِ NotchLyrics مفتوحًا.
5. إعداد Keep screen awake during a session مفعّل افتراضيًا. لا يمدد تشغيل التطبيق في الخلفية عند إغلاق الشاشة يدويًا.
6. لا تحتاج Client Secret ولا تحتاج تغيير Info.plist: يستخدم LRCLIB رابط المستودع العام لتعريف التطبيق. يتلقى LRCLIB اسم التراك والفنان والألبوم والمدة فقط للبحث، وليس توكن Spotify.
7. لإلغاء الاتصال أو إيقاف التكامل وحذف البيانات: Settings > Disconnect & delete cache أو Disable Spotify integration. تستطيع أيضًا إلغاء وصول التطبيق من https://www.spotify.com/account/apps/ .

## 5. اختبار CarPlay
### سيارة حقيقية
1. أوصل iPhone بسيارة تدعم CarPlay عبر السلك أو لاسلكيًا.
2. عندما تكون السيارة متوقفة، افتح Dashboard وشغّل Demo على NotchLyrics.
3. راقب البطاقة الصغيرة. لا تبحث عن أيقونة تطبيق مستقلة في شبكة تطبيقات CarPlay: هذا المشروع ليس تطبيق CarPlay Framework.
4. اختبر النص الطويل والعربي، ثم اقفل الشاشة وضع الهاتف بالخلفية؛ يجب أن يعرض Sync paused / stale (قد يتأخر النظام).

### CarPlay Simulator الرسمي
- Xcode 27 وما بعده: افتح Device Hub، وصل iPhone عبر USB، اختر الجهاز ثم CarPlay Simulator من قائمة Device.
- Xcode 26: نزّل Additional Tools for Xcode من https://developer.apple.com/download/all/ (تسجيل دخول Apple)، شغّل CarPlay Simulator من مجلد Hardware ووصّل iPhone.
- إن لم يتوفر Simulator، استخدم سيارة أو شاشة CarPlay حقيقية. لا تعتمد على الاختبار في محاكي iPhone وحده للتأكد من CarPlay.

## 6. الأخطاء المتوقعة
| الحالة | الحل |
|---|---|
| Set up Spotify | استخدم زر Enable authorized Spotify integration فقط بعد الموافقة اللازمة، ثم ألصق Client ID. Demo وملف LRC يعملان دون تسجيل الدخول. |
| Invalid redirect URI | تأكد أن الرابط المسجل يطابق حرفيًا رابط callback أعلاه ولا توجد / إضافية. |
| 403 | تأكد من Premium للمطور، إضافة المستخدم ضمن Development Mode، صلاحية القراءة، وإتاحة endpoint للتطبيق. |
| 401 / Reconnect | يحاول تحديث access token مرة واحدة. عند رفض الـ refresh أعد تسجيل الدخول. |
| 429 | يحترم التطبيق Retry-After بما في ذلك بعد إغلاق التطبيق. لا تضغط تحديث بسرعة. |
| No synced lyrics | لم يجد LRCLIB نتيجة متزامنة تطابق العنوان والفنان والألبوم والمدة. بعض الأغاني لا توجد كلماتها أو توجد نسخة مختلفة فقط. |
| Offline | يوقف تطبيق السطر القديم ويعيد المحاولة بتأخير تدريجي. لا يستمر بالتخمين من موقع غير مؤكّد. |
| Sync paused | فتح تطبيق آخر أو قفل الآيفون أوقف التحديث المستمر. افتح NotchLyrics مرة أخرى. |
| Live Activity disabled/missing | تحقق من الإعدادات، وابدأ النشاط من التطبيق المفتوح. قد يقرر النظام عدم عرضه في CarPlay. |
| CarPlay ليس فيه أيقونة NotchLyrics | طبيعي، هذا Live Activity وليس تطبيق CarPlay منفصلًا. |

## 7. تشغيل الاختبارات
- اختر NotchLyrics scheme وiPhone Simulator يعمل بـ iOS 26+ (أو iPhone).
- Product > Test أو Cmd+U. الاختبارات في Tests/LyricsTests.swift.
- الاختبارات لا تحتاج Spotify أو إنترنت. تشمل تحليل LRC، التعويض، الانتقال، الوقف، مطابقة البيانات، العربية والحد الأقصى لبيانات النشاط.
- من Terminal على Mac:
  ```bash
  xcodebuild -project NotchLyrics.xcodeproj -scheme NotchLyrics -showdestinations
  # Replace the destination name with an installed iOS 26+ simulator.
  xcodebuild -project NotchLyrics.xcodeproj -scheme NotchLyrics -destination 'platform=iOS Simulator,name=iPhone 17' test
  ```

## 8. حدود الإصدار وما يلزم لنسخة خلفية
- معدل قراءة Spotify تقريبًا كل 4 ثوانٍ أثناء التشغيل و7 ثوانٍ عند الانتظار أو الوقف. بين الطلبات يحسب التطبيق الزمن محليًا ويتحقق من السطر كل 0.25 ثانية. تغييرات الأغنية أو الإيقاف أو الانتقال قد تتأخر حتى الطلب الدوري التالي وما يفرضه النظام.
- تحديث ActivityKit يتم فقط عند تغير السطر/الحالة أو لتجديد صلاحية البيانات، وليس 4 مرات في الثانية. iOS يختار توقيت العرض وقد يحدّ من كثرة التحديثات.
- النشاط ثابت عند الانتقال للخلفية بدل الاعتماد على توقيت متخيل. تنتهي Live Activity تلقائيًا بعد الحد الذي يفرضه iOS.
- لتحديثات خلفية أفضل يلزم تصميم منفصل باستخدام APNs ActivityKit push updates وخادم مصرح له يعمل أثناء تعليق التطبيق ومفاتيح Apple الخاصة بالخادم. يلزم تقييم تخزين التوكنات/تجديدها بأمان، وميزانية Push، وحقوق Spotify/LRCLIB. حتى Push لا يضمن مزامنة كل سطر في توقيته الدقيق. هذا المشروع لا يتضمن خادمًا ولا توكنات Spotify خارج Keychain.

## وثائق رسمية
- Apple CarPlay Developer Guide: https://developer.apple.com/download/files/CarPlay-Developer-Guide.pdf
- Apple Live Activities: https://developer.apple.com/documentation/activitykit/displaying-live-data-with-live-activities
- Apple custom Live Activity views: https://developer.apple.com/documentation/activitykit/creating-custom-views-for-live-activities
- Apple background execution: https://developer.apple.com/documentation/uikit/extending-your-app-s-background-execution-time
- Spotify Developer Policy: https://developer.spotify.com/policy
- Spotify PKCE: https://developer.spotify.com/documentation/web-api/tutorials/code-pkce-flow
- Spotify Playback State: https://developer.spotify.com/documentation/web-api/reference/get-information-about-the-users-current-playback
- Spotify Redirect URIs: https://developer.spotify.com/documentation/web-api/concepts/redirect_uri
- Spotify developer access changes: https://developer.spotify.com/blog/2026-02-06-update-on-developer-access-and-platform-security
- LRCLIB: https://lrclib.net/docs
