import 'dart:io';
import 'package:waypay_mobile/blacklist_plus/assets/resources.dart';
import 'package:waypay_mobile/blacklist_plus/features/calc/data/calculation_mode.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_multi_formatter/flutter_multi_formatter.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:waypay_flutter_library/waypay_styles.dart';

class CalculatorScreen extends StatefulWidget {
  const CalculatorScreen({super.key});

  @override
  State<CalculatorScreen> createState() => _CalculatorScreenState();
}

enum _CalculatorExportFormat { pdf, word }

class _CalculatorScreenState extends State<CalculatorScreen> {
  final GlobalKey _headerTitleKey = GlobalKey();
  final GlobalKey _shareButtonKey = GlobalKey();
  final _sumController = TextEditingController();
  final _monthsController = TextEditingController();
  final _initialController = TextEditingController();
  final _initialPercentController = TextEditingController();
  final _percentController = TextEditingController();
  final _roundController = TextEditingController();
  final FocusNode _monthsFocusNode = FocusNode();
  bool _syncingInitial = false;
  _CalculatorExportFormat _exportFormat = _CalculatorExportFormat.pdf;

  final DateTime _startDate = DateTime.now().add(const Duration(days: 31));

  double monthlyPayment = 0;
  double debt = 0;
  double overpayment = 0;
  double total = 0;
  DateTime lastPaymentDate = DateTime.now();

  CalculationMode _calculationMode = CalculationMode.standard;
  static const int _minMonths = 2;
  static const int _maxMonths = 999999;

  @override
  void initState() {
    super.initState();
    _monthsController.text = _minMonths.toString();
    _roundController.text = '50';
    _monthsController.addListener(_handleMonthsChanged);
    _sumController.addListener(_handleAmountChanged);
    _initialController.addListener(_handleInitialAmountChanged);
    _initialPercentController.addListener(_handleInitialPercentChanged);
    _percentController.addListener(_calculate);
    _roundController.addListener(_calculate);
  }

  double _number(TextEditingController controller) =>
      double.tryParse(
        controller.text.replaceAll(' ', '').replaceAll(',', '.'),
      ) ??
      0;

  void _handleAmountChanged() {
    if (!_syncingInitial) {
      final amount = _number(_sumController);
      final initial = _number(_initialController);
      _syncingInitial = true;
      _initialPercentController.text = amount > 0 && initial > 0
          ? (initial / amount * 100)
                .toStringAsFixed(2)
                .replaceFirst(RegExp(r'\.?0+$'), '')
          : '';
      _syncingInitial = false;
    }
    _calculate();
  }

  void _handleInitialAmountChanged() {
    if (!_syncingInitial) {
      final amount = _number(_sumController);
      final initial = _number(_initialController);
      _syncingInitial = true;
      _initialPercentController.text = amount > 0 && initial > 0
          ? (initial / amount * 100)
                .clamp(0, 100)
                .toStringAsFixed(2)
                .replaceFirst(RegExp(r'\.?0+$'), '')
          : '';
      _syncingInitial = false;
    }
    _calculate();
  }

  void _handleInitialPercentChanged() {
    if (!_syncingInitial) {
      final amount = _number(_sumController);
      final percent = _number(_initialPercentController).clamp(0, 100);
      final initial = amount * percent / 100;
      _syncingInitial = true;
      _initialController.text = initial > 0
          ? NumberFormat(
              '#,##0',
              'ru',
            ).format(initial).replaceAll('\u00a0', ' ')
          : '';
      _syncingInitial = false;
    }
    _calculate();
  }

  Future<void> _showCalculationModeMenu(BuildContext context) async {
    final mode = await showWayPayActionSheet<CalculationMode>(
      context: context,
      title: 'Режим расчёта',
      items: [
        WayPayActionSheetItem(
          value: CalculationMode.standard,
          label: 'Стандартный (на всю сумму)',
          icon: _calculationMode == CalculationMode.standard
              ? Icons.radio_button_checked
              : Icons.radio_button_off,
        ),
        WayPayActionSheetItem(
          value: CalculationMode.afterInitial,
          label: 'Надбавка после вычета взноса',
          icon: _calculationMode == CalculationMode.afterInitial
              ? Icons.radio_button_checked
              : Icons.radio_button_off,
        ),
        WayPayActionSheetItem(
          value: CalculationMode.monthlyPercent,
          label: 'Процент за 1 месяц (× месяцев)',
          icon: _calculationMode == CalculationMode.monthlyPercent
              ? Icons.radio_button_checked
              : Icons.radio_button_off,
        ),
      ],
    );
    if (mode == null || mode == _calculationMode || !mounted) return;
    setState(() {
      _calculationMode = mode;
      _calculate();
    });
  }

  void _handleMonthsChanged() {
    final raw = _monthsController.text.trim();
    if (raw.isEmpty) return;
    final parsed = int.tryParse(raw);
    if (parsed == null) return;
    if (parsed < _minMonths || parsed > _maxMonths) return;
    _calculate();
  }

  void _updateMonths(int months) {
    final clamped = months.clamp(_minMonths, _maxMonths);
    final text = clamped.toString();
    _monthsController.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    _calculate();
  }

  @override
  void dispose() {
    _monthsController.removeListener(_handleMonthsChanged);
    _sumController.dispose();
    _monthsController.dispose();
    _initialController.dispose();
    _initialPercentController.dispose();
    _percentController.dispose();
    _roundController.dispose();
    _monthsFocusNode.dispose();
    super.dispose();
  }

  Rect? _sharePositionOrigin() {
    final RenderBox? box =
        _shareButtonKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.attached) {
      final Size screen = MediaQuery.of(context).size;
      return Rect.fromCenter(
        center: Offset(screen.width / 2, screen.height / 2),
        width: 1,
        height: 1,
      );
    }
    return box.localToGlobal(Offset.zero) & box.size;
  }

  Future<void> _generateAndSharePdf() async {
    try {
      final bytes = await _buildPdfBytes();

      final dir = await getTemporaryDirectory();
      final filename =
          'ChS-Plus-raschet-${DateFormat('dd.MM.yyyy').format(DateTime.now())}.pdf';
      final file = File('${dir.path}/$filename');
      await file.writeAsBytes(bytes, flush: true);

      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path)],
          subject: 'Расчёт рассрочки',
          sharePositionOrigin: _sharePositionOrigin(),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      showAppMessage(
        context,
        'Не удалось создать PDF: $e',
        type: AppMessageType.error,
      );
    }
  }

  Future<void> _generateAndShareWord() async {
    try {
      final money = NumberFormat('#,##0', 'ru');
      final amount = _number(_sumController);
      final initial = _number(_initialController);
      final initialPercent = amount > 0 ? initial / amount * 100 : 0;
      final html =
          '''<!doctype html><html><head><meta charset="utf-8"></head><body>
<h1>Расчёт рассрочки</h1>
<p><b>Дата формирования:</b> ${DateFormat('dd.MM.yyyy').format(DateTime.now())}</p>
<h2>Входные данные</h2>
<p><b>Сумма рассрочки:</b> ${money.format(amount)} ₽</p>
<p><b>Первоначальный взнос:</b> ${money.format(initial)} ₽ (${initialPercent.toStringAsFixed(2)}%)</p>
<p><b>Количество месяцев:</b> ${_monthsController.text}</p>
<p><b>Надбавка:</b> ${_percentController.text}%</p>
<h2>Результаты расчёта</h2>
<p><b>Общая сумма:</b> ${money.format(total)} ₽</p>
<p><b>Сумма долга:</b> ${money.format(debt)} ₽</p>
<p><b>Ежемесячный платёж:</b> ${money.format(monthlyPayment)} ₽</p>
<p><b>Переплата:</b> ${money.format(overpayment)} ₽</p>
<p><b>Последний месяц оплаты:</b> ${DateFormat('LLLL yyyy', 'ru').format(lastPaymentDate)}</p>
</body></html>''';
      final dir = await getTemporaryDirectory();
      final filename =
          'ChS-Plus-raschet-${DateFormat('dd.MM.yyyy').format(DateTime.now())}.doc';
      final file = File('${dir.path}/$filename');
      await file.writeAsString(html, flush: true);
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path)],
          subject: 'Расчёт рассрочки',
          sharePositionOrigin: _sharePositionOrigin(),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      showAppMessage(
        context,
        'Не удалось создать Word: $e',
        type: AppMessageType.error,
      );
    }
  }

  Future<void> _showExportMenu() async {
    final format = await showWayPayActionSheet<_CalculatorExportFormat>(
      context: context,
      title: 'Формат документа',
      items: [
        WayPayActionSheetItem(
          value: _CalculatorExportFormat.pdf,
          label: 'PDF',
          icon: _exportFormat == _CalculatorExportFormat.pdf
              ? Icons.radio_button_checked
              : Icons.radio_button_off,
        ),
        WayPayActionSheetItem(
          value: _CalculatorExportFormat.word,
          label: 'Word',
          icon: _exportFormat == _CalculatorExportFormat.word
              ? Icons.radio_button_checked
              : Icons.radio_button_off,
        ),
      ],
    );
    if (format == null || !mounted) return;
    setState(() => _exportFormat = format);
    if (format == _CalculatorExportFormat.word) {
      await _generateAndShareWord();
    } else {
      await _generateAndSharePdf();
    }
  }

  Future<Uint8List> _buildPdfBytes() async {
    final fontRegular = pw.Font.ttf(
      await rootBundle.load('assets/fonts/Roboto-Regular.ttf'),
    );
    final fontBold = pw.Font.ttf(
      await rootBundle.load('assets/fonts/Roboto-Bold.ttf'),
    );

    final doc = pw.Document();

    const primary = PdfColor.fromInt(0xFF2563EB);
    const accent = PdfColor.fromInt(0xFF60A5FA);
    const white = PdfColors.white;
    const textDark = PdfColor.fromInt(0xFF111827);
    const textGrey = PdfColor.fromInt(0xFF6B7280);
    const rowBorder = PdfColor.fromInt(0xFFE5E7EB);
    const barDebt = PdfColor.fromInt(0xFF2563EB);
    const barOver = PdfColor.fromInt(0xFF60A5FA);

    final theme = pw.ThemeData.withFont(base: fontRegular, bold: fontBold);

    String money(num v) => NumberFormat('#,##0', 'ru').format(v);

    final amount =
        double.tryParse(_sumController.text.replaceAll(' ', '')) ?? 0;
    final months = int.tryParse(_monthsController.text) ?? 0;
    final initial =
        double.tryParse(_initialController.text.replaceAll(' ', '')) ?? 0;
    final displayAmount = money(amount);
    final displayInitial = money(initial);
    final displayMonths = months.toString();
    final displayInitialPercent = amount > 0 ? initial / amount * 100 : 0;

    final displayTotal = money(total);
    final displayDebt = money(debt);
    final displayMonthly = money(monthlyPayment);
    final displayLastMonth = DateFormat(
      'LLLL yyyy',
      'ru',
    ).format(lastPaymentDate);

    final sumForBar = (debt + overpayment);
    final debtPct = sumForBar > 0 ? (debt / sumForBar) : 0.5;

    final List<List<String>> scheduleRows = [];
    if (months > 0 && debt > 0 && monthlyPayment > 0) {
      double remaining = debt;
      for (int i = 0; i < months; i++) {
        final paymentDate = DateTime(
          _startDate.year,
          _startDate.month + i,
          _startDate.day,
        );
        final isLast = i == months - 1;
        double pay;
        if (isLast) {
          pay = remaining > 0 ? remaining : 0;
        } else {
          pay = monthlyPayment <= remaining ? monthlyPayment : remaining;
        }
        remaining -= pay;
        if (remaining < 0) remaining = 0;
        scheduleRows.add([
          '${i + 1}',
          DateFormat('dd.MM.yyyy', 'ru').format(paymentDate),
          '${money(pay)} ₽',
          '${money(remaining)} ₽',
        ]);
      }
    }

    pw.Widget card(pw.Widget child) => pw.Container(
      decoration: pw.BoxDecoration(
        color: white,
        borderRadius: pw.BorderRadius.circular(12),
        boxShadow: [
          pw.BoxShadow(
            color: PdfColor.fromInt(0x14000000),
            blurRadius: 4,
            spreadRadius: 0,
            offset: const PdfPoint(0, 2),
          ),
        ],
      ),
      padding: const pw.EdgeInsets.all(20),
      margin: const pw.EdgeInsets.only(bottom: 30),
      child: child,
    );

    doc.addPage(
      pw.MultiPage(
        pageTheme: pw.PageTheme(
          pageFormat: PdfPageFormat.a4,
          margin: const pw.EdgeInsets.all(20),
          theme: theme,
          buildBackground: (ctx) => pw.FullPage(
            ignoreMargins: true,
            child: pw.Container(color: white),
          ),
        ),
        build: (context) => [
          card(
            pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Container(
                  margin: const pw.EdgeInsets.only(bottom: 12),
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Container(
                        padding: const pw.EdgeInsets.only(bottom: 10),
                        decoration: pw.BoxDecoration(
                          border: pw.Border(
                            bottom: pw.BorderSide(color: accent, width: 2),
                          ),
                        ),
                        child: pw.Text(
                          'Расчёт рассрочки',
                          style: pw.TextStyle(
                            font: fontBold,
                            fontSize: 24,
                            color: primary,
                          ),
                        ),
                      ),
                      pw.Text(
                        'Дата формирования: ${DateFormat('dd.MM.yyyy', 'ru').format(DateTime.now())}',
                        style: pw.TextStyle(fontSize: 14, color: textGrey),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          card(
            pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Row(
                  crossAxisAlignment: pw.CrossAxisAlignment.center,
                  children: [
                    pw.Container(
                      width: 4,
                      height: 20,
                      color: accent,
                      margin: const pw.EdgeInsets.only(right: 10),
                    ),
                    pw.Text(
                      'Входные данные',
                      style: pw.TextStyle(
                        fontSize: 18,
                        color: primary,
                        font: fontBold,
                      ),
                    ),
                  ],
                ),
                pw.SizedBox(height: 15),
                pw.Row(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Expanded(
                      child: pw.Column(
                        crossAxisAlignment: pw.CrossAxisAlignment.start,
                        children: [
                          pw.Padding(
                            padding: const pw.EdgeInsets.symmetric(vertical: 2),
                            child: pw.RichText(
                              text: pw.TextSpan(
                                children: [
                                  pw.TextSpan(
                                    text: 'Сумма рассрочки: ',
                                    style: pw.TextStyle(
                                      color: PdfColor.fromInt(0xFF374151),
                                    ),
                                  ),
                                  pw.TextSpan(
                                    text: '$displayAmount ₽',
                                    style: pw.TextStyle(
                                      font: fontBold,
                                      color: textDark,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    pw.SizedBox(width: 15),
                    pw.Expanded(
                      child: pw.Column(
                        crossAxisAlignment: pw.CrossAxisAlignment.start,
                        children: [
                          pw.Padding(
                            padding: const pw.EdgeInsets.symmetric(vertical: 2),
                            child: pw.RichText(
                              text: pw.TextSpan(
                                children: [
                                  pw.TextSpan(
                                    text: 'Количество месяцев: ',
                                    style: pw.TextStyle(
                                      color: PdfColor.fromInt(0xFF374151),
                                    ),
                                  ),
                                  pw.TextSpan(
                                    text: displayMonths,
                                    style: pw.TextStyle(
                                      font: fontBold,
                                      color: textDark,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          pw.Padding(
                            padding: const pw.EdgeInsets.symmetric(vertical: 2),
                            child: pw.RichText(
                              text: pw.TextSpan(
                                children: [
                                  pw.TextSpan(
                                    text: 'Первоначальный взнос: ',
                                    style: pw.TextStyle(
                                      color: PdfColor.fromInt(0xFF374151),
                                    ),
                                  ),
                                  pw.TextSpan(
                                    text:
                                        '$displayInitial ₽ (${displayInitialPercent.toStringAsFixed(2)}%)',
                                    style: pw.TextStyle(
                                      font: fontBold,
                                      color: textDark,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),

          card(
            pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Row(
                  crossAxisAlignment: pw.CrossAxisAlignment.center,
                  children: [
                    pw.Container(
                      width: 4,
                      height: 20,
                      color: accent,
                      margin: const pw.EdgeInsets.only(right: 10),
                    ),
                    pw.Text(
                      'Результаты расчёта',
                      style: pw.TextStyle(
                        fontSize: 18,
                        color: primary,
                        font: fontBold,
                      ),
                    ),
                  ],
                ),
                pw.SizedBox(height: 20),
                _pdfRow(
                  'Общая стоимость',
                  '$displayTotal ₽',
                  rowBorder,
                  textDark,
                ),
                _pdfRow('Взнос', '$displayInitial ₽', rowBorder, textDark),
                _pdfRow('Сумма долга', '$displayDebt ₽', rowBorder, textDark),
                _pdfRow(
                  'Ежемесячный платёж',
                  '$displayMonthly ₽',
                  rowBorder,
                  textDark,
                ),
                _pdfRow(
                  'Последний месяц оплаты',
                  displayLastMonth,
                  null,
                  textDark,
                ),
                pw.SizedBox(height: 20),
                pw.Container(
                  height: 10,
                  decoration: pw.BoxDecoration(
                    color: barOver,
                    borderRadius: pw.BorderRadius.circular(5),
                  ),
                  child: pw.Align(
                    alignment: pw.Alignment.centerLeft,
                    child: pw.Container(
                      height: 10,
                      width:
                          pw.FractionColumnWidth(debtPct).value *
                          PdfPageFormat.a4.availableWidth,
                      decoration: pw.BoxDecoration(
                        color: barDebt,
                        borderRadius: const pw.BorderRadius.horizontal(
                          left: pw.Radius.circular(5),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),

          if (scheduleRows.isNotEmpty) ...[
            pw.Container(
              margin: const pw.EdgeInsets.only(bottom: 12),
              padding: const pw.EdgeInsets.symmetric(horizontal: 4),
              child: pw.Row(
                crossAxisAlignment: pw.CrossAxisAlignment.center,
                children: [
                  pw.Container(
                    width: 4,
                    height: 20,
                    color: accent,
                    margin: const pw.EdgeInsets.only(right: 10),
                  ),
                  pw.Text(
                    'График платежей',
                    style: pw.TextStyle(
                      fontSize: 18,
                      color: primary,
                      font: fontBold,
                    ),
                  ),
                ],
              ),
            ),
            pw.TableHelper.fromTextArray(
              border: pw.TableBorder.all(color: rowBorder, width: 0.5),
              headerStyle: pw.TextStyle(
                font: fontBold,
                color: white,
                fontSize: 11,
              ),
              headerDecoration: const pw.BoxDecoration(color: primary),
              cellStyle: pw.TextStyle(fontSize: 11, color: textDark),
              cellAlignments: {
                0: pw.Alignment.center,
                1: pw.Alignment.centerLeft,
                2: pw.Alignment.centerRight,
                3: pw.Alignment.centerRight,
              },
              headerAlignments: {
                0: pw.Alignment.center,
                1: pw.Alignment.centerLeft,
                2: pw.Alignment.centerRight,
                3: pw.Alignment.centerRight,
              },
              columnWidths: {
                0: const pw.FixedColumnWidth(40),
                1: const pw.FlexColumnWidth(2),
                2: const pw.FlexColumnWidth(1.5),
                3: const pw.FlexColumnWidth(1.5),
              },
              cellPadding: const pw.EdgeInsets.symmetric(
                horizontal: 8,
                vertical: 6,
              ),
              headers: ['№', 'Дата платежа', 'Платёж', 'Остаток'],
              data: scheduleRows,
            ),
            pw.SizedBox(height: 30),
          ],

          card(
            pw.Center(
              child: pw.Text(
                '© ${DateTime.now().year} ЧС+. Все права защищены.',
                style: pw.TextStyle(fontSize: 12, color: textGrey),
              ),
            ),
          ),
        ],
      ),
    );

    return doc.save();
  }

  pw.Widget _pdfRow(
    String left,
    String right,
    PdfColor? underline,
    PdfColor rightColor,
  ) {
    return pw.Container(
      padding: const pw.EdgeInsets.symmetric(vertical: 8),
      decoration: underline != null
          ? pw.BoxDecoration(
              border: pw.Border(bottom: pw.BorderSide(color: underline)),
            )
          : null,
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Text(
            left,
            style: const pw.TextStyle(color: PdfColor.fromInt(0xFF374151)),
          ),
          pw.Text(
            right,

            style: pw.TextStyle(
              fontWeight: pw.FontWeight.bold,
              color: rightColor,
            ),
          ),
        ],
      ),
    );
  }

  double roundUp(double value, double increment) {
    if (increment == 0) return value;
    return (value / increment).ceil() * increment;
  }

  void _calculate() {
    final ws = RegExp(r'\s');
    final amount = double.tryParse(_sumController.text.replaceAll(ws, '')) ?? 0;
    final months = int.tryParse(_monthsController.text.replaceAll(ws, '')) ?? 1;
    final initial =
        double.tryParse(_initialController.text.replaceAll(ws, '')) ?? 0;
    final percent =
        double.tryParse(_percentController.text.replaceAll(ws, '')) ?? 0;
    final round =
        double.tryParse(_roundController.text.replaceAll(ws, '')) ?? 0;

    if (months < 1 || months > 360) return;

    double totalAmount;
    double overpaymentValue;

    switch (_calculationMode) {
      case CalculationMode.standard:
        totalAmount = amount * (1 + percent / 100);
        overpaymentValue = totalAmount - amount;
        break;

      case CalculationMode.afterInitial:
        final amountAfterInitial = amount - initial;
        totalAmount = initial + (amountAfterInitial * (1 + percent / 100));
        overpaymentValue = totalAmount - amount;
        break;

      case CalculationMode.monthlyPercent:
        totalAmount = amount * (1 + (percent * 12) / 100);
        overpaymentValue = totalAmount - amount;
        break;
    }

    final roundedTotalAmount = roundUp(totalAmount, round);
    final roundedOverpayment = roundUp(overpaymentValue, round);

    final validInitial = initial > roundedTotalAmount
        ? roundedTotalAmount
        : initial;

    final debtValue = roundedTotalAmount - validInitial;
    final roundedDebt = roundUp(debtValue, round);

    final monthlyRaw = roundedDebt / months;
    monthlyPayment = roundUp(monthlyRaw, round);

    final lastPayment = DateTime(
      _startDate.year,
      _startDate.month + months - 1,
      _startDate.day,
    );

    setState(() {
      total = roundedTotalAmount;
      overpayment = roundedOverpayment;
      debt = roundedDebt;
      lastPaymentDate = lastPayment;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(AppColors.background),
      appBar: PreferredSize(
        preferredSize: const Size.fromHeight(56),
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Header(
              title: 'Калькулятор',
              showBackButton: false,
              showNotifications: false,
              showAvatar: false,
              onBackPressed: () => Navigator.of(context).maybePop(),
              titleKey: _headerTitleKey,
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    icon: SvgPicture.asset(
                      SvgIcons.calcMode,
                      width: 24,
                      height: 24,
                    ),
                    tooltip: 'Переключить режим',
                    onPressed: () => _showCalculationModeMenu(context),
                  ),
                  IconButton(
                    key: _shareButtonKey,
                    icon: SvgPicture.asset(
                      SvgIcons.share,
                      width: 24,
                      height: 24,
                    ),
                    tooltip: 'Экспорт в PDF или Word',
                    onPressed: _showExportMenu,
                  ),
                  IconButton(
                    icon: SvgPicture.asset(
                      SvgIcons.refresh,
                      width: 24,
                      height: 24,
                    ),
                    tooltip: 'Сбросить',
                    onPressed: () {
                      _sumController.clear();
                      _initialController.clear();
                      _initialPercentController.clear();
                      _percentController.clear();
                      _roundController.clear();
                      _updateMonths(_minMonths);
                      setState(() {
                        monthlyPayment = 0;
                        debt = 0;
                        overpayment = 0;
                        total = 0;
                      });
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      body: Column(
        children: [
          Expanded(
            child: Container(
              color: const Color(AppColors.background),
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [_buildInputSection(), _buildResultSection()],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildInputSection() {
    return Column(
      children: [
        _buildFloatingTextField(
          controller: _sumController,
          hint: 'Сумма рассрочки, ₽',
          keyboardType: const TextInputType.numberWithOptions(),
          inputFormatters: [
            FilteringTextInputFormatter.digitsOnly,
            CurrencyInputFormatter(
              thousandSeparator: ThousandSeparator.Space,
              mantissaLength: 0,
              trailingSymbol: '',
            ),
          ],
        ),
        _buildFloatingTextField(
          controller: _initialPercentController,
          hint: 'Первоначальный взнос, %',
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [
            FilteringTextInputFormatter.allow(
              RegExp(r'^\d{0,3}([.,]\d{0,2})?$'),
            ),
          ],
        ),
        _buildFloatingTextField(
          controller: _initialController,
          hint: 'Сумма первого взноса, ₽',
          keyboardType: const TextInputType.numberWithOptions(),
          inputFormatters: [
            FilteringTextInputFormatter.digitsOnly,
            CurrencyInputFormatter(
              thousandSeparator: ThousandSeparator.Space,
              mantissaLength: 0,
              trailingSymbol: '',
            ),
          ],
        ),
        _buildFloatingTextField(
          controller: _monthsController,
          hint: 'Количество месяцев',
          keyboardType: const TextInputType.numberWithOptions(),
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          focusNode: _monthsFocusNode,
          onTap: () {
            final text = _monthsController.text;
            _monthsController.selection = TextSelection(
              baseOffset: 0,
              extentOffset: text.length,
            );
          },
        ),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 1),
          child: Row(
            children: [
              Expanded(
                child: _buildFloatingTextField(
                  controller: _percentController,
                  hint: 'Надбавка, %',
                  keyboardType: const TextInputType.numberWithOptions(),
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _buildFloatingTextField(
                  controller: _roundController,
                  hint: 'Округлять до, ₽',
                  keyboardType: const TextInputType.numberWithOptions(),
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildFloatingTextField({
    required TextEditingController controller,
    required String hint,
    TextInputType keyboardType = TextInputType.text,
    List<TextInputFormatter>? inputFormatters,
    FocusNode? focusNode,
    VoidCallback? onTap,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: ModalTextField(
        controller: controller,
        label: hint,
        keyboardType: keyboardType,
        onTap: onTap,
        inputFormatters: inputFormatters,
        readOnly: false,
      ),
    );
  }

  Widget _buildResultSection() {
    return WayPaySurfaceCard(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Результаты расчёта',
            style: AppStyle.manrope(size: 22, weight: FontWeight.w700),
          ),
          const SizedBox(height: 16),
          _buildResultRow(
            'Ежемесячный платеж',
            '${_formatCurrency(monthlyPayment)} ₽',
          ),
          _buildResultRow('Надбавка %', '${_formatPercentValue()}%'),
          const SizedBox(height: 8),
          _buildResultRow(
            'Сумма долга',
            '${_formatCurrency(debt)} ₽',
            leadingDot: const Color(AppColors.primary),
          ),
          _buildResultRow(
            'Переплата',
            '${_formatCurrency(overpayment)} ₽',
            leadingDot: const Color(0xFF6CD5C6),
          ),
          _buildResultRow('Общая сумма', '${_formatCurrency(total)} ₽'),
          _buildResultRow(
            'Последний месяц оплаты',
            DateFormat('LLLL yyyy', 'ru').format(lastPaymentDate),
          ),
          const SizedBox(height: 12),
          PaymentLineBar(debt: debt, overpayment: overpayment, total: total),
        ],
      ),
    );
  }

  Widget _buildResultRow(String label, String value, {Color? leadingDot}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          if (leadingDot != null) ...[
            Container(
              width: 10,
              height: 10,
              margin: const EdgeInsets.only(right: 8),
              decoration: BoxDecoration(
                color: leadingDot,
                borderRadius: BorderRadius.circular(3),
              ),
            ),
          ],
          Expanded(
            child: Text(
              label,
              style: AppStyle.manrope(
                size: 15,
                weight: FontWeight.w400,
                color: const Color(AppColors.uiBorder),
              ),
            ),
          ),
          Text(
            value,
            style: AppStyle.manrope(size: 15, weight: FontWeight.w600),
          ),
        ],
      ),
    );
  }

  String _formatPercentValue() {
    final text = _percentController.text.trim();
    if (text.isEmpty) return '0';
    final sanitized = text.replaceAll(',', '.');
    final value = double.tryParse(sanitized) ?? 0;
    return NumberFormat('0.#', 'ru').format(value);
  }

  String _formatCurrency(double value) {
    final formatter = NumberFormat('#,###', 'ru');
    return formatter.format(value);
  }
}

class PaymentLineBar extends StatelessWidget {
  final double debt;
  final double overpayment;
  final double total;

  const PaymentLineBar({
    super.key,
    required this.debt,
    required this.overpayment,
    required this.total,
  });

  @override
  Widget build(BuildContext context) {
    final double sum = debt + overpayment;
    final double debtFraction = sum == 0 ? 0 : (debt / sum).clamp(0.0, 1.0);
    final double overpaymentFraction = sum == 0
        ? 0
        : (overpayment / sum).clamp(0.0, 1.0);

    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: SizedBox(
        height: 10,
        child: Stack(
          children: [
            Container(
              height: 10,
              width: double.infinity,
              color: const Color(0xFFD7DBE2),
            ),
            LayoutBuilder(
              builder: (context, constraints) {
                final totalWidth = constraints.maxWidth;
                final debtWidth = totalWidth * debtFraction;
                final overWidth = totalWidth * overpaymentFraction;
                return Stack(
                  children: [
                    Positioned(
                      left: 0,
                      child: Container(
                        width: debtWidth,
                        height: 10,
                        color: const Color(AppColors.primary),
                      ),
                    ),
                    Positioned(
                      left: debtWidth,
                      child: Container(
                        width: overWidth,
                        height: 10,
                        color: const Color(0xFF6CD5C6),
                      ),
                    ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
