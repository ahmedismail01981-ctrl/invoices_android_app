import 'dart:io';
import 'package:excel/excel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const InvoicesApp());
}

class InvoicesApp extends StatelessWidget {
  const InvoicesApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'نظام الفواتير والمستحقات',
      debugShowCheckedModeBanner: false,
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF1565C0)),
        useMaterial3: true,
      ),
      builder: (context, child) {
        return Directionality(
          textDirection: TextDirection.rtl,
          child: child ?? const SizedBox.shrink(),
        );
      },
      home: const MainInvoicesShell(),
    );
  }
}

class PhoneLinkConfig {
  final String myPhone;
  final String pairedPhone;

  const PhoneLinkConfig({
    required this.myPhone,
    required this.pairedPhone,
  });

  static const _kMyPhone = 'my_phone_number';
  static const _kPairedPhone = 'paired_phone_number';

  static Future<PhoneLinkConfig> load() async {
    final prefs = await SharedPreferences.getInstance();
    return PhoneLinkConfig(
      myPhone: prefs.getString(_kMyPhone) ?? '',
      pairedPhone: prefs.getString(_kPairedPhone) ?? '',
    );
  }

  Future<void> save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kMyPhone, myPhone.trim());
    await prefs.setString(_kPairedPhone, pairedPhone.trim());
  }
}

class InvoicesDatabase {
  static final InvoicesDatabase instance = InvoicesDatabase._init();
  static Database? _database;

  InvoicesDatabase._init();

  Future<Database> get database async {
    if (_database != null) return _database!;
    _database = await _initDB('invoices_system_v2.db');
    return _database!;
  }

  Future<Database> _initDB(String fileName) async {
    final dbPath = await getDatabasesPath();
    final path = p.join(dbPath, fileName);

    return await openDatabase(
      path,
      version: 1,
      onCreate: _createDB,
    );
  }

  Future<void> _createDB(Database db, int version) async {
    await db.execute('''
      CREATE TABLE invoice_groups (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        serial_no INTEGER NOT NULL,
        project_name TEXT NOT NULL,
        ins_invoice_no TEXT NOT NULL,
        ins_due REAL NOT NULL,
        ins_status TEXT NOT NULL,
        lbr_invoice_no TEXT NOT NULL,
        lbr_due REAL NOT NULL,
        lbr_status TEXT NOT NULL,
        clearance_status TEXT NOT NULL,
        payout_ratio TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE e_invoices (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        group_id INTEGER NOT NULL,
        sort_order INTEGER NOT NULL,
        invoice_no TEXT NOT NULL,
        description TEXT NOT NULL,
        base_amount REAL NOT NULL,
        vat_option TEXT NOT NULL,
        wht_option TEXT NOT NULL,
        FOREIGN KEY (group_id) REFERENCES invoice_groups (id) ON DELETE CASCADE
      )
    ''');
  }

  Future<List<InvoiceRecordGroup>> fetchAllRecords() async {
    final db = await instance.database;
    final groupRows = await db.query(
      'invoice_groups',
      orderBy: 'serial_no ASC, id ASC',
    );

    final List<InvoiceRecordGroup> result = [];
    for (final gRow in groupRows) {
      final int groupId = gRow['id'] as int;
      final itemRows = await db.query(
        'e_invoices',
        where: 'group_id = ?',
        whereArgs: [groupId],
        orderBy: 'sort_order ASC, id ASC',
      );

      final items = itemRows
          .map(
            (iRow) => EInvoiceItem(
              id: iRow['id'] as int?,
              invoiceNo: (iRow['invoice_no'] as String?) ?? '',
              description: (iRow['description'] as String?) ?? '',
              baseAmount: ((iRow['base_amount'] as num?) ?? 0).toDouble(),
              vatOption: (iRow['vat_option'] as String?) ?? '14%',
              whtOption: (iRow['wht_option'] as String?) ?? '1%',
            ),
          )
          .toList();

      result.add(
        InvoiceRecordGroup(
          id: groupId,
          serialNo: (gRow['serial_no'] as int?) ?? 1,
          projectName: (gRow['project_name'] as String?) ?? '',
          eInvoices: items,
          insInvoiceNo: (gRow['ins_invoice_no'] as String?) ?? '',
          insDue: ((gRow['ins_due'] as num?) ?? 0).toDouble(),
          insStatus: (gRow['ins_status'] as String?) ?? 'فتح جديد',
          lbrInvoiceNo: (gRow['lbr_invoice_no'] as String?) ?? '',
          lbrDue: ((gRow['lbr_due'] as num?) ?? 0).toDouble(),
          lbrStatus: (gRow['lbr_status'] as String?) ?? 'الطلب مقدم وفي المراجعة',
          clearanceStatus: (gRow['clearance_status'] as String?) ?? 'لم يتم التسليم',
          payoutRatioOption: (gRow['payout_ratio'] as String?) ?? '75%',
        ),
      );
    }

    return result;
  }

  Future<int> insertRecord(InvoiceRecordGroup group) async {
    final db = await instance.database;
    int insertedGroupId = 0;

    await db.transaction((txn) async {
      insertedGroupId = await txn.insert('invoice_groups', {
        'serial_no': group.serialNo,
        'project_name': group.projectName,
        'ins_invoice_no': group.insInvoiceNo,
        'ins_due': group.insDue,
        'ins_status': group.insStatus,
        'lbr_invoice_no': group.lbrInvoiceNo,
        'lbr_due': group.lbrDue,
        'lbr_status': group.lbrStatus,
        'clearance_status': group.clearanceStatus,
        'payout_ratio': group.payoutRatioOption,
      });

      for (int i = 0; i < group.eInvoices.length; i++) {
        final inv = group.eInvoices[i];
        await txn.insert('e_invoices', {
          'group_id': insertedGroupId,
          'sort_order': i,
          'invoice_no': inv.invoiceNo,
          'description': inv.description,
          'base_amount': inv.baseAmount,
          'vat_option': inv.vatOption,
          'wht_option': inv.whtOption,
        });
      }
    });

    return insertedGroupId;
  }

  Future<void> updateGroupStatuses(InvoiceRecordGroup group) async {
    if (group.id == null) return;
    final db = await instance.database;
    await db.update(
      'invoice_groups',
      {
        'ins_status': group.insStatus,
        'lbr_status': group.lbrStatus,
        'clearance_status': group.clearanceStatus,
      },
      where: 'id = ?',
      whereArgs: [group.id],
    );
  }
}

class EInvoiceItem {
  int? id;
  String invoiceNo;
  String description;
  double baseAmount;
  String vatOption;
  String whtOption;

  EInvoiceItem({
    this.id,
    this.invoiceNo = '',
    this.description = '',
    this.baseAmount = 0,
    this.vatOption = '14%',
    this.whtOption = '1%',
  });

  double get vatRate => parsePercentageOption(vatOption);
  double get whtRate => parsePercentageOption(whtOption);

  bool get isVatExempt => vatOption == 'معفى' || vatOption == 'معفاة';
  bool get isWhtExempt => whtOption == 'معفى' || whtOption == 'معفاة';

  double get vatValue => isVatExempt ? 0 : baseAmount * vatRate;
  double get whtValue => isWhtExempt ? 0 : baseAmount * whtRate;

  double get totalAmount => baseAmount * (1 + vatRate - whtRate);

  static double parsePercentageOption(String option) {
    final normalized = option.trim();
    if (normalized == 'معفى' || normalized == 'معفاة') return 0.0;
    final cleaned = normalized
        .replaceAll('%', '')
        .replaceAll('٪', '')
        .replaceAll('٠', '0')
        .replaceAll('١', '1')
        .replaceAll('٢', '2')
        .replaceAll('٣', '3')
        .replaceAll('٤', '4')
        .replaceAll('٥', '5')
        .replaceAll('٦', '6')
        .replaceAll('٧', '7')
        .replaceAll('٨', '8')
        .replaceAll('٩', '9')
        .trim();
    return (double.tryParse(cleaned) ?? 0.0) / 100.0;
  }
}

class InvoiceRecordGroup {
  int? id;
  final int serialNo;
  final String projectName;
  final List<EInvoiceItem> eInvoices;

  String insInvoiceNo;
  double insDue;
  String insStatus;

  String lbrInvoiceNo;
  double lbrDue;
  String lbrStatus;

  String clearanceStatus;
  String payoutRatioOption;

  InvoiceRecordGroup({
    this.id,
    required this.serialNo,
    required this.projectName,
    required this.eInvoices,
    this.insInvoiceNo = '',
    this.insDue = 0,
    this.insStatus = 'فتح جديد',
    this.lbrInvoiceNo = '',
    this.lbrDue = 0,
    this.lbrStatus = 'الطلب مقدم وفي المراجعة',
    this.clearanceStatus = 'لم يتم التسليم',
    this.payoutRatioOption = '75%',
  });

  double get totalEInvoices =>
      eInvoices.fold(0.0, (sum, item) => sum + item.totalAmount);

  double get _payoutDecimal =>
      EInvoiceItem.parsePercentageOption(payoutRatioOption);

  double get refundableAmount {
    if (totalEInvoices == 0) return 0.0;
    if (clearanceStatus == 'تم التسليم') {
      return (totalEInvoices * (1.0 - _payoutDecimal)) - insDue - lbrDue;
    }
    return 0.0;
  }
}

class MainInvoicesShell extends StatefulWidget {
  const MainInvoicesShell({super.key});

  @override
  State<MainInvoicesShell> createState() => _MainInvoicesShellState();
}

class _MainInvoicesShellState extends State<MainInvoicesShell> {
  int _currentIndex = 0;
  int _nextSerial = 1;
  bool _isLoading = true;
  PhoneLinkConfig _phoneLink = const PhoneLinkConfig(myPhone: '', pairedPhone: '');

  final List<String> _vatOptions = const ['معفى', '14%', '5%'];
  final List<String> _whtOptions = const ['1%', '3%', '5%', '0.5%', 'معفى'];
  final List<String> _insStatuses = const [
    'تم السداد',
    'تمت الموافقة ولم يتم السداد',
    'فتح جديد',
    'تقديم طلب مستخلص',
    'تم استخراج الشهادة',
    'محاسبة معفاه',
  ];
  final List<String> _lbrStatuses = const [
    'الطلب مقدم وفي المراجعة',
    'صدور امر الدفع',
    'المراجعة المالية',
    'الاعتماد وصدور المخالصة',
    'محاسبة معفاه',
  ];
  final List<String> _clearanceStatuses = const [
    'تم التسليم',
    'لم يتم التسليم',
  ];
  final List<String> _payoutOptions = const ['75%', '56%'];

  List<InvoiceRecordGroup> _records = [];

  @override
  void initState() {
    super.initState();
    _loadInitialData();
  }

  Future<void> _loadInitialData() async {
    final phoneCfg = await PhoneLinkConfig.load();
    final loaded = await InvoicesDatabase.instance.fetchAllRecords();
    int maxSerial = 0;
    for (final r in loaded) {
      if (r.serialNo > maxSerial) {
        maxSerial = r.serialNo;
      }
    }
    if (!mounted) return;
    setState(() {
      _phoneLink = phoneCfg;
      _records = loaded;
      _nextSerial = maxSerial + 1;
      _isLoading = false;
    });
  }

  Future<void> _openPhoneLinkDialog() async {
    final myCtrl = TextEditingController(text: _phoneLink.myPhone);
    final pairedCtrl = TextEditingController(text: _phoneLink.pairedPhone);

    await showDialog(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('ربط أرقام الهاتف المحمول'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: myCtrl,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(
                  labelText: 'رقم هاتف هذا الجهاز',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: pairedCtrl,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(
                  labelText: 'رقم الهاتف المرتبط على الجهاز الآخر',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('إلغاء'),
            ),
            FilledButton(
              onPressed: () async {
                final updated = PhoneLinkConfig(
                  myPhone: myCtrl.text,
                  pairedPhone: pairedCtrl.text,
                );
                await updated.save();
                if (!mounted) return;
                setState(() => _phoneLink = updated);
                if (ctx.mounted) Navigator.pop(ctx);
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('تم حفظ ربط أرقام الهاتف بنجاح.')),
                );
              },
              child: const Text('حفظ الربط'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _addRecord(InvoiceRecordGroup newGroup) async {
    final insertedId = await InvoicesDatabase.instance.insertRecord(newGroup);
    newGroup.id = insertedId;
    await _loadInitialData();
    if (!mounted) return;
    setState(() {
      _currentIndex = 1;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'تم حفظ الفاتورة بالمسلسل رقم (${newGroup.serialNo}) في قاعدة البيانات وترحيلها.',
        ),
      ),
    );
  }

  Future<void> _onRecordStatusChanged(InvoiceRecordGroup group) async {
    await InvoicesDatabase.instance.updateGroupStatuses(group);
    if (!mounted) return;
    setState(() {});
  }

  List<InvoiceRecordGroup> _recordsForProject(String? projectFilter) {
    if (projectFilter == null) return _records;
    return _records
        .where((g) => g.projectName.trim() == projectFilter.trim())
        .toList();
  }

  Future<void> _exportToPdf({String? projectFilter}) async {
    try {
      final targetRecords = _recordsForProject(projectFilter);
      final doc = pw.Document();

      final List<List<String>> tableRows = [];
      for (final g in targetRecords) {
        for (final inv in g.eInvoices) {
          tableRows.add([
            '${g.serialNo}',
            g.projectName,
            inv.invoiceNo,
            inv.baseAmount.toStringAsFixed(2),
            inv.vatOption,
            inv.whtOption,
            inv.totalAmount.toStringAsFixed(2),
            '${g.insStatus} (${g.insDue.toStringAsFixed(2)})',
            '${g.lbrStatus} (${g.lbrDue.toStringAsFixed(2)})',
            g.clearanceStatus,
            g.payoutRatioOption,
            g.refundableAmount.toStringAsFixed(2),
          ]);
        }
      }

      final String label =
          projectFilter == null ? 'كافة_المشاريع' : projectFilter.trim();

      doc.addPage(
        pw.MultiPage(
          pageFormat: PdfPageFormat.a4.landscape,
          build: (pw.Context ctx) => [
            pw.Text(
              'Invoice & Dues Report - $label',
              style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold),
            ),
            pw.SizedBox(height: 4),
            pw.Text(
              'Sender Phone: ${_phoneLink.myPhone.isEmpty ? "-" : _phoneLink.myPhone}   |   Linked Target Phone: ${_phoneLink.pairedPhone.isEmpty ? "-" : _phoneLink.pairedPhone}',
              style: const pw.TextStyle(fontSize: 10),
            ),
            pw.SizedBox(height: 12),
            pw.TableHelper.fromTextArray(
              headers: const [
                'Serial',
                'Project',
                'Invoice #',
                'Base',
                'VAT',
                'WHT',
                'Total',
                'Insurance',
                'Labor',
                'Clearance',
                'Payout %',
                'Refundable',
              ],
              data: tableRows,
            ),
          ],
        ),
      );

      final bytes = await doc.save();
      final dir = await getTemporaryDirectory();
      final filePath = '${dir.path}/تقرير_الفواتير_$label.pdf';
      final file = File(filePath);
      await file.writeAsBytes(bytes, flush: true);

      await Share.shareXFiles(
        [XFile(filePath)],
        text:
            'تصدير PDF من رقم ${_phoneLink.myPhone} إلى الرقم المرتبط ${_phoneLink.pairedPhone}',
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('حدث خطأ أثناء التصدير إلى PDF: $e')),
      );
    }
  }

  Future<void> _exportToExcel({String? projectFilter}) async {
    try {
      final List<InvoiceRecordGroup> targetRecords =
          _recordsForProject(projectFilter);

      final excel = Excel.createExcel();
      final Sheet logSheet = excel['سجل_الفواتير'];
      final Sheet dashSheet = excel['لوحة_المتابعة'];
      excel.delete('Sheet1');

      final headers = [
        'مسلسل',
        'اسم المشروع',
        'رقم الفاتورة',
        'وصف البيان',
        'القيمة الأساسية (قبل الضريبة)',
        'نسبة ضريبة القيمة المضافة',
        'خصم ضريبة أرباح صناعية وتجارية',
        'إجمالي الفاتورة الإلكترونية',
        'رقم الفاتورة في التأمينات الاجتماعية',
        'المستحق للتأمينات',
        'حالة الفاتورة في التأمينات',
        'رقم الفاتورة في القوى العاملة',
        'المستحق للفاتورة في القوى العاملة',
        'حالة الفاتورة في القوى العاملة',
        'تسليم الشهادات والمخالصات للشركة',
        'نسبة الصرف',
        'المتبقي المسترد من التأمينات والقوى العاملة',
      ];

      logSheet.updateCell(
        CellIndex.indexByString('A1'),
        TextCellValue(
          'الشيت الرئيسي المجمع: سجل الفواتير الإلكترونية ومستحقات التأمينات والقوى العاملة',
        ),
      );

      for (int c = 0; c < headers.length; c++) {
        logSheet.updateCell(
          CellIndex.indexByColumnRow(columnIndex: c, rowIndex: 4),
          TextCellValue(headers[c]),
        );
      }

      int currentRow = 6;

      for (final group in targetRecords) {
        final int startRow = currentRow;
        final int count = group.eInvoices.length;

        for (int i = 0; i < count; i++) {
          final inv = group.eInvoices[i];
          final rowCells = <CellValue>[
            IntCellValue(group.serialNo),
            TextCellValue(group.projectName),
            TextCellValue(inv.invoiceNo),
            TextCellValue(inv.description),
            DoubleCellValue(inv.baseAmount),
            TextCellValue(inv.vatOption),
            TextCellValue(inv.whtOption),
            DoubleCellValue(inv.totalAmount),
            TextCellValue(group.insInvoiceNo),
            DoubleCellValue(group.insDue),
            TextCellValue(group.insStatus),
            TextCellValue(group.lbrInvoiceNo),
            DoubleCellValue(group.lbrDue),
            TextCellValue(group.lbrStatus),
            TextCellValue(group.clearanceStatus),
            TextCellValue(group.payoutRatioOption),
            DoubleCellValue(group.refundableAmount),
          ];

          for (int c = 0; c < rowCells.length; c++) {
            logSheet.updateCell(
              CellIndex.indexByColumnRow(
                columnIndex: c,
                rowIndex: currentRow - 1,
              ),
              rowCells[c],
            );
          }
          currentRow++;
        }

        final int endRow = currentRow - 1;

        if (count > 1) {
          final mergedCols = [0, 1, 8, 9, 10, 11, 12, 13, 14, 15, 16];
          for (final colIdx in mergedCols) {
            logSheet.merge(
              CellIndex.indexByColumnRow(
                columnIndex: colIdx,
                rowIndex: startRow - 1,
              ),
              CellIndex.indexByColumnRow(
                columnIndex: colIdx,
                rowIndex: endRow - 1,
              ),
            );
          }
        }
      }

      final int lastDataRow = currentRow > 6 ? currentRow - 1 : 6;

      dashSheet.updateCell(
        CellIndex.indexByString('A1'),
        TextCellValue(
          projectFilter == null
              ? 'لوحة متابعة الفواتير الإلكترونية ومستحقات التأمينات والقوى العاملة (كل المشاريع)'
              : 'لوحة متابعة الفواتير الإلكترونية ومستحقات التأمينات والقوى العاملة — مشروع: $projectFilter',
        ),
      );

      final kpiHeaders = [
        'إجمالي عدد الفواتير الإلكترونية',
        'إجمالي الفواتير الإلكترونية',
        'إجمالي مستحق التأمينات',
        'إجمالي مستحق القوى العاملة',
        'إجمالي مستحقات الجهتين',
        'المتبقي المسترد (جاهز للصرف)',
      ];
      for (int c = 0; c < kpiHeaders.length; c++) {
        dashSheet.updateCell(
          CellIndex.indexByColumnRow(columnIndex: c, rowIndex: 2),
          TextCellValue(kpiHeaders[c]),
        );
      }

      dashSheet.updateCell(
        CellIndex.indexByString('A4'),
        FormulaCellValue('=COUNTA(سجل_الفواتير!C6:C$lastDataRow)'),
      );
      dashSheet.updateCell(
        CellIndex.indexByString('B4'),
        FormulaCellValue('=SUM(سجل_الفواتير!H6:H$lastDataRow)'),
      );
      dashSheet.updateCell(
        CellIndex.indexByString('C4'),
        FormulaCellValue('=SUM(سجل_الفواتير!J6:J$lastDataRow)'),
      );
      dashSheet.updateCell(
        CellIndex.indexByString('D4'),
        FormulaCellValue('=SUM(سجل_الفواتير!M6:M$lastDataRow)'),
      );
      dashSheet.updateCell(
        CellIndex.indexByString('E4'),
        FormulaCellValue('=C4+D4'),
      );
      dashSheet.updateCell(
        CellIndex.indexByString('F4'),
        FormulaCellValue('=SUM(سجل_الفواتير!Q6:Q$lastDataRow)'),
      );

      dashSheet.updateCell(
        CellIndex.indexByString('A6'),
        const TextCellValue('أولاً: ملخص مستحقات التأمينات الاجتماعية حسب الحالة'),
      );
      final insHeaders = [
        'حالة الفاتورة في التأمينات',
        'عدد المعاملات',
        'إجمالي المستحق للتأمينات',
      ];
      for (int c = 0; c < insHeaders.length; c++) {
        dashSheet.updateCell(
          CellIndex.indexByColumnRow(columnIndex: c, rowIndex: 6),
          TextCellValue(insHeaders[c]),
        );
      }

      for (int i = 0; i < _insStatuses.length; i++) {
        final int r = 8 + i;
        final String status = _insStatuses[i];
        dashSheet.updateCell(
          CellIndex.indexByString('A$r'),
          TextCellValue(status),
        );
        dashSheet.updateCell(
          CellIndex.indexByString('B$r'),
          FormulaCellValue(
            '=COUNTIFS(سجل_الفواتير!\$A\$6:\$A\$$lastDataRow,"<>",سجل_الفواتير!\$K\$6:\$K\$$lastDataRow,A$r)',
          ),
        );
        dashSheet.updateCell(
          CellIndex.indexByString('C$r'),
          FormulaCellValue(
            '=SUMIFS(سجل_الفواتير!\$J\$6:\$J\$$lastDataRow,سجل_الفواتير!\$A\$6:\$A\$$lastDataRow,"<>",سجل_الفواتير!\$K\$6:\$K\$$lastDataRow,A$r)',
          ),
        );
      }

      final int insEnd = 7 + _insStatuses.length;
      final int insTotalRow = insEnd + 1;
      dashSheet.updateCell(
        CellIndex.indexByString('A$insTotalRow'),
        const TextCellValue('الإجمالي'),
      );
      dashSheet.updateCell(
        CellIndex.indexByString('B$insTotalRow'),
        FormulaCellValue('=SUM(B8:B$insEnd)'),
      );
      dashSheet.updateCell(
        CellIndex.indexByString('C$insTotalRow'),
        FormulaCellValue('=SUM(C8:C$insEnd)'),
      );

      final int lbrTitleRow = insTotalRow + 2;
      final int lbrHeaderRow = lbrTitleRow + 1;
      dashSheet.updateCell(
        CellIndex.indexByString('A$lbrTitleRow'),
        const TextCellValue('ثانياً: ملخص مستحقات القوى العاملة حسب الحالة'),
      );
      final lbrHeaders = [
        'حالة الفاتورة في القوى العاملة',
        'عدد المعاملات',
        'إجمالي المستحق للقوى العاملة',
      ];
      for (int c = 0; c < lbrHeaders.length; c++) {
        dashSheet.updateCell(
          CellIndex.indexByColumnRow(
            columnIndex: c,
            rowIndex: lbrHeaderRow - 1,
          ),
          TextCellValue(lbrHeaders[c]),
        );
      }

      final int lbrStart = lbrHeaderRow + 1;
      for (int i = 0; i < _lbrStatuses.length; i++) {
        final int r = lbrStart + i;
        final String status = _lbrStatuses[i];
        dashSheet.updateCell(
          CellIndex.indexByString('A$r'),
          TextCellValue(status),
        );
        dashSheet.updateCell(
          CellIndex.indexByString('B$r'),
          FormulaCellValue(
            '=COUNTIFS(سجل_الفواتير!\$A\$6:\$A\$$lastDataRow,"<>",سجل_الفواتير!\$N\$6:\$N\$$lastDataRow,A$r)',
          ),
        );
        dashSheet.updateCell(
          CellIndex.indexByString('C$r'),
          FormulaCellValue(
            '=SUMIFS(سجل_الفواتير!\$M\$6:\$M\$$lastDataRow,سجل_الفواتير!\$A\$6:\$A\$$lastDataRow,"<>",سجل_الفواتير!\$N\$6:\$N\$$lastDataRow,A$r)',
          ),
        );
      }

      final int lbrEnd = lbrStart + _lbrStatuses.length - 1;
      final int lbrTotalRow = lbrEnd + 1;
      dashSheet.updateCell(
        CellIndex.indexByString('A$lbrTotalRow'),
        const TextCellValue('الإجمالي'),
      );
      dashSheet.updateCell(
        CellIndex.indexByString('B$lbrTotalRow'),
        FormulaCellValue('=SUM(B$lbrStart:B$lbrEnd)'),
      );
      dashSheet.updateCell(
        CellIndex.indexByString('C$lbrTotalRow'),
        FormulaCellValue('=SUM(C$lbrStart:C$lbrEnd)'),
      );

      final int clrTitleRow = lbrTotalRow + 2;
      final int clrHeaderRow = clrTitleRow + 1;
      dashSheet.updateCell(
        CellIndex.indexByString('A$clrTitleRow'),
        const TextCellValue(
          'ثالثاً: ملخص الفواتير والمستردات حسب حالة تسليم الشهادات والمخالصات',
        ),
      );
      final clrHeaders = [
        'حالة تسليم المخالصات',
        'عدد الفواتير الإلكترونية',
        'إجمالي الفواتير الإلكترونية',
        'مستحق التأمينات',
        'مستحق القوى العاملة',
        'المتبقي المسترد',
      ];
      for (int c = 0; c < clrHeaders.length; c++) {
        dashSheet.updateCell(
          CellIndex.indexByColumnRow(
            columnIndex: c,
            rowIndex: clrHeaderRow - 1,
          ),
          TextCellValue(clrHeaders[c]),
        );
      }

      final int clrStart = clrHeaderRow + 1;
      for (int i = 0; i < _clearanceStatuses.length; i++) {
        final int r = clrStart + i;
        final String cStatus = _clearanceStatuses[i];
        dashSheet.updateCell(
          CellIndex.indexByString('A$r'),
          TextCellValue(cStatus),
        );
        dashSheet.updateCell(
          CellIndex.indexByString('B$r'),
          FormulaCellValue(
            '=COUNTIFS(سجل_الفواتير!\$C\$6:\$C\$$lastDataRow,"<>",سجل_الفواتير!\$O\$6:\$O\$$lastDataRow,A$r)',
          ),
        );
        dashSheet.updateCell(
          CellIndex.indexByString('C$r'),
          FormulaCellValue(
            '=SUMIFS(سجل_الفواتير!\$H\$6:\$H\$$lastDataRow,سجل_الفواتير!\$C\$6:\$C\$$lastDataRow,"<>",سجل_الفواتير!\$O\$6:\$O\$$lastDataRow,A$r)',
          ),
        );
        dashSheet.updateCell(
          CellIndex.indexByString('D$r'),
          FormulaCellValue(
            '=SUMIFS(سجل_الفواتير!\$J\$6:\$J\$$lastDataRow,سجل_الفواتير!\$A\$6:\$A\$$lastDataRow,"<>",سجل_الفواتير!\$O\$6:\$O\$$lastDataRow,A$r)',
          ),
        );
        dashSheet.updateCell(
          CellIndex.indexByString('E$r'),
          FormulaCellValue(
            '=SUMIFS(سجل_الفواتير!\$M\$6:\$M\$$lastDataRow,سجل_الفواتير!\$A\$6:\$A\$$lastDataRow,"<>",سجل_الفواتير!\$O\$6:\$O\$$lastDataRow,A$r)',
          ),
        );
        dashSheet.updateCell(
          CellIndex.indexByString('F$r'),
          FormulaCellValue(
            '=SUMIFS(سجل_الفواتير!\$Q\$6:\$Q\$$lastDataRow,سجل_الفواتير!\$A\$6:\$A\$$lastDataRow,"<>",سجل_الفواتير!\$O\$6:\$O\$$lastDataRow,A$r)',
          ),
        );
      }

      final int clrEnd = clrStart + _clearanceStatuses.length - 1;
      final int clrTotalRow = clrEnd + 1;
      dashSheet.updateCell(
        CellIndex.indexByString('A$clrTotalRow'),
        const TextCellValue('الإجمالي'),
      );
      for (final col in ['B', 'C', 'D', 'E', 'F']) {
        dashSheet.updateCell(
          CellIndex.indexByString('$col$clrTotalRow'),
          FormulaCellValue('=SUM($col$clrStart:$col$clrEnd)'),
        );
      }

      final int vatTitleRow = clrTotalRow + 2;
      final int vatHeaderRow = vatTitleRow + 1;
      dashSheet.updateCell(
        CellIndex.indexByString('A$vatTitleRow'),
        const TextCellValue(
          'رابعاً: تحليل الفواتير الإلكترونية حسب فئة ضريبة القيمة المضافة والإعفاء',
        ),
      );
      final vatHeaders = [
        'فئة ضريبة القيمة المضافة',
        'عدد الفواتير',
        'إجمالي القيمة الأساسية',
        'قيمة ضريبة القيمة المضافة',
        'قيمة خصم أ.ت.ص',
        'إجمالي الفواتير الإلكترونية',
      ];
      for (int c = 0; c < vatHeaders.length; c++) {
        dashSheet.updateCell(
          CellIndex.indexByColumnRow(
            columnIndex: c,
            rowIndex: vatHeaderRow - 1,
          ),
          TextCellValue(vatHeaders[c]),
        );
      }

      final int vatStart = vatHeaderRow + 1;
      for (int i = 0; i < _vatOptions.length; i++) {
        final int r = vatStart + i;
        final String vatOpt = _vatOptions[i];
        dashSheet.updateCell(
          CellIndex.indexByString('A$r'),
          TextCellValue(vatOpt),
        );
        dashSheet.updateCell(
          CellIndex.indexByString('B$r'),
          FormulaCellValue(
            '=COUNTIFS(سجل_الفواتير!\$C\$6:\$C\$$lastDataRow,"<>",سجل_الفواتير!\$F\$6:\$F\$$lastDataRow,A$r)',
          ),
        );
        dashSheet.updateCell(
          CellIndex.indexByString('C$r'),
          FormulaCellValue(
            '=SUMIFS(سجل_الفواتير!\$E\$6:\$E\$$lastDataRow,سجل_الفواتير!\$C\$6:\$C\$$lastDataRow,"<>",سجل_الفواتير!\$F\$6:\$F\$$lastDataRow,A$r)',
          ),
        );
        final double rate = EInvoiceItem.parsePercentageOption(vatOpt);
        dashSheet.updateCell(
          CellIndex.indexByString('D$r'),
          FormulaCellValue(vatOpt == 'معفى' ? '=0' : '=C$r*$rate'),
        );
        dashSheet.updateCell(
          CellIndex.indexByString('E$r'),
          FormulaCellValue('=C$r+D$r-F$r'),
        );
        dashSheet.updateCell(
          CellIndex.indexByString('F$r'),
          FormulaCellValue(
            '=SUMIFS(سجل_الفواتير!\$H\$6:\$H\$$lastDataRow,سجل_الفواتير!\$C\$6:\$C\$$lastDataRow,"<>",سجل_الفواتير!\$F\$6:\$F\$$lastDataRow,A$r)',
          ),
        );
      }

      final int vatEnd = vatStart + _vatOptions.length - 1;
      final int vatTotalRow = vatEnd + 1;
      dashSheet.updateCell(
        CellIndex.indexByString('A$vatTotalRow'),
        const TextCellValue('الإجمالي'),
      );
      for (final col in ['B', 'C', 'D', 'E', 'F']) {
        dashSheet.updateCell(
          CellIndex.indexByString('$col$vatTotalRow'),
          FormulaCellValue('=SUM($col$vatStart:$col$vatEnd)'),
        );
      }

      final bytes = excel.encode();
      if (bytes == null) return;

      final dir = await getTemporaryDirectory();
      final String suffix =
          projectFilter == null ? 'كافة_المشاريع' : projectFilter.trim();
      final filePath = '${dir.path}/نظام_الفواتير_$suffix.xlsx';
      final file = File(filePath);
      await file.writeAsBytes(bytes, flush: true);

      await Share.shareXFiles(
        [XFile(filePath)],
        text: 'تصدير Excel من رقم ${_phoneLink.myPhone} إلى ${_phoneLink.pairedPhone} ($suffix)',
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('حدث خطأ أثناء التصدير إلى Excel: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }

    final pages = [
      InvoiceEntryScreen(
        nextSerial: _nextSerial,
        vatOptions: _vatOptions,
        whtOptions: _whtOptions,
        insStatuses: _insStatuses,
        lbrStatuses: _lbrStatuses,
        clearanceStatuses: _clearanceStatuses,
        payoutOptions: _payoutOptions,
        onSubmitRecord: _addRecord,
      ),
      InvoiceLogScreen(
        records: _records,
        insStatuses: _insStatuses,
        lbrStatuses: _lbrStatuses,
        clearanceStatuses: _clearanceStatuses,
        onRecordChanged: _onRecordStatusChanged,
      ),
      FollowUpDashboardScreen(
        records: _records,
        insStatuses: _insStatuses,
        lbrStatuses: _lbrStatuses,
        clearanceStatuses: _clearanceStatuses,
        vatOptions: _vatOptions,
        onExportFilteredExcel: (proj) => _exportToExcel(projectFilter: proj),
        onExportFilteredPdf: (proj) => _exportToPdf(projectFilter: proj),
      ),
    ];

    return Scaffold(
      appBar: AppBar(
        title: const Text('نظام الفواتير والمستحقات'),
        actions: [
          IconButton(
            tooltip: 'ربط أرقام الهاتف',
            onPressed: _openPhoneLinkDialog,
            icon: const Icon(Icons.phonelink_ring),
          ),
          TextButton.icon(
            onPressed: () => _exportToPdf(),
            icon: const Icon(Icons.picture_as_pdf),
            label: const Text('PDF'),
          ),
          TextButton.icon(
            onPressed: () => _exportToExcel(),
            icon: const Icon(Icons.grid_on),
            label: const Text('Excel'),
          ),
        ],
      ),
      body: Column(
        children: [
          if (_phoneLink.myPhone.isNotEmpty || _phoneLink.pairedPhone.isNotEmpty)
            Container(
              width: double.infinity,
              color: Theme.of(context).colorScheme.surfaceContainerLow,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      'رقمي: ${_phoneLink.myPhone.isEmpty ? "غير محدد" : _phoneLink.myPhone}  |  الرقم المرتبط: ${_phoneLink.pairedPhone.isEmpty ? "غير محدد" : _phoneLink.pairedPhone}',
                      style: const TextStyle(fontSize: 12),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  TextButton(
                    onPressed: _openPhoneLinkDialog,
                    child: const Text('تعديل الربط'),
                  ),
                ],
              ),
            ),
          Expanded(child: pages[_currentIndex]),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _currentIndex,
        onDestinationSelected: (idx) => setState(() => _currentIndex = idx),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.add_box_outlined),
            selectedIcon: Icon(Icons.add_box),
            label: 'إدخال فاتورة',
          ),
          NavigationDestination(
            icon: Icon(Icons.list_alt_outlined),
            selectedIcon: Icon(Icons.list_alt),
            label: 'سجل الفواتير',
          ),
          NavigationDestination(
            icon: Icon(Icons.analytics_outlined),
            selectedIcon: Icon(Icons.analytics),
            label: 'لوحة المتابعة',
          ),
        ],
      ),
    );
  }
}

class InvoiceEntryScreen extends StatefulWidget {
  final int nextSerial;
  final List<String> vatOptions;
  final List<String> whtOptions;
  final List<String> insStatuses;
  final List<String> lbrStatuses;
  final List<String> clearanceStatuses;
  final List<String> payoutOptions;
  final ValueChanged<InvoiceRecordGroup> onSubmitRecord;

  const InvoiceEntryScreen({
    super.key,
    required this.nextSerial,
    required this.vatOptions,
    required this.whtOptions,
    required this.insStatuses,
    required this.lbrStatuses,
    required this.clearanceStatuses,
    required this.payoutOptions,
    required this.onSubmitRecord,
  });

  @override
  State<InvoiceEntryScreen> createState() => _InvoiceEntryScreenState();
}

class _InvoiceEntryScreenState extends State<InvoiceEntryScreen> {
  final _formKey = GlobalKey<FormState>();
  final _projectController = TextEditingController();
  final _insNoController = TextEditingController();
  final _insDueController = TextEditingController(text: '0');
  final _lbrNoController = TextEditingController();
  final _lbrDueController = TextEditingController(text: '0');

  late String _insStatus;
  late String _lbrStatus;
  late String _clearanceStatus;
  late String _payoutRatioOption;

  final List<_EInvoiceDraft> _draftInvoices = [_EInvoiceDraft()];

  @override
  void initState() {
    super.initState();
    _insStatus = widget.insStatuses[2];
    _lbrStatus = widget.lbrStatuses[0];
    _clearanceStatus = widget.clearanceStatuses[1];
    _payoutRatioOption = widget.payoutOptions[0];
  }

  @override
  void dispose() {
    _projectController.dispose();
    _insNoController.dispose();
    _insDueController.dispose();
    _lbrNoController.dispose();
    _lbrDueController.dispose();
    for (final d in _draftInvoices) {
      d.dispose();
    }
    super.dispose();
  }

  void _addEInvoiceRow() {
    setState(() {
      _draftInvoices.add(_EInvoiceDraft());
    });
  }

  void _removeEInvoiceRow(int index) {
    if (_draftInvoices.length <= 1) return;
    setState(() {
      _draftInvoices[index].dispose();
      _draftInvoices.removeAt(index);
    });
  }

  void _handleSaveInvoice() {
    if (!_formKey.currentState!.validate()) return;

    final items = _draftInvoices.map((d) {
      return EInvoiceItem(
        invoiceNo: d.noController.text.trim(),
        description: d.descController.text.trim(),
        baseAmount: double.tryParse(d.baseController.text.trim()) ?? 0.0,
        vatOption: d.vatOption,
        whtOption: d.whtOption,
      );
    }).toList();

    final group = InvoiceRecordGroup(
      serialNo: widget.nextSerial,
      projectName: _projectController.text.trim(),
      eInvoices: items,
      insInvoiceNo: _insNoController.text.trim(),
      insDue: double.tryParse(_insDueController.text.trim()) ?? 0.0,
      insStatus: _insStatus,
      lbrInvoiceNo: _lbrNoController.text.trim(),
      lbrDue: double.tryParse(_lbrDueController.text.trim()) ?? 0.0,
      lbrStatus: _lbrStatus,
      clearanceStatus: _clearanceStatus,
      payoutRatioOption: _payoutRatioOption,
    );

    widget.onSubmitRecord(group);

    setState(() {
      _projectController.clear();
      _insNoController.clear();
      _insDueController.text = '0';
      _lbrNoController.clear();
      _lbrDueController.text = '0';
      _insStatus = widget.insStatuses[2];
      _lbrStatus = widget.lbrStatuses[0];
      _clearanceStatus = widget.clearanceStatuses[1];
      _payoutRatioOption = widget.payoutOptions[0];
      for (final d in _draftInvoices) {
        d.dispose();
      }
      _draftInvoices
        ..clear()
        ..add(_EInvoiceDraft());
    });
  }

  @override
  Widget build(BuildContext context) {
    final bool hasMultipleEInvoices = _draftInvoices.length > 1;

    return Form(
      key: _formKey,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'بيانات الفاتورة الأساسية (مسلسل تلقائي: #${widget.nextSerial})',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _projectController,
                    decoration: const InputDecoration(
                      labelText: 'اسم المشروع',
                      border: OutlineInputBorder(),
                    ),
                    validator: (v) => (v == null || v.trim().isEmpty)
                        ? 'يرجى إدخال اسم المشروع'
                        : null,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'الفواتير الإلكترونية الملحقة',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      FilledButton.tonalIcon(
                        onPressed: _addEInvoiceRow,
                        icon: const Icon(Icons.add),
                        label: const Text('إضافة فاتورة إلكترونية'),
                      ),
                    ],
                  ),
                  if (hasMultipleEInvoices) ...[
                    const SizedBox(height: 8),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Colors.blue.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Text(
                        'تمت إضافة أكثر من فاتورة إلكترونية: سيتم دمج خلايا (المسلسل، اسم المشروع، التأمينات وحالتها، القوى العاملة وحالتها، المبالغ المستحقة، تسليم المخالصات، نسبة الصرف، والمتبقي المسترد) تلقائياً عند التصدير إلى Excel.',
                        style: TextStyle(fontSize: 12.5),
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
                  ...List.generate(_draftInvoices.length, (index) {
                    final draft = _draftInvoices[index];
                    return Card(
                      color: Theme.of(context).colorScheme.surfaceContainerLow,
                      margin: const EdgeInsets.only(bottom: 10),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  'فاتورة إلكترونية #${index + 1}',
                                  style: const TextStyle(fontWeight: FontWeight.bold),
                                ),
                                if (_draftInvoices.length > 1)
                                  IconButton(
                                    icon: const Icon(Icons.delete_outline, color: Colors.red),
                                    onPressed: () => _removeEInvoiceRow(index),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                Expanded(
                                  child: TextFormField(
                                    controller: draft.noController,
                                    decoration: const InputDecoration(
                                      labelText: 'رقم الفاتورة الإلكترونية',
                                      border: OutlineInputBorder(),
                                    ),
                                    validator: (v) => (v == null || v.trim().isEmpty)
                                        ? 'مطلوب'
                                        : null,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: TextFormField(
                                    controller: draft.baseController,
                                    keyboardType: const TextInputType.numberWithOptions(
                                      decimal: true,
                                    ),
                                    decoration: const InputDecoration(
                                      labelText: 'القيمة الأساسية',
                                      border: OutlineInputBorder(),
                                    ),
                                    onChanged: (_) => setState(() {}),
                                    validator: (v) {
                                      final val = double.tryParse(v?.trim() ?? '');
                                      if (val == null || val <= 0) {
                                        return 'قيمة غير صحيحة';
                                      }
                                      return null;
                                    },
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            TextFormField(
                              controller: draft.descController,
                              decoration: const InputDecoration(
                                labelText: 'وصف البيان',
                                border: OutlineInputBorder(),
                              ),
                            ),
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                Expanded(
                                  child: DropdownButtonFormField<String>(
                                    value: draft.vatOption,
                                    decoration: const InputDecoration(
                                      labelText: 'ضريبة القيمة المضافة',
                                      border: OutlineInputBorder(),
                                    ),
                                    items: widget.vatOptions
                                        .map((o) => DropdownMenuItem(value: o, child: Text(o)))
                                        .toList(),
                                    onChanged: (val) {
                                      if (val != null) {
                                        setState(() => draft.vatOption = val);
                                      }
                                    },
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: DropdownButtonFormField<String>(
                                    value: draft.whtOption,
                                    decoration: const InputDecoration(
                                      labelText: 'خصم أ.ت.ص',
                                      border: OutlineInputBorder(),
                                    ),
                                    items: widget.whtOptions
                                        .map((o) => DropdownMenuItem(value: o, child: Text(o)))
                                        .toList(),
                                    onChanged: (val) {
                                      if (val != null) {
                                        setState(() => draft.whtOption = val);
                                      }
                                    },
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Align(
                              alignment: Alignment.centerLeft,
                              child: Text(
                                'إجمالي الفاتورة الإلكترونية: ${draft.previewTotal().toStringAsFixed(2)}',
                                style: const TextStyle(fontWeight: FontWeight.bold),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'التأمينات والقوى العاملة والمخالصات',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: _insNoController,
                          decoration: const InputDecoration(
                            labelText: 'رقم فاتورة التأمينات',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextFormField(
                          controller: _insDueController,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: const InputDecoration(
                            labelText: 'المستحق للتأمينات',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String>(
                    value: _insStatus,
                    decoration: const InputDecoration(
                      labelText: 'حالة الفاتورة في التأمينات',
                      border: OutlineInputBorder(),
                    ),
                    items: widget.insStatuses
                        .map((s) => DropdownMenuItem(value: s, child: Text(s)))
                        .toList(),
                    onChanged: (v) => setState(() => _insStatus = v ?? _insStatus),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: _lbrNoController,
                          decoration: const InputDecoration(
                            labelText: 'رقم فاتورة القوى العاملة',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextFormField(
                          controller: _lbrDueController,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: const InputDecoration(
                            labelText: 'المستحق للقوى العاملة',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String>(
                    value: _lbrStatus,
                    decoration: const InputDecoration(
                      labelText: 'حالة الفاتورة في القوى العاملة',
                      border: OutlineInputBorder(),
                    ),
                    items: widget.lbrStatuses
                        .map((s) => DropdownMenuItem(value: s, child: Text(s)))
                        .toList(),
                    onChanged: (v) => setState(() => _lbrStatus = v ?? _lbrStatus),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          value: _clearanceStatus,
                          decoration: const InputDecoration(
                            labelText: 'تسليم الشهادات والمخالصات',
                            border: OutlineInputBorder(),
                          ),
                          items: widget.clearanceStatuses
                              .map((s) => DropdownMenuItem(value: s, child: Text(s)))
                              .toList(),
                          onChanged: (v) =>
                              setState(() => _clearanceStatus = v ?? _clearanceStatus),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          value: _payoutRatioOption,
                          decoration: const InputDecoration(
                            labelText: 'نسبة الصرف',
                            border: OutlineInputBorder(),
                          ),
                          items: widget.payoutOptions
                              .map((p) => DropdownMenuItem(value: p, child: Text(p)))
                              .toList(),
                          onChanged: (v) => setState(
                            () => _payoutRatioOption = v ?? _payoutRatioOption,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: _handleSaveInvoice,
            icon: const Icon(Icons.check_circle_outline),
            label: const Padding(
              padding: EdgeInsets.symmetric(vertical: 14),
              child: Text(
                'إضافة الفاتورة وترحيلها للسجل والمتابعة',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _EInvoiceDraft {
  final TextEditingController noController = TextEditingController();
  final TextEditingController descController = TextEditingController();
  final TextEditingController baseController = TextEditingController();
  String vatOption = '14%';
  String whtOption = '1%';

  double previewTotal() {
    final base = double.tryParse(baseController.text.trim()) ?? 0.0;
    final vat = EInvoiceItem.parsePercentageOption(vatOption);
    final wht = EInvoiceItem.parsePercentageOption(whtOption);
    return base * (1 + vat - wht);
  }

  void dispose() {
    noController.dispose();
    descController.dispose();
    baseController.dispose();
  }
}

class InvoiceLogScreen extends StatefulWidget {
  final List<InvoiceRecordGroup> records;
  final List<String> insStatuses;
  final List<String> lbrStatuses;
  final List<String> clearanceStatuses;
  final ValueChanged<InvoiceRecordGroup> onRecordChanged;

  const InvoiceLogScreen({
    super.key,
    required this.records,
    required this.insStatuses,
    required this.lbrStatuses,
    required this.clearanceStatuses,
    required this.onRecordChanged,
  });

  @override
  State<InvoiceLogScreen> createState() => _InvoiceLogScreenState();
}

class _InvoiceLogScreenState extends State<InvoiceLogScreen> {
  static const String _allProjectsOption = 'كل المشاريع';
  String _selectedProject = _allProjectsOption;

  List<String> get _projectOptions {
    final Set<String> projects = {};
    for (final g in widget.records) {
      final name = g.projectName.trim();
      if (name.isNotEmpty) {
        projects.add(name);
      }
    }
    final sorted = projects.toList()..sort();
    return [_allProjectsOption, ...sorted];
  }

  List<InvoiceRecordGroup> get _filteredRecords {
    if (_selectedProject == _allProjectsOption) {
      return widget.records;
    }
    return widget.records
        .where((g) => g.projectName.trim() == _selectedProject)
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    final options = _projectOptions;
    if (!options.contains(_selectedProject)) {
      _selectedProject = _allProjectsOption;
    }

    final filtered = _filteredRecords;
    final filteredTotal =
        filtered.fold<double>(0, (sum, g) => sum + g.totalEInvoices);

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 6),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  DropdownButtonFormField<String>(
                    value: _selectedProject,
                    decoration: const InputDecoration(
                      labelText: 'تصفية السجل حسب اسم المشروع',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    items: options
                        .map(
                          (proj) => DropdownMenuItem(
                            value: proj,
                            child: Text(proj),
                          ),
                        )
                        .toList(),
                    onChanged: (val) {
                      if (val != null) {
                        setState(() => _selectedProject = val);
                      }
                    },
                  ),
                  const SizedBox(height: 8),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('عدد السجلات: ${filtered.length}'),
                      Text(
                        'الإجمالي: ${filteredTotal.toStringAsFixed(2)}',
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
        Expanded(
          child: filtered.isEmpty
              ? const Center(child: Text('لا توجد فواتير مسجلة حتى الآن.'))
              : ListView.builder(
                  padding: const EdgeInsets.all(12),
                  itemCount: filtered.length,
                  itemBuilder: (context, idx) {
                    final g = filtered[idx];
                    final bool isMerged = g.eInvoices.length > 1;
                    final currentInsStatus = widget.insStatuses.contains(g.insStatus)
                        ? g.insStatus
                        : widget.insStatuses.first;
                    final currentLbrStatus = widget.lbrStatuses.contains(g.lbrStatus)
                        ? g.lbrStatus
                        : widget.lbrStatuses.first;
                    final currentClearance =
                        widget.clearanceStatuses.contains(g.clearanceStatus)
                            ? g.clearanceStatus
                            : widget.clearanceStatuses.first;

                    return Card(
                      margin: const EdgeInsets.only(bottom: 12),
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                CircleAvatar(child: Text('${g.serialNo}')),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'مشروع: ${g.projectName}',
                                        style: const TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 15,
                                        ),
                                      ),
                                      Text(
                                        isMerged
                                            ? 'مجموعة مدمجة (${g.eInvoices.length} فواتير إلكترونية)'
                                            : 'فاتورة إلكترونية واحدة',
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: Theme.of(context)
                                              .colorScheme
                                              .primary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                Text(
                                  g.totalEInvoices.toStringAsFixed(2),
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 15,
                                  ),
                                ),
                              ],
                            ),
                            const Divider(height: 18),
                            ...g.eInvoices.map(
                              (inv) => Padding(
                                padding: const EdgeInsets.only(bottom: 6),
                                child: Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    Expanded(
                                      child: Text(
                                        '• ${inv.invoiceNo} — ${inv.description.isEmpty ? "بدون وصف" : inv.description} (ق.م: ${inv.vatOption} | أ.ت.ص: ${inv.whtOption})',
                                      ),
                                    ),
                                    Text(inv.totalAmount.toStringAsFixed(2)),
                                  ],
                                ),
                              ),
                            ),
                            const Divider(height: 18),
                            Wrap(
                              spacing: 12,
                              runSpacing: 8,
                              children: [
                                Text(
                                  'تأمينات (${g.insInvoiceNo}): ${g.insDue.toStringAsFixed(2)}',
                                ),
                                Text(
                                  'قوى عاملة (${g.lbrInvoiceNo}): ${g.lbrDue.toStringAsFixed(2)}',
                                ),
                                Text('نسبة الصرف: ${g.payoutRatioOption}'),
                                Text(
                                  'المتبقي المسترد: ${g.refundableAmount.toStringAsFixed(2)}',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            DropdownButtonFormField<String>(
                              value: currentInsStatus,
                              decoration: const InputDecoration(
                                labelText: 'حالة الفاتورة في التأمينات',
                                isDense: true,
                                border: OutlineInputBorder(),
                              ),
                              items: widget.insStatuses
                                  .map(
                                    (s) => DropdownMenuItem(
                                      value: s,
                                      child: Text(s),
                                    ),
                                  )
                                  .toList(),
                              onChanged: (v) {
                                if (v != null) {
                                  g.insStatus = v;
                                  setState(() {});
                                  widget.onRecordChanged(g);
                                }
                              },
                            ),
                            const SizedBox(height: 8),
                            DropdownButtonFormField<String>(
                              value: currentLbrStatus,
                              decoration: const InputDecoration(
                                labelText: 'حالة الفاتورة في القوى العاملة',
                                isDense: true,
                                border: OutlineInputBorder(),
                              ),
                              items: widget.lbrStatuses
                                  .map(
                                    (s) => DropdownMenuItem(
                                      value: s,
                                      child: Text(s),
                                    ),
                                  )
                                  .toList(),
                              onChanged: (v) {
                                if (v != null) {
                                  g.lbrStatus = v;
                                  setState(() {});
                                  widget.onRecordChanged(g);
                                }
                              },
                            ),
                            const SizedBox(height: 8),
                            DropdownButtonFormField<String>(
                              value: currentClearance,
                              decoration: const InputDecoration(
                                labelText: 'تسليم الشهادات والمخالصات للشركة',
                                isDense: true,
                                border: OutlineInputBorder(),
                              ),
                              items: widget.clearanceStatuses
                                  .map(
                                    (s) => DropdownMenuItem(
                                      value: s,
                                      child: Text(s),
                                    ),
                                  )
                                  .toList(),
                              onChanged: (v) {
                                if (v != null) {
                                  g.clearanceStatus = v;
                                  setState(() {});
                                  widget.onRecordChanged(g);
                                }
                              },
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class FollowUpDashboardScreen extends StatefulWidget {
  final List<InvoiceRecordGroup> records;
  final List<String> insStatuses;
  final List<String> lbrStatuses;
  final List<String> clearanceStatuses;
  final List<String> vatOptions;
  final void Function(String? selectedProject) onExportFilteredExcel;
  final void Function(String? selectedProject) onExportFilteredPdf;

  const FollowUpDashboardScreen({
    super.key,
    required this.records,
    required this.insStatuses,
    required this.lbrStatuses,
    required this.clearanceStatuses,
    required this.vatOptions,
    required this.onExportFilteredExcel,
    required this.onExportFilteredPdf,
  });

  @override
  State<FollowUpDashboardScreen> createState() => _FollowUpDashboardScreenState();
}

class _FollowUpDashboardScreenState extends State<FollowUpDashboardScreen> {
  static const String _allProjectsOption = 'كل المشاريع';
  String _selectedProject = _allProjectsOption;

  List<String> get _projectOptions {
    final Set<String> projects = {};
    for (final g in widget.records) {
      final name = g.projectName.trim();
      if (name.isNotEmpty) {
        projects.add(name);
      }
    }
    final sorted = projects.toList()..sort();
    return [_allProjectsOption, ...sorted];
  }

  List<InvoiceRecordGroup> get _filteredRecords {
    if (_selectedProject == _allProjectsOption) {
      return widget.records;
    }
    return widget.records
        .where((g) => g.projectName.trim() == _selectedProject)
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    final options = _projectOptions;
    if (!options.contains(_selectedProject)) {
      _selectedProject = _allProjectsOption;
    }

    final filtered = _filteredRecords;
    final String? activeProjectFilter =
        _selectedProject == _allProjectsOption ? null : _selectedProject;

    final totalEInvoicesCount =
        filtered.fold<int>(0, (sum, g) => sum + g.eInvoices.length);
    final totalEInvoicesAmount =
        filtered.fold<double>(0, (sum, g) => sum + g.totalEInvoices);
    final totalInsDue = filtered.fold<double>(0, (sum, g) => sum + g.insDue);
    final totalLbrDue = filtered.fold<double>(0, (sum, g) => sum + g.lbrDue);
    final totalRefundable =
        filtered.fold<double>(0, (sum, g) => sum + g.refundableAmount);

    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              children: [
                DropdownButtonFormField<String>(
                  value: _selectedProject,
                  decoration: const InputDecoration(
                    labelText: 'تصفية حسب اسم المشروع',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  items: options
                      .map(
                        (proj) => DropdownMenuItem(
                          value: proj,
                          child: Text(proj),
                        ),
                      )
                      .toList(),
                  onChanged: (val) {
                    if (val != null) {
                      setState(() => _selectedProject = val);
                    }
                  },
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () =>
                            widget.onExportFilteredPdf(activeProjectFilter),
                        icon: const Icon(Icons.picture_as_pdf),
                        label: const Text('تصدير PDF'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () =>
                            widget.onExportFilteredExcel(activeProjectFilter),
                        icon: const Icon(Icons.grid_on),
                        label: const Text('تصدير Excel'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            _MetricCard(title: 'إجمالي الفواتير', value: '$totalEInvoicesCount'),
            _MetricCard(
              title: 'إجمالي الفواتير الإلكترونية',
              value: totalEInvoicesAmount.toStringAsFixed(2),
            ),
            _MetricCard(
              title: 'مستحق التأمينات',
              value: totalInsDue.toStringAsFixed(2),
            ),
            _MetricCard(
              title: 'مستحق القوى العاملة',
              value: totalLbrDue.toStringAsFixed(2),
            ),
            _MetricCard(
              title: 'المتبقي المسترد',
              value: totalRefundable.toStringAsFixed(2),
            ),
          ],
        ),
        const SizedBox(height: 16),
        const Text(
          'أولاً: مستحقات التأمينات الاجتماعية حسب الحالة',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 8),
        ...widget.insStatuses.map((status) {
          final matching = filtered.where((g) => g.insStatus == status).toList();
          final insSum = matching.fold<double>(0, (s, g) => s + g.insDue);
          return Card(
            child: ListTile(
              title: Text(status),
              subtitle: Text('عدد المعاملات: ${matching.length}'),
              trailing: Text(
                insSum.toStringAsFixed(2),
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          );
        }),
        const SizedBox(height: 16),
        const Text(
          'ثانياً: مستحقات القوى العاملة حسب الحالة',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 8),
        ...widget.lbrStatuses.map((status) {
          final matching = filtered.where((g) => g.lbrStatus == status).toList();
          final lbrSum = matching.fold<double>(0, (s, g) => s + g.lbrDue);
          return Card(
            child: ListTile(
              title: Text(status),
              subtitle: Text('عدد المعاملات: ${matching.length}'),
              trailing: Text(
                lbrSum.toStringAsFixed(2),
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          );
        }),
        const SizedBox(height: 16),
        const Text(
          'ثالثاً: حسب حالة تسليم الشهادات والمخالصات',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 8),
        ...widget.clearanceStatuses.map((cStatus) {
          final matching =
              filtered.where((g) => g.clearanceStatus == cStatus).toList();
          final invCount =
              matching.fold<int>(0, (s, g) => s + g.eInvoices.length);
          final invSum = matching.fold<double>(0, (s, g) => s + g.totalEInvoices);
          final refSum =
              matching.fold<double>(0, (s, g) => s + g.refundableAmount);
          return Card(
            child: ListTile(
              title: Text(cStatus),
              subtitle: Text(
                'عدد الفواتير: $invCount | إجمالي: ${invSum.toStringAsFixed(2)}',
              ),
              trailing: Text('مسترد: ${refSum.toStringAsFixed(2)}'),
            ),
          );
        }),
        const SizedBox(height: 16),
        const Text(
          'رابعاً: تحليل حسب فئة ضريبة القيمة المضافة',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 8),
        ...widget.vatOptions.map((vat) {
          final allItems = filtered
              .expand((g) => g.eInvoices)
              .where((item) => item.vatOption == vat)
              .toList();
          final count = allItems.length;
          final baseSum = allItems.fold<double>(0, (s, i) => s + i.baseAmount);
          final vatSum = allItems.fold<double>(0, (s, i) => s + i.vatValue);
          final totalSum = allItems.fold<double>(0, (s, i) => s + i.totalAmount);
          return Card(
            child: ListTile(
              title: Text('فئة: $vat'),
              subtitle: Text(
                'العدد: $count | أساسي: ${baseSum.toStringAsFixed(2)} | ضريبة: ${vatSum.toStringAsFixed(2)}',
              ),
              trailing: Text(totalSum.toStringAsFixed(2)),
            ),
          );
        }),
      ],
    );
  }
}

class _MetricCard extends StatelessWidget {
  final String title;
  final String value;

  const _MetricCard({required this.title, required this.value});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 170,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: const TextStyle(fontSize: 12)),
              const SizedBox(height: 6),
              Text(
                value,
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
