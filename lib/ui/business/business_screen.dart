import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/app_state.dart';
import '../../core/i18n.dart';
import '../../core/repo.dart';
import '../../core/theme.dart';
import '../../engines/business.dart';
import '../../services/notifications.dart';
import '../../services/reports.dart';
import '../specs.dart';
import '../widgets/common.dart';
import '../widgets/entity.dart';

const priceKinds = {
  'rabbit_live_kg': ['سعر بيع الكغ حي', 'Live sale price / kg'],
  'meat_kg': ['سعر بيع الكغ لحم', 'Meat price / kg'],
  'ingredient': ['مادة خام علفية', 'Feed ingredient'],
  'feed': ['علف جاهز', 'Ready feed'],
  'other': ['أخرى', 'Other'],
};

/// Market prices • sales & customers • production planning.
class BusinessScreen extends StatelessWidget {
  const BusinessScreen({super.key});
  @override
  Widget build(BuildContext context) => DefaultTabController(
        length: 3,
        child: Scaffold(
          appBar: AppBar(
            title: Text(context.tr('السوق والمبيعات والتخطيط', 'Market, sales & planning')),
            actions: [
              IconButton(
                  tooltip: context.tr('العملاء', 'Customers'),
                  icon: const Icon(Icons.storefront),
                  onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => EntityListScreen(spec: Specs.customers)))),
            ],
            bottom: TabBar(tabs: [
              Tab(text: context.tr('الأسعار', 'Prices')),
              Tab(text: context.tr('المبيعات', 'Sales')),
              Tab(text: context.tr('التخطيط', 'Planning')),
            ]),
          ),
          body: const TabBarView(children: [PricesTab(), SalesTab(), PlanTab()]),
        ),
      );
}

// ----------------------------------------------------------------- prices
class PricesTab extends StatefulWidget {
  const PricesTab({super.key});
  @override
  State<PricesTab> createState() => _PricesTabState();
}

class _PricesTabState extends State<PricesTab> {
  Map<String, List<DbRow>> byItem = {};
  String? selected;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final st = context.read<AppState>();
    final rows = await Repo.i.query('prices', where: 'farm_id = ?', args: [st.farmId], orderBy: 'date');
    byItem = {};
    for (final r in rows) {
      byItem.putIfAbsent('${r['kind']}|${r['item']}', () => []).add(r);
    }
    if (mounted) setState(() {});
  }

  Future<void> _add() async {
    final st = context.read<AppState>();
    final ingredients = await Repo.i.query('ingredients', orderBy: 'name');
    if (!mounted) return;
    var kind = 'rabbit_live_kg';
    int? ingId;
    var updateIngredient = true;
    final item = TextEditingController();
    final price = TextEditingController();
    final source = TextEditingController();
    var date = DateTime.now();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: Text(context.tr('تسجيل سعر', 'Record a price')),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              DropdownButtonFormField<String>(
                value: kind,
                items: [for (final e in priceKinds.entries) DropdownMenuItem(value: e.key, child: Text(context.isAr ? e.value[0] : e.value[1]))],
                onChanged: (v) => set(() => kind = v ?? kind),
              ),
              if (kind == 'ingredient')
                DropdownButtonFormField<int>(
                  value: ingId,
                  decoration: InputDecoration(labelText: context.tr('المادة', 'Ingredient')),
                  items: [for (final i in ingredients) DropdownMenuItem(value: i['id'] as int, child: Text('${i['name']}'))],
                  onChanged: (v) => set(() => ingId = v),
                )
              else
                TextField(controller: item, decoration: InputDecoration(labelText: context.tr('الصنف/السوق', 'Item / market'))),
              TextField(
                  controller: price,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(labelText: '${context.tr('السعر', 'Price')} (${st.currency})')),
              TextField(controller: source, decoration: InputDecoration(labelText: context.tr('المصدر (تاجر/سوق/فاتورة)', 'Source (trader/market/invoice)'))),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(context.tr('التاريخ', 'Date')),
                trailing: Text(fmtDate(date)),
                onTap: () async {
                  final d = await showDatePicker(context: c, initialDate: date, firstDate: DateTime(2020), lastDate: DateTime.now());
                  if (d != null) set(() => date = d);
                },
              ),
              if (kind == 'ingredient')
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: updateIngredient,
                  onChanged: (v) => set(() => updateIngredient = v ?? true),
                  title: Text(context.tr('تحديث سعر المادة في حاسبة الأعلاف', 'Update the ingredient price in the feed calculator')),
                ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: Text(context.tr('إلغاء', 'Cancel'))),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(context.tr('حفظ', 'Save'))),
          ],
        ),
      ),
    );
    if (ok != true) return;
    final v = double.tryParse(price.text.replaceAll(',', '.'));
    String? name = item.text.trim();
    if (kind == 'ingredient') {
      name = null;
      for (final i in ingredients) {
        if (i['id'] == ingId) name = '${i['name']}';
      }
    }
    if (v == null || v <= 0 || name == null || name.isEmpty) {
      if (mounted) toast(context, context.tr('أكمل الصنف والسعر', 'Complete item and price'), error: true);
      return;
    }
    await Repo.i.insert('prices', {
      'farm_id': st.farmId,
      'date': Repo.dayIso(date),
      'kind': kind,
      'item': name,
      'ref_id': ingId,
      'price': v,
      'currency': st.currency,
      'unit': 'kg',
      'source': source.text.trim(),
    });
    if (kind == 'ingredient' && ingId != null && updateIngredient) {
      await Repo.i.update('ingredients', ingId!, {'price_per_kg': v});
    }
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final st = context.watch<AppState>();
    final ar = context.isAr;
    final sel = selected == null ? null : byItem[selected];
    return Scaffold(
      floatingActionButton: st.canEdit ? FloatingActionButton(onPressed: _add, child: const Icon(Icons.add)) : null,
      body: ListView(children: [
        InfoBanner(
            context.tr('الأسعار تسجلها أنت من السوق أو الفواتير؛ لا يجلب التطبيق أسعاراً من الإنترنت. تحديث سعر مادة خام يحدّث حاسبة الأعلاف مباشرة.',
                'Prices are entered by you from the market or invoices; nothing is fetched online. Updating an ingredient price updates the feed calculator.'),
            color: AppColors.grey),
        if (byItem.isEmpty) EmptyState(context.tr('لا توجد أسعار مسجلة', 'No prices recorded'), icon: Icons.price_change),
        for (final e in byItem.entries)
          Builder(builder: (_) {
            final t = priceTrend([for (final r in e.value) PricePoint(DateTime.parse(r['date'] as String), Repo.d(r['price'])!)]);
            final kind = e.key.split('|').first;
            final ch = t?.changePct;
            return ListTile(
              selected: selected == e.key,
              leading: Icon(ch == null ? Icons.remove : (ch > 0 ? Icons.trending_up : Icons.trending_down),
                  color: ch == null ? Colors.grey : (ch > 0 ? AppColors.warning : AppColors.ok)),
              title: Text(e.key.split('|').skip(1).join('|')),
              subtitle: Text('${Labels.of(priceKinds, kind, ar)} • ${fmtDate(t?.latestDate)}'
                  '${ch == null ? '' : ' • ${ch >= 0 ? '+' : ''}${ch.toStringAsFixed(1)}% / 30 ${context.tr('يوم', 'd')}'}'
                  ' • min ${fmt(t?.min, digits: 2)} • max ${fmt(t?.max, digits: 2)}'),
              trailing: Text('${fmt(t?.latest, digits: 2)} ${st.currency}', style: const TextStyle(fontWeight: FontWeight.bold)),
              onTap: () => setState(() => selected = selected == e.key ? null : e.key),
            );
          }),
        if (sel != null)
          Padding(
            padding: const EdgeInsets.all(12),
            child: SimpleChart(
              values: [for (final r in sel) Repo.d(r['price'])!],
              labels: [for (final r in sel) (r['date'] as String).substring(5)],
              height: 180,
            ),
          ),
        const SizedBox(height: 80),
      ]),
    );
  }
}

// ------------------------------------------------------------------ sales
class SalesTab extends StatefulWidget {
  const SalesTab({super.key});
  @override
  State<SalesTab> createState() => _SalesTabState();
}

class _SalesTabState extends State<SalesTab> {
  List<DbRow> sales = [];
  Map<int, String> customers = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final st = context.read<AppState>();
    sales = await Repo.i.query('sales', where: 'farm_id = ?', args: [st.farmId], orderBy: 'date DESC, id DESC');
    customers = {
      for (final c in await Repo.i.query('customers', where: 'farm_id = ?', args: [st.farmId])) c['id'] as int: '${c['name']}'
    };
    if (mounted) setState(() {});
  }

  Future<void> _edit([DbRow? existing]) async {
    final st = context.read<AppState>();
    final custs = await Repo.i.query('customers', where: 'farm_id = ?', args: [st.farmId], orderBy: 'name');
    final fatteners = await Repo.i.query('rabbits',
        where: "farm_id = ? AND status = 'present' AND (production_status = 'fattening' OR production_status = 'none')",
        args: [st.farmId],
        orderBy: 'tag');
    final lastPrice = await Repo.i.query('prices',
        where: "farm_id = ? AND kind = 'rabbit_live_kg'", args: [st.farmId], orderBy: 'date DESC', limit: 1);
    if (!mounted) return;
    int? customerId = existing?['customer_id'] as int?;
    var status = (existing?['status'] as String?) ?? 'delivered';
    var date = existing == null ? DateTime.now() : DateTime.parse(existing['date'] as String);
    final head = TextEditingController(text: '${existing?['head'] ?? ''}');
    final kg = TextEditingController(text: '${existing?['kg'] ?? ''}');
    final ppk = TextEditingController(
        text: '${existing?['price_per_kg'] ?? (lastPrice.isEmpty ? '' : lastPrice.first['price'])}');
    final paid = TextEditingController(text: '${existing?['paid'] ?? ''}');
    final notes = TextEditingController(text: (existing?['notes'] as String?) ?? '');
    final chosen = <int>{
      ...((jsonDecode((existing?['rabbit_ids'] as String?) ?? '[]') as List).map((e) => e as int)),
    };
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(builder: (c, set) {
        final total = (double.tryParse(kg.text.replaceAll(',', '.')) ?? 0) * (double.tryParse(ppk.text.replaceAll(',', '.')) ?? 0);
        return AlertDialog(
          title: Text(existing == null ? context.tr('بيع / طلب جديد', 'New sale / order') : context.tr('تعديل البيع', 'Edit sale')),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              DropdownButtonFormField<int?>(
                value: customerId,
                decoration: InputDecoration(labelText: context.tr('العميل', 'Customer')),
                items: [
                  DropdownMenuItem<int?>(value: null, child: Text(context.tr('عميل نقدي', 'Walk-in'))),
                  for (final cu in custs) DropdownMenuItem<int?>(value: cu['id'] as int, child: Text('${cu['name']}')),
                ],
                onChanged: (v) => set(() => customerId = v),
              ),
              DropdownButtonFormField<String>(
                value: status,
                decoration: InputDecoration(labelText: context.tr('الحالة', 'Status')),
                items: [
                  DropdownMenuItem(value: 'ordered', child: Text(context.tr('طلب مسبق', 'Pre-order'))),
                  DropdownMenuItem(value: 'delivered', child: Text(context.tr('تم التسليم', 'Delivered'))),
                  DropdownMenuItem(value: 'cancelled', child: Text(context.tr('ملغى', 'Cancelled'))),
                ],
                onChanged: (v) => set(() => status = v ?? status),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(status == 'ordered' ? context.tr('تاريخ التسليم', 'Delivery date') : context.tr('التاريخ', 'Date')),
                trailing: Text(fmtDate(date)),
                onTap: () async {
                  final d = await showDatePicker(context: c, initialDate: date, firstDate: DateTime(2020), lastDate: DateTime(2100));
                  if (d != null) set(() => date = d);
                },
              ),
              TextField(controller: head, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: context.tr('عدد الأرانب', 'Head'))),
              TextField(
                  controller: kg,
                  onChanged: (_) => set(() {}),
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(labelText: context.tr('الوزن الحي الكلي (كغ)', 'Total live weight (kg)'))),
              TextField(
                  controller: ppk,
                  onChanged: (_) => set(() {}),
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(labelText: '${context.tr('السعر لكل كغ', 'Price per kg')} (${st.currency})')),
              Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Text('${context.tr('الإجمالي', 'Total')}: ${total.toStringAsFixed(2)} ${st.currency}',
                      style: const TextStyle(fontWeight: FontWeight.bold))),
              TextField(
                  controller: paid,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(labelText: context.tr('المدفوع', 'Paid'))),
              TextField(controller: notes, decoration: InputDecoration(labelText: context.tr('ملاحظات', 'Notes'))),
              if (fatteners.isNotEmpty)
                ExpansionTile(
                  title: Text('${context.tr('الأرانب المباعة (اختياري)', 'Rabbits sold (optional)')}: ${chosen.length}'),
                  children: [
                    for (final r in fatteners)
                      CheckboxListTile(
                        dense: true,
                        value: chosen.contains(r['id']),
                        title: Text('${r['tag']}'),
                        onChanged: (v) => set(() => v == true ? chosen.add(r['id'] as int) : chosen.remove(r['id'])),
                      ),
                  ],
                ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: Text(context.tr('إلغاء', 'Cancel'))),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(context.tr('حفظ', 'Save'))),
          ],
        );
      }),
    );
    if (ok != true) return;
    final k = double.tryParse(kg.text.replaceAll(',', '.')) ?? 0;
    final pr = double.tryParse(ppk.text.replaceAll(',', '.'));
    final total = k * (pr ?? 0);
    final pd = double.tryParse(paid.text.replaceAll(',', '.')) ?? 0;
    if (total <= 0) {
      if (mounted) toast(context, context.tr('أدخل الوزن والسعر', 'Enter weight and price'), error: true);
      return;
    }
    final year = date.year;
    final seq = await Repo.i.count('sales', where: "farm_id = ? AND substr(date,1,4) = ?", args: [st.farmId, '$year']) + 1;
    final row = <String, Object?>{
      'farm_id': st.farmId,
      'date': Repo.dayIso(date),
      'customer_id': customerId,
      'status': status,
      'delivery_date': status == 'ordered' ? Repo.dayIso(date) : null,
      'head': int.tryParse(head.text) ?? chosen.length,
      'kg': k,
      'price_per_kg': pr,
      'total': total,
      'paid': pd,
      'currency': st.currency,
      'rabbit_ids': jsonEncode(chosen.toList()),
      'notes': notes.text.trim(),
      if (existing == null) 'invoice_no': invoiceNumber(year, seq),
    };
    int id;
    if (existing == null) {
      id = await Repo.i.insert('sales', row);
    } else {
      id = existing['id'] as int;
      await Repo.i.update('sales', id, row);
    }
    await _sync(id);
    if (status == 'ordered' && existing == null) {
      await Reminders.add(
          due: date,
          type: 'general',
          title: context.tr('تسليم طلب ${customers[customerId] ?? ''} — ${fmt(k)} كغ', 'Deliver order ${customers[customerId] ?? ''} — ${fmt(k)} kg'),
          refTable: 'sales',
          refId: id);
    }
    _load();
  }

  /// Keeps the herd and the ledger consistent with a delivered sale.
  Future<void> _sync(int id) async {
    final s = await Repo.i.get('sales', id);
    if (s == null) return;
    final delivered = s['status'] == 'delivered';
    final ids = (jsonDecode((s['rabbit_ids'] as String?) ?? '[]') as List).map((e) => e as int).toList();
    if (delivered) {
      for (final rid in ids) {
        final r = await Repo.i.get('rabbits', rid);
        if (r != null && r['status'] == 'present') {
          await Repo.i.update('rabbits', rid, {
            'status': 'sold',
            'exit_date': s['date'],
            'exit_reason': 'sale ${s['invoice_no'] ?? ''}',
            'sale_price': ids.isEmpty ? null : (Repo.d(s['total'])! / ids.length),
          });
        }
      }
    }
    final txId = s['transaction_id'] as int?;
    final tx = {
      'farm_id': s['farm_id'],
      'date': s['date'],
      'type': 'income',
      'category': 'sales_live',
      'amount': s['total'],
      'currency': s['currency'],
      'description': 'Invoice ${s['invoice_no'] ?? id}',
      'counterparty': customers[s['customer_id']] ?? '',
      'is_debt': (Repo.d(s['paid']) ?? 0) + 0.005 < Repo.d(s['total'])! ? 1 : 0,
      'paid': (Repo.d(s['paid']) ?? 0) + 0.005 >= Repo.d(s['total'])! ? 1 : 0,
      'kg': s['kg'],
      'qty': s['head'],
    };
    if (delivered) {
      if (txId == null) {
        final t = await Repo.i.insert('transactions', tx);
        await Repo.i.update('sales', id, {'transaction_id': t});
      } else {
        await Repo.i.update('transactions', txId, tx);
      }
    } else if (txId != null) {
      await Repo.i.delete('transactions', txId);
      await Repo.i.update('sales', id, {'transaction_id': null});
    }
  }

  Future<void> _pay(DbRow s) async {
    final v = await promptText(context, context.tr('دفعة جديدة', 'New payment'), hint: context.tr('المبلغ', 'Amount'));
    final a = double.tryParse((v ?? '').replaceAll(',', '.'));
    if (a == null || a <= 0) return;
    await Repo.i.update('sales', s['id'] as int, {'paid': (Repo.d(s['paid']) ?? 0) + a});
    await _sync(s['id'] as int);
    _load();
  }

  Future<void> _invoice(DbRow s) async {
    final st = context.read<AppState>();
    final ar = context.isAr;
    final cu = s['customer_id'] == null ? null : await Repo.i.get('customers', s['customer_id'] as int);
    final tags = <String>[];
    for (final id in (jsonDecode((s['rabbit_ids'] as String?) ?? '[]') as List)) {
      final r = await Repo.i.get('rabbits', id as int);
      if (r != null) tags.add('${r['tag']}');
    }
    final due = (Repo.d(s['total']) ?? 0) - (Repo.d(s['paid']) ?? 0);
    final f = await ReportService.pdf(
      ReportData(
        '${ar ? 'فاتورة' : 'Invoice'} ${s['invoice_no'] ?? s['id']}',
        '${st.farmName} • ${s['date']}',
        [
          ReportSection(ar ? 'العميل' : 'Customer', [ar ? 'الاسم' : 'Name', ar ? 'الهاتف' : 'Phone', ar ? 'العنوان' : 'Address'], [
            [cu?['name']?.toString() ?? (ar ? 'عميل نقدي' : 'Walk-in'), cu?['phone']?.toString() ?? '', cu?['address']?.toString() ?? '']
          ]),
          ReportSection(ar ? 'البنود' : 'Items', [
            ar ? 'الوصف' : 'Description',
            ar ? 'العدد' : 'Head',
            ar ? 'الوزن كغ' : 'kg',
            ar ? 'سعر الكغ' : 'Price/kg',
            ar ? 'المبلغ' : 'Amount'
          ], [
            [
              ar ? 'أرانب حية' : 'Live rabbits',
              '${s['head']}',
              fmt(Repo.d(s['kg'])),
              fmt(Repo.d(s['price_per_kg']), digits: 2),
              '${fmt(Repo.d(s['total']), digits: 2)} ${s['currency'] ?? ''}'
            ]
          ], note: tags.isEmpty ? null : '${ar ? 'الأرقام' : 'Tags'}: ${tags.join(', ')}'),
          ReportSection(ar ? 'الدفع' : 'Payment', [ar ? 'الإجمالي' : 'Total', ar ? 'المدفوع' : 'Paid', ar ? 'المتبقي' : 'Due'], [
            [fmt(Repo.d(s['total']), digits: 2), fmt(Repo.d(s['paid']), digits: 2), fmt(due, digits: 2)]
          ]),
        ],
      ),
      rtl: ar,
    );
    await Share.shareXFiles([XFile(f.path)], text: '${ar ? 'فاتورة' : 'Invoice'} ${s['invoice_no'] ?? ''}');
  }

  @override
  Widget build(BuildContext context) {
    final st = context.watch<AppState>();
    final bal = saleBalance(sales);
    final orders = sales.where((s) => s['status'] == 'ordered').toList();
    return Scaffold(
      floatingActionButton: st.canEdit ? FloatingActionButton(onPressed: () => _edit(), child: const Icon(Icons.add_shopping_cart)) : null,
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(children: [
          Card(
            margin: const EdgeInsets.all(12),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(mainAxisAlignment: MainAxisAlignment.spaceAround, children: [
                _kpi(context.tr('المبيعات', 'Sales'), bal.total, st.currency),
                _kpi(context.tr('المحصّل', 'Collected'), bal.paid, st.currency),
                _kpi(context.tr('الديون', 'Receivable'), bal.due, st.currency, color: bal.due > 0.005 ? AppColors.warning : null),
              ]),
            ),
          ),
          if (orders.isNotEmpty) SectionTitle('${context.tr('طلبات مسبقة', 'Pre-orders')} (${orders.length})'),
          if (sales.isEmpty) EmptyState(context.tr('لا توجد مبيعات', 'No sales'), icon: Icons.point_of_sale),
          for (final s in sales)
            ListTile(
              leading: Icon(
                  s['status'] == 'ordered'
                      ? Icons.schedule
                      : (s['status'] == 'cancelled' ? Icons.cancel : Icons.check_circle),
                  color: s['status'] == 'delivered' && (Repo.d(s['paid']) ?? 0) + 0.005 < (Repo.d(s['total']) ?? 0)
                      ? AppColors.warning
                      : null),
              title: Text('${s['invoice_no'] ?? '#${s['id']}'} • ${customers[s['customer_id']] ?? context.tr('عميل نقدي', 'Walk-in')}'),
              subtitle: Text('${s['date']} • ${s['head']} ${context.tr('رأس', 'head')} • ${fmt(Repo.d(s['kg']))} kg • '
                  '${context.tr('مدفوع', 'paid')} ${fmt(Repo.d(s['paid']), digits: 2)}/${fmt(Repo.d(s['total']), digits: 2)}'),
              onTap: st.canEdit ? () => _edit(s) : null,
              trailing: PopupMenuButton<String>(
                onSelected: (v) {
                  if (v == 'pay') _pay(s);
                  if (v == 'invoice') _invoice(s);
                },
                itemBuilder: (_) => [
                  if (st.canEdit) PopupMenuItem(value: 'pay', child: Text(context.tr('تسجيل دفعة', 'Record payment'))),
                  PopupMenuItem(value: 'invoice', child: Text(context.tr('فاتورة PDF', 'PDF invoice'))),
                ],
              ),
            ),
          const SizedBox(height: 80),
        ]),
      ),
    );
  }

  Widget _kpi(String label, double v, String cur, {Color? color}) => Column(children: [
        Text(label, style: const TextStyle(fontSize: 12)),
        Text('${v.toStringAsFixed(0)} $cur', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: color)),
      ]);
}

// -------------------------------------------------------------- planning
class PlanTab extends StatefulWidget {
  const PlanTab({super.key});
  @override
  State<PlanTab> createState() => _PlanTabState();
}

class _PlanTabState extends State<PlanTab> {
  final kg = TextEditingController(text: '100');
  final mw = TextEditingController(text: '2.4');
  final born = TextEditingController(text: '8');
  final pre = TextEditingController(text: '85');
  final fat = TextEditingController(text: '92');
  final kr = TextEditingController(text: '75');
  final fatDays = TextEditingController(text: '42');
  DateTime delivery = DateTime.now().add(const Duration(days: 120));
  PlanResult? res;
  int availableDoes = 0;
  String recordedNote = '';

  @override
  void initState() {
    super.initState();
    _prefill();
  }

  Future<void> _prefill() async {
    final st = context.read<AppState>();
    availableDoes = await Repo.i.count('rabbits', where: "farm_id = ? AND sex = 'F' AND status = 'present'", args: [st.farmId]);
    final m = await Repo.i.raw(
        "SELECT SUM(CASE WHEN palpation_result = 'positive' THEN 1 ELSE 0 END) ok, "
        "SUM(CASE WHEN palpation_result IN ('positive','negative') THEN 1 ELSE 0 END) n FROM matings WHERE farm_id = ?",
        [st.farmId]);
    final k = await Repo.i.raw('SELECT AVG(born_alive) a, COUNT(*) n FROM kindlings k JOIN rabbits r ON r.id = k.doe_id WHERE r.farm_id = ?', [st.farmId]);
    final n = (m.first['n'] as num?)?.toInt() ?? 0;
    final notes = <String>[];
    if (n >= 10) {
      kr.text = ((m.first['ok'] as num) / n * 100).toStringAsFixed(0);
      notes.add(context.tr('نسبة نجاح التلقيح من $n تلقيحاً مسجلاً', 'Kindling rate from $n recorded matings'));
    }
    final kn = (k.first['n'] as num?)?.toInt() ?? 0;
    if (kn >= 5 && k.first['a'] != null) {
      born.text = (k.first['a'] as num).toStringAsFixed(1);
      notes.add(context.tr('متوسط المواليد من $kn ولادة مسجلة', 'Born alive from $kn recorded litters'));
    }
    recordedNote = notes.isEmpty
        ? context.tr('القيم افتراضية — سجّل التلقيحات والولادات لتحسب من بياناتك', 'Default values — record matings and litters to use your own data')
        : notes.join(' • ');
    if (mounted) setState(() {});
  }

  double _d(TextEditingController c) => double.tryParse(c.text.replaceAll(',', '.')) ?? 0;

  void _calc() {
    final p = PlanInput(
      targetKg: _d(kg),
      deliveryDate: delivery,
      marketWeightKg: _d(mw),
      bornAlivePerLitter: _d(born),
      preWeaningSurvival: _d(pre) / 100,
      fatteningSurvival: _d(fat) / 100,
      kindlingRate: _d(kr) / 100,
      fatteningDays: _d(fatDays).round(),
    );
    setState(() => res = planProduction(p));
  }

  Future<void> _remind() async {
    final r = res;
    if (r == null) return;
    await Reminders.add(
      due: r.matingDate,
      type: 'rebreed',
      title: context.tr('تلقيح ${r.matings} أنثى لتسليم ${_d(kg).toStringAsFixed(0)} كغ في ${fmtDate(delivery)}',
          'Mate ${r.matings} does to deliver ${_d(kg).toStringAsFixed(0)} kg on ${fmtDate(delivery)}'),
    );
    if (mounted) toast(context, context.tr('أُضيف إلى مهام اليوم', "Added to today's tasks"));
  }

  @override
  Widget build(BuildContext context) {
    Widget f(TextEditingController c, String ar, String en) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: TextField(
              controller: c,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(labelText: context.tr(ar, en), isDense: true)),
        );
    final r = res;
    final late = r != null && r.matingDate.isBefore(DateTime.now());
    return ListView(padding: const EdgeInsets.all(12), children: [
      Text(context.tr('كم تريد أن تسلّم ومتى؟ يحسب التطبيق عدد التلقيحات وموعدها بالعكس.',
          'How much do you want to deliver, and when? The app works backwards to matings and dates.')),
      ListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(context.tr('تاريخ التسليم', 'Delivery date')),
        trailing: Text(fmtDate(delivery)),
        onTap: () async {
          final d = await showDatePicker(context: context, initialDate: delivery, firstDate: DateTime.now(), lastDate: DateTime(2100));
          if (d != null) setState(() => delivery = d);
        },
      ),
      f(kg, 'الكمية المطلوبة (كغ حي)', 'Target live weight (kg)'),
      f(mw, 'وزن التسويق (كغ/أرنب)', 'Market weight (kg/head)'),
      f(born, 'المواليد الأحياء/بطن', 'Born alive per litter'),
      f(pre, 'البقاء حتى الفطام %', 'Survival to weaning %'),
      f(fat, 'البقاء في التسمين %', 'Survival in fattening %'),
      f(kr, 'نجاح التلقيح %', 'Kindling rate %'),
      f(fatDays, 'أيام التسمين بعد الفطام', 'Fattening days after weaning'),
      Text(recordedNote, style: const TextStyle(fontSize: 11)),
      const SizedBox(height: 8),
      FilledButton(onPressed: _calc, child: Text(context.tr('احسب الخطة', 'Calculate plan'))),
      if (r != null)
        Card(
          margin: const EdgeInsets.only(top: 12),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${context.tr('أرانب للبيع', 'Rabbits to sell')}: ${r.rabbitsToSell}'),
              Text('${context.tr('بطون مطلوبة', 'Litters needed')}: ${r.litters}'),
              Text('${context.tr('تلقيحات مطلوبة', 'Matings needed')}: ${r.matings}', style: const TextStyle(fontWeight: FontWeight.bold)),
              Text('${context.tr('موعد التلقيح', 'Mating date')}: ${fmtDate(r.matingDate)}', style: const TextStyle(fontWeight: FontWeight.bold)),
              Text('${context.tr('الولادة', 'Kindling')}: ${fmtDate(r.kindlingDate)} • ${context.tr('الفطام', 'Weaning')}: ${fmtDate(r.weaningDate)}'),
              Text('${context.tr('الإناث الموجودة', 'Does present')}: $availableDoes',
                  style: TextStyle(color: r.matings > availableDoes ? AppColors.danger : null)),
              if (r.matings > availableDoes)
                Text(context.tr('عدد الإناث لا يكفي لهذا الطلب في دورة واحدة.', 'Not enough does for this order in one cycle.'),
                    style: const TextStyle(color: AppColors.danger)),
              if (late)
                Text(context.tr('موعد التلقيح مضى — اختر تاريخ تسليم أبعد.', 'The mating date has passed — choose a later delivery.'),
                    style: const TextStyle(color: AppColors.danger)),
              const SizedBox(height: 6),
              Text(context.tr('توقع إحصائي من المعطيات أعلاه، وليس ضماناً.', 'Statistical projection from the inputs above, not a guarantee.'),
                  style: const TextStyle(fontSize: 11)),
              if (!late)
                TextButton.icon(onPressed: _remind, icon: const Icon(Icons.add_task), label: Text(context.tr('أضف موعد التلقيح للمهام', 'Add mating date to tasks'))),
            ]),
          ),
        ),
    ]);
  }
}
