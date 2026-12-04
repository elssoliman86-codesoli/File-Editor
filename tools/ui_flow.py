#!/usr/bin/env python3
"""End-to-end UI flow on the emulator: create Word/TXT/Markdown documents and
check that Markdown is really rendered. Reads the screen through uiautomator."""
import sys
import time

from ui_dump import adb, nodes, dump, show, tap

failures = []


def expect(ok, message):
    print(("PASS " if ok else "FAIL ") + message)
    if not ok:
        failures.append(message)


def labels():
    return [n["label"] for n in nodes(dump()) if n["label"]]


def has(*needles):
    return any(any(needle in label for needle in needles) for label in labels())


def wait_for(*needles, seconds=15):
    end = time.time() + seconds
    while time.time() < end:
        if has(*needles):
            return True
        time.sleep(1.5)
    return False


def back():
    adb("shell", "input", "keyevent", "4")
    time.sleep(1.5)


HOME = "سيُنشئ مِداد"  # subtitle of the home hero card (titles may also say "مستند جديد")


def go_home():
    for _ in range(5):
        if has(HOME):
            return True
        back()
    return has(HOME)


def create(kind_label):
    expect(wait_for(HOME), "home shows the new-document button")
    tap(HOME)
    time.sleep(2)
    expect(has(kind_label), f"sheet lists {kind_label}")
    tap(kind_label)
    time.sleep(4)


# 1. onboarding -> home
if has("تخطي"):
    tap("تخطي")
    time.sleep(3)
show("home")

# 2. Word: the bars hide when idle (by design), a tap on the page brings the
# editing ribbon back and keeps it while typing.
create("مستند Word")
show("after creating Word (bars may be hidden)")
adb("shell", "input", "tap", "160", "300")
time.sleep(2)
show("Word editor after a tap")
expect(has("الرئيسية") and has("إدراج"), "Word ribbon tabs are visible while editing")
tap("إدراج")
time.sleep(1)
show("ribbon: insert tab")
expect(has("جدول فاتورة", "إدراج جدول"), "insert tab offers tables")
tap("جدول فاتورة")
time.sleep(2)
show("invoice table inserted")
soft = has("الإجمالي المستحق", "الوصف")
print(("PASS " if soft else "WARN ") + "invoice table cells are exposed to accessibility")
if tap("الوصف", required=False):
    time.sleep(2)
    show("table editor")
    expect(has("تحرير الجدول") or has("صف العناوين", "إضافة صف"), "tapping the table opens the table editor")
    back()
    time.sleep(1)
go_home()
time.sleep(2)

# 2b. New PDF from scratch, then add a page
expect(wait_for(HOME), "home is back before creating a PDF")
tap(HOME)
time.sleep(2)
expect(has("PDF جديد"), "the new-document sheet offers a new PDF")
tap("PDF جديد")
time.sleep(2)
expect(has("مقاس الورق"), "new PDF asks for the paper size")
tap("إنشاء")
time.sleep(6)
show("new PDF editor")
expect(has("تعديل PDF") and has("إضافة صفحة"), "a new PDF opens in the editor with the add-page button")
tap("إضافة صفحة")
time.sleep(2)
expect(has("بعد الصفحة الحالية"), "add-page dialog lists positions")
tap("تم")
time.sleep(4)
show("after adding a page")
expect(has("تمت إضافة الصفحة") or has("تعديل PDF"), "page insertion finished without leaving the editor")
go_home()
time.sleep(2)

# 3. TXT
create("مستند نصي")
show("after creating TXT")
expect(has("حفظ نسخة", "سطر", "كلمة"), "text editor opened after creating a document")
go_home()
time.sleep(2)

# 4. Markdown: type a heading, switch to preview, expect rendered text
create("مستند Markdown")
show("after creating Markdown")
expect(has("تحرير") and has("معاينة"), "markdown editor shows edit/preview switch")
fields = [n for n in nodes(dump()) if "EditText" in (n["class"] or "")]
if fields:
    x, y = fields[-1]["center"]
    adb("shell", "input", "tap", str(x), str(y))
    time.sleep(1)
    adb("shell", "input", "keyevent", "KEYCODE_MOVE_END")
    adb("shell", "input", "text", "%sRenderedHeadingX")
    time.sleep(1)
    adb("shell", "input", "keyevent", "4")  # close keyboard
    time.sleep(1)
show("markdown typed")
tap("معاينة")
time.sleep(2)
items = show("markdown preview")
joined = " | ".join(labels())
expect("RenderedHeadingX" in joined, "preview shows the heading text")
expect("# مستند جديد" not in joined and "# " + "RenderedHeadingX" not in joined,
       "preview does not show raw '#' markdown markers")

# 5. AI Generator: without a configured model it points to the settings.
go_home()
time.sleep(2)
expect(wait_for(HOME), "home shows the new-document button")
tap(HOME)
time.sleep(2)
expect(has("مولّد بالذكاء الاصطناعي"), "sheet lists the AI Generator")
tap("مولّد بالذكاء الاصطناعي")
time.sleep(2)
show("AI generator without configuration")
expect(has("فتح الإعدادات"), "unconfigured AI Generator points to the settings")
tap("فتح الإعدادات")
time.sleep(2)
show("AI settings")
expect(has("اختبار الاتصال وجلب الموديلات"), "AI settings page opens with the connection test")

# 6. The 3-dot menu of a file lists the AI assistant (which, unconfigured,
# points to the settings as well).
go_home()
time.sleep(2)
MENU_LABELS = ("عرض القائمة", "إظهار القائمة", "Show menu")
show("home before the file menu")
# The new-document button floats over the bottom-left of the list: scroll the
# list up so a file's menu button is clear of it, then use the highest one.
adb("shell", "input", "swipe", "160", "540", "160", "200", "400")
time.sleep(1.5)
show("home scrolled")
menus = sorted(
    (n for n in nodes(dump()) if (n["label"] or "") in MENU_LABELS),
    key=lambda n: n["center"][1],
)
print("menu buttons:", [(n["label"], n["center"]) for n in menus])
if not menus:
    print("labels on screen:", labels())
if menus:
    x, y = menus[0]["center"]
    adb("shell", "input", "tap", str(x), str(y))
    time.sleep(1.5)
    show("file menu")
    expect(has("مساعد الذكاء الاصطناعي"), "file menu lists the AI assistant")
    tap("مساعد الذكاء الاصطناعي")
    time.sleep(2)
    expect(has("فتح الإعدادات"), "AI assistant without configuration points to the settings")
else:
    expect(False, "found a file menu button on the home list")

sys.exit(1 if failures else 0)
