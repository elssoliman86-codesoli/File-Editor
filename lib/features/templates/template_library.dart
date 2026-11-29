import '../document_editor/table/table_templates.dart';

class DocumentTemplate {
  const DocumentTemplate({
    required this.id,
    required this.titleKey,
    required this.description,
    this.content = '',
    this.builder,
  });
  final String id;
  final String titleKey;
  final String description;
  final String content;

  /// Builds rich content (tables, colours) instead of plain [content].
  final List<Map<String, dynamic>> Function(bool rtl)? builder;

  List<Map<String, dynamic>> operations({bool rtl = true}) {
    if (builder != null) return builder!(rtl);
    final operations = <Map<String, dynamic>>[];
    final lines = content.split('\n');
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      if (line.isEmpty) {
        operations.add({
          'insert': '\n',
          'attributes': {'direction': rtl ? 'rtl' : null}
            ..removeWhere((k, v) => v == null),
        });
        continue;
      }
      final heading = line.startsWith('# ');
      final subheading = line.startsWith('## ');
      final bullet = line.startsWith('• ');
      final text = line.replaceFirst(RegExp(r'^#{1,2} |^• '), '');
      operations.add({
        'insert': text,
        'attributes': {
          if (heading || subheading) 'bold': true,
          if (heading) 'size': '24',
          if (subheading) 'size': '19',
        },
      });
      operations.add({
        'insert': '\n',
        'attributes': {
          if (heading) 'header': 1,
          if (subheading) 'header': 2,
          if (bullet) 'list': 'bullet',
          if (rtl) 'direction': 'rtl',
        },
      });
    }
    return operations;
  }
}

const templates = <DocumentTemplate>[
  DocumentTemplate(
    id: 'blank',
    titleKey: 'blank',
    description: 'صفحة بيضاء بخط عربي واضح وهوامش A4.',
    content: '',
  ),
  DocumentTemplate(
    id: 'letter',
    titleKey: 'officialLetter',
    description: 'خطاب عربي منسق للجهات الرسمية والشركات.',
    content: '''# [اسم الجهة / الشركة]
التاريخ: [اليوم / الشهر / السنة]
المرجع: [رقم الخطاب]

## السيد/ [اسم المسؤول] المحترم
الموضوع: [موضوع الخطاب]

السلام عليكم ورحمة الله وبركاته، وبعد،

أتقدم إلى سيادتكم بهذا الخطاب بشأن [اكتب الغرض من الخطاب بوضوح]. ونوضح لكم أن [اذكر الوقائع والمعلومات الأساسية في فقرة موجزة].

نأمل من سيادتكم التكرم بـ [حدد الطلب أو الإجراء المطلوب]، ونحن على استعداد لتقديم أي مستندات أو معلومات إضافية عند الحاجة.

وتفضلوا بقبول فائق الاحترام والتقدير،

الاسم: [الاسم الكامل]
المسمى الوظيفي: [الوظيفة]
رقم الهاتف: [رقم التواصل]
التوقيع: ____________________''',
  ),
  DocumentTemplate(
    id: 'report',
    titleKey: 'report',
    description: 'هيكل عملي للنتائج والتحديات والخطوات التالية.',
    content: '''# تقرير عمل
الفترة: [من تاريخ] إلى [إلى تاريخ]
إعداد: [الاسم] — القسم: [القسم]

## الملخص التنفيذي
اكتب هنا ملخصاً من ثلاث جمل يوضح أهم ما تحقق خلال الفترة والنتيجة العامة.

## الأعمال المنجزة
• [المهمة الأولى والنتيجة القابلة للقياس]
• [المهمة الثانية والنتيجة العملية]
• [المهمة الثالثة وحالتها الحالية]

## مؤشرات الأداء
الهدف الرئيسي: [الهدف]
القيمة المستهدفة: [القيمة] — القيمة المحققة: [القيمة]

## التحديات والإجراءات
• التحدي: [وصف المشكلة] — الإجراء: [ما تم أو سيتم اتخاذه].

## خطة الفترة القادمة
• [الأولوية الأولى والموعد المسؤول]
• [الأولوية الثانية والموعد المسؤول]''',
  ),
  DocumentTemplate(
    id: 'invoice',
    titleKey: 'invoice',
    description: 'فاتورة بجدول أصناف وحساب تلقائي للإجمالي والضريبة.',
    builder: WordBlocks.invoiceDocument,
  ),
  DocumentTemplate(
    id: 'priceList',
    titleKey: 'insertPriceList',
    description: 'جدول أسعار ملوّن جاهز للتعديل.',
    builder: WordBlocks.priceListDocument,
  ),
  DocumentTemplate(
    id: 'itemsList',
    titleKey: 'insertItemsList',
    description: 'قائمة أصناف بالكمية والملاحظات.',
    builder: WordBlocks.itemsListDocument,
  ),
  DocumentTemplate(
    id: 'quotation',
    titleKey: 'documentQuotation',
    description: 'عرض سعر رسمي بجدول بنود وإجمالي.',
    builder: WordBlocks.quotationDocument,
  ),
  DocumentTemplate(
    id: 'cv',
    titleKey: 'cv',
    description: 'سيرة ذاتية عربية مختصرة وواضحة.',
    content: '''# [الاسم الكامل]
[المسمى المهني] — [المدينة، الدولة]
الهاتف: [الرقم] | البريد: [name@example.com] | LinkedIn: [الرابط]

## نبذة مهنية
محترف في [المجال] بخبرة [عدد] سنوات في [أهم التخصصات]. أتميز بـ [نقطة قوة مرتبطة بالعمل] وأسعى إلى [الهدف المهني].

## الخبرة العملية
[المسمى الوظيفي] — [اسم الشركة] | [الفترة]
• حققت [إنجاز محدد يمكن قياسه].
• قدت أو شاركت في [مسؤولية أساسية ونتيجتها].
• طورت [مهارة أو عملية حسّنت العمل].

## التعليم
[الدرجة والتخصص] — [اسم المؤسسة] | [سنة التخرج]

## المهارات
• المهارات التقنية: [مهارة، مهارة، مهارة]
• أدوات العمل: [الأدوات]
• اللغات: العربية — [المستوى]، الإنجليزية — [المستوى]

## الدورات والشهادات
• [اسم الشهادة] — [الجهة] — [السنة]''',
  ),
  DocumentTemplate(
    id: 'meeting',
    titleKey: 'meeting',
    description: 'محضر اجتماع بالقرارات والمسؤوليات والمواعيد.',
    content: '''# محضر اجتماع
عنوان الاجتماع: [العنوان]
التاريخ والوقت: [التاريخ] — المكان: [المكان / الاجتماع عن بعد]
رئيس الاجتماع: [الاسم] — مقرر الاجتماع: [الاسم]
الحضور: [الأسماء]
الاعتذارات: [الأسماء]

## جدول الأعمال
• [البند الأول]
• [البند الثاني]

## المناقشات
[البند الأول]: لخص أهم الآراء والمعلومات دون حذف النقاط المؤثرة في القرار.
[البند الثاني]: لخص النقاش والنتيجة التي تم التوصل إليها.

## القرارات والمهام
• القرار: [النص] — المسؤول: [الاسم] — الموعد: [التاريخ].
• القرار: [النص] — المسؤول: [الاسم] — الموعد: [التاريخ].

## الاجتماع القادم
الموعد المقترح: [التاريخ والوقت]''',
  ),
];
