<div align="center">

<img src="assets/icon.png" width="112" alt="">

# Kol

**מחזיקים את ה־Option הימני, מדברים, משחררים, והטקסט מופיע איפה שהסמן.**<br>
בשפות שלך, גם כמה באותו משפט.

<a href="https://github.com/moshemishel/kol/releases/latest/download/Kol.dmg"><img src="https://img.shields.io/badge/Download-Kol.dmg-FF5A1F?style=for-the-badge&logo=apple&logoColor=white" alt="הורדה"></a>

<img src="https://img.shields.io/badge/macOS-14%2B-1d1d1f?style=flat-square" alt=""> <img src="https://img.shields.io/badge/Apple_Silicon-M1%2B-1d1d1f?style=flat-square" alt=""> <img src="https://img.shields.io/badge/license-PolyForm_Strict-1d1d1f?style=flat-square" alt="">

<sub>[English](README.md)</sub>

<img src="assets/demo-he.gif" width="800" alt="מחזיקים את ה־Option הימני, אומרים משפט בעברית ובאנגלית, והוא מודבק בהודעה">

</div>

## מה יש בו

- **תמלול מדויק** בכל אפליקציה, עם סימני פיסוק, ובלי "אממ".
- **השפות שלך, מעורבבות:** Kol לומד אותן מהמקלדות והשפות של המק, ואפשר להוסיף. מדברים שפה ולא יודעים לכתוב אותה? Kol כותב.
- **פימו:** אומרים „פימו” ובקשה בתוך המשפט, והוא מנסח, מתרגם או מסכם. אפשר גם על טקסט מסומן.
- **מה שהמחשב משמיע:** ה־Option וה־Command הימניים יחד, וכל הודעה קולית או סרטון נהיים טקסט. אפשר גם לומר בזמן הזה „פימו, תסכם”.
- **הודעות קוליות מ־WhatsApp:** שומרים אותן בהורדות, והטקסט מופיע לבד.
- **בלי מנוי:** עובד עם מפתח OpenAI שלך. שעת דיבור עולה בערך 27 סנט.

<p align="center">
<img src="assets/window-he.png" width="400" alt="החלון של Kol: מקשים והוראות">
<img src="assets/pimo-he.png" width="400" alt="פימו: בקשה בתוך ההכתבה">
</p>

## התקנה

1. מורידים את [`Kol.dmg`](https://github.com/moshemishel/kol/releases/latest/download/Kol.dmg) וגוררים את Kol לתיקיית Applications.
2. פותחים. אשף של שלוש דקות עובר על ההרשאות ועל המפתח.

בפתיחה הראשונה macOS יזהיר. זה צפוי, וזה נגמר אחרי פעם אחת:

<details dir="rtl">
<summary><b>למה macOS מזהיר, ואיך פותחים (חצי דקה)</b></summary>
<br>

אפל גובה 99 דולר בשנה כדי לאשר אפליקציות, ו־Kol הוא פרויקט אישי שלא עבר את האישור הזה.
האזהרה אומרת ש־macOS לא מכיר את המפתח, לא שנמצאה בעיה. כל הקוד כאן, פתוח לקריאה.

1. פותחים את Kol, ובאזהרה לוחצים „סיום”.
2. הגדרות המערכת › פרטיות ואבטחה. למטה כתוב ש־Kol נחסם: לוחצים „פתיחה בכל זאת” (Open Anyway).
3. מאשרים בסיסמה או בטביעת אצבע.

ב־macOS 14 אפשר גם קליק ימני על Kol › פתיחה. ובטרמינל: `xattr -dr com.apple.quarantine /Applications/Kol.app`

</details>

<details dir="rtl">
<summary><b>פרטיות</b></summary>
<br>

- הקול נשלח רק ל־OpenAI, עם מפתח אישי. אין שרת באמצע.
- המפתח נשמר ב־Keychain של המחשב, ולא מוצג שוב. תוכנות אחרות שרצות באותו משתמש יכולות לקרוא אותו שם, ולכן כדאי
  מפתח נפרד ל־Kol, בפרויקט OpenAI עם תקרת הוצאה חודשית.
- קובץ ההקלטה נמחק לפני השליחה. רק ההכתבה האחרונה, גם אם בוטלה, נשארת בזיכרון, להשמעה או לתמלול, עד ההכתבה הבאה או עד היציאה מ־Kol. ההיסטוריה, אם משאירים אותה, היא רק טקסט מהשבוע האחרון, ורק במחשב הזה.

</details>

<details dir="rtl">
<summary><b>בנייה מהקוד</b></summary>
<br>

צריך את Command Line Tools של אפל (בלי Xcode). מריצים `./build.sh`, והוא בונה, בודק ומתקין ל־Applications.

</details>

## רישיון ועזרה

הקוד פתוח לקריאה ולשימוש אישי, לא מסחרי ([PolyForm Strict 1.0.0](LICENSE)). אסור להפיץ גרסה משלך או למכור.

מצאת באג או יש רעיון? [פותחים issue](https://github.com/moshemishel/kol/issues/new). רוצה לתקן בעצמך? שולחים pull request, ואני מחליט אם להכניס. [איך](CONTRIBUTING.md#עברית)

<p dir="ltr"><sub>Source available for personal, noncommercial use under the PolyForm Strict License 1.0.0. Issues and pull requests are welcome, see CONTRIBUTING.md.</sub></p>
